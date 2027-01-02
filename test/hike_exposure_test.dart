import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/hike_exposure.dart';
import 'package:aret/features/weather/weather_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';
import 'support/weather_trip.dart';

void main() {
  final now = DateTime.utc(2026, 6, 14, 9);
  Comparison simulate({
    int minutes = 30,
    int hour = 7,
    int rise = 20,
    String grade = 'E',
    RouteView? route,
    bool checked = true,
    String? alert,
    Map<String, Object?> high = const {},
    void Function(int, Map<String, Object?>)? change,
  }) {
    final body = daysFixture(today: now)
      ..['fetched_at'] = now.toIso8601String()
      ..['data'] = {'attribution': 'Fixture', 'license': 'test', 'url': 'https://example.org'};
    sampleTrip(body, minutes: minutes, rise: rise, firstUtc: hour, count: 7);
    final day = (body['days'] as List)[1] as Map;
    day['alerts_checked'] = checked;
    if (alert != null) {
      day['alerts'] = [
        {'date': day['date'], 'level': alert, 'zone': 'Test', 'distance_m': 0},
      ];
    }
    for (final (i, d) in (day['departures'] as List).indexed) {
      ((d['places'] as List)[1] as Map<String, Object?>).addAll(high);
      change?.call(i, d as Map<String, Object?>);
    }
    final answer = RouteDaysAnswer.fromJson(body);
    return compareDay(
      route ?? shortTrip(minutes: minutes, grade: grade, rise: rise),
      answer,
      answer.days[1],
      now,
    );
  }

  test('unrelated late gaps never suppress the valid morning trio', () {
    for (final checked in [true, false]) {
      final result = simulate(
        checked: checked,
        change: (i, d) {
          if (i == 4) d['status'] = 'stale';
          if (i == 5) ((d['places'] as List).last as Map)['gusts_kmh'] = null;
          if (i == 6) {
            final t = DateTime.parse(d['start'] as String);
            for (final item in [d, ...d['places'] as List]) {
              for (final k in ['start', 'end', 'arrival']) {
                if (item[k] != null) {
                  item[k] = DateTime.parse(item[k] as String)
                      .add(Duration(hours: 11, minutes: 30))
                      .toIso8601String();
                }
              }
            }
            expect(t.hour, 10);
          }
        },
      );
      expect(result.assessments.last.gaps, contains(Gap.overnight));
      expect(result.best != null, checked);
      expect(result.indicative != null, !checked);
      expect(result.displayed!.scenarios.every((a) => a.departure.start.hour < 9), isTrue);
      expect(result.gaps, checked ? isEmpty : contains(Gap.bulletin));
    }
  });
  test('a missing stop observation excludes each overlapping trio', () {
    final result = simulate(
      change: (i, d) {
        if (i == 2) ((d['places'] as List).last as Map)['visibility_m'] = null;
      },
    );
    expect(result.best!.start, result.assessments[3].departure.start);
    expect(result.best!.scenarios, hasLength(3));
  });
  test('a pre-dawn start never wins over a supported daylight trio', () {
    final result = simulate(hour: 3);
    expect(result.assessments.first.blocked, isTrue);
    expect(result.best!.start.isAfter(result.assessments.first.departure.start), isTrue);
  });
  test('three points with gaps and no bulletin allow only a limited comparison', () {
    final partial = simulate(
      minutes: 300,
      checked: false,
      change: (index, d) {
        if (index == 0) ((d['places'] as List).last as Map)['gusts_kmh'] = 70;
      },
    );
    expect(partial.gaps, containsAll([Gap.stretches, Gap.bulletin]));
    expect(partial.best, isNull);
    expect(partial.indicative!.start, partial.assessments[1].departure.start);
    expect(partial.indicative!.blocked, isFalse);
    expect(partial.indicative!.scenarios.first.uncovered, isNotEmpty);
    for (final result in [
      simulate(minutes: 300, high: {'visibility_m': null}),
      simulate(minutes: 300, alert: 'yellow'),
      simulate(checked: false, high: {'gusts_kmh': null}),
    ]) {
      expect(result.displayed, isNull);
    }
  });

  test('frost and returns after sunset override partial coverage', () {
    final frost = simulate(checked: false, high: {'temperature_c': -1});
    final late = simulate(minutes: 300, hour: 14);
    for (final result in [frost, late]) {
      expect(result.outlook, Outlook.adverse);
      expect(result.displayed, isNull);
    }
    expect(frost.reasons.first.factor, Factor.frost);
    final night = late.reasons.firstWhere((f) => f.factor == Factor.darkness);
    expect(night.place, PlaceKind.end);
    expect(night.at, night.departure.add(const Duration(minutes: 300)));
  });

  test('an endpoint cannot exceed its own aggregate and a null gust is not calm', () {
    final conflict = simulate(
      change: (_, d) {
        ((d['places'] as List).last as Map)['probability_pct'] = 30;
      },
    );
    expect(conflict.gaps, contains(Gap.inconsistent));
    expect(conflict.best, isNull);
    final missing = simulate(high: {'gusts_kmh': null});
    expect(missing.gaps, contains(Gap.summit));
    expect(missing.best, isNull);
  });

  test('a valid one-way route is compared; only an incomplete route is not', () {
    final oneWay = simulate(route: shortTrip(oneWay: true));
    expect(oneWay.outlook, Outlook.compared);
    expect(oneWay.gaps, isNot(contains(Gap.route)));
    expect(oneWay.best, isNotNull);
    // A route that should return to its start but does not, and a one-way profile cut short
    for (final broken in [
      reshaped(shortTrip(oneWay: true), 'out & back'),
      reshaped(shortTrip(oneWay: true), 'one way', samples: 2),
    ]) {
      final result = simulate(route: broken);
      expect(result.gaps, contains(Gap.route));
      expect(result.best, isNull);
    }
  });

  test('clear daylight, every supported start, delayed and stop scenarios', () {
    final result = simulate();
    expect(result.outlook, Outlook.compared);
    expect(result.assessments, hasLength(7));
    expect(result.windows, hasLength(5));
    expect(
      result.best!.scenarios.last.departure.start.difference(result.best!.start),
      const Duration(hours: 1),
    );
    expect(result.best!.lightLeft!.isNegative, isFalse);
    expect(result.legs.last.leave, const Duration(minutes: 30));
    expect(result.legs.first.gradePct, 5);
    expect(result.legs.last.gradePct, -5);
  });

  for (final (factor, conditions) in <(Factor, Map<String, Object?>)>[
    (Factor.gust, {'gusts_kmh': 68}),
    (Factor.wind, {'wind_kmh': 43, 'gusts_kmh': 50}),
    (Factor.heat, {'temperature_c': 37}),
    (Factor.windCold, {'temperature_c': -10, 'wind_kmh': 35, 'gusts_kmh': 40}),
    (Factor.snowIce, {'temperature_c': -1, 'snowfall_cm': 0.4}),
    (Factor.snow, {'snowfall_cm': 1.2}),
    (Factor.freezingRain, {'weather_code': 67}),
    (Factor.frost, {'freezing_level_m': 900}),
    (Factor.visibility, {'visibility_m': 100}),
    (Factor.storm, {'weather_code': 96}),
    (Factor.intensity, {'precipitation_mm': 6}),
  ]) {
    test('$factor vetoes all windows even with low probability', () {
      final result = simulate(high: conditions);
      expect(result.outlook, Outlook.adverse);
      expect(result.best, isNull);
      expect(result.reasons.any((f) => f.factor == factor && f.level == Attention.veto), isTrue);
    });
  }

  test('declining visibility at identical temperatures on a graded or steep leg', () {
    const fog = {'visibility_m': 800, 'weather_code': 45};
    final easy = simulate(high: fog);
    expect(easy.reasons.map((f) => f.factor), contains(Factor.fog));
    expect(easy.best, isNotNull);
    expect(simulate(grade: 'EE', high: fog).outlook, Outlook.adverse);
    expect(simulate(rise: 120, high: fog).outlook, Outlook.adverse);
    expect(
      simulate(grade: 'EEA-B', high: {'precipitation_mm': 1}).reasons.map((f) => f.factor),
      containsAll([Factor.specialist, Factor.wetTerrain]),
    );
  });

  test('same heat, longer duration escalates and uncovered hours are disclosed', () {
    const heat = {'temperature_c': 32};
    expect(simulate(high: heat).best, isNotNull);
    final long = simulate(minutes: 300, high: heat);
    expect(long.assessments.first.blocked, isTrue);
    expect(long.gaps, contains(Gap.stretches));
    expect(long.assessments.first.uncovered, isNotEmpty);
    expect(long.reasons.map((f) => f.factor), contains(Factor.sustained));
    expect(long.best, isNull);
  });

  test('descent storm away from the three places, elapsed hours are clipped', () {
    final result = simulate(
      change: (i, d) {
        d['storm_risk_from'] = {
          'distance_m': 650,
          'arrival': DateTime.parse(d['start'] as String)
              .add(const Duration(minutes: 25))
              .toIso8601String(),
        };
      },
    );
    final a = result.assessments.first;
    expect(a.affectedMinutes, 30);
    final segments = a.passages(result.legs).toList();
    expect(segments.first.worst, Attention.observed);
    expect(segments.last.worst, Attention.veto);
    expect(segments.last.observations.any((f) => f.metres == 650), isTrue);
    expect(result.best, isNull);
  });

  test('a stop encounters gusts unseen on both earlier starts', () {
    final result = simulate(
      change: (i, d) {
        if (i == 2) ((d['places'] as List).last as Map)['gusts_kmh'] = 70;
      },
    );
    expect(result.windows.first.blocked, isTrue);
    expect(result.best!.start.toUtc().hour, 8);
    expect(result.best!.start.toUtc().minute, 30);
  });

  test('a compromise is disclosed when avoiding elevated gusts costs more cloud', () {
    final result = simulate(
      change: (i, d) {
        final p = (d['places'] as List)[1] as Map;
        if (i < 3) {
          p['gusts_kmh'] = 48;
        } else {
          p['cloud_cover_pct'] = 95;
        }
      },
    );
    expect(result.best!.start.toUtc().minute, 30);
    expect(result.tradeoffs, contains(Factor.cloud));
  });

  test('sunset near the end and after sunset, astronomical bounds and Italy DST', () {
    final sun = daylight('2026-06-15', 44.05, 10.34)!;
    expect(sun.set.hour, 19);
    expect(sun.rise.hour, 3);
    final results = simulate(hour: 17);
    expect(
      results.assessments.any((a) => a.findings.any((f) => f.factor == Factor.daylightMargin)),
      isTrue,
    );
    expect(results.assessments.last.blocked, isTrue);
    expect(italianDate(DateTime.utc(2026, 3, 28, 22, 30)), '2026-03-28');
    expect(italianDate(DateTime.utc(2026, 3, 29, 22, 30)), '2026-03-30');
    expect(italianDate(DateTime.utc(2026, 10, 24, 22, 30)), '2026-10-25');
    expect(italianDate(DateTime.utc(2026, 10, 25, 22, 30)), '2026-10-25');
  });
  test('NWS wind chill units and applicability', () {
    expect(windChill(0, 20), closeTo(-5.2, .2));
    expect(windChill(11, 30), isNull);
    expect(windChill(-5, 0), isNull);
  });

  for (final alert in ['yellow', 'orange', 'red']) {
    test('$alert remains separate and rules out the day', () {
      final r = simulate(alert: alert);
      expect(r.alerts.single.level.toJson(), alert);
      expect(r.best, isNull);
      expect(r.outlook, Outlook.adverse);
    });
  }
  test('unknown bulletin and missing data do not erase observed hazards', () {
    final r = simulate(checked: false, high: {'gusts_kmh': 70, 'visibility_m': null});
    expect(r.best, isNull);
    expect(r.gaps, containsAll([Gap.summit, Gap.bulletin]));
    expect(r.assessments.first.blocked, isTrue);
    expect(simulate(high: {'gusts_kmh': 2}).gaps, contains(Gap.inconsistent));
    expect(
      simulate(high: {'cloud_cover_pct': 0, 'snowfall_cm': 0, 'wind_kmh': 0, 'gusts_kmh': 0}).best,
      isNotNull,
    );
  });
  for (final (field, values, factor) in [
    ('gusts_kmh', [12, 30, 45, 59, 61], Factor.gust),
    ('visibility_m', [8000, 2000, 800, 100], Factor.visibility),
    ('temperature_c', [15, 26, 32, 36], Factor.heat),
    ('cloud_cover_pct', [0, 70, 95], Factor.cloud),
    ('freezing_level_m', [3000, 1200, 1000, 900], Factor.freezingLevel),
    ('probability_pct', [0, 20, 40, 60], Factor.rain),
  ]) {
    test('worsening $field cannot lower attention or restore eligibility', () {
      var worst = 0;
      var blocked = false;
      for (final value in values) {
        final r = simulate(high: {field: value});
        final current = r.windows.first.worst[factor]!.level.index;
        expect(current, greaterThanOrEqualTo(worst));
        if (blocked) expect(r.best, isNull);
        blocked = r.best == null;
        worst = current;
      }
    });
  }
}
