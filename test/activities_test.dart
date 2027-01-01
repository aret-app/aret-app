// Attività: one dated list of the hikes on this phone and on the account, and one hike's numbers.
// Synthetic hikes only, never real personal tracks.

import 'dart:io';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/route_flow.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/hike_stats.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/tracks/repeat.dart';
import 'package:aret/features/tracks/tracks.dart';
import 'package:aret/features/tracks/tracks_screen.dart';
import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';
import 'tracks_test.dart' show summary;

const _channel = MethodChannel('app.aret/free_recording');

final _t0 = DateTime.utc(2026, 12, 10, 8);

/// [northM] metres north of the start, [minutes] after it.
Map<String, Object?> _fix(double northM, int minutes, {double? ele, double? speed}) => {
  'lat': 44.0 + northM / 111195,
  'lon': 10.0,
  'time': _t0.add(Duration(minutes: minutes)).millisecondsSinceEpoch / 1000,
  'elevation': ?ele,
  'speed': ?speed,
};

/// 2 km in 25 minutes with one 5-minute break after the first kilometre: up 100 m, a 1 m wiggle
/// (noise) and down 50 m.
final _withBreak = [
  _fix(0, 0, ele: 1000, speed: 1),
  _fix(1000, 10, ele: 1100, speed: 2),
  _fix(1005, 15, ele: 1101),
  _fix(2000, 25, ele: 1050, speed: 1.5),
];

/// A local recording's summary as the native side lists it.
Map<String, Object?> _local(
  String id,
  String title,
  DateTime started, {
  bool completed = true,
  Map<String, String>? route,
}) => {
  'id': id,
  'title': title,
  'started': started.millisecondsSinceEpoch / 1000,
  'seconds': 1500.0,
  'points': 4,
  'completed': completed,
  'route': ?route,
};

/// [summary] following [route].
Map<String, Object?> _following(Map<String, Object?> track, String kind, String ref) => {
  ...track,
  'route': {'kind': kind, 'ref': ref},
};

/// An account-only track with the [_withBreak] points.
TrackDetail _detail(Map<String, Object?> track) => TrackDetail.fromJson({
  ...track,
  'points': [
    for (final f in _withBreak)
      {
        'lat': f['lat'],
        'lon': f['lon'],
        'ele': f['elevation'],
        'speed': f['speed'],
        'time': DateTime.fromMillisecondsSinceEpoch(
          ((f['time']! as num) * 1000).round(),
          isUtc: true,
        ).toIso8601String(),
      },
  ],
  'breaks': <Object>[],
});

/// A trace from [points] of metres (north, east) from 44 N 10 E.
List<LatLng> _trace(List<(double, double)> points) => [
  for (final (north, east) in points) LatLng(44 + north / 111195, 10 + east / (111195 * 0.7193398)),
];

/// The account's tracks, already loaded.
class _Remote extends Tracks {
  _Remote(this.items);

  final List<TrackSummary> items;

