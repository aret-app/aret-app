/// A recorded hike's numbers, worked out on the phone from its fixes: the same for a recording on
/// this iPhone and for a track read back from the account.
library;

import 'dart:math' as math;

import '../map/route_flow.dart';
import '../route/steepness.dart';
import 'breaks.dart';
import 'free_recording.dart';

/// Elevation changes smaller than this are GPS noise, as on the server (tracks-svc `stats.rs`).
const elevationNoiseM = 3.0;

/// The length walked along [fixes], in metres.
double pathLength(List<RecordedFix> fixes) {
  var metres = 0.0;
  for (var i = 1; i < fixes.length; i++) {
    metres += metresBetween(fixes[i - 1].position, fixes[i].position);
  }
  return metres;
}

/// A hike's numbers.
class HikeStats {
  /// The numbers of [fixes] (in time order).
  factory HikeStats.of(List<RecordedFix> fixes) {
    if (fixes.isEmpty) return const HikeStats._();
    final total = fixes.last.time.difference(fixes.first.time);
    final breaks = findBreaks(fixes);
    final stopped = breaksTotal(breaks, fixes.last.time);
    final moving = total - stopped;
    final distance = pathLength(fixes);
    var (ascent, descent) = (0.0, 0.0);
    final elevations = fixes.map((f) => f.elevation).nonNulls.toList();
    // A change counts once the elevation moved at least the noise from the last counted one
    var reference = elevations.firstOrNull;
    for (final ele in elevations.skip(1)) {
      final change = ele - reference!;
      if (change >= elevationNoiseM) {
        ascent += change;
        reference = ele;
      } else if (change <= -elevationNoiseM) {
        descent -= change;
        reference = ele;
      }
    }
    final speeds = fixes.map((f) => f.speed).nonNulls;
    return HikeStats._(
      distanceM: distance,
      total: total,
      moving: moving,
      breaks: breaks.length,
      breaksTime: stopped,
      ascentM: ascent,
      descentM: descent,
      highestM: elevations.isEmpty ? null : elevations.reduce(math.max),
      lowestM: elevations.isEmpty ? null : elevations.reduce(math.min),
      averageKmh: moving.inSeconds == 0 ? null : distance / moving.inSeconds * 3.6,
      maxKmh: speeds.isEmpty ? null : speeds.reduce(math.max) * 3.6,
    );
  }

  const HikeStats._({
    this.distanceM = 0,
    this.total = Duration.zero,
    this.moving = Duration.zero,
    this.breaks = 0,
    this.breaksTime = Duration.zero,
    this.ascentM = 0,
    this.descentM = 0,
    this.highestM,
    this.lowestM,
    this.averageKmh,
    this.maxKmh,
  });

  final double distanceM;

  /// From the first fix to the last.
  final Duration total;

  /// [total] without the breaks ([findBreaks]).
  final Duration moving;

  /// How many breaks, and how long they lasted in all.
  final int breaks;
  final Duration breaksTime;

  final double ascentM;
  final double descentM;

  /// Null when the receiver never measured the elevation.
  final double? highestM;
  final double? lowestM;

  /// Over the moving time; null when there is none.
  final double? averageKmh;

  /// The fastest the receiver measured; null when it measured no speed.
  final double? maxKmh;
}

/// [fixes]' elevation profile for the chart: distance from the start and elevation, one sample per
/// fix. A fix without elevation repeats the last known one (the first known at the start).
List<Sample> hikeProfile(List<RecordedFix> fixes) {
  final samples = <Sample>[];
  var distance = 0.0;
  var ele = fixes.map((f) => f.elevation).nonNulls.firstOrNull ?? 0;
  for (final (i, fix) in fixes.indexed) {
    if (i > 0) distance += metresBetween(fixes[i - 1].position, fix.position);
    ele = fix.elevation ?? ele;
    samples.add((distance: distance, ele: ele));
  }
  return samples;
}
