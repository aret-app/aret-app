/// One way of looking at a tour or a planned route: what the card and the map show.
library;

import 'package:maplibre_gl/maplibre_gl.dart';

import '../../api/generated/aret_api.dart';
import 'steepness.dart';

/// A tour or a planned route, with its detail card.
class RouteView {
  const RouteView({
    required this.title,
    required this.shape,
    required this.durationMin,
    required this.lengthM,
    required this.ascentM,
    required this.descentM,
    required this.difficulty,
    required this.highest,
    required this.lowest,
    required this.difficulties,
    required this.samples,
    required this.positions,
    required this.climbs,
    required this.descents,
    required this.placesPassed,
    required this.lines,
  });

  /// A tour from the catalogue.
  factory RouteView.fromTour(TourDetail tour) => RouteView(
    title: tour.title,
    shape: tour.shape == TourShape.loop ? 'loop' : 'out & back',
    durationMin: tour.durationMin,
    lengthM: tour.lengthM,
    ascentM: tour.ascentM,
    descentM: tour.descentM,
    difficulty: tour.difficulty,
    highest: tour.highest,
    lowest: tour.lowest,
    difficulties: tour.difficulties,
    samples: _samples(tour.profile),
    positions: _positions(tour.profile),
    climbs: tour.climbs,
    descents: tour.descents,
    placesPassed: tour.waypoints,
    lines: [for (final line in tour.geometry.coordinates) _line(line)],
  );

  /// A route from the planner, named after its first and last points.
  factory RouteView.fromPlan(PlannedRoute route, {required String title}) => RouteView(
    title: title,
    shape: route.roundTrip ? 'round trip' : 'one way',
    durationMin: route.durationMin,
    lengthM: route.lengthM,
    ascentM: route.ascentM,
    descentM: route.descentM,
    difficulty: route.difficulty,
    highest: route.highest,
    lowest: route.lowest,
    difficulties: route.difficulties,
    samples: _samples(route.profile),
    positions: _positions(route.profile),
    climbs: route.climbs,
    descents: route.descents,
    placesPassed: route.waypoints,
    lines: [_line(route.geometry.coordinates)],
  );

  final String title;

  /// `loop`, `out & back`, `round trip` or `one way`.
  final String shape;
  final int durationMin;
  final num lengthM;
  final num ascentM;
  final num descentM;

  /// The hardest grade met, if known.
  final String? difficulty;
  final PointOnTrack? highest;
  final PointOnTrack? lowest;
  final List<GradedStretch> difficulties;

  /// The elevation profile, every ~50 m.
  final List<Sample> samples;

  /// Where each profile sample is, for the chart's marker on the map.
  final List<LatLng> positions;
  final List<Slope> climbs;
  final List<Slope> descents;
  final List<PlacePassed> placesPassed;

  /// The route on the map.
  final List<List<LatLng>> lines;

  /// The position at [distance] metres along the route (nearest profile sample).
  LatLng? positionAt(double distance) {
    if (samples.isEmpty) return null;
    var best = 0;
    for (var i = 1; i < samples.length; i++) {
      if ((samples[i].distance - distance).abs() < (samples[best].distance - distance).abs()) {
        best = i;
      }
    }
    return positions[best];
  }
}

/// Profile columns are `[distance_m, ele, lon, lat]`.
List<Sample> _samples(Profile profile) => [
  for (final s in profile.samples) (distance: s[0].toDouble(), ele: s[1].toDouble()),
];

List<LatLng> _positions(Profile profile) => [
  for (final s in profile.samples) LatLng(s[3].toDouble(), s[2].toDouble()),
];

List<LatLng> _line(List<List<num>> coordinates) => [
  for (final c in coordinates) LatLng(c[1].toDouble(), c[0].toDouble()),
];
