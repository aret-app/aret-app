import 'package:aret/api/generated/aret_api.dart';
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

  Future<ProviderContainer> radarBar(WidgetTester tester, {required int frames}) async {
    final answer = Map<String, Object?>.of(fixture('radar_answer'));
    answer['frames'] = (answer['frames']! as List<Object?>).take(frames).toList();
    final api = FakeApi({'/api/weather/v1/radar': (_) => (status: 200, body: answer)});
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    await tester.runAsync(container.read(radarProvider.notifier).load);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: RadarBottomBar())),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('with one radar picture, play is off and says why', (tester) async {
    await radarBar(tester, frames: 1);
    final play = tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.play_arrow));
    expect(play.onPressed, isNull);
    expect(play.tooltip, 'Only one picture so far: the next in 5 minutes.');
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('the radar bar plays, and its (i) shows the legend and the credit', (tester) async {
    final container = await radarBar(tester, frames: 24);
    // A slim bar: no credit or long text in it
    expect(find.textContaining('mm/h'), findsNothing);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.play_arrow));
    await tester.pump();
    expect(container.read(radarProvider).playing, isTrue);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.pause));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();
    final answer = RadarAnswer.fromJson(fixture('radar_answer'));
    expect(find.text(' mm/h'), findsOneWidget);
    expect(find.textContaining(answer.data.attribution), findsOneWidget);
    expect(find.textContaining('24 pictures'), findsOneWidget);
  });
}
