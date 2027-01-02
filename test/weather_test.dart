import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/weather/radar.dart';
import 'package:aret/features/weather/radar_bar.dart';
import 'package:aret/features/weather/time_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

void main() {
  test('times are local', () {
    expect(clock(DateTime(2026, 12, 1, 9, 5)), '09:05');
    expect(dayAndClock(DateTime(2026, 12, 2, 11)), 'Wed 2 Dec, 11:00');
    expect(day(DateTime(2026, 12, 20), italian: true), 'dom 20 dic');
  });

  testWidgets('the radar shows the newest frame, steps and plays', (tester) async {
    final api = FakeApi({
      '/api/weather/v1/radar': (_) => (status: 200, body: fixture('radar_answer')),
    });
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    final radar = container.read(radarProvider.notifier);
    RadarState state() => container.read(radarProvider);

    await tester.runAsync(radar.load);
    expect(state().frames, hasLength(24));
    expect(state().index, 23);

    radar.show(3);
    expect(state().index, 3);

    radar.togglePlay();
    await tester.pump(Radar.step * 2);
    expect((state().index, state().playing), (5, true));
    await tester.pump(Radar.step * 20);
    expect(state().index, (5 + 20) % 24, reason: 'wraps around');
    radar.togglePlay();
    expect(state().playing, isFalse);

    radar.hide();
    expect(state().on, isFalse);
  });

  testWidgets('a paused time survives a frame list refresh', (tester) async {
    final answer = fixture('radar_answer');
    final api = FakeApi({'/api/weather/v1/radar': (_) => (status: 200, body: answer)});
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    final radar = container.read(radarProvider.notifier);
    final loading = radar.load();
    await tester.pump(const Duration(seconds: 1));
    await loading;
    radar.show(3);
    final time = container.read(radarProvider).frames[3].time;
    (answer['frames']! as List<Object?>).removeAt(0);
    await tester.pump(Radar.refresh);
    await tester.pump(const Duration(seconds: 1));
    final updated = container.read(radarProvider);
    expect(updated.index, 2);
    expect(updated.frames[updated.index].time, time);
    radar.hide();
  });

  testWidgets('the radar legend shows the backend\'s colours and rates', (tester) async {
    final answer = RadarAnswer.fromJson(fixture('radar_answer'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RainLegend(steps: answer.legend)),
      ),
    );
    for (final rate in ['0.5', '2', '5', '10', '20', '50', '100']) {
      expect(find.text(rate), findsOneWidget);
    }
    expect(find.text(' mm/h'), findsOneWidget);
    final swatch = tester.widget<Container>(find.byType(Container).first);
    expect(
      swatch.color,
      const Color(0xFFA6D8FF).withValues(alpha: answer.legend.first.opacity.toDouble()),
    );
  });

  Future<ProviderContainer> radarBar(
    WidgetTester tester, {
    required int frames,
    bool panel = false,
    bool gap = false,
  }) async {
    final answer = Map<String, Object?>.of(fixture('radar_answer'));
    answer['frames'] = (answer['frames']! as List<Object?>).take(frames).toList();
    if (gap) (answer['frames'] as List).removeAt(2);
    final api = FakeApi({'/api/weather/v1/radar': (_) => (status: 200, body: answer)});
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    // Fewer than 12 frames: the radar asks again for 20 s, on the test's clock
    final loading = container.read(radarProvider.notifier).load();
    await tester.pump(Radar.patience + const Duration(seconds: 1));
    await loading;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: MapWithPanel(
              map: const SizedBox.expand(),
              focusOverlay: const RadarFocus(),
              panel: panel ? const Text('Panel') : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  for (final panel in [false, true]) {
    testWidgets('scrubbing updates the paused radar during drag (panel: $panel)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = await radarBar(tester, frames: 24, panel: panel);
      RadarState state() => container.read(radarProvider);
      final track = tester.getRect(find.byType(Slider));
      final drag = await tester.startGesture(track.center);
      await tester.pump();
      final middle = state().index;
      expect(middle, inInclusiveRange(11, 12));
      expect(find.text(clock(state().frames[middle].time)), findsOneWidget);
      await drag.moveBy(Offset(-track.width / 3, 0));
      await tester.pump();
      final selected = state().index;
      expect(selected, lessThan(middle));
      expect(find.text(clock(state().frames[selected].time)), findsOneWidget);
      await drag.up();
      await tester.pump(Radar.step * 2);
      expect(state().index, selected);
      await tester.tap(find.byIcon(Icons.play_arrow_outlined));
      await tester.pump(const Duration(milliseconds: 999));
      expect(state().index, selected);
      await tester.pump(const Duration(milliseconds: 1));
      expect(state().index, selected + 1);
      await tester.tap(find.byIcon(Icons.pause));
      await tester.pump(Radar.step * 2);
      expect(state().index, selected + 1);
      await tester.tap(find.byIcon(Icons.play_arrow_outlined));
      await tester.pump();
      await tester.drag(find.byType(Slider), Offset(track.width / 3, 0));
      await tester.pump();
      expect(state().playing, isFalse);
      expect(state().index, greaterThan(middle));
    });
  }

  for (final size in [
    const Size(320, 568),
    const Size(390, 844),
    const Size(844, 390),
    const Size(1080, 768),
  ]) {
    testWidgets('the radar card at $size with large text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final scope = await radarBar(tester, frames: 24);
      expect(find.byType(Slider), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Intensity and sources'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Intensity and sources'));
      await tester.pumpAndSettle();
      expect(find.text(' mm/h'), findsOneWidget);
      Navigator.of(tester.element(find.text(' mm/h'))).pop();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Close radar'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close radar'));
      await tester.pump();
      expect(scope.read(radarProvider).on, isFalse);
    });
  }

  testWidgets('radar owns the small viewport and keeps the sheet mounted', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await radarBar(tester, frames: 24, panel: true);
    expect(find.text('Panel'), findsNothing);
    expect(find.text('Panel', skipOffstage: false), findsOneWidget);
    await tester.ensureVisible(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(find.byType(Slider).hitTestable(), findsOneWidget);
  });

  testWidgets('radar preserves real endpoints across a missing observation', (tester) async {
    final container = await radarBar(tester, frames: 15, gap: true);
    final frames = container.read(radarProvider).frames;
    expect(find.text('Missing observations'), findsOneWidget);
    expect(find.text(clock(frames.first.time)), findsOneWidget);
    expect(find.text(clock(frames.last.time)), findsWidgets);
    expect(find.textContaining('Last 2 hours'), findsNothing);
  });
  testWidgets('with one radar picture, play is off and says why', (tester) async {
    await radarBar(tester, frames: 1);
    final play = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.play_arrow_outlined),
    );
    expect(play.onPressed, isNull);
    expect(play.tooltip, 'Only one observation available.');
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('the radar card plays, shows the credit, and its legend the rates', (tester) async {
    final container = await radarBar(tester, frames: 24);
    final answer = RadarAnswer.fromJson(fixture('radar_answer'));
    for (final step in answer.legend) {
      expect(find.text(step.fromMmH.toString().replaceFirst(RegExp(r'\.0$'), '')), findsOneWidget);
    }
    expect(find.textContaining('mm/h'), findsOneWidget);
    expect(find.textContaining(answer.data.attribution), findsOneWidget);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.play_arrow_outlined));
    await tester.pump();
    expect(container.read(radarProvider).playing, isTrue);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.pause));
    await tester.pump();

    await tester.tap(find.byTooltip('Intensity and sources'));
    await tester.pumpAndSettle();
    expect(find.text(' mm/h'), findsOneWidget);
    expect(find.textContaining('${answer.data.attribution} ('), findsOneWidget);
    expect(find.textContaining('24 pictures'), findsNothing);
  });
}
