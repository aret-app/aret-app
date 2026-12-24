// The radar's frame list on the phone: known frames at once, polling while the server fills in the
// last hour, the order and pace of tile loading, the 5-minute refresh, the device store, gaps and
// failures (aret-app#64).

import 'dart:convert';
import 'dart:typed_data';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/route_layers.dart';
import 'package:aret/features/weather/radar.dart';
import 'package:aret/features/weather/radar_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

const _path = '/api/weather/v1/radar';

/// A radar answer with frames at [times] (the observation times), as weather-svc sends it.
Map<String, Object?> radarAt(List<DateTime> times, {bool stale = false}) {
  String two(int n) => '$n'.padLeft(2, '0');
  String id(DateTime t) => '${t.year}${two(t.month)}${two(t.day)}${two(t.hour)}${two(t.minute)}';
  return {
    ...fixture('radar_answer'),
    'frames': [
      for (final t in times)
        {'id': id(t), 'time': t.toIso8601String(), 'tiles': 'v1/radar/${id(t)}/{z}/{x}/{y}'},
    ],
    'stale': stale,
  };
}

/// The newest observation a fresh server lists: about 10 minutes ago, on a 5-minute step.
DateTime newest() {
  final now = DateTime.now().toUtc().subtract(const Duration(minutes: 10));
  return DateTime.utc(now.year, now.month, now.day, now.hour, now.minute - now.minute % 5);
}

/// [count] frames 5 minutes apart, ending [ago] before [newest].
List<DateTime> lastFrames(int count, {Duration ago = Duration.zero}) => [
  for (var i = count - 1; i >= 0; i--) newest().subtract(ago + Duration(minutes: 5 * i)),
];

