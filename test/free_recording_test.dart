import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/map_screen.dart';
import 'package:aret/features/recording/breaks.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/recording/sync_consent.dart';
import 'package:aret/features/recording/track_sync.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_test.dart' show pumpApp;
import 'support/fake_api.dart';
import 'support/fake_kratos.dart';

class _GestureMap extends MapLibrePlatform {
  int contacts = 0;
  @override
  Widget buildView(Object params, Object callback, Object? recognizers) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (_) => contacts++,
    child: const SizedBox.expand(),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _channel = MethodChannel('app.aret/free_recording');

/// A 4 km route going east, a spot ~111 m from its middle (2 km from its end: recording may begin
/// anywhere along it), one ~111 m from its end, and one ~3.3 km away.
const _route = [
  [LatLng(44.0, 10.0), LatLng(44.0, 10.05)],
];
const _near = LatLng(44.001, 10.025);
const _nearEnd = LatLng(44.001, 10.05);
const _far = LatLng(44.03, 10.025);
const RecordingRoute _id = (kind: 'route', ref: '42');

const _button = StartRecordingButton(lines: _route, route: _id);

/// Puts the phone at [at], as the map would.
void _standAt(WidgetTester tester, LatLng at) =>
    ProviderScope.containerOf(tester.element(find.byType(StartRecordingButton).first))
        .read(userPositionProvider.notifier)
        .update(at);

const _controls = Column(children: [_button, CurrentRecording()]);

Future<void> _nativeEvent(Map<String, Object> status) async {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('changed', status)),
    (_) {},
  );
}

/// Two fixes 10 m apart, 5 minutes between them: one break.
final _fixesWithBreak = [
  {'lat': 44.0, 'lon': 10.0, 'time': 1700000000.0, 'speed': 1.2},
  {'lat': 44.00009, 'lon': 10.0, 'time': 1700000300.0},
];

/// The native recorder: answers like the iOS side and records the calls.
class _FakeRecorder {
  final calls = <MethodCall>[];
  bool recording = false;
  bool localOnly = false;
  int points = 2;
  bool fail = false;
  final saved = <Map<String, Object>>[];

  /// The running (or last) recording's id: a test sets a new one before a new Start, as iOS makes.
  String id = 'run';

  /// What the running recording started with: route 42 unless a start said otherwise.
  Map<Object?, Object?> started = {
    'route': {'kind': 'route', 'ref': '42'},
    'title': 'Sentiero 42',
    'end': [10.05, 44.0],
  };

  Map<String, Object> get status => {
    'recording': recording,
    'localOnly': localOnly,
    'points': recording ? points : 0,
    if (recording) ...{
      'id': id,
      for (final key in ['route', 'title', 'end'])
        if (started[key] case final Object value) key: value,
      'loop': false,
    },
  };

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'locationAccess':
        return 'allowed';
      case 'status':
        return status;
      case 'start':
        recording = true;
        final args = call.arguments as Map;
        if (args['id'] case final String resumed) {
          id = resumed;
        } else {
          started = args;
          localOnly = true;
        }
        return status;
      case 'stop':
        if (fail) throw PlatformException(code: 'storage');
        if (points == 0) {
          recording = false;
          return 0;
        }
        final completed = (call.arguments as Map)['completed'] as bool;
        recording = false;
        // A resumed recording is the same file: its row is replaced
        saved
          ..removeWhere((row) => row['id'] == id)
          ..add({
            'id': id,
            'started': 1700000000.0,
            'seconds': 300.0,
            'points': 2,
            'completed': completed,
            'localOnly': localOnly,
            if (started['route'] case final Object route) 'route': route,
            'title': 'Sentiero 42',
          });
        return 2;
      case 'finishPaused':
        final data = call.arguments as Map;
        final row = saved.singleWhere((r) => r['id'] == data['id']);
        row['completed'] = true;
        row['title'] = data['title'] as String;
        return null;
      case 'list':
        return saved;
      case 'rename':
        return null;
      case 'points':
        return _fixesWithBreak.take(points).skip((call.arguments as Map)['from'] as int).toList();
      default:
        throw StateError(call.method);
    }
  }

  Iterable<MethodCall> named(String method) => calls.where((call) => call.method == method);
}

