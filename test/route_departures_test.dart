import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/minimal.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/route/format.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:aret/features/weather/time_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'route_rain_test.dart' show expectNoDryWords, openDepartures, openPage, pickWeatherDay;
import 'support/fake_api.dart';
import 'support/weather_trip.dart';

/// Departures from 05:00 to 20:00 Italian time (aret-backend#119), on the page and in the day
/// picker, at a fixed time of day.
void main() {
  const real = {
    'attribution': 'Weather data by Open-Meteo.com',
    'license': 'CC BY 4.0',
    'url': 'https://open-meteo.com',
  };

  /// The five days from 25 December 2026 as the server answers at [now] (today: only departures
  /// after it), walks of [minutes], changed by [change].
  Map<String, Object?> days(
    DateTime now, {
    int minutes = 30,
    void Function(List<Map<String, Object?>> days)? change,
  }) {
    final json = daysFixture(today: DateTime.utc(2026, 12, 25))
      ..['fetched_at'] = now.toIso8601String()
      ..['data'] = real;
    // 05:00 to 20:00 CET
    sampleTrip(json, minutes: minutes, count: 31);
    final list = [for (final d in json['days']! as List) d as Map<String, Object?>];
    for (final day in list) {
      day['alerts_checked'] = true;
      day['departures'] = [
        for (final d in day['departures']! as List)
          if (DateTime.parse((d as Map)['start'] as String).isAfter(now)) d,
      ];
    }
    change?.call(list);
    return json;
  }

  /// The route's weather page, production build, at [now].
  Future<void> page(
    WidgetTester tester,
    DateTime now,
    Map<String, Object?> body, {
    RouteView? route,
  }) async {
    final api = FakeApi({
      '/api/weather/v1/route': (_) =>
          (status: 200, body: {...fixture('route_rain_answer'), 'data': real}),
      '/api/weather/v1/route/days': (_) => (status: 200, body: body),
    });
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(api.dio()),
          appConfigProvider.overrideWithValue(
            const AppConfig(flavor: Flavor.prod, apiBaseUrl: AppConfig.localStack),
          ),
          weatherNowProvider.overrideWithValue(() => now),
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
  }

  List<String> texts(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(find.byType(Text))) t.data ?? '',
  ];

  /// The wording rule: numbers and times, never a promise of dry or safe weather.
  void expectWording(WidgetTester tester) {
    final all = texts(tester);
    expectNoDryWords(all);
    for (final word in ['safe', 'sicur']) {
      expect(all.join(' ').toLowerCase(), isNot(contains(word)), reason: word);
    }
  }

  testWidgets('at 14:46 today opens on today from 15:00, and the overview fills', (tester) async {
    final now = DateTime.utc(2026, 12, 25, 13, 46); // 14:46 in Italy
    await page(tester, now, days(now));
    expect(find.text('Today, 25 December'), findsOneWidget);
    final fifteen = DateTime.utc(2026, 12, 25, 14);
    expect(find.text('Starting at ${clock(fifteen)}'), findsOneWidget);
    expect(find.text('Along the route'), findsOneWidget);
    await tester.ensureVisible(find.text('Weather details'));
    await tester.tap(find.text('Weather details'));
    await tester.pumpAndSettle();
    expect(find.text('High point'), findsOneWidget);
    Navigator.of(tester.element(find.text('High point'))).pop();
    await tester.pumpAndSettle();
    expect(find.textContaining('No departures left'), findsNothing);
    expect(find.text('Rain if leaving now'), findsOneWidget, reason: 'kept on today');
    expectWording(tester);
    await openDepartures(tester);
    final rows = find.textContaining(' → ');
    expect(rows, findsNWidgets(11), reason: '15:00 to 20:00');
    expect(tester.widget<Text>(rows.first).data, startsWith(clock(fifteen)));
    // The last, 20:00, is reached by scrolling the sheet
    await tester.ensureVisible(rows.last);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(rows.last).data, startsWith(clock(DateTime.utc(2026, 12, 25, 19))));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('at 20:30 it opens on tomorrow; today stays selectable', (tester) async {
    final now = DateTime.utc(2026, 12, 25, 19, 30); // 20:30 in Italy
    await page(tester, now, days(now));
    expect(find.text('Saturday, 26 December'), findsOneWidget);
    expect(find.text('Along the route'), findsOneWidget);
    expect(find.textContaining('No departures left'), findsNothing);
    final today = RouteDaysAnswer.fromJson(days(now)).days.first;
    await pickWeatherDay(tester, today);
    expect(find.text('Today, 25 December'), findsOneWidget);
    expect(find.text('No departures left for this day'), findsOneWidget);
    expect(find.text('Rain if leaving now'), findsOneWidget);
    expectWording(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the day picker: "No departures left" only when none is left, else "No forecast"', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 12, 25, 19, 30);
    final body = days(
      now,
      change: (list) {
        // The last day is past the forecast: departures there, without values
        for (final d in list.last['departures']! as List) {
          (d as Map)['status'] = 'unavailable';
          d['reason'] = 'beyond_horizon';
          d['covered'] = false;
        }
      },
    );
    await page(tester, now, body);
    await tester.tap(find.byKey(const ValueKey('weather-date')));
    await tester.pumpAndSettle();
    final answer = RouteDaysAnswer.fromJson(body);
    Finder row(RouteDay day) => find.byKey(ValueKey(day.date));
    final left = find.descendant(of: row(answer.days.first), matching: find.byType(Text));
    expect(
      find.descendant(of: row(answer.days.first), matching: find.text('No departures left')),
      findsOneWidget,
    );
    expect(tester.widgetList<Text>(left).map((t) => t.data), isNot(contains('No forecast')));
    // The muted style of the other statuses
    final note = tester.widget<Text>(find.text('No departures left'));
    expect(note.style?.color, Minimal.note(tester.element(left.first)).color);
    await tester.ensureVisible(row(answer.days.last));
    expect(
      find.descendant(of: row(answer.days.last), matching: find.text('No forecast')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row(answer.days[1]), matching: find.textContaining('No ')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  group('the day\'s Protezione Civile alerts', () {
    final now = DateTime.utc(2026, 12, 25, 13, 46);
    const note = 'Alerts not yet available for this day';

    testWidgets('bulletin checked, no alerts: nothing at all', (tester) async {
      await page(tester, now, days(now));
      expect(find.text(note), findsNothing);
      expect(find.textContaining('Serchio'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no bulletin yet: a muted note, never red, never "no alerts"', (tester) async {
      await page(tester, now, days(now, change: (list) => list.first['alerts_checked'] = false));
      final line = find.text(note);
      expect(line, findsOneWidget);
      final style = tester.widget<Text>(line).style;
      expect(style?.color, Minimal.note(tester.element(line)).color);
      expect(style?.color, isNot(Theme.of(tester.element(line)).colorScheme.error));
      expect(texts(tester).join(' ').toLowerCase(), isNot(contains('no alert')));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an alert keeps its card', (tester) async {
      await page(
        tester,
        now,
        days(
          now,
          change: (list) => list.first['alerts'] = [
            {
              'date': list.first['date'],
              'zone': 'Serchio-Garfagnana-Lima',
              'level': 'orange',
              'storms': 'orange',
              'distance_m': 0,
            },
          ],
        ),
      );
      expect(find.textContaining('Serchio-Garfagnana-Lima'), findsOneWidget);
      expect(find.text(note), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('return and sunset, as numbers', () {
    final route = shortTrip(minutes: 240);

    testWidgets('a December 15:30 start of 4 h returns after sunset, in the warning colour', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 25, 14, 10); // 15:10 in Italy: next is 15:30
      await page(tester, now, days(now, minutes: 240), route: route);
      final end = DateTime.utc(2026, 12, 25, 18, 30); // 19:30 in Italy
      final light = returnLight(route, _departure(DateTime.utc(2026, 12, 25, 14, 30)))!;
      // NOAA at 44.05 N, 10.34 E: about 16:45 in Italy
      final sunset = DateTime.utc(2026, 12, 25, 15, 45);
      expect(light.sunset.difference(sunset).inMinutes, inInclusiveRange(-5, 5));
      final line =
          'Return ${clock(end)} · sunset ${clock(light.sunset)} · '
          '${hoursMinutes(light.late.inMinutes)} after sunset';
      expect(hoursMinutes(light.late.inMinutes), startsWith('2 h '));
      final overview = find.text(line);
      expect(overview, findsOneWidget);
      final error = Theme.of(tester.element(overview)).colorScheme.error;
      expect(tester.widget<Text>(overview).style?.color, error);
      expectWording(tester);
      // In each row of the comparison too
      await openDepartures(tester);
      expect(find.text(line), findsWidgets);
      expect(
        find.textContaining('after sunset'),
        findsNWidgets(10 + 1),
        reason: 'the rows from 15:30 to 20:00, and the overview under the sheet',
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a morning start returns before sunset: positive margin, no warning', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 12, 25, 7, 40); // 08:40 in Italy: next is 09:00
      await page(tester, now, days(now, minutes: 240), route: route);
      final end = DateTime.utc(2026, 12, 25, 12); // 13:00 in Italy
      final light = returnLight(route, _departure(DateTime.utc(2026, 12, 25, 8)))!;
      expect(light.late.isNegative, isTrue);
      final line = find.text(
        'Return ${clock(end)} · sunset ${clock(light.sunset)} · ${hoursMinutes(-light.late.inMinutes)} left',
      );
      expect(line, findsOneWidget);
      final colors = Theme.of(tester.element(line)).colorScheme;
      expect(tester.widget<Text>(line).style?.color, isNot(colors.error));
      expect(find.textContaining('after sunset'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    test('DST days take that day\'s sunset', () {
      // Lucca, 4 h from 15:30 local: the day before and the day the clocks change
      ({DateTime sunset, Duration late}) at(DateTime start) =>
          returnLight(route, _departure(start))!;
      Matcher about(int minutes) => inInclusiveRange(minutes - 5, minutes + 5);
      final saturday = at(DateTime.utc(2027, 3, 27, 14, 30)); // CET
      final sunday = at(DateTime.utc(2027, 3, 28, 13, 30)); // CEST from 02:00
      expect(saturday.late.inMinutes, about(51), reason: 'sunset about 18:39 CET');
      expect(sunday.late.isNegative, isTrue, reason: 'sunset about 19:40 CEST, return 19:30');
      final october = at(DateTime.utc(2027, 10, 31, 14, 30)); // CET again from 03:00
      expect(october.late.inMinutes, about(140), reason: 'sunset about 17:10 CET');
      expect(october.sunset.toUtc().hour, 16);
    });
  });
}

/// A 4 h departure from [start] (UTC), with no forecast values: what [returnLight] reads.
RouteDeparture _departure(DateTime start) => RouteDeparture.fromJson({
  'start': start.toIso8601String(),
  'end': start.add(const Duration(hours: 4)).toIso8601String(),
  'status': 'unavailable',
  'reason': null,
  'covered': false,
  'rain_likely_from': null,
  'storm_risk_from': null,
  'max_probability_pct': null,
  'max_precipitation_mm': null,
  'places': <Object?>[],
});