Future<ProviderContainer> radarScope(FakeApi api, SharedPreferences preferences) async {
  final container = ProviderContainer(
    overrides: [
      dioProvider.overrideWithValue(api.dio()),
      sharedPreferencesProvider.overrideWithValue(preferences),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<SharedPreferences> store([Map<String, Object> saved = const {}]) async {
  SharedPreferences.setMockInitialValues(saved);
  return SharedPreferences.getInstance();
}

/// A list kept on the device by an earlier opening.
Map<String, Object> kept(List<DateTime> times) => {'radar.answer': jsonEncode(radarAt(times))};

/// Answers [_path] after [delay].
class _SlowApi extends FakeApi {
  _SlowApi(this.delay, super.routes);

  final Duration delay;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await Future<void>.delayed(delay);
    return super.fetch(options, requestStream, cancelFuture);
  }
}

/// Records what [RouteLayers] asks of MapLibre.
class _FakeMap implements MapLibreMapController {
  final calls = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().split('"')[1];
    final words = invocation.positionalArguments.where((a) => a is String || a is bool);
    calls.add([name, ...words].join(' '));
    return Future<void>.value();
  }
}

/// Opens the radar on the test's clock, waiting out any asking again.
Future<void> opened(WidgetTester tester, ProviderContainer scope) async {
  final loading = scope.read(radarProvider.notifier).load();
  await tester.pump(Radar.patience + const Duration(seconds: 1));
  await loading;
}

void main() {
  testWidgets('known frames show at once on open, before the server answers', (tester) async {
    final api = _SlowApi(const Duration(seconds: 3), {
      _path: (_) => (status: 200, body: radarAt(lastFrames(12))),
    });
    final scope = await radarScope(
      api,
      await store(kept(lastFrames(12, ago: const Duration(minutes: 30)))),
    );
    final radar = scope.read(radarProvider.notifier);
    final loading = radar.load();
    // Synchronously: no spinner, the kept frames and the newest of them selected
    final shown = scope.read(radarProvider);
    expect(shown.answer, isA<AsyncData<RadarAnswer>>());
    expect(shown.frames, hasLength(12));
    expect(shown.index, 11);
    expect(shown.answer!.value!.stale, isTrue, reason: 'its newest frame is 40 minutes old');
    await tester.pump(const Duration(seconds: 3));
    await loading;
    expect(scope.read(radarProvider).frames.last.time, newest());
    expect(scope.read(radarProvider).answer!.value!.stale, isFalse);
    radar.hide();
  });

  testWidgets('a waking server is asked again until the last hour is there', (tester) async {
    var asks = 0;
    final api = FakeApi({
      _path: (_) => (
        status: 200,
        // The server answers at once with what it has, then fills in the hour in about 2 s
        body: ++asks == 1 ? radarAt(lastFrames(1), stale: true) : radarAt(lastFrames(12)),
      ),
    });
    final scope = await radarScope(api, await store());
    final radar = scope.read(radarProvider.notifier);
    final loading = radar.load();
    await tester.pump(const Duration(milliseconds: 100));
    expect(scope.read(radarProvider).frames, hasLength(1));
    await tester.pump(Radar.poll);
    await loading;
    // The full hour 4 s after opening; then no more asks until the 5-minute refresh
    expect(scope.read(radarProvider).frames, hasLength(12));
    expect(scope.read(radarProvider).index, 11);
    await tester.pump(const Duration(minutes: 1));
    expect(asks, 2);
    radar.hide();
  });

  testWidgets('asking again stops after 20 s, keeping a partial hour without failing', (
    tester,
  ) async {
    final api = FakeApi({_path: (_) => (status: 200, body: radarAt(lastFrames(3), stale: true))});
    final scope = await radarScope(api, await store());
    final radar = scope.read(radarProvider.notifier);
    final loading = radar.load();
    await tester.pump(Radar.patience + const Duration(seconds: 1));
    await loading;
    expect(api.requests.length, inInclusiveRange(5, 6), reason: 'every 4 s for 20 s');
    final asked = api.requests.length;
    await tester.pump(const Duration(minutes: 4));
    expect(api.requests, hasLength(asked));
    expect(scope.read(radarProvider).frames, hasLength(3));
    expect(scope.read(radarProvider).failure, isNull);
    radar.hide();
  });

  test('tiles load for the frame shown first, then newest to oldest', () {
    final frames = RadarAnswer.fromJson(radarAt(lastFrames(6))).frames;
    final ids = [for (final frame in frames) frame.id];
    expect(prefetchOrder(frames, 2), [ids[2], ids[5], ids[4], ids[3], ids[1], ids[0]]);
    expect(prefetchOrder(frames, 5), ids.reversed);
    expect(prefetchOrder(const [], 0), isEmpty);
  });

  testWidgets('tiles load a few frames a second: 24 frames all loading within 6 s', (tester) async {
    final frames = RadarAnswer.fromJson(radarAt(lastFrames(24))).frames;
    final layers = RouteLayers(_FakeMap());
    await layers.setRadarFrames(
      {for (final frame in frames) frame.id: frame.tiles},
      minZoom: 5,
      maxZoom: 7,
      bounds: const [6, 35, 19, 48],
      attribution: 'Radar-DPC',
    );
    final started = <String, int>{};
    final start = tester.binding.clock.now();
    int second() => tester.binding.clock.now().difference(start).inSeconds;
    final done = prefetchFrames(
      () => [
        for (final id in prefetchOrder(frames, 10))
          if (!layers.radarLoaded.contains(id)) id,
      ],
      (id) {
        started[id] = second();
        return layers.loadRadarFrame(id);
      },
    );
    await tester.pump(const Duration(seconds: 10));
    await done;
    expect(started.keys, prefetchOrder(frames, 10));
    for (var s = 0; s < 10; s++) {
      expect(started.values.where((at) => at == s).length, lessThanOrEqualTo(prefetchBatch));
    }
    expect(started.values.last, 5, reason: 'the last 4 frames start 5 s after the first');
  });

  testWidgets('the 5-minute refresh loads only new frames and drops unlisted ones', (tester) async {
    var frames = lastFrames(12, ago: const Duration(minutes: 5));
    final api = FakeApi({_path: (_) => (status: 200, body: radarAt(frames))});
    final scope = await radarScope(api, await store());
    final radar = scope.read(radarProvider.notifier);
    final loading = radar.load();
    await tester.pump(const Duration(seconds: 1));
    await loading;
    radar.show(4);
    final picked = scope.read(radarProvider).frames[4].id;

    final map = _FakeMap();
    final layers = RouteLayers(map);
    Future<void> install() async {
      final now = scope.read(radarProvider);
      await layers.setRadarFrames(
        {for (final frame in now.frames) frame.id: frame.tiles},
        minZoom: 5,
        maxZoom: 7,
        bounds: const [6, 35, 19, 48],
        attribution: 'Radar-DPC',
      );
      for (final id in prefetchOrder(now.frames, now.index)) {
        await layers.loadRadarFrame(id);
      }
    }

    await install();
    final dropped = scope.read(radarProvider).frames.first.id;
    frames = lastFrames(12);
    map.calls.clear();
    await tester.pump(Radar.refresh);
    await tester.pump(const Duration(seconds: 1));
    await install();
    final added = scope.read(radarProvider).frames.last.id;
    expect(map.calls.where((call) => call.startsWith('addSource')), [
      'addSource aret-radar-$added',
    ]);
    expect(map.calls.where((call) => call.startsWith('removeSource')), [
      'removeSource aret-radar-$dropped',
    ]);
    expect(map.calls.where((call) => call.startsWith('setLayerVisibility')), [
      'setLayerVisibility aret-radar-$added-load true',
    ]);
    expect(scope.read(radarProvider).frames[scope.read(radarProvider).index].id, picked);
    radar.hide();
  });

  testWidgets('kept frames survive a restart; older than 2 h or unlisted are deleted', (
    tester,
  ) async {
    final preferences = await store();
    final first = await radarScope(
      FakeApi({_path: (_) => (status: 200, body: radarAt(lastFrames(12)))}),
      preferences,
    );
    await opened(tester, first);
    first.read(radarProvider.notifier).hide();
    first.dispose();

    // Restarted without signal: the kept hour shows, with the failure to refresh it
    final offline = FakeApi({
      _path: (_) => (status: 503, body: {'title': 'Unavailable'}),
    });
    final second = await radarScope(offline, preferences);
    final loading = second.read(radarProvider.notifier).load();
    expect(second.read(radarProvider).frames, hasLength(12));
    await tester.pump(const Duration(seconds: 1));
    await loading;
    expect(second.read(radarProvider).frames, hasLength(12));
    expect(second.read(radarProvider).failure, isNotNull);
    second.read(radarProvider.notifier).hide();

    // The server no longer lists the oldest: the kept list follows it
    final moved = await radarScope(
      FakeApi({_path: (_) => (status: 200, body: radarAt(lastFrames(11)))}),
      preferences,
    );
    await opened(tester, moved);
    moved.read(radarProvider.notifier).hide();
    final ids = [
      for (final frame in RadarAnswer.fromJson(
        jsonDecode(preferences.getString('radar.answer')!) as Map<String, Object?>,
      ).frames)
        frame.id,
    ];
    expect(ids, hasLength(11));

    // Frames observed more than 2 hours ago are never shown, and an all-old list is deleted
    await preferences.setString(
      'radar.answer',
      jsonEncode(radarAt(lastFrames(12, ago: const Duration(minutes: 70)))),
    );
    final late = await radarScope(_SlowApi(const Duration(seconds: 1), {}), preferences);
    final opening = late.read(radarProvider.notifier).load();
    expect(late.read(radarProvider).frames.length, lessThan(12));
    expect(
      late
          .read(radarProvider)
          .frames
          .every((frame) => DateTime.now().difference(frame.time) < Radar.keep),
      isTrue,
    );
    late.read(radarProvider.notifier).hide();
    await tester.pump(const Duration(seconds: 1));
    await opening;
    await preferences.setString(
      'radar.answer',
      jsonEncode(radarAt(lastFrames(3, ago: const Duration(hours: 3)))),
    );
    final old = await radarScope(_SlowApi(const Duration(seconds: 1), {}), preferences);
    final reopening = old.read(radarProvider.notifier).load();
    expect(old.read(radarProvider).answer, isA<AsyncLoading<RadarAnswer>>());
    expect(preferences.getString('radar.answer'), isNull);
    old.read(radarProvider.notifier).hide();
    await tester.pump(const Duration(seconds: 1));
    await reopening;
  });

  Future<ProviderContainer> card(WidgetTester tester, FakeApi api) async {
    final scope = await radarScope(api, await store());
    await opened(tester, scope);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: Scaffold(
            body: MapWithPanel(map: const SizedBox.expand(), focusOverlay: const RadarFocus()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return scope;
  }

  testWidgets('a missing frame is a gap in the timeline, never filled', (tester) async {
    final times = lastFrames(13)..removeAt(6);
    final scope = await card(tester, FakeApi({_path: (_) => (status: 200, body: radarAt(times))}));
    final radar = scope.read(radarProvider.notifier);
    expect(scope.read(radarProvider).frames, hasLength(12));
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.max, 60);
    expect(slider.divisions, 12);
    radar.show(6);
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 35, reason: 'after the gap');
    // Dragging to the gap shows a real frame next to it, with its own time
    tester.widget<Slider>(find.byType(Slider)).onChanged!(30);
    expect(scope.read(radarProvider).frames[scope.read(radarProvider).index].time, times[5]);
    radar.hide();
  });

  testWidgets('a failed list keeps the frames and offers to retry', (tester) async {
    var status = 503;
    final api = FakeApi({
      _path: (_) => status == 200
          ? (status: 200, body: radarAt(lastFrames(12)))
          : (status: status, body: {'title': 'Unavailable', 'status': status}),
    });
    final scope = await card(tester, api);
    expect(find.textContaining('Radar unavailable'), findsOneWidget);
    expect(find.textContaining('no rain', findRichText: true), findsNothing);
    status = 200;
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    expect(find.textContaining('Radar unavailable'), findsNothing);

    // Failing again: the frames stay, with the line above them
    status = 503;
    final retrying = scope.read(radarProvider.notifier).retry();
    await tester.pump(const Duration(seconds: 1));
    await retrying;
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsOneWidget);
    expect(find.textContaining('Radar unavailable'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    scope.read(radarProvider.notifier).hide();
  });

  testWidgets('no answer within 20 s is a failure, the kept frames stay', (tester) async {
    final api = _SlowApi(const Duration(seconds: 30), {
      _path: (_) => (status: 200, body: radarAt(lastFrames(12))),
    });
    final scope = await radarScope(api, await store(kept(lastFrames(6))));
    final loading = scope.read(radarProvider.notifier).load();
    await tester.pump(Radar.patience);
    await loading;
    final state = scope.read(radarProvider);
    expect(state.frames, hasLength(6));
    expect(state.failure, isA<DioException>());
    scope.read(radarProvider.notifier).hide();
    await tester.pump(const Duration(seconds: 10));
  });
}
