import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('app.aret/free_recording');

/// A 4 km route going east, a spot ~111 m from its middle (2 km from its start: recording may begin
/// anywhere along it), and one ~3.3 km away.
const _route = [
  [LatLng(44.0, 10.0), LatLng(44.0, 10.05)],
];
const _near = LatLng(44.001, 10.025);
const _far = LatLng(44.03, 10.025);

/// Puts the phone at [at], as the map would.
void _standAt(WidgetTester tester, LatLng at) =>
    ProviderScope.containerOf(tester.element(find.byType(StartRecordingButton)))
        .read(userPositionProvider.notifier)
        .update(at);

const _controls = Column(
  children: [
    StartRecordingButton(route: _route),
    RecordingStopBar(),
    LocalRecordingsPanel(),
  ],
);

Future<void> _nativeEvent(Map<String, Object> status) async {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('changed', status)),
    (_) {},
  );
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  void mockRecorder(Future<Object?> Function(MethodCall) handle) {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  Widget app(Widget child, {bool supported = true}) => ProviderScope(
    overrides: [freeRecordingSupportedProvider.overrideWithValue(supported)],
    child: MaterialApp(home: Scaffold(body: child)),
  );

  testWidgets('starts only at the route start; saved-point updates, stop and local activities', (
    tester,
  ) async {
    var saved = false;
    final calls = <String>[];
    mockRecorder((call) async {
      calls.add(call.method);
      expect(call.arguments, isNull);
      return switch (call.method) {
        'status' => {'recording': false, 'points': 0},
        'start' => {'recording': true, 'points': 0},
        'stop' => () {
          saved = true;
          return 2;
        }(),
        'list' => [
          if (saved) {'id': 'test', 'started': 1700000000.0, 'seconds': 60.0, 'points': 2},
        ],
        _ => throw StateError(call.method),
      };
    });
    await tester.pumpWidget(app(_controls));
    await tester.pumpAndSettle();
    expect(find.text('Open a route and tap Start when you are on it.'), findsOneWidget);
    // No position yet, then too far: the button is there but disabled
    expect(find.text('Start · waiting for position'), findsOneWidget);
    _standAt(tester, _far);
    await tester.pumpAndSettle();
    expect(find.text('Go to the route · 3.3 km'), findsOneWidget);
    await tester.tap(find.text('Go to the route · 3.3 km'));
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('start')));
    // At the start
    _standAt(tester, _near);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    // The panel's button and the map's stop bar
    expect(find.text('Stop · waiting for GPS'), findsNWidgets(2));
    await _nativeEvent({'recording': true, 'points': 2});
    await tester.pumpAndSettle();
    expect(find.text('Stop · 2 points'), findsNWidgets(2));
    await tester.tap(find.text('Stop · 2 points').last);
    await tester.pumpAndSettle();
    await _nativeEvent({'recording': false, 'points': 2});
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Stop · 2 points'), findsNothing);
    expect(calls, containsAllInOrder(['start', 'stop', 'list']));
    final container = ProviderScope.containerOf(tester.element(find.byType(LocalRecordingsPanel)));
    final recordings = container.read(localRecordingsProvider);
    expect(recordings.value?.single.points, 2, reason: '$recordings; calls: $calls');
    expect(recordings.value?.single.elapsed, const Duration(minutes: 1));
    // Riverpod's refreshed value and its resulting widget rebuild can land in different frames.
    await tester.pump();
    await tester.pumpAndSettle();
    expect(
      find.text('2 GPS points · 1 min'),
      findsOneWidget,
      reason: tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' | '),
    );
  });

  testWidgets('permission denial leaves recording off and explains how to recover', (tester) async {
    mockRecorder((call) async {
      if (call.method == 'start') throw PlatformException(code: 'permission');
      return {'recording': false, 'points': 0};
    });
    await tester.pumpWidget(app(const StartRecordingButton(route: _route)));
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
    mockRecorder((call) async => throw StateError('Unexpected method: ${call.method}'));
    await tester.pumpWidget(app(_controls, supported: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('Start'), findsNothing);
    expect(find.textContaining('Stop'), findsNothing);
    expect(find.text('On this iPhone'), findsNothing);
  });
}
