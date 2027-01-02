import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'route_rain_test.dart' show openPage, pickWeatherDay;
import 'support/fake_api.dart';
import 'support/weather_trip.dart';

/// The route weather page for the short trip: nine clear departures a day from 08:00 UTC, alerts
/// checked, changed by [change] (the days); [advice] is the `ARET_WEATHER_ADVICE` switch.
Future<RouteDaysAnswer> _page(
  WidgetTester tester, {
  required bool advice,
  Flavor flavor = Flavor.dev,
  RouteView? route,
  void Function(List<Map<String, Object?>> days)? change,
}) async {
  tester.view.physicalSize = const Size(410, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final body = daysFixture()
    ..['fetched_at'] = DateTime.now().toUtc().toIso8601String()
    ..['data'] = {
      'attribution': 'Weather data by Open-Meteo.com',
      'license': 'CC BY 4.0',
      'url': 'https://open-meteo.com',
    };
  sampleTrip(body, firstUtc: 8, count: 9);
  final days = [for (final day in body['days']! as List) day as Map<String, Object?>];
  for (final day in days) {
    day['alerts_checked'] = true;
  }
  change?.call(days);
  final api = FakeApi({
    '/api/weather/v1/route': (_) => (status: 200, body: fixture('route_rain_answer')),
    '/api/weather/v1/route/days': (_) => (status: 200, body: body),
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(api.dio()),
        appConfigProvider.overrideWithValue(
          AppConfig(flavor: flavor, apiBaseUrl: AppConfig.production, weatherAdvice: advice),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: RainAlongTheWay(route: route ?? shortTrip())),
        ),
      ),
    ),
  );
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
  await openPage(tester);
  return RouteDaysAnswer.fromJson(body);
}

/// Each departure of [day] gets what [places] says at its start, high point and end.
void _each(
  Map<String, Object?> day,
  void Function(Map<String, Object?> d, List<Map<String, Object?>> places) f,
) {
  for (final d in day['departures']! as List) {
    f(d as Map<String, Object?>, [for (final p in d['places']! as List) p as Map<String, Object?>]);
  }
}

/// Every text on screen.
String _texts(WidgetTester tester) =>
    [for (final t in tester.widgetList<Text>(find.byType(Text))) t.data ?? ''].join('\n');

const _light = (green: Color(0xff275e46), warning: Color(0xff805000));

