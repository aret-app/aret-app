/// Inspect one saved public tour response offline. Never pass a recording or login data.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:aret/api/generated/tours/models/tour_detail_answer.dart';
import 'package:aret/api/generated/tours/models/tour_shape.dart';

/// Reports source values separately so an elevation difference never changes the itinerary.
void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('dart run tool/check_tour.dart <tour-detail.json>');
    exitCode = 64;
    return;
  }
  final answer = TourDetailAnswer.fromJson(
    jsonDecode(File(args.single).readAsStringSync()) as Map<String, Object?>,
  );
  final t = answer.tour;
  if (t.id != '${answer.place.id}~${t.start.id}') throw const FormatException('Tour ID mismatch');
  final samples = t.profile.samples;
  if (t.profile.columns.join(',') != 'distance_m,ele,lon,lat' ||
      samples.isEmpty ||
      samples.any((s) => s.length != 4)) {
    throw const FormatException('Missing or unsupported profile');
  }
  // Local tangent plane at the target, suitable for estimating short offsets in metres.
  final origin = answer.place.position;
  Point<double> xy(List<num> p) =>
      Point((p[0] - origin[0]) * 111195 * cos(origin[1] * pi / 180), (p[1] - origin[1]) * 111195.0);
  double segment(Point<double> a, Point<double> b) {
    final v = b - a;
    if (v.magnitude == 0) return a.magnitude;
    final u = (-(a.x * v.x + a.y * v.y) / (v.x * v.x + v.y * v.y)).clamp(0.0, 1.0);
    return (a + v * u).magnitude;
  }

  final offsets = [
    for (final line in t.geometry.coordinates)
      for (var i = 1; i < line.length; i++) segment(xy(line[i - 1]), xy(line[i])),
  ];
  final nearest = samples.map((s) => xy(s.sublist(2)).magnitude).reduce(min);
  final high = samples.reduce((a, b) => a[1] >= b[1] ? a : b);
  final gaps = [
    for (var i = 1; i < samples.length; i++)
      if (samples[i][0] <= samples[i - 1][0] ||
          samples[i][0] - samples[i - 1][0] > t.profile.stepM + 1)
        i,
  ];
  final grades = t.difficulties.fold<num>(0, (n, g) => n + g.toM - g.fromM);
  final slopes = [...t.climbs, ...t.descents];
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'id': t.id,
      'shape': t.shape.toJson(),
      'length_m': t.lengthM,
      'ascent_m': t.ascentM,
      'descent_m': t.descentM,
      'duration_min': t.durationMin,
      'catalogue_m': answer.place.ele,
      'waypoint_m': [
        for (final w in t.waypoints)
          if (w.id == answer.place.id) w.ele,
      ],
      'ele_max': t.eleMax,
      'highest_m': t.highest?.ele,
      'highest_sample_m': high[1],
      'highest_at_m': high.first,
      'approx_target_to_geometry_m': offsets.isEmpty ? null : offsets.reduce(min),
      'approx_target_to_sample_m': nearest,
      'approach_m': t.approachM,
      'profile_end_m': samples.last.first,
      'sample_gaps_or_reversals': gaps,
      'grade_total_m': grades,
      'out_of_range_slopes': slopes
          .where((s) => s.fromM < 0 || s.toM <= s.fromM || s.toM > samples.last.first)
          .length,
      'asymmetric_out_and_back': t.shape == TourShape.outAndBack && t.ascentM != t.descentM,
    }),
  );
}
