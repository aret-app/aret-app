/// Ripeti: a past hike as the next one. A hike that followed a tour or a pre-built route opens it
/// on the Map, with its card, weather and Inizia; a planned or free hike is planned again in
/// Pianifica along its trace, in the direction it was walked, on the same paths (the server matches
/// the trace to them), loops included.
library;

import 'dart:async';
import 'dart:math';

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

/// About how far apart the points of a trace sent to the planner are.
const repeatSpacingM = 25.0;

/// [trace] thinned to a point about every [repeatSpacingM] (wider to stay within
/// [maxTracePoints]), its first and last points kept: enough for the server to match it to the
/// paths it was walked on.
List<LatLng> simplifyTrace(List<LatLng> trace) {
  if (trace.length <= 2) return trace;
  final spacing = max(repeatSpacingM, FlowPath([trace]).length / (maxTracePoints - 2));
  final kept = [trace.first];
  var since = 0.0;
  for (var i = 1; i < trace.length - 1; i++) {
    since += metresBetween(trace[i - 1], trace[i]);
    if (since >= spacing) {
      kept.add(trace[i]);
      since -= spacing;
    }
  }
  return kept..add(trace.last);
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
        unawaited(ref.read(plannerProvider.notifier).loadTrace(simplifyTrace(trace)));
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
