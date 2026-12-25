/// Small, fully sampled out-and-back for comparison tests. No production data.
library;

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/route/route_view.dart';

import 'fake_api.dart';

/// Both 400 m legs have an observation at each end. [oneWay]: it ends 800 m east of its start.
RouteView shortTrip({int minutes = 30, String grade = 'E', int rise = 20, bool oneWay = false}) {
  final json = fixture('tour_detail_answer');
  final tour = json['tour'] as Map;
  tour['length_m'] = 800;
  tour['duration_min'] = minutes;
  tour['ascent_m'] = rise;
  tour['descent_m'] = rise;
  tour['difficulty'] = grade;
  tour['difficulties'] = [
    {'from_m': 0, 'to_m': 800, 'difficulty': grade},
  ];
  (tour['profile'] as Map)['samples'] = [
    [0, 900, 10.34, 44.05],
    [400, 900 + rise, 10.345, 44.05],
    [800, 900, oneWay ? 10.35 : 10.34, 44.05],
  ];
  final route = RouteView.fromTour(TourDetailAnswer.fromJson(json).tour);
  return oneWay ? reshaped(route, 'one way') : route;
}

/// [route] with another [shape] (a planned `round trip`, `one way`) and, if given, only its first
/// [samples] profile samples.
RouteView reshaped(RouteView route, String shape, {int? samples}) => RouteView(
  title: route.title,
  shape: shape,
  durationMin: route.durationMin,
  lengthM: route.lengthM,
  ascentM: route.ascentM,
  descentM: route.descentM,
  difficulty: route.difficulty,
  highest: route.highest,
  lowest: route.lowest,
  difficulties: route.difficulties,
  samples: route.samples.take(samples ?? route.samples.length).toList(),
  positions: route.positions.take(samples ?? route.positions.length).toList(),
  climbs: route.climbs,
  descents: route.descents,
  placesPassed: route.placesPassed,
  lines: route.lines,
);

/// Simulated conditions in the units of the route/days contract.
void sampleTrip(
  Map<String, Object?> answer, {
  int minutes = 30,
  int rise = 20,
  int firstUtc = 4,
  int count = 17,
}) {
  answer['duration_min'] = minutes;
  // Independently normalize the DIN effort of two equal horizontal distances.
  const horizontal = 400 / 4000;
  double effort(double vertical) =>
      vertical > horizontal ? vertical + horizontal / 2 : horizontal + vertical / 2;
  final up = effort(rise / 300), down = effort(rise / 500);
  final summitSeconds = (minutes * 60 * up / (up + down)).round();
  for (final item in answer['days'] as List) {
    final day = item as Map;
    final date = DateTime.parse("${day['date']}T00:00:00Z");
    final departures = day['departures'] as List;
    if (departures.isEmpty) continue;
    day['departures'] = departures.take(count).toList();
    for (final (i, d) in (day['departures'] as List).indexed) {
      final departure = d as Map;
      final start = date.add(Duration(hours: firstUtc, minutes: i * 30));
      departure['start'] = start.toIso8601String();
      departure['end'] = start.add(Duration(minutes: minutes)).toIso8601String();
      departure['max_probability_pct'] = 5;
      departure['max_precipitation_mm'] = 0;
      departure['rain_likely_from'] = null;
      departure['storm_risk_from'] = null;
      for (final (j, p) in (departure['places'] as List).indexed) {
        (p as Map<String, Object?>).addAll({
          'distance_m': j * 400,
          'elevation_m': j == 1 ? 900 + rise : 900,
          'arrival': start
              .add(Duration(seconds: j == 1 ? summitSeconds : j * minutes * 30))
              .toIso8601String(),
          'temperature_c': 15,
          'gusts_kmh': 12,
          'wind_kmh': 8,
          'weather_code': 0,
          'storm': false,
          'precipitation_mm': 0,
          'probability_pct': 5,
          'snowfall_cm': 0,
          'freezing_level_m': 2800,
          'visibility_m': 20000,
          'cloud_cover_pct': 20,
        });
      }
    }
  }
}
