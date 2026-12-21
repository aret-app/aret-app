/// Ripeti: a past hike as the next one. A hike that followed a tour or a pre-built route opens it
/// on the Map, with its card, weather and Inizia; a planned or free hike is planned again in
/// Pianifica through points taken along its trace, in the direction it was walked.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../map/explore.dart';
import '../map/route_flow.dart';
import '../plan/planner.dart';
import '../recording/free_recording.dart';

/// About how far apart the points the planner must pass are taken along a trace.
const repeatSpacingM = 1250.0;

/// A trace whose ends are this close is a loop, planned as a round trip.
const repeatLoopM = 200.0;

/// The planner's points to walk [trace] again in the same direction: its start, points every
/// [repeatSpacingM] or so along it (spread wider to stay within [maxPlanPoints]) and its end; a
/// loop ([repeatLoopM]) leaves the end out and comes back to the start as a round trip.
({List<LatLng> points, bool roundTrip}) planPointsAlong(List<LatLng> trace) {
  final path = FlowPath([trace]);
  final loop = metresBetween(trace.first, trace.last) <= repeatLoopM;
  // A round trip needs a turning point besides the start
  final vias = ((path.length / repeatSpacingM).ceil() - 1).clamp(
    loop ? 1 : 0,
    maxPlanPoints - (loop ? 1 : 2),
  );
  return (
    points: [
      trace.first,
      for (var i = 1; i <= vias; i++) path.at(path.length * i / (vias + 1)),
      if (!loop) trace.last,
    ],
    roundTrip: loop,
  );
}

/// Whether Ripeti has something to offer for a hike that followed [route] along [trace].
bool canRepeat(RecordingRoute? route, List<LatLng> trace) =>
    switch (route) {
      (kind: 'tour', ref: final id) when id.isNotEmpty => true,
      (kind: 'route', ref: final id) when int.tryParse(id) != null => true,
      _ => false,
    } ||
    (trace.length >= 2 && FlowPath([trace]).length > 0);

/// Ripeti for a hike that followed [route] along [trace]: see the library's comment. Tells the hiker
/// when the tour or route can't be loaded; a planning failure shows in Pianifica.
Future<void> repeatHike(
  BuildContext context,
  WidgetRef ref, {
  required RecordingRoute? route,
  required List<LatLng> trace,
}) async {
  final explore = ref.read(exploreProvider.notifier);
  try {
    switch (route) {
      case (kind: 'tour', ref: final id) when id.isNotEmpty:
        await explore.openTourById(id);
      case (kind: 'route', ref: final id) when int.tryParse(id) != null:
        await explore.openRouteById(int.parse(id));
      default:
        final plan = planPointsAlong(trace);
        unawaited(
          ref.read(plannerProvider.notifier).load([
            for (final p in plan.points) PlanPoint.picked(p),
          ], roundTrip: plan.roundTrip),
        );
        if (context.mounted) context.go('/plan');
        return;
    }
    if (context.mounted) context.go('/map');
  } on Exception catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(describeApiError(error, italian: context.italian))));
  }
}
