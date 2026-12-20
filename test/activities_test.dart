// Attività: one dated list of the hikes on this phone and on the account, and one hike's numbers.
// Synthetic hikes only, never real personal tracks.

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/settings_store.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/hike_stats.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/tracks/tracks.dart';
import 'package:aret/features/tracks/tracks_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
Map<String, Object?> _local(String id, String title, DateTime started, {bool completed = true}) => {
  'id': id,
  'title': title,
  'started': started.millisecondsSinceEpoch / 1000,
  'seconds': 1500.0,
  'points': 4,
  'completed': completed,
};

/// The account's tracks, already loaded.
class _Remote extends Tracks {
  _Remote(this.items);

  final List<TrackSummary> items;

  @override
  TracksState build() => TracksState(items: items, list: const AsyncData(null));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void recorder({
    List<Map<String, Object?>> local = const [],
    Map<String, Object?> status = const {'recording': false, 'points': 0},
  }) {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'status':
          return status;
        case 'list':
          return local;
        case 'points':
          return _withBreak.skip((call.arguments as Map)['from'] as int).toList();
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    List<Map<String, Object?>> remote = const [],
    bool canRecord = true,
    List<Override> overrides = const [],
  }) async {
    SharedPreferences.setMockInitialValues({'recording.sync': false});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          freeRecordingSupportedProvider.overrideWithValue(canRecord),
          tracksProvider.overrideWith(
            () => _Remote([for (final r in remote) TrackSummary.fromJson(r)]),
          ),
          ...overrides,
        ],
        child: MaterialApp(home: Scaffold(body: child)),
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
    recorder(
      local: [
        _local('b', 'Sentiero 42', _t0, completed: false),
        _local('a', 'Escursione del 20 dic', DateTime.utc(2026, 12, 20)),
      ],
      status: {'recording': true, 'points': 4, 'id': 'r', 'title': 'Hike now'},
    );
    await pump(
      tester,
      const TracksScreen(),
      remote: [summary('c', 'Pania', '07-01'), summary('b', 'Sentiero 42', '12-10')],
    );
    final titles = ['Hike now', 'Escursione del 20 dic', 'Sentiero 42', 'Pania'];
    for (final title in titles) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    final tops = [for (final t in titles) tester.getTopLeft(find.text(t)).dy];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(find.text('In progress'), findsOneWidget);
    expect(find.text('To complete'), findsOneWidget);
    // On the phone: from its fixes; only on the account: the account's summary
    expect(find.text('2.0 km · 25 min · ↗ 100 m'), findsNWidgets(3));
    expect(find.text('8.1 km · 3 h 30 · ↗ 841 m'), findsOneWidget);
    // Sync is silent
    expect(find.textContaining('sync'), findsNothing);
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
    expect(find.text('Delete'), findsNothing);
  });

  test('a hike started from the map is titled with its day', () {
    expect(freeRecordingTitle(DateTime(2026, 12, 20), italian: true), 'Escursione del 20 dic');
    expect(freeRecordingTitle(DateTime(2026, 12, 20), italian: false), 'Hike on 20 Dec');
  });
}
