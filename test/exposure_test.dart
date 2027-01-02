import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/weather/exposure.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';
import 'support/weather_trip.dart';

void main() {
  final route = shortTrip();
  const real = {
    'attribution': 'Weather data by Open-Meteo.com',
    'license': 'CC BY 4.0',
    'url': 'https://open-meteo.com',
  };
  // Early this morning: every departure of today and tomorrow is ahead
  final morning = DateTime.utc(2026, 6, 14, 0, 30);

  /// The days fixture with real credits and alerts checked, changed by [change] (tomorrow's
  /// departures, the day, the answer).
  (RouteDaysAnswer, RouteDay) tomorrow([
    void Function(List<Map<String, Object?>>, Map<String, Object?>, Map<String, Object?>)? change,
  ]) {
    final json = daysFixture(today: morning)
      ..['fetched_at'] = morning.toUtc().toIso8601String()
      ..['data'] = real;
    sampleTrip(json);
    final day = (json['days']! as List)[1] as Map<String, Object?>;
    day['alerts_checked'] = true;
    final departures = [for (final d in day['departures']! as List) d as Map<String, Object?>];
    day['departures'] = departures;
    departures.last['max_probability_pct'] = 75;
    change?.call(departures, day, json);
    final answer = RouteDaysAnswer.fromJson(json);
    return (answer, answer.days[1]);
  }

  Comparison compare((RouteDaysAnswer, RouteDay) data, [DateTime? now]) =>
      compareDay(route, data.$1, data.$2, now ?? morning);

  test('each departure with the next, 30 minutes later: the least exposed, earliest of equals', () {
    final result = compare(tomorrow());
    expect(result.outlook, Outlook.compared);
    expect(result.count, 15, reason: '17 departures, with two more scenarios per window');
    // Only the last departure has likely rain.
    final first = tomorrow().$2.departures.first.start;
    expect(result.best?.start, first);
    expect(result.best?.probability, 5);
    expect(result.rain, isTrue, reason: 'later departures meet the rain');
  });

  test('a storm on one departure rules out only the windows that include it', () {
    final result = compare(
      tomorrow((d, _, _) {
        d[0]['storm_risk_from'] = {'distance_m': 700, 'arrival': d[0]['end']};
      }),
    );
    expect(result.outlook, Outlook.compared);
    expect(result.storms, isTrue);
    expect(result.best?.start, tomorrow().$2.departures[1].start.toUtc());
  });

  test('worst chance, then rain, then the earliest', () {
    final result = compare(
      tomorrow((d, _, _) {
        for (final (i, departure) in d.indexed) {
          departure['max_probability_pct'] = i >= 4 && i <= 6 ? 1 : 30;
          for (final p in departure['places'] as List) {
            (p as Map)['probability_pct'] = departure['max_probability_pct'];
          }
          departure['max_precipitation_mm'] = 0.2;
          departure['rain_likely_from'] = null;
          departure['storm_risk_from'] = null;
        }
      }),
    );
    expect(result.outlook, Outlook.compared);
    expect(result.best?.start, tomorrow().$2.departures[4].start.toUtc());
    expect(result.best?.probability, 1);
  });

  test('31 departures, 05:00 to 20:00: windows of t, t + 30 and t + 60 up to the last', () {
    final json = daysFixture(today: morning)
      ..['fetched_at'] = morning.toIso8601String()
      ..['data'] = real;
    // 05:00 to 20:00 in Italy (CEST)
    sampleTrip(json, firstUtc: 3, count: 31);
    final answer = RouteDaysAnswer.fromJson(json);
    final day = answer.days[1];
    expect(day.departures, hasLength(31));
    final result = compareDay(route, answer, day, morning);
    expect(result.count, 29);
    expect(result.windows.last.start, day.departures[28].start.toUtc());
    expect(result.windows.last.scenarios.last.departure.start, day.departures.last.start);
    expect(result.gaps, isNot(contains(Gap.timing)));
  });

  test('50% only on the delayed twin rules out its departure', () {
    final result = compare(
      tomorrow((d, _, _) {
        for (final (i, departure) in d.indexed) {
          departure['max_probability_pct'] = i.isOdd ? 50 : 10;
          departure['rain_likely_from'] = null;
          departure['storm_risk_from'] = null;
        }
      }),
    );
    expect(result.outlook, Outlook.adverse);
    expect(result.rain, isTrue);
  });

  // Check real departures and their returns, independently of the ranking.
  void expectComplete(Comparison result, RouteDay day, int first) {
    expect(result.outlook, Outlook.compared);
    expect(result.indicative, isNull);
    final window = result.best!;
    expect(window.scenarios, hasLength(3));
    for (final (i, scenario) in window.scenarios.indexed) {
      final d = scenario.departure;
      expect(d, same(day.departures[first + i]));
      expect(d.start.difference(window.start), Duration(minutes: 30 * i));
      expect(d.end.difference(d.start), Duration(minutes: route.durationMin));
      expect(d.covered, isTrue);
      expect(d.status, ForecastStatus.ok);
      expect(d.maxProbabilityPct, isNotNull);
      expect(
        d.places.map((p) => p.place),
        containsAll([PlaceKind.start, PlaceKind.highPoint, PlaceKind.end]),
      );
      expect(d.places.every((p) => p.probabilityPct != null), isTrue);
      expect(d.places.singleWhere((p) => p.place == PlaceKind.end).arrival, d.end);
      expect(scenario.gaps, isEmpty);
      expect(scenario.blocked, isFalse);
      expect(scenario.lightLeft!, greaterThan(Duration.zero));
    }
  }

  for (final (key, index, gap) in [
    ('unavailable', 2, Gap.missing),
    ('covered', 2, Gap.missing),
    ('missing', 2, Gap.missing),
    ('high point', 0, Gap.summit),
    ('return', 0, Gap.finish),
    ('overnight', 0, Gap.overnight),
  ]) {
    void damage(Map<String, Object?> d) {
      final points = d['places'] as List;
      switch (key) {
        case 'unavailable':
          d['status'] = 'unavailable';
        case 'covered':
          d['covered'] = false;
        case 'missing':
          d['max_probability_pct'] = null;
        case 'high point':
          points.removeAt(1);
        case 'return':
          (points.last as Map)['probability_pct'] = null;
        case 'overnight':
          d['end'] = DateTime.parse(d['end'] as String)
              .add(const Duration(days: 1))
              .toIso8601String();
      }
    }

    test('$key excludes all overlapping windows but leaves independent starts', () {
      final data = tomorrow((starts, _, _) => damage(starts[index]));
      final result = compare(data);
      final bad = result.assessments[index];
      expect(bad.gaps, contains(gap));
      final affected = result.windows.where((w) => w.scenarios.contains(bad));
      expect(affected, hasLength(index + 1));
      expect(affected.every((w) => !w.eligible), isTrue);
      expectComplete(result, data.$2, index + 1);
    });

    test('no proposal when every trio has a $key gap', () {
      final result = compare(
        tomorrow((starts, _, _) {
          for (var i = 2; i < starts.length; i += 3) {
            damage(starts[i]);
          }
        }),
      );
      expect(result.windows, isNotEmpty);
      expect(result.windows.every((w) => w.scenarios.any((a) => a.gaps.contains(gap))), isTrue);
      expect(result.outlook, Outlook.incomplete);
      expect(result.displayed, isNull);
    });
  }

  test('a missing departure cannot be bridged or counted as a second window', () {
    final data = tomorrow((starts, _, _) => starts.removeAt(3));
    final result = compare(data);
    expectComplete(result, data.$2, 0);
    expect(
      result.windows.every(
        (w) => w.scenarios.last.departure.start.difference(w.start) == const Duration(hours: 1),
      ),
      isTrue,
    );
    final single = compare(
      tomorrow((starts, _, _) {
        starts.length = 6;
        starts.removeAt(3);
      }),
    );
    expect(single.windows, hasLength(1));
    expect(single.gaps, containsAll([Gap.timing, Gap.margin]));
    expect(single.displayed, isNull);
  });

  for (final key in [
    'storm',
    'alerts',
    'stale',
    'unavailable',
    'timestamp',
    'alerts_checked',
    'demo',
  ]) {
    test('never a reassuring result: $key', () {
      final result = compare(
        tomorrow((d, day, answer) {
          switch (key) {
            case 'storm':
              for (final departure in d) {
                departure['storm_risk_from'] = {'distance_m': 700, 'arrival': departure['end']};
              }
            case 'alerts':
              day['alerts'] = [
                {'date': day['date'], 'zone': 'Test', 'level': 'orange', 'distance_m': 0},
              ];
            case 'stale':
              answer['stale'] = true;
            case 'unavailable':
              answer['status'] = 'unavailable';
            case 'timestamp':
              answer['fetched_at'] = null;
            case 'alerts_checked':
              day['alerts_checked'] = false;
            case 'demo':
              answer['data'] = fixture('route_days_answer')['data'];
          }
        }),
      );
      expect(result.best, isNull, reason: key);
      expect(result.outlook, switch (key) {
        'storm' || 'alerts' => Outlook.adverse,
        _ => Outlook.incomplete,
      }, reason: key);
      if (key != 'alerts_checked') expect(result.indicative, isNull);
      if (key == 'alerts') expect(result.alerts.single.zone, 'Test');
    });
  }

  test('too late: fewer than two departures still ahead', () {
    final data = tomorrow();
    final lastButOne = data.$2.departures[data.$2.departures.length - 2].start;
    expect(compare(data, lastButOne.toLocal()).outlook, Outlook.tooLate);
  });

  test('a storm at return overrides a low aggregate even without a storm marker', () {
    final result = compare(
      tomorrow((starts, _, _) {
        for (final d in starts) {
          d['max_probability_pct'] = 5;
          d['storm_risk_from'] = null;
          ((d['places'] as List).last as Map)['storm'] = true;
        }
      }),
    );
    expect(result.storms, isTrue);
    expect(result.outlook, Outlook.adverse);
  });

  for (final gap in ['horizon', 'age']) {
    test('no window with a gap in $gap coverage', () {
      final result = compare(
        tomorrow((starts, _, answer) {
          final d = starts.first;
          switch (gap) {
            case 'horizon':
              answer['forecast_until'] = d['end'];
            case 'age':
              answer['fetched_at'] = morning
                  .subtract(const Duration(hours: 4))
                  .toUtc()
                  .toIso8601String();
          }
        }),
      );
      expect(result.outlook, Outlook.incomplete);
      expect(result.displayed, isNull);
    });
  }

  test('a loop needs the final return position', () {
    final loop = shortTrip();
    final data = tomorrow();
    expect(compareDay(loop, data.$1, data.$2, morning).outlook, Outlook.compared);
    loop.positions.last = loop.positions[loop.positions.length ~/ 2];
    expect(compareDay(loop, data.$1, data.$2, morning).outlook, Outlook.incomplete);
  });

  test(
    'the planning session: one request, reused for five minutes, asked again after an error',
    () async {
      var calls = 0;
      var fail = false;
      var time = morning;
      final session = PlanningSession(route, (request, token) async {
        calls++;
        expect(request.walkingMin, route.durationMin);
        expect(request.points, hasLength(route.samples.length));
        if (fail) throw Exception('offline');
        return RouteDaysAnswer.fromJson(daysFixture());
      }, now: () => time);
      final first = session.load();
      expect(session.load(), same(first));
      await first;
      await session.load();
      expect(calls, 1);
      time = time.add(const Duration(minutes: 6));
      fail = true;
      await expectLater(session.load(), throwsException);
      expect(calls, 2);
      fail = false;
      await session.load();
      expect(calls, 3, reason: 'a failure is not kept');
    },
  );

  test('leaving the page cancels a request still running', () async {
    CancelToken? seen;
    final session = PlanningSession(route, (request, token) async {
      seen = token;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return RouteDaysAnswer.fromJson(daysFixture());
    });
    final pending = session.load();
    session.dismiss();
    expect(seen?.isCancelled, isTrue);
    await pending;
  });
}
