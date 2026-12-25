/// Breaks during a recorded hike, found afterwards from its saved fixes: the phone may sleep, and
/// a hiker standing still records nothing (the recorder saves a fix every 5 m).
library;

import 'package:maplibre_gl/maplibre_gl.dart';

import '../map/route_flow.dart';
import 'free_recording.dart';

/// Moving less than this...
const breakRadiusM = 20.0;

/// ...for at least this long is a break.
const breakMinimum = Duration(minutes: 3);

/// One break.
class RecordingBreak {
  const RecordingBreak({required this.startedAt, required this.endedAt, required this.position});

  final DateTime startedAt;

  /// Null when the recording ends during the break.
  final DateTime? endedAt;

  /// The middle of the fixes taken during it.
  final LatLng position;
}

/// The breaks in [fixes] (in time order): stretches that stay within [breakRadiusM] of their first
/// fix for at least [breakMinimum]. Two fixes close together with a long gap between them (the
/// phone asleep, or the hiker still) count too. A break ends at its last fix before moving on.
/// The last few fixes walked towards the stop (within the radius) count as part of it: up to
/// ~20 s at walking pace.
List<RecordingBreak> findBreaks(List<RecordedFix> fixes) {
  final breaks = <RecordingBreak>[];
  var i = 0;
  while (i < fixes.length) {
    final anchor = fixes[i].position;
    var last = i;
    while (last + 1 < fixes.length &&
        metresBetween(anchor, fixes[last + 1].position) < breakRadiusM) {
      last++;
    }
    if (fixes[last].time.difference(fixes[i].time) < breakMinimum) {
      i++;
      continue;
    }
    final stay = fixes.sublist(i, last + 1);
    breaks.add(
      RecordingBreak(
        startedAt: fixes[i].time,
        endedAt: last == fixes.length - 1 ? null : fixes[last].time,
        position: LatLng(
          stay.map((f) => f.position.latitude).reduce((a, b) => a + b) / stay.length,
          stay.map((f) => f.position.longitude).reduce((a, b) => a + b) / stay.length,
        ),
      ),
    );
    i = last + 1;
  }
  return breaks;
}

/// How long [breaks] lasted in all; one still going counts until [end] (the last fix).
Duration breaksTotal(List<RecordingBreak> breaks, DateTime end) =>
    breaks.fold(Duration.zero, (total, b) => total + (b.endedAt ?? end).difference(b.startedAt));

/// Whether stopping at [here] should suggest that the hike is completed: within [reachM] of where
/// the route ends ([end]; for a loop, its start).
bool suggestCompleted(LatLng? here, LatLng? end, {double reachM = 200}) =>
    here != null && end != null && metresBetween(here, end) <= reachM;

/// Render only consecutive fixes. Historical and remote tracks have no explicit
/// gap flags, so also break on a minute of silence or non-increasing time.
List<List<LatLng>> recordingLines(List<RecordedFix> fixes, {List<String>? starts}) {
  final boundaries = starts?.map(int.tryParse).toSet();
  final lines = <List<LatLng>>[];
  var line = <LatLng>[];
  for (final (i, fix) in fixes.indexed) {
    final gap = i == 0 ? Duration.zero : fix.time.difference(fixes[i - 1].time);
    if (gap <= Duration.zero ||
        gap >= const Duration(minutes: 1) ||
        boundaries?.contains(i) == true) {
      line = [];
    }
    line.add(fix.position);
    if (line.length == 2) lines.add(line);
  }
  return lines;
}
