import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/exposure.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
  final morning = DateTime(2026, 12, 22, 8);
  final run = morning.subtract(const Duration(hours: 1)).toUtc();
  const source = {
    'attribution': 'Open-Meteo',
    'license': 'CC BY 4.0',
    'url': 'https://open-meteo.com',
  };
  late int calls;
  setUp(() => calls = 0);
  ExposureSession session({
    DateTime? time,
    RouteView? selected,
    void Function(int, Map<String, Object?>, List<Map<String, Object?>>)? change,
  }) {
    return ExposureSession(selected ?? route, run, (req, token) async {
      final index = calls++;
      expect(req.pace, 1);
      expect(req.walkingMin, route.durationMin);
      expect(req.points.length, route.samples.length);
      final samples = [
        for (final p in RouteRainAnswer.fromJson(fixture('route_rain_answer')).samples)
          <String, Object?>{
            ...p.toJson(),
            'arrival': req.start
                .add(
                  Duration(seconds: (route.durationMin * 60 * p.distanceM / route.lengthM).round()),
                )
                .toIso8601String(),
            'probability_pct': 10,
            'precipitation_mm': 0,
            'storm': false,
          },
      ];
      final data = {
        ...fixture('route_rain_answer'),
        'duration_min': route.durationMin,
        'samples': samples,
        'alerts_checked': true,
        'rain_likely_from': null,
        'storm_risk_from': null,
        'data': source,
        'fetched_at': run.toIso8601String(),
      };
      change?.call(index, data, samples);
      return RouteRainAnswer.fromJson(data);
    }, now: () => time ?? morning);
  }

  test(
    'four starts, delayed return included, worst percentage then mm then earliest, deduplicated',
    () async {
      final s = session(
        change: (i, a, p) {
          p.last['probability_pct'] = [49, 20, 20, 15, 20][i];
          p.last['precipitation_mm'] = [0, 2, 1, 1, 1][i];
        },
      );
      final first = s.compare();
      expect(s.compare(), same(first));
      final result = await first;
      expect(result.count, 4);
      expect(result.best?.start, DateTime(2026, 12, 22, 9, 30));
      expect((await s.compare()).best, result.best);
      expect(calls, 5);
    },
  );
  for (final key in [
    'probability_pct',
    'precipitation_mm',
    'storm',
    'alerts',
    'stale',
    'alerts_checked',
    'beyond_forecast',
    'missing',
    'end',
    'network',
    'time',
    'run',
    'demo',
  ]) {
    test('return / coverage: $key', () async {
      final result = await session(
        change: (i, a, p) {
          switch (key) {
            case 'storm':
              p.last['storm'] = true;
            case 'alerts':
              a['alerts'] = [
                {'date': '2026-12-22', 'zone': 'Test', 'level': 'orange', 'distance_m': 0},
              ];
            case 'missing':
              p.removeAt(4);
            case 'end':
              p.removeLast();
            case 'stale':
            case 'beyond_forecast':
              a[key] = true;
            case 'alerts_checked':
              a[key] = false;
            case 'time':
              p.last['arrival'] = p.first['arrival'];
            case 'run':
              a['fetched_at'] = morning.toUtc().toIso8601String();
            case 'demo':
              a['data'] = fixture('route_rain_answer')['data'];
            case 'network':
              throw Exception('offline');
            default:
              p.last[key] = null;
          }
        },
      ).compare();
      expect(result.best, isNull);
      expect(
        result.outlook,
        ['alerts', 'storm'].contains(key) ? Outlook.adverse : Outlook.incomplete,
      );
      if (key == 'alerts') expect(result.alerts.single.zone, 'Test');
    });
  }
  test('50% only on the delayed return rules out its candidate', () async {
    final result = await session(
      change: (i, a, p) {
        if (i.isOdd) p.last['probability_pct'] = 50;
      },
    ).compare();
    expect(result.outlook, Outlook.adverse);
    expect(result.rain, isTrue);
  });
  test('no tomorrow, midnight margin and only one possible departure', () async {
    expect(
      (await session(time: DateTime(2026, 12, 22, 17, 30)).compare()).outlook,
      Outlook.tooLate,
    );
    expect(calls, 0);
    expect((await session(time: DateTime(2026, 12, 22, 17)).compare()).outlook, Outlook.incomplete);
    expect(calls, 2);
  });
  test('a loop needs the final return position', () async {
    final tour = fixture('tour_detail_answer');
    final detail = tour['tour']! as Map<String, Object?>;
    detail['shape'] = 'loop';
    RouteView loop() => RouteView.fromTour(TourDetailAnswer.fromJson(tour).tour);
    expect((await session(selected: loop()).compare()).outlook, Outlook.compared);
    final incomplete = loop();
    incomplete.positions.last = incomplete.positions[incomplete.positions.length ~/ 2];
    expect((await session(selected: incomplete).compare()).outlook, Outlook.incomplete);
    expect(calls, 5);
  });
  test('no result when the last margin probe is incomplete', () async {
    final result = await session(
      change: (i, a, p) {
        if (i == 4) p.last['precipitation_mm'] = null;
      },
    ).compare();
    expect(result.outlook, Outlook.incomplete);
    expect(result.best, isNull);
  });
  test('cancel stops the queue', () async {
    final s = session();
    final result = s.compare();
    s.cancel();
    expect((await result).best, isNull);
    expect(calls, 1);
  });
}