void main() {
  testWidgets('production: storm and rain lines on the page, never a suggestion', (tester) async {
    final answer = await _page(
      tester,
      advice: true,
      flavor: Flavor.prod,
      change: (days) => _each(days[1], (d, _) {
        final start = DateTime.parse(d['start']! as String);
        d['storm_risk_from'] = {
          'distance_m': 600,
          'arrival': start.add(const Duration(minutes: 20)).toIso8601String(),
        };
        d['rain_likely_from'] = {
          'distance_m': 300,
          'arrival': start.add(const Duration(minutes: 10)).toIso8601String(),
        };
        d['max_probability_pct'] = 60;
      }),
    );
    await pickWeatherDay(tester, answer.days[1]);
    // On the page itself, nothing opened
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.textContaining('Storm risk from'), findsOneWidget);
    expect(find.textContaining('Rain likely from'), findsOneWidget);
    expect(find.text('Along the route'), findsOneWidget);
    // A clear day, which development builds would suggest a window for: still none
    for (final day in [answer.days[1], answer.days[2]]) {
      await pickWeatherDay(tester, day);
      final texts = _texts(tester);
      for (final word in [
        'ARET',
        'Needs assessment',
        'Only a suggestion',
        'Hike not recommended',
        'Estimated return',
        'LOWER EXPOSURE',
        'FASCIA MENO ESPOSTA',
        'Why?',
      ]) {
        expect(texts, isNot(contains(word)), reason: word);
      }
      expect(find.text('Details and departure times'), findsOneWidget);
      expect(find.text('Sources and limits'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the suggestion shows its elevated factors, never green with them', (tester) async {
    final answer = await _page(
      tester,
      advice: true,
      change: (days) => _each(days[1], (d, places) {
        d['max_probability_pct'] = 40;
        places[1]
          ..['probability_pct'] = 40
          ..['gusts_kmh'] = 50;
      }),
    );
    await pickWeatherDay(tester, answer.days[1]);
    expect(find.textContaining('Estimated return'), findsOneWidget, reason: 'a window');
    expect(find.text('Only a suggestion: judge conditions on site'), findsNothing);
    expect(find.textContaining('Wind gusts 50 km/h at the high point'), findsOneWidget);
    expect(find.textContaining('Rain risk 40%'), findsOneWidget);
    expect(tester.widget<Text>(find.text('ARET SUGGESTION')).style?.color, _light.warning);

    // A clear day: the same window, green, without factors
    await pickWeatherDay(tester, answer.days[2]);
    expect(find.textContaining('Estimated return'), findsOneWidget);
    expect(find.textContaining('High attention'), findsNothing);
    expect(tester.widget<Text>(find.text('ARET SUGGESTION')).style?.color, _light.green);
    expect(find.text('Only a suggestion: judge conditions on site'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no suggested window names what limits it; every state says suggestion', (
    tester,
  ) async {
    final answer = await _page(
      tester,
      advice: true,
      change: (days) {
        _each(days[3], (_, places) => places.last['gusts_kmh'] = 72);
        days.last['alerts_checked'] = false;
      },
    );
    await pickWeatherDay(tester, answer.days[3]);
    expect(find.text('Hike not recommended'), findsOneWidget);
    expect(find.textContaining('Wind gusts 72 km/h on return'), findsOneWidget);
    expect(find.text('Only a suggestion: judge conditions on site'), findsNothing);
    expect(
      tester.widget<Text>(find.text('ARET SUGGESTION')).style?.color,
      Theme.of(tester.element(find.text('ARET SUGGESTION'))).colorScheme.error,
    );
    await pickWeatherDay(tester, answer.days.last);
    expect(find.text('Needs assessment'), findsOneWidget);
    expect(find.textContaining('Indicative window'), findsOneWidget);
    expect(find.textContaining('Estimated return'), findsNothing);
    await tester.tap(find.text('Why?  ›'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Conditions between them remain unknown'), findsOneWidget);
    expect(find.text('Experimental assessment'), findsOneWidget);
    expect(find.text('Only a suggestion: judge conditions on site'), findsOneWidget);
    expect(_texts(tester).toLowerCase(), isNot(contains('favourable')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the day picker shows rain for a rainy day, even under clear-sky codes', (
    tester,
  ) async {
    final answer = await _page(
      tester,
      advice: false,
      change: (days) => _each(days[2], (d, _) => d['max_probability_pct'] = 60),
    );
    await tester.tap(find.byKey(const ValueKey('weather-date')));
    await tester.pumpAndSettle();
    Finder icon(RouteDay day, IconData icon) =>
        find.descendant(of: find.byKey(ValueKey(day.date)), matching: find.byIcon(icon));
    expect(icon(answer.days[2], Icons.umbrella_outlined), findsOneWidget);
    expect(icon(answer.days[2], Icons.wb_sunny_outlined), findsNothing);
    expect(icon(answer.days[1], Icons.wb_sunny_outlined), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a summit requires a peak at the actual high point', (tester) async {
    final json = fixture('tour_detail_answer');
    final tour = json['tour'] as Map;
    final high = tour['highest'] as Map;
    tour['waypoints'] = [
      {
        'kind': 'peak',
        'id': 'peak-test',
        'name': 'Test',
        'position': high['position'],
        'distance_m': high['distance_m'],
      },
    ];
    final route = RouteView.fromTour(TourDetailAnswer.fromJson(json).tour);
    final answer = await _page(tester, advice: false, route: route);
    await pickWeatherDay(tester, answer.days[1]);
    final details = find.text('Weather details');
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('Summit'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('a planned round trip is named as one', (tester) async {
    await _page(tester, advice: false, route: reshaped(shortTrip(), 'round trip'));
    expect(find.textContaining('· round trip'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