  @override
  TracksState build() => TracksState(items: items, list: const AsyncData(null));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<MethodCall> recorder({
    List<Map<String, Object?>> local = const [],
    Map<String, Object?> status = const {'recording': false, 'points': 0},
    List<Map<String, Object?>>? points,
  }) {
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          return status;
        case 'list':
          return local;
        case 'points':
          return (points ?? _withBreak).skip((call.arguments as Map)['from'] as int).toList();
        case 'delete':
          local = [...local]..removeWhere((r) => r['id'] == call.arguments);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    return calls;
  }

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    List<Map<String, Object?>> remote = const [],
    bool canRecord = true,
    List<Override> overrides = const [],
    Map<String, Object> saved = const {'recording.sync': false},
    FakeApi? api,
    GoRouter? router,
  }) async {
    SharedPreferences.setMockInitialValues(saved);
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (api != null) aretApiProvider.overrideWithValue(AretApi(api.dio())),
          sharedPreferencesProvider.overrideWithValue(preferences),
          freeRecordingSupportedProvider.overrideWithValue(canRecord),
          tracksProvider.overrideWith(
            () => _Remote([for (final r in remote) TrackSummary.fromJson(r)]),
          ),
          ...overrides,
        ],
        child: router != null
            ? MaterialApp.router(routerConfig: router)
            : MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('a hike\'s numbers: moving time without the break, climb without the noise', () {
    final stats = HikeStats.of([
      for (final f in _withBreak) RecordedFix.fromMap(f.cast<Object?, Object?>()),
    ]);
    expect(stats.distanceM, closeTo(2000, 2));
    expect(stats.total, const Duration(minutes: 25));
    expect(stats.breaks, 1);
    expect(stats.breaksTime, const Duration(minutes: 5));
    expect(stats.moving, const Duration(minutes: 20));
    expect(stats.ascentM, 100);
    expect(stats.descentM, 50);
    expect(stats.highestM, 1101);
    expect(stats.lowestM, 1000);
    expect(stats.averageKmh, closeTo(6, .01));
    expect(stats.maxKmh, closeTo(7.2, 1e-9));
    expect(HikeStats.of(const []).distanceM, 0);
  });

  test('one list, newest first, a synced hike once', () {
    final merged = mergeActivities(
      [
        LocalRecording.fromMap(_local('b', 'Sentiero 42', _t0, completed: false)),
        LocalRecording.fromMap(_local('a', 'Escursione del 20 dic', DateTime.utc(2026, 12, 20))),
      ],
      [
        TrackSummary.fromJson(summary('c', 'Pania', '07-01')),
        TrackSummary.fromJson({...summary('b', 'Sentiero 42', '12-10'), 'completed': true}),
      ],
    );
    expect([for (final a in merged) a.id], ['a', 'b', 'c']);
    expect(merged[1].remote, isNotNull);
    expect(merged[1].toComplete, isTrue, reason: 'the phone knows best');
    expect(merged[2].title, 'Pania');
  });

  // The iPhone names a recording with an upper-case UUID; the server lists it in lower case
  const phoneId = '0193F1A2-7C3D-7E4F-8A5B-6C7D8E9F0A1B';
  final serverId = phoneId.toLowerCase();

  test('a synced free recording once, whatever the case of its id', () {
    final stopped = mergeActivities(
      [LocalRecording.fromMap(_local(phoneId, 'Escursione del 20 dic', _t0))],
      [TrackSummary.fromJson(summary(serverId, 'Escursione del 20 dic', '12-10'))],
    );
    expect([for (final a in stopped) a.id], [phoneId]);
    expect(stopped.single.remote, isNotNull);
  });

  for (final (name, status, local) in [
    (
      'running, partly synced',
      {'recording': true, 'points': 4, 'id': phoneId, 'title': 'Escursione del 20 dic'},
      <Map<String, Object?>>[],
    ),
    (
      'just stopped, synced',
      {'recording': false, 'points': 0},
      [_local(phoneId, 'Escursione del 20 dic', _t0)],
    ),
  ]) {
    testWidgets('a free recording $name: one row', (tester) async {
      recorder(local: local, status: status);
      await pump(
        tester,
        const TracksScreen(),
        remote: [summary(serverId, 'Escursione del 20 dic', '12-10')],
      );
      expect(find.text('Escursione del 20 dic'), findsOneWidget);
    });
  }

  testWidgets('the list: running first, then by date, each with its numbers', (tester) async {
    // Every card on screen
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    recorder(
      local: [
        _local('b', 'Sentiero 42', _t0, completed: false, route: {'kind': 'route', 'ref': '42'}),
        _local('a', 'Escursione del 20 dic', DateTime.utc(2026, 12, 20)),
      ],
      status: {'recording': true, 'points': 4, 'id': 'r', 'title': 'Hike now'},
    );
    await pump(
      tester,
      const TracksScreen(),
      remote: [
        _following(summary('c', 'Pania', '07-01'), 'tour', 'node/1~way/2'),
        summary('b', 'Sentiero 42', '12-10'),
      ],
    );
    final titles = ['Hike now', 'Escursione del 20 dic', 'Sentiero 42', 'Pania'];
    for (final title in titles) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    final tops = [for (final t in titles) tester.getTopLeft(find.text(t)).dy];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(find.textContaining('In progress'), findsOneWidget);
    expect(find.textContaining('To complete'), findsOneWidget);
    // On the phone: from its fixes; only on the account: its summary. Total time on every card
    expect(find.text('2.0 km'), findsNWidgets(3));
    expect(find.text('25 min'), findsNWidgets(3));
    expect(find.text('↗ 100 m'), findsNWidgets(3));
    expect(find.text('8.1 km'), findsOneWidget);
    expect(find.text('3 h 30'), findsOneWidget);
    expect(find.text('Time'), findsNWidgets(4));
    expect(find.text('Moving time'), findsNothing);
    expect(find.text('↗ 841 m'), findsOneWidget);
    // What each followed, as a tag: Free for a free recording
    expect(find.text('In progress · Free'), findsOneWidget);
    expect(find.text('Free'), findsOneWidget);
    expect(find.text('To complete · Trail · On phone and account'), findsOneWidget);
    expect(find.text('Tour'), findsOneWidget);
    expect(find.textContaining('Plan'), findsNothing);
    // The trace's shape for those on the phone; an empty frame without points
    final shapes = tester.widgetList<TraceShape>(find.byType(TraceShape));
    expect([for (final s in shapes) s.line.isNotEmpty], [true, true, true, false]);
    // Sync is silent
    expect(find.textContaining('sync'), findsNothing);
  });

  testWidgets('a hike only on the account draws its shape from the summary\'s line', (
    tester,
  ) async {
    // After a reinstall: nothing on this phone
    recorder();
    await pump(
      tester,
      const TracksScreen(),
      remote: [
        {
          ...summary('c', 'Pania', '07-01'),
          'preview': [
            [10.3, 44.0],
            [10.30123, 44.009],
            [10.31, 44.009],
          ],
        },
        summary('d', 'Old hike', '06-01'),
      ],
    );
    final shapes = tester.widgetList<TraceShape>(find.byType(TraceShape)).toList();
    expect(shapes.first.line, const [
      LatLng(44.0, 10.3),
      LatLng(44.009, 10.30123),
      LatLng(44.009, 10.31),
    ]);
    // A summary without a line (fewer than 2 points) keeps the empty frame
    expect(shapes.last.line, isEmpty);
  });

  testWidgets('a card is one button, at least 48 px, that opens the hike', (tester) async {
    final semantics = tester.ensureSemantics();
    recorder(local: [_local('a', 'Escursione del 20 dic', _t0)]);
    final router = GoRouter(
      initialLocation: '/tracks',
      routes: [
        GoRoute(
          path: '/tracks',
          builder: (_, _) => const Scaffold(body: TracksScreen()),
          routes: [
            GoRoute(path: ':id', builder: (_, state) => Text('hike ${state.pathParameters['id']}')),
          ],
        ),
      ],
    );
    await pump(tester, const SizedBox(), router: router);
    final card = find.byType(ActivityCard);
    expect(tester.getSize(card).height, greaterThanOrEqualTo(48));
    final node = tester.getSemantics(
      find.descendant(of: card, matching: find.byType(InkWell)).first,
    );
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    expect(node.label, contains('Escursione del 20 dic'));
    expect(node.label, contains('2.0 km'));
    // Its delete button: apart for screen readers, 48 px, and it never opens the hike
    final delete = _deleteButton('Escursione del 20 dic');
    expect(tester.getSize(delete), const Size(48, 48));
    expect(
      tester.getSemantics(find.descendant(of: delete, matching: find.byType(IconButton))),
      isSemantics(
        label: 'Delete “Escursione del 20 dic”',
        tooltip: '',
        isButton: true,
        hasTapAction: true,
        isEnabled: true,
      ),
    );
    expect(node.label, isNot(contains('Delete')));
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('hike a'), findsNothing);
    expect(find.text('It will be removed from this iPhone.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TraceShape).first);
    await tester.pumpAndSettle();
    expect(find.text('hike a'), findsOneWidget, reason: 'the whole card opens it');
    semantics.dispose();
  });

  group('deleting', () {
    /// Taps the delete button on hike [name]'s card.
    Future<void> deleteCard(WidgetTester tester, String name) async {
      await tester.tap(_deleteButton(name));
      await tester.pumpAndSettle();
    }

    /// The account's answer, then the frames after it.
    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    Iterable<MethodCall> deletes(List<MethodCall> calls) =>
        calls.where((c) => c.method == 'delete');
    String path(RequestOptions request) => '${request.method} ${request.uri.path}';
    Canned gone(RequestOptions _) => (status: 204, body: '');

    testWidgets('only on this phone: the card\'s button, a confirmation, then the phone alone', (
      tester,
    ) async {
      final calls = recorder(local: [_local('a', 'Local hike', _t0)]);
      final api = FakeApi({});
      await pump(
        tester,
        const TracksScreen(),
        api: api,
        saved: {'recording.sync': false, 'recording.title.a': 'Renamed'},
      );
      for (final choice in ['Cancel', 'Delete']) {
        expect(deletes(calls), isEmpty);
        await deleteCard(tester, 'Local hike');
        expect(find.text('It will be removed from this iPhone.'), findsOneWidget);
        expect(find.text('Delete activity?'), findsOneWidget);
        final remove = find.widgetWithText(TextButton, 'Delete');
        final cancel = find.widgetWithText(TextButton, 'Cancel');
        final scheme = Theme.of(tester.element(remove)).colorScheme;
        expect(tester.getSize(remove).height, greaterThanOrEqualTo(44));
        expect(tester.getSemantics(remove), isSemantics(isButton: true, hasTapAction: true));
        expect(tester.widget<TextButton>(remove).style!.foregroundColor!.resolve({}), scheme.error);
        expect(
          tester.widget<TextButton>(cancel).style!.foregroundColor!.resolve({}),
          scheme.onSurface,
        );
        expect(
          find.descendant(of: find.byType(Dialog), matching: find.byType(FilledButton)),
          findsNothing,
        );
        await tester.tap(find.text(choice));
        await settle(tester);
      }
      expect(deletes(calls).single.arguments, 'a');
      expect(api.requests, isEmpty, reason: 'never on the account');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'recording.sync'}, reason: 'its name waiting for the account too');
      expect(find.text('Local hike'), findsNothing);
    });

    testWidgets('synced: from the account first, then from this phone', (tester) async {
      final calls = recorder(local: [_local(phoneId, 'Synced hike', _t0)]);
      final api = FakeApi({
        '/api/tracks/v1/tracks/$phoneId': (request) {
          expect(deletes(calls), isEmpty, reason: 'the account first');
          return gone(request);
        },
      });
      await pump(
        tester,
        const TracksScreen(),
        api: api,
        remote: [summary(serverId, 'Synced hike', '12-10')],
        saved: {
          'recording.sync': true,
          'recording.uploaded.$phoneId': 4,
          'recording.closed.$phoneId': true,
        },
      );
      await deleteCard(tester, 'Synced hike');
      expect(
        find.text('It will be removed from this iPhone and from your account.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(api.requests.map(path), ['DELETE /api/tracks/v1/tracks/$phoneId']);
      expect(deletes(calls).single.arguments, phoneId);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'recording.sync'});
      expect(find.text('Synced hike'), findsNothing);
    });

    testWidgets('synced, no signal: gone from the phone now, from the account when it can', (
      tester,
    ) async {
      final calls = recorder(local: [_local(phoneId, 'Synced hike', _t0)]);
      final api = FakeApi({
        '/api/tracks/v1/tracks/$phoneId': (_) => throw const SocketException('no signal'),
      });
      await pump(
        tester,
        const TracksScreen(),
        api: api,
        remote: [summary(serverId, 'Synced hike', '12-10')],
        // Sync since turned off: the deletion goes anyway, the hiker asked for it
        saved: {'recording.sync': false, 'recording.uploaded.$phoneId': 4},
      );
      await deleteCard(tester, 'Synced hike');
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(deletes(calls).single.arguments, phoneId);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('recording.deletes'), [phoneId]);
      expect(prefs.containsKey('recording.uploaded.$phoneId'), isFalse);
      expect(find.text('Synced hike'), findsNothing);
      expect(find.byType(SnackBar), findsNothing, reason: 'silent, like the rest of sync');
      // The account's list again, still with it: not shown
      ProviderScope.containerOf(tester.element(find.byType(TracksScreen)))
          .invalidate(tracksProvider);
      await tester.pumpAndSettle();
      expect(find.text('Synced hike'), findsNothing);
      expect(
        api.requests.map(path),
        everyElement('DELETE /api/tracks/v1/tracks/$phoneId'),
        reason: 'tried again by the sync, nothing uploaded',
      );
    });

    testWidgets('only on the account: deleted there; a failure is shown and nothing goes', (
      tester,
    ) async {
      var answers = 0;
      final api = FakeApi({
        '/api/tracks/v1/tracks/c': (request) => answers++ == 0
            ? (
                status: 503,
                body: {'title': 'Unavailable', 'status': 503, 'detail': 'down for a moment'},
              )
            : gone(request),
      });
      await pump(
        tester,
        const TracksScreen(),
        canRecord: false,
        api: api,
        remote: [summary('c', 'Remote hike', '07-01')],
      );
      for (final shown in [true, false]) {
        await deleteCard(tester, 'Remote hike');
        expect(find.text('It will be removed from your account.'), findsOneWidget);
        await tester.tap(find.text('Delete'));
        await settle(tester);
        expect(find.text('down for a moment'), shown ? findsOneWidget : findsNothing);
        expect(find.text('Remote hike'), shown ? findsOneWidget : findsNothing);
        // The message's time
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      expect(api.requests.map(path), List.filled(2, 'DELETE /api/tracks/v1/tracks/c'));
    });

    testWidgets('the running recording can\'t be deleted', (tester) async {
      recorder(status: {'recording': true, 'points': 4, 'id': 'd', 'title': 'Hike now'});
      await pump(tester, const TracksScreen());
      expect(find.text('Hike now'), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsNothing, reason: 'no button on its card');
      await pump(tester, const SingleChildScrollView(child: _panel));
      expect(find.text('Hike now'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Elimina attività'), findsNothing);
    });

    testWidgets('from the detail: a button for screen readers, then back to the list', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final api = FakeApi({'/api/tracks/v1/tracks/d': gone});
      final router = GoRouter(
        initialLocation: '/tracks/d',
        routes: [
          GoRoute(
            path: '/tracks',
            builder: (_, _) => const Text('All hikes'),
            routes: [
              GoRoute(
                path: ':id',
                builder: (_, _) => const Scaffold(body: SingleChildScrollView(child: _panel)),
              ),
            ],
          ),
        ],
      );
      await pump(
        tester,
        const SizedBox(),
        canRecord: false,
        api: api,
        router: router,
        overrides: [
          trackDetailProvider.overrideWith(
            (ref, id) async => _detail(summary('d', 'Pania', '12-10')),
          ),
        ],
      );
      final button = find.widgetWithText(FilledButton, 'Delete');
      await tester.ensureVisible(button);
      expect(
        tester.getSemantics(button),
        isSemantics(label: 'Delete', isButton: true, hasTapAction: true, isEnabled: true),
      );
      expect(find.text('Rename'), findsNothing, reason: 'Rename stays in the menu, apart');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('It will be removed from your account.'), findsOneWidget);
      await tester.tap(find.text('Delete').last);
      await settle(tester);
      expect(api.requests.single.method, 'DELETE');
      expect(find.text('All hikes'), findsOneWidget);
      semantics.dispose();
    });
  });

  testWidgets('no hikes: a hint to Record or Start', (tester) async {
    recorder();
    await pump(tester, const TracksScreen());
    expect(find.text('No hikes yet.'), findsOneWidget);
    expect(find.text('Tap Record on the map, or Start on a route.'), findsOneWidget);
  });

  testWidgets('a hike on this phone: more numbers, Resume, GPX and Delete', (tester) async {
    recorder(local: [_local('d', 'Sentiero 42', _t0, completed: false)]);
    await pump(
      tester,
      SingleChildScrollView(
        child: TrackDetailPanel(id: 'd', onMark: (_) {}),
      ),
    );
    for (final (label, value) in [
      ('Distance', '2.0 km'),
      ('Total time', '25 min'),
      ('Moving time', '20 min'),
      ('Breaks', '1 · 5 min'),
      ('Ascent', '↗ 100 m'),
      ('Descent', '↘ 50 m'),
      ('Highest', '1101 m'),
      ('Lowest', '1000 m'),
      ('Average speed', '6.0 km/h'),
      ('Top speed', '7.2 km/h'),
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
      expect(find.text(value), findsOneWidget, reason: label);
    }
    expect(find.text('Sentiero 42'), findsOneWidget);
    expect(find.text('To complete'), findsOneWidget);
    for (final action in ['Resume', 'Export GPX', 'Delete']) {
      expect(find.text(action), findsOneWidget);
    }
  });

  testWidgets('a hike only on the account: the same numbers from its points', (tester) async {
    final detail = TrackDetail.fromJson({
      ...summary('t9', 'Pania', '12-10'),
      'points': [
        for (final f in _withBreak)
          {
            'lat': f['lat'],
            'lon': f['lon'],
            'ele': f['elevation'],
            'speed': f['speed'],
            'time': DateTime.fromMillisecondsSinceEpoch(
              ((f['time']! as num) * 1000).round(),
              isUtc: true,
            ).toIso8601String(),
          },
      ],
      'breaks': <Object>[],
    });
    await pump(
      tester,
      SingleChildScrollView(
        child: TrackDetailPanel(id: 't9', onMark: (_) {}),
      ),
      canRecord: false,
      overrides: [trackDetailProvider.overrideWith((ref, id) async => detail)],
    );
    expect(find.text('Pania'), findsOneWidget);
    expect(find.text('1 · 5 min'), findsOneWidget);
    expect(find.text('6.0 km/h'), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
    expect(find.text('Delete'), findsOneWidget, reason: 'from the account');
  });

  test('a hike started from the map is titled with its day', () {
    expect(freeRecordingTitle(DateTime(2026, 12, 20), italian: true), 'Escursione del 20 dic');
    expect(freeRecordingTitle(DateTime(2026, 12, 20), italian: false), 'Hike on 20 Dec');
  });

  group('renaming from the detail', () {
    Future<void> rename(WidgetTester tester, String from, String to) async {
      await tester.tap(find.byTooltip('Manage activity'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      expect(tester.getSemantics(find.text('Rename')), isSemantics(hasTapAction: true));
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Rename activity'), findsOneWidget);
      expect(
        tester.getRect(find.text('Cancel')).center.dy,
        closeTo(tester.getRect(find.text('Save')).center.dy, 1),
      );
      expect(find.widgetWithText(TextField, from), findsOneWidget, reason: 'the current name');
      await tester.enterText(find.byType(TextField), to);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      // The upload's or the account's round trip
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    const panel = SingleChildScrollView(child: _panel);

    testWidgets('detail menu stays anchored, dismisses outside and respects reduced motion', (
      tester,
    ) async {
      recorder(local: [_local('d', 'Sentiero 42', _t0, completed: true)]);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.view.padding = const FakeViewPadding(right: 16);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, panel);
      final anchor = find.byTooltip('Manage activity');
      final rename = find.widgetWithText(TextButton, 'Rename');
      final export = find.widgetWithText(TextButton, 'Export GPX');
      for (final reduced in [false, true]) {
        tester.platformDispatcher.textScaleFactorTestValue = reduced ? 2 : 1;
        tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
          disableAnimations: reduced,
          highContrast: reduced,
        );
        await tester.pumpAndSettle();
        await tester.tap(anchor);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final scale = tester.widget<ScaleTransition>(
          find.ancestor(of: rename, matching: find.byType(ScaleTransition)).first,
        );
        expect(scale.scale.value, reduced ? equals(1.0) : inExclusiveRange(.95, 1));
        await tester.pumpAndSettle();
        expect(tester.getRect(rename).top, greaterThanOrEqualTo(tester.getRect(anchor).bottom));
        expect(tester.getRect(export).right, lessThanOrEqualTo(304));
        expect(tester.getRect(export).left, tester.getRect(rename).left);
        expect(tester.getSize(rename).height, greaterThanOrEqualTo(44));
        expect(tester.getSemantics(export), isSemantics(hasTapAction: true));
        await tester.tapAt(const Offset(12, 420));
        await tester.pumpAndSettle();
        expect(rename, findsNothing);
        expect(find.text('Rename activity'), findsNothing);
      }
    });

    testWidgets('on the phone only while sync is off', (tester) async {
      final calls = recorder(local: [_local('d', 'Sentiero 42', _t0, completed: false)]);
      final api = FakeApi({});
      await pump(tester, panel, api: api);
      await rename(tester, 'Sentiero 42', 'Pania');
      expect(calls.where((c) => c.method == 'rename').single.arguments, {
        'id': 'd',
        'title': 'Pania',
      });
      expect(api.requests, isEmpty);
    });

    testWidgets('and on the account, silently, while sync is on', (tester) async {
      final calls = recorder(local: [_local('d', 'Sentiero 42', _t0, completed: false)]);
      final api = FakeApi({
        '/api/tracks/v1/tracks/d': (_) => (status: 200, body: summary('d', 'Pania', '12-10')),
      });
      await pump(
        tester,
        panel,
        api: api,
        // All its points already up, its flag too
        saved: {'recording.sync': true, 'recording.uploaded.d': 4, 'recording.closed.d': false},
      );
      await rename(tester, 'Sentiero 42', 'Pania');
      expect(calls.where((c) => c.method == 'rename'), hasLength(1));
      final patch = api.requests.where((r) => r.method == 'PATCH').single;
      expect(jsonBody(patch), {'completed': false, 'title': 'Pania'});
      expect(find.textContaining('sync'), findsNothing);
    });

    testWidgets('only on the account: the server\'s refusal is shown', (tester) async {
      final api = FakeApi({
        '/api/tracks/v1/tracks/d': (_) => (
          status: 400,
          body: {'title': 'Bad Request', 'status': 400, 'detail': 'refused by the server'},
        ),
      });
      await pump(
        tester,
        panel,
        canRecord: false,
        api: api,
        overrides: [
          trackDetailProvider.overrideWith(
            (ref, id) async => _detail(summary('d', 'Pania', '12-10')),
          ),
        ],
      );
      // Too long for the account: not even sent
      await tester.tap(find.byTooltip('Manage activity'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'x' * 201);
      await tester.pump();
      expect(find.text('200 characters at most.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await rename(tester, 'Pania', 'Pania della Croce');
      expect(jsonBody(api.requests.single), {'completed': true, 'title': 'Pania della Croce'});
      expect(find.text('refused by the server'), findsOneWidget);
    });
  });

  group('Ripeti', () {
    GoRouter router() => GoRouter(
      initialLocation: '/tracks/d',
      routes: [
        GoRoute(
          path: '/tracks/:id',
          builder: (_, _) => const Scaffold(body: SingleChildScrollView(child: _panel)),
        ),
        GoRoute(path: '/map', builder: (_, _) => const Text('Map section')),
        GoRoute(path: '/plan', builder: (_, _) => const Text('Plan section')),
      ],
    );

    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(Text).first));

    testWidgets('a hike that followed a tour opens that tour on the Map', (tester) async {
      const tour = 'node/3140315349~way/299132725';
      final api = FakeApi({
        '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
      });
      await pump(
        tester,
        const SizedBox(),
        canRecord: false,
        api: api,
        router: router(),
        overrides: [
          trackDetailProvider.overrideWith(
            (ref, id) async => _detail(_following(summary('d', 'Pania', '12-10'), 'tour', tour)),
          ),
        ],
      );
      await tester.ensureVisible(find.text('Repeat'));
      await tester.tap(find.text('Repeat'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('Map section'), findsOneWidget);
      expect(api.requests.single.uri.queryParameters, {
        'to': 'node/3140315349',
        'from': 'way/299132725',
      });
      final explore = container(tester).read(exploreProvider);
      expect(explore.tour?.value?.tour.id, tour);
      expect(explore.place?.name, 'Pania della Croce');
    });

    testWidgets('a free loop is planned again along its walked trace, not as a round trip', (
      tester,
    ) async {
      // A 1 km square walked anticlockwise (east first), a fix every 5 m, ending 20 m from the start
      final square = _trace([(0, 0), (0, 1000), (1000, 1000), (1000, 0), (20, 0)]);
      final walked = [
        for (final (i, p) in _densify(square, 5).indexed)
          {
            'lat': p.latitude,
            'lon': p.longitude,
            'time': _t0.add(Duration(seconds: 4 * i)).millisecondsSinceEpoch / 1000,
          },
      ];
      recorder(local: [_local('d', 'Anello', _t0)], points: walked);
      final api = FakeApi({
        '/api/places/v1/plan/trace': (_) => (status: 200, body: fixture('plan_answer')),
      });
      await pump(tester, const SizedBox(), api: api, router: router());
      await tester.ensureVisible(find.text('Repeat'));
      await tester.tap(find.text('Repeat'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('Plan section'), findsOneWidget);
      // One request: the walked trace, thinned, in the direction walked; no round trip
      final request = api.requests.single;
      expect(request.path, '/api/places/v1/plan/trace');
      final body = jsonBody(request);
      expect(body.keys, ['trace']);
      final sent = [
        for (final p in body['trace']! as List)
          LatLng(((p as List)[1] as num).toDouble(), (p[0] as num).toDouble()),
      ];
      // 3.98 km: a point every 25 m
      expect(sent.length, inInclusiveRange(155, 165));
      expect(sent.first.latitude, closeTo(walked.first['lat']!, 1e-6));
      expect(sent.last.latitude, closeTo(walked.last['lat']!, 1e-6));
      expect(sent[2].longitude, greaterThan(10), reason: 'the way it was walked: east');
      expect(sent[2].latitude, closeTo(44, 1e-6));
      final plan = container(tester).read(plannerProvider);
      expect(plan.trace, hasLength(sent.length));
      expect(plan.points, hasLength(2), reason: 'its start and end');
      expect(plan.roundTrip, isFalse);
      expect(plan.route?.value, isNotNull);
    });
  });

  group('a trace thinned for the planner', () {
    test('a point about every 25 m, the first and last kept', () {
      // 1 km north with a fix every metre, then 10 m more
      final line = _densify(_trace([(0, 0), (1010, 0)]), 1);
      final thinned = simplifyTrace(line);
      expect(thinned.first, line.first);
      expect(thinned.last, line.last);
      expect(thinned, hasLength(42), reason: '40 every 25 m, the start, the end 10 m after');
      for (final (a, b) in [
        for (var i = 1; i < thinned.length - 1; i++) (thinned[i - 1], thinned[i]),
      ]) {
        expect(metresBetween(a, b), closeTo(25, 1));
      }
      expect(simplifyTrace(line.take(2).toList()), line.take(2));
    });

    test('at most the planner\'s points, however long', () {
      // 150 km with a fix every 10 m
      final long = _densify(_trace([(0, 0), (150000, 0)]), 10);
      final thinned = simplifyTrace(long);
      expect(thinned.length, lessThanOrEqualTo(maxTracePoints));
      expect(thinned.length, greaterThan(maxTracePoints - 10));
      expect(thinned.first, long.first);
      expect(thinned.last, long.last);
    });
  });
}

/// [line] with a point every [stepM] metres or so along each of its segments.
List<LatLng> _densify(List<LatLng> line, double stepM) => [
  line.first,
  for (var i = 1; i < line.length; i++)
    for (var j = 1, n = (metresBetween(line[i - 1], line[i]) / stepM).ceil(); j <= n; j++)
      LatLng(
        line[i - 1].latitude + (line[i].latitude - line[i - 1].latitude) * j / n,
        line[i - 1].longitude + (line[i].longitude - line[i - 1].longitude) * j / n,
      ),
];

void _noMark(LatLng? _) {}

/// The delete button on hike [name]'s card. Its tooltip stays out of the semantics (the label
/// says the same), where `find.byTooltip` looks for it.
Finder _deleteButton(String name) =>
    find.byWidgetPredicate((w) => w is Tooltip && w.message == 'Delete “$name”');

const _panel = TrackDetailPanel(id: 'd', onMark: _noMark);
