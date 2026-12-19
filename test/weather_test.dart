import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/radar.dart';
import 'package:aret/features/weather/radar_bar.dart';
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:aret/features/weather/time_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

void main() {
  final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);

  test('the rain request carries the route, the start, the pace and the card\'s numbers', () {
    final body = rainRequest(route, DateTime.utc(2026, 12, 2, 10), 1.2).toJson();
    final points = body['points']! as List;
    expect(points, hasLength(route.samples.length));
    expect(points.first, [
      closeTo(route.positions.first.longitude, 1e-6),
      closeTo(route.positions.first.latitude, 1e-6),
      closeTo(route.samples.first.ele, 0.05),
    ]);
    expect(body['start'], '2026-12-02T10:00:00.000Z');
    expect(body['pace'], 1.2);
    expect(body['walking_min'], 330);
    expect(body['length_m'], 7974);
  });

  test('the summary says chance and storm, never dry, and flags demo data', () {
    final answer = RouteRainAnswer.fromJson(fixture('route_rain_answer'));
    final lines = rainSummary(answer);
    expect(lines.first, 'DEMO DATA, not real weather');
    expect(lines, contains('⏱ 6 h 35 at this pace'));
    expect(
      lines,
      contains('Chance of rain ≥ 50 % from km 3.5, ${clock(answer.rainLikelyFrom!.arrival)}'),
    );
    expect(
      lines,
      contains('Thunderstorm forecast from km 6.0, ${clock(answer.stormRiskFrom!.arrival)}'),
    );
    expect(lines.join(' ').toLowerCase(), isNot(contains('dry')));

    final calm = RouteRainAnswer.fromJson({
      ...fixture('route_rain_answer'),
      'rain_likely_from': null,
      'storm_risk_from': null,
      'data': {'attribution': 'Weather data by Open-Meteo.com', 'license': 'CC BY 4.0', 'url': ''},
    });
    expect(rainSummary(calm), contains('Chance of rain < 50 % all the way'));
    final missing = RouteRainAnswer.fromJson({...calm.toJson(), 'samples': []});
    expect(rainSummary(missing).join(' '), isNot(contains('all the way')));
    expect(rainSummary(missing, italian: true).join(' '), contains('Previsioni mancanti'));
    expect(rainSummary(calm).first, isNot(startsWith('DEMO')));
  });

  test('times are local and start on the next full hour', () {
    expect(nextFullHour(DateTime(2026, 12, 1, 15, 21)), DateTime(2026, 12, 1, 16));
    expect(nextFullHour(DateTime(2026, 12, 1, 23, 59)), DateTime(2026, 12, 2));
    expect(clock(DateTime(2026, 12, 1, 9, 5)), '09:05');
    expect(dayAndClock(DateTime(2026, 12, 2, 11)), 'Wed 2 Dec, 11:00');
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

  testWidgets('Rain along the way asks the backend and shows the answer', (tester) async {
    final api = FakeApi({
      '/api/weather/v1/route': (_) => (status: 200, body: fixture('route_rain_answer')),
    });
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(api.dio())],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: RainAlongTheWay(route: route)),
          ),
        ),
      ),
    );
    expect(find.textContaining('not a promise of dry weather'), findsOneWidget);

    await tester.tap(find.text('Check'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(api.requests.single.uri.path, '/api/weather/v1/route');
    expect(jsonBody(api.requests.single)['walking_min'], 330);
    expect(find.text('DEMO DATA, not real weather'), findsOneWidget);
    expect(find.textContaining('Thunderstorm forecast from km 6.0'), findsOneWidget);
    expect(find.text('3.5'), findsOneWidget, reason: 'one cell per 500 m');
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