void main() {
  test('drawing splits both short pauses and silent intervals without changing fixes', () {
    final fixes = [
      for (final i in [0, 5, 10, 15, 100, 105])
        RecordedFix(LatLng(44 + i / 100000, 10), DateTime.utc(2026, 1, 1, 0, 0, i)),
    ];
    expect(recordingLines(fixes, starts: ['2']), [
      for (final i in [0, 2, 4]) [fixes[i].position, fixes[i + 1].position],
    ]);
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  _FakeRecorder mockRecorder([_FakeRecorder? fake]) {
    final recorder = fake ?? _FakeRecorder();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, recorder.handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    return recorder;
  }

  Future<Widget> app(
    Widget child, {
    bool supported = true,
    FakeApi? api,
    Map<String, Object> saved = const {'recording.sync': false},
  }) async {
    SharedPreferences.setMockInitialValues(saved);
    final preferences = await SharedPreferences.getInstance();
    return ProviderScope(
      overrides: [
        dioProvider.overrideWithValue((api ?? FakeApi({})).dio()),
        freeRecordingSupportedProvider.overrideWithValue(supported),
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
  }

  testWidgets('starts only along the route, with the route kept; Activities shows it running', (
    tester,
  ) async {
    final recorder = mockRecorder();
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    // No position yet, then too far: the button is there but disabled
    expect(find.text('Waiting for position'), findsOneWidget);
    _standAt(tester, _far);
    await tester.pumpAndSettle();
    expect(find.text('Go to the route · 3.3 km'), findsOneWidget);
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(recorder.named('start'), isEmpty);
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    // Named as a free recording: route names can be long
    final title = freeRecordingTitle(DateTime.now(), italian: false);
    expect(recorder.named('start').single.arguments, {
      'route': {'kind': 'route', 'ref': '42'},
      'title': title,
      // LatLng normalises longitudes, with rounding noise
      'end': [closeTo(10.05, 1e-9), 44.0],
      'loop': false,
    });
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text('Recording'));
    await tester.pumpAndSettle();
    expect(find.text('Finish recording'), findsOneWidget);
    expect(find.text('Planned route'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Finish recording')));
    await tester.pumpAndSettle();
    expect(find.text(title), findsOneWidget);
    expect(find.text('1 break · 5 min'), findsOneWidget);
    // Read incrementally: the second update asks only for what is new
    await _nativeEvent({...recorder.status, 'points': 3});
    await tester.pumpAndSettle();
    expect(find.text('Stop · 3 points'), findsOneWidget);
    expect(recorder.named('points').map((call) => (call.arguments as Map)['from']), [0, 2]);
  });

  // Inizia on a tour or a trail, a plan, and Ripeti (which opens one of them): the same button
  for (final kind in ['tour', 'route', 'plan']) {
    testWidgets('a $kind\'s hike gets the short default name, and keeps what it followed', (
      tester,
    ) async {
      final recorder = mockRecorder();
      final button = StartRecordingButton(lines: _route, route: (kind: kind, ref: 'x'));
      await tester.pumpWidget(await app(button));
      await tester.pumpAndSettle();
      _standAt(tester, _near);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      final started = recorder.named('start').single.arguments as Map;
      expect(started['title'], freeRecordingTitle(DateTime.now(), italian: false));
      expect(started['route'], {'kind': kind, 'ref': 'x'});
    });
  }

  testWidgets('zero fixes: cancel or discard without creating an activity', (tester) async {
    final recorder = mockRecorder(
      _FakeRecorder()
        ..recording = true
        ..points = 0,
    );
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    for (final choice in ['Continue recording', 'Stop without saving']) {
      await tester.tap(find.text('Stop · waiting for GPS'));
      await tester.pumpAndSettle();
      expect(find.text('No GPS track'), findsOneWidget);
      expect(recorder.named('stop'), isEmpty);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }
    expect(recorder.saved, isEmpty);
    expect(recorder.named('stop'), hasLength(1));
    expect(find.text('Hike saved'), findsNothing);
  });
  testWidgets('first fix replaces discard and closing the panel makes no edits', (tester) async {
    final recorder = mockRecorder(
      _FakeRecorder()
        ..recording = true
        ..points = 0,
    );
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop · waiting for GPS'));
    await tester.pumpAndSettle();
    recorder.points = 2;
    await _nativeEvent(recorder.status);
    await tester.pumpAndSettle();
    expect(find.text('Stop without saving'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Another name');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(recorder.named('stop'), isEmpty);
    expect(recorder.named('rename'), isEmpty);
    expect(recorder.recording, isTrue);
  });
  for (final code in [400, 503]) {
    testWidgets('local save survives sync response $code', (tester) async {
      final recorder = mockRecorder(_FakeRecorder()..recording = true);
      final api = FakeApi({
        '/api/tracks/v1/tracks/run/points': (_) =>
            (status: code, body: {'title': 'Unavailable', 'status': code}),
      });
      await tester.pumpWidget(await app(_controls, api: api, saved: {'recording.sync': true}));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop · 2 points'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save and finish'));
      await tester.pumpAndSettle();
      expect(find.text('Hike saved'), findsOneWidget);
      expect(find.text(code == 400 ? 'Sync failed' : 'Sync pending'), findsOneWidget);
      expect(recorder.saved, hasLength(1));
      expect(api.requests, isNotEmpty);
    });
  }
  testWidgets('storage failure keeps recording and allows retry', (tester) async {
    final recorder = mockRecorder(
      _FakeRecorder()
        ..recording = true
        ..fail = true,
    );
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop · 2 points'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and finish'));
    await tester.pumpAndSettle();
    expect(find.textContaining('available space'), findsOneWidget);
    expect(recorder.recording, isTrue);
    expect(find.text('Hike saved'), findsNothing);
    recorder.fail = false;
    await tester.tap(find.text('Save and finish'));
    await tester.pumpAndSettle();
    expect(recorder.saved, hasLength(1));
  });
  testWidgets('stopping asks if the hike is completed, suggesting it near the end', (tester) async {
    final recorder = mockRecorder(_FakeRecorder()..recording = true);
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    // Halfway: "resume later" is the main action; closing the dialog keeps recording
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop · 2 points').first);
    await tester.pumpAndSettle();
    expect(find.text('Finished?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'I’ll resume later'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Edited');
    await tester.tap(find.text('Continue recording'));
    expect(recorder.named('rename'), isEmpty);
    await tester.pumpAndSettle();
    expect(recorder.named('stop'), isEmpty);
    // At the end: "completed" is the main action
    _standAt(tester, _nearEnd);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop · 2 points').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Save and finish'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Sentiero 42'), findsOneWidget);
    final save = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save and finish'))
        .onPressed!;
    save();
    save();
    await tester.pumpAndSettle();
    expect(find.text('Hike saved'), findsOneWidget);
    expect(find.text('Sync off'), findsOneWidget);
    await tester.ensureVisible(find.text('Back to map'));
    await tester.tap(find.text('Back to map'));
    await tester.pumpAndSettle();
    expect(recorder.named('rename'), isEmpty, reason: 'unchanged');
    expect(recorder.named('stop').single.arguments, {'completed': true});
    expect(find.text('Start'), findsOneWidget);
  });

  testWidgets('a hike stopped to resume later reads Resume and continues the same recording', (
    tester,
  ) async {
    final recorder = mockRecorder(_FakeRecorder()..recording = true);
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop · 2 points').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('I’ll resume later'));
    await tester.pumpAndSettle();
    expect(find.text('Name this hike'), findsNothing, reason: 'named once completed');
    expect(recorder.named('stop').single.arguments, {'completed': false});
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(recorder.named('start').single.arguments, {'id': 'run'});
  });

  /// Taps [text], wherever it is on the screen, and lets the sheets settle.
  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  /// Ends the running recording from its dashboard with [choice].
  Future<void> finish(WidgetTester tester, String choice) async {
    await tapText(tester, 'Finish recording');
    await tapText(tester, choice);
    // The "Saved on this iPhone" note goes away (it covers the summary's buttons)
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    if (find.text('Back to map').evaluate().isNotEmpty) await tapText(tester, 'Back to map');
  }

  testWidgets('the same route starts again after Resume later and Save, and gets its first fix', (
    tester,
  ) async {
    final recorder = mockRecorder()..points = 0;
    await tester.pumpWidget(await app(_controls));
    await tester.pumpAndSettle();
    _standAt(tester, _near);
    await tester.pumpAndSettle();

    /// Starts from the panel: the dashboard waits for GPS until iOS saves a fix.
    Future<void> startFresh() async {
      await tapText(tester, 'Start');
      expect(find.byType(BottomSheet), findsNothing);
      await tapText(tester, 'Recording');
      expect(find.text('WAITING FOR GPS'), findsOneWidget);
      recorder.points = 2;
      await _nativeEvent(recorder.status);
      await tester.pumpAndSettle();
      expect(find.text('GPS · RECORDING'), findsOneWidget);
    }

    await startFresh();
    await finish(tester, 'I’ll resume later');
    await tapText(tester, 'Resume');
    expect(recorder.named('start').last.arguments, {'id': 'run'});
    await tapText(tester, 'Recording');
    expect(find.text('GPS · RECORDING'), findsOneWidget);
    await finish(tester, 'Save and finish');
    expect(recorder.named('stop').map((call) => call.arguments), [
      {'completed': false},
      {'completed': true},
    ]);
    // Completed: the same route starts a new recording, read from its first fix
    recorder
      ..id = 'second'
      ..points = 0;
    _standAt(tester, _near);
    await startFresh();
    expect((recorder.named('start').last.arguments as Map)['route'], {
      'kind': 'route',
      'ref': '42',
    });
    expect(recorder.named('points').map((call) => call.arguments as Map).last, {
      'id': 'second',
      'from': 0,
    });
  });

  testWidgets('another route and Record start after a route\'s hike', (tester) async {
    final recorder = mockRecorder();
    const other = StartRecordingButton(lines: _route, route: (kind: 'tour', ref: '7'));
    await tester.pumpWidget(
      await app(const Column(children: [_button, other, RecordButton(), CurrentRecording()])),
    );
    await tester.pumpAndSettle();
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start').first);
    await tester.pumpAndSettle();
    await tapText(tester, 'Recording in progress');
    await finish(tester, 'Save and finish');
    recorder.id = 'tour';
    await tester.tap(find.text('Start').last);
    await tester.pumpAndSettle();
    expect((recorder.named('start').last.arguments as Map)['route'], {'kind': 'tour', 'ref': '7'});
    await tapText(tester, 'Recording in progress');
    await finish(tester, 'Save and finish');
    recorder.id = 'free';
    await tapText(tester, 'Start recording');
    expect(recorder.named('start').last.arguments, isNot(contains('route')));
    await tapText(tester, 'Recording in progress');
    expect(find.text('GPS · RECORDING'), findsOneWidget);
    expect(recorder.named('start'), hasLength(3));
  });

  testWidgets('Record from the real navigation starts once and keeps the same file through pause', (
    tester,
  ) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _GestureMap.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    final recorder = mockRecorder();
    final kratos = FakeKratos();
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      kratos: kratos,
      canRecord: true,
      saved: {'recording.sync': true},
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    await tester.pumpAndSettle();
    final record = find.descendant(
      of: find.byKey(const ValueKey('navigation-footer')),
      matching: find.text('Record'),
    );
    await tester.tap(record);
    await tester.pumpAndSettle();
    await tapText(tester, 'Start recording');
    await tapText(tester, 'Pause');
    await tester.tap(record);
    await tester.pumpAndSettle();
    await tapText(tester, 'Resume');
    await tester.tap(record);
    await tester.pumpAndSettle();
    expect(recorder.named('start').map((c) => (c.arguments as Map)['id']), [null, 'run']);
    await tapText(tester, 'Finish');
    await tapText(tester, 'Save and finish');
    expect(find.text('Only on this device'), findsOneWidget);
    expect(
      kratos.api.requests.where((r) => r.path.contains('/tracks/') && r.method != 'GET'),
      isEmpty,
    );
  });

  for (final consent in [null, false, true]) {
    testWidgets('New hike stays on device through pause, finish and restart (consent $consent)', (
      tester,
    ) async {
      final recorder = mockRecorder();
      final api = FakeApi({});
      final settings = <String, Object>{'recording.sync': ?consent};
      await tester.pumpWidget(
        await app(
          const SizedBox(height: 800, child: MapScreen()),
          api: api,
          saved: settings,
        ),
      );
      await tester.pumpAndSettle();
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MapScreen)),
        listen: false,
      );
      scope.read(recordFlowProvider.notifier).open();
      scope
          .read(userPositionProvider.notifier)
          .update(_near, observed: DateTime.now().subtract(const Duration(minutes: 3)));
      await tester.pumpAndSettle();
      expect(find.text('Acquiring GPS'), findsOneWidget);
      await tester.ensureVisible(find.text('Start recording'));
      await tapText(tester, 'Start recording');
      expect(find.byType(BottomSheet), findsNothing);
      await scope.read(trackSyncProvider.notifier).sync();
      await tester.pumpAndSettle();
      await tapText(tester, 'Pause');
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Only on this device'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      await tapText(tester, 'Finish');
      await tapText(tester, 'Save and finish');
      expect(recorder.named('start'), hasLength(1));
      expect(recorder.named('finishPaused'), hasLength(1));
      expect(recorder.saved.single['completed'], isTrue);
      expect(scope.read(syncTracksProvider), consent);
      expect(scope.read(sharedPreferencesProvider).getBool('recording.sync'), consent);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(await app(_button, api: api, saved: settings));
      final next = ProviderScope.containerOf(
        tester.element(find.byType(StartRecordingButton)),
        listen: false,
      );
      await next.read(trackSyncProvider.notifier).sync();
      await tester.pumpAndSettle();
      expect(api.requests, isEmpty);
    });
  }

  testWidgets('two fingers reach the live map on a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final original = MapLibrePlatform.createInstance;
    final map = _GestureMap();
    MapLibrePlatform.createInstance = () => map;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    mockRecorder(_FakeRecorder()..recording = true);
    await tester.pumpWidget(await app(const SizedBox(height: 568, child: MapScreen())));
    await tester.pumpAndSettle();
    final view = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    expect(view.scrollGesturesEnabled, isTrue);
    expect(view.zoomGesturesEnabled, isTrue);
    final a = await tester.startGesture(const Offset(65, 185));
    await a.moveBy(const Offset(10, 10));
    final b = await tester.startGesture(const Offset(140, 185));
    await b.moveBy(const Offset(30, 0));
    await b.up();
    await a.up();
    expect(map.contacts, 2);
    await tester.ensureVisible(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(find.text('Finish').hitTestable(), findsOneWidget);
  });

  testWidgets('the map shows the compact controls without a modal', (tester) async {
    final recorder = mockRecorder(_FakeRecorder()..recording = true);
    await tester.pumpWidget(await app(const SizedBox(height: 800, child: MapScreen())));
    await tester.pump();
    await tester.pump();
    expect(find.text('ARET'), findsOneWidget);
    expect(find.text('Ascent'), findsOneWidget);
    expect(find.textContaining('Stop'), findsNothing);
    // A route's recording shows in the Map's pill too: one recording at a time
    expect(find.text('Record'), findsNothing);
    expect(find.text('0.0 km'), findsOneWidget);
    expect(find.text('Finish'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.ensureVisible(find.text('Pause'));
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.byType(MapScreen)), listen: false);
    expect(scope.read(shownRecordingProvider(null)), 'run');
    await tester.ensureVisible(find.text('Resume'));
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(scope.read(sharedPreferencesProvider).getStringList(segmentKey('run')), ['2']);
    expect(recorder.named('stop').single.arguments, {'completed': false});
    expect(recorder.named('start').single.arguments, {'id': 'run'});
  });

  testWidgets('Record starts a free recording; its pill opens the card with Stop', (tester) async {
    final recorder = mockRecorder();
    // The test window's height: the bottom controls on screen
    await tester.pumpWidget(await app(const SizedBox(height: 600, child: MapScreen()), saved: {}));
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.byType(MapScreen)));
    scope.read(recordFlowProvider.notifier).open();
    await tester.pumpAndSettle();
    expect(find.text('Acquiring GPS'), findsOneWidget);
    scope.read(userPositionProvider.notifier).update(_near);
    await tester.pumpAndSettle();
    expect(find.text('GPS ready'), findsOneWidget);
    expect(recorder.named('start'), isEmpty);
    await tester.ensureVisible(find.text('Start recording'));
    await tester.tap(find.text('Start recording'));
    await tester.pumpAndSettle();
    expect(find.text('Save your hikes'), findsNothing);
    final title = freeRecordingTitle(DateTime.now(), italian: false);
    expect(title, startsWith('Hike on '));
    // No route, no end, no distance limit
    expect(recorder.named('start').single.arguments, {'title': title, 'loop': false});
    expect(find.text('Record'), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    await tapText(tester, 'Recording in progress');
    expect(find.text('GPS · RECORDING'), findsOneWidget);
    expect(find.text('Planned route'), findsNothing);
    expect(find.text(title), findsOneWidget);
    await tester.tap(find.text('Finish recording'));
    await tester.pumpAndSettle();
    // A free recording has no end to reach: completed is the main action
    expect(find.widgetWithText(FilledButton, 'Save and finish'), findsOneWidget);
    final nameField = find.descendant(
      of: find.byType(FinishPanel),
      matching: find.byType(TextField),
    );
    expect(find.widgetWithText(TextField, title), findsOneWidget);
    await tester.enterText(nameField, '   ');
    await tester.pump();
    expect(find.text('Enter a name.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save and finish')).onPressed,
      isNull,
    );
    await tester.enterText(nameField, ' Anello del Procinto ');
    await tester.pump();
    await tester.tap(find.text('Save and finish'));
    await tester.pumpAndSettle();
    expect(recorder.named('rename').single.arguments, {
      'id': 'run',
      'title': 'Anello del Procinto',
    });
    expect(
      recorder.calls.indexWhere((c) => c.method == 'rename'),
      lessThan(recorder.calls.indexWhere((c) => c.method == 'stop')),
    );
    expect(recorder.named('stop').single.arguments, {'completed': true});
    expect(find.text('Anello del Procinto'), findsOneWidget);
    await tester.ensureVisible(find.text('Back to map'));
    await tester.tap(find.text('Back to map'));
    await tester.pumpAndSettle();
    expect(find.byType(CurrentRecording), findsNothing, reason: 'the card closes');
    expect(find.text('Start recording'), findsNothing);
  });

  testWidgets('Cancelling preparation preserves the map selection', (tester) async {
    mockRecorder();
    await tester.pumpWidget(await app(const SizedBox(height: 800, child: MapScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Start recording'), findsNothing);
    ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
        .read(exploreProvider.notifier)
        .select(
          const PlaceHit(
            id: 'node/1',
            kind: 'peak',
            type: 'peak',
            name: 'Pania della Croce',
            position: [10.32, 44.03],
            score: 1,
          ),
        );
    await tester.pumpAndSettle();
    final flow = ProviderScope.containerOf(tester.element(find.byType(MapScreen)))
        .read(recordFlowProvider.notifier);
    flow.open();
    await tester.pumpAndSettle();
    flow.close();
    await tester.pumpAndSettle();
    expect(find.text('Pania della Croce'), findsOneWidget);
    expect(find.text('Record'), findsNothing);
  });

  test('the pill reads minutes and seconds, then hours', () {
    expect(stopwatch(const Duration(seconds: 42)), '0:42');
    expect(stopwatch(const Duration(minutes: 12, seconds: 5)), '12:05');
    expect(stopwatch(const Duration(hours: 1, minutes: 2, seconds: 9)), '1:02:09');
  });

  testWidgets('permission denial leaves recording off and explains how to recover', (tester) async {
    final recorder = mockRecorder();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'start') throw PlatformException(code: 'permission');
      return recorder.handle(call);
    });
    await tester.pumpWidget(await app(_button));
    await tester.pumpAndSettle();
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Allow location for ARET in Settings to record a route.'), findsOneWidget);
  });

  testWidgets('unsupported platforms neither expose controls nor call the native channel', (
    tester,
  ) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _channel,
      (call) async => throw StateError('Unexpected method: ${call.method}'),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    await tester.pumpWidget(await app(_controls, supported: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('Start'), findsNothing);
    expect(find.textContaining('Stop'), findsNothing);
  });
}
