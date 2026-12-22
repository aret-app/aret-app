import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/settings_store.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/map_screen.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/recording/sync_consent.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

const _button = StartRecordingButton(lines: _route, route: _id, title: 'Sentiero 42');

/// Puts the phone at [at], as the map would.
void _standAt(WidgetTester tester, LatLng at) =>
    ProviderScope.containerOf(tester.element(find.byType(StartRecordingButton)))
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
  final saved = <Map<String, Object>>[];

  /// What the running recording started with: route 42 unless a start said otherwise.
  Map<Object?, Object?> started = {
    'route': {'kind': 'route', 'ref': '42'},
    'title': 'Sentiero 42',
    'end': [10.05, 44.0],
  };

  Map<String, Object> get status => {
    'recording': recording,
    'points': recording ? 2 : 0,
    if (recording) ...{
      'id': 'run',
      for (final key in ['route', 'title', 'end'])
        if (started[key] case final Object value) key: value,
      'loop': false,
    },
  };

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'status':
        return status;
      case 'start':
        recording = true;
        final args = call.arguments as Map;
        if (!args.containsKey('id')) started = args;
        return status;
      case 'stop':
        final completed = (call.arguments as Map)['completed'] as bool;
        recording = false;
        saved.add({
          'id': 'done',
          'started': 1700000000.0,
          'seconds': 300.0,
          'points': 2,
          'completed': completed,
          'route': {'kind': 'route', 'ref': '42'},
          'title': 'Sentiero 42',
        });
        return 2;
      case 'list':
        return saved;
      case 'rename':
        return null;
      case 'points':
        return _fixesWithBreak.skip((call.arguments as Map)['from'] as int).toList();
      default:
        throw StateError(call.method);
    }
  }

  Iterable<MethodCall> named(String method) => calls.where((call) => call.method == method);
}

void main() {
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
    Map<String, Object> saved = const {'recording.sync': false},
  }) async {
    SharedPreferences.setMockInitialValues(saved);
    final preferences = await SharedPreferences.getInstance();
    return ProviderScope(
      overrides: [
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
    expect(recorder.named('start').single.arguments, {
      'route': {'kind': 'route', 'ref': '42'},
      'title': 'Sentiero 42',
      // LatLng normalises longitudes, with rounding noise
      'end': [closeTo(10.05, 1e-9), 44.0],
      'loop': false,
    });
    // The panel's button and Activities' current recording
    expect(find.text('Finish recording'), findsOneWidget);
    expect(find.text('Planned route'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Finish recording')));
    await tester.pumpAndSettle();
    expect(find.text('Sentiero 42'), findsOneWidget);
    expect(find.text('1 break · 5 min'), findsOneWidget);
    // Read incrementally: the second update asks only for what is new
    await _nativeEvent({...recorder.status, 'points': 3});
    await tester.pumpAndSettle();
    expect(find.text('Stop · 3 points'), findsOneWidget);
    expect(recorder.named('points').map((call) => (call.arguments as Map)['from']), [0, 2]);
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
    expect(find.text('Hike completed?'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'I’ll resume later'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Yes, completed'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(recorder.named('stop'), isEmpty);
    // At the end: "completed" is the main action
    _standAt(tester, _nearEnd);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop · 2 points').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Yes, completed'), findsOneWidget);
    await tester.tap(find.text('Yes, completed'));
    await tester.pumpAndSettle();
    // Then its name, the current title offered: keeping it is one tap
    expect(find.text('Name this hike'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Sentiero 42'), findsOneWidget);
    expect(recorder.named('stop'), isEmpty);
    await tester.tap(find.text('Save'));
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
    expect(recorder.named('start').single.arguments, {'id': 'done'});
  });

  testWidgets('the first Start asks once whether to save hikes to the account', (tester) async {
    final recorder = mockRecorder();
    await tester.pumpWidget(await app(_button, saved: {}));
    await tester.pumpAndSettle();
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Save hikes to your account?'), findsOneWidget);
    expect(recorder.named('start'), isEmpty);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(recorder.named('start'), hasLength(1));
    final container = ProviderScope.containerOf(tester.element(find.byType(StartRecordingButton)));
    expect(container.read(syncTracksProvider), isTrue);
    expect(container.read(sharedPreferencesProvider).getBool('recording.sync'), isTrue);
    // Asked once: the next Start goes straight on
    await tester.tap(find.text('Finish recording'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, completed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Save hikes to your account?'), findsNothing);
    expect(recorder.named('start'), hasLength(2));
  });

  testWidgets('the map has no stop button while recording: stopping is in the panels', (
    tester,
  ) async {
    mockRecorder(_FakeRecorder()..recording = true);
    await tester.pumpWidget(await app(const SizedBox(height: 800, child: MapScreen())));
    await tester.pump();
    await tester.pump();
    expect(find.text('Search for a destination'), findsOneWidget);
    expect(find.textContaining('Stop'), findsNothing);
    // A route's recording shows in the Map's pill too: one recording at a time
    expect(find.text('Record'), findsNothing);
    expect(find.textContaining(' · 0.0 km'), findsOneWidget);
  });

  testWidgets('Record starts a free recording; its pill opens the card with Stop', (tester) async {
    final recorder = mockRecorder();
    // The test window's height: the bottom controls on screen
    await tester.pumpWidget(await app(const SizedBox(height: 600, child: MapScreen()), saved: {}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record'));
    await tester.pumpAndSettle();
    // The same consent question as Start, once
    expect(find.text('Save hikes to your account?'), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    final title = freeRecordingTitle(DateTime.now(), italian: false);
    expect(title, startsWith('Hike on '));
    // No route, no end, no distance limit
    expect(recorder.named('start').single.arguments, {'title': title, 'loop': false});
    expect(find.text('Record'), findsNothing);
    expect(find.text('GPS · RECORDING'), findsOneWidget);
    expect(find.text('Planned route'), findsNothing);
    expect(find.text(title), findsOneWidget);
    await tester.tap(find.text('Finish recording'));
    await tester.pumpAndSettle();
    // A free recording has no end to reach: completed is the main action
    expect(find.widgetWithText(FilledButton, 'Yes, completed'), findsOneWidget);
    await tester.tap(find.text('Yes, completed'));
    await tester.pumpAndSettle();
    // Named before it stops, so the upload at stop carries the name
    final nameField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(find.widgetWithText(TextField, title), findsOneWidget);
    await tester.enterText(nameField, '   ');
    await tester.pump();
    expect(find.text('Enter a name.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed,
      isNull,
    );
    await tester.enterText(nameField, ' Anello del Procinto ');
    await tester.pump();
    await tester.tap(find.text('Save'));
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
    expect(find.byType(CurrentRecording), findsNothing, reason: 'the card closes');
    expect(find.text('Record'), findsOneWidget);
  });

  testWidgets('Record hides while a panel is open: the panel has its own Start', (tester) async {
    mockRecorder();
    await tester.pumpWidget(await app(const SizedBox(height: 800, child: MapScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Record'), findsOneWidget);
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
