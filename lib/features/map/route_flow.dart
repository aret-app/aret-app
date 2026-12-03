/// Which way a route goes: white dots travelling along it in walking order, so a loop reads as
/// clockwise or anticlockwise and an out-and-back shows where it turns.
library;

import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart';

/// Screen distance between dots, logical pixels: the same look at every zoom.
const flowSpacingPx = 60.0;

/// Time for a dot to travel one spacing.
const flowPeriod = Duration(milliseconds: 2200);

/// Most dots drawn at once; beyond, they are spaced further apart.
const flowMaxDots = 200;

/// Ground metres per logical pixel at [zoom] and [latitude] (MapLibre's 512-pixel tiles).
double metresPerPixel(double zoom, double latitude) =>
    40075016.686 * math.cos(latitude * math.pi / 180) / (512 * math.pow(2, zoom));

/// A route's lines joined into one path in walking order, measured along the way.
class FlowPath {
  FlowPath(List<List<LatLng>> lines) {
    for (final line in lines) {
      for (final point in line) {
        // Lines that continue one another share their joining point: keep it once
        if (_points.isNotEmpty && _points.last == point) continue;
        if (_points.isNotEmpty) {
          _distances.add(_distances.last + metresBetween(_points.last, point));
        } else {
          _distances.add(0);
        }
        _points.add(point);
      }
    }
  }

  final _points = <LatLng>[];
  final _distances = <double>[];

  /// Length in metres.
  double get length => _distances.isEmpty ? 0 : _distances.last;

  /// The middle latitude, for the scale.
  double get latitude => _points.isEmpty ? 0 : _points[_points.length ~/ 2].latitude;

  /// The point [distance] metres along the path.
  LatLng at(double distance) {
    if (_points.length < 2) return _points.isEmpty ? const LatLng(0, 0) : _points.first;
    final d = distance.clamp(0, length).toDouble();
    var low = 0;
    var high = _distances.length - 1;
    while (high - low > 1) {
      final mid = (low + high) ~/ 2;
      if (_distances[mid] <= d) {
        low = mid;
      } else {
        high = mid;
      }
    }
    final span = _distances[high] - _distances[low];
    final t = span > 0 ? (d - _distances[low]) / span : 0.0;
    final a = _points[low];
    final b = _points[high];
    return LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
  }

  /// Dots every [spacing] metres starting [offset] metres in; at most [flowMaxDots], spread
  /// further apart when the route is long for the zoom.
  List<LatLng> dots(double offset, double spacing) {
    if (length <= 0 || spacing <= 0) return const [];
    final step = math.max(spacing, length / flowMaxDots);
    return [for (var d = offset % step; d <= length; d += step) at(d)];
  }

  /// Whether this is the same route as [lines] (cheap: count and ends).
  bool sameAs(List<List<LatLng>> lines) {
    final other = FlowPath(lines);
    return other._points.length == _points.length &&
        (_points.isEmpty ||
            (other._points.first == _points.first && other._points.last == _points.last));
  }
}

/// Metres between two nearby points (equirectangular: exact enough over the few metres between
/// route or track points).
double metresBetween(LatLng a, LatLng b) {
  const earth = 6371008.8;
  final latitude = (a.latitude + b.latitude) / 2 * math.pi / 180;
  final x = (b.longitude - a.longitude) * math.pi / 180 * math.cos(latitude);
  final y = (b.latitude - a.latitude) * math.pi / 180;
  return earth * math.sqrt(x * x + y * y);
}

/// When the next dot update is due, at most one every [frame]. A ticker counts its time from
/// zero each time it starts, so [restart] must be called with it (else the first update would
/// wait until the new count passes the old one).
class FlowClock {
  FlowClock(this.frame);

  final Duration frame;
  Duration? _last;

  /// Whether an update is due at [elapsed]; if so, remembers it.
  bool due(Duration elapsed) {
    final last = _last;
    if (last != null && elapsed - last < frame) return false;
    _last = elapsed;
    return true;
  }

  /// The ticker started again.
  void restart() => _last = null;
}

/// A route's lines for the dots: an out-and-back gets its way back too (the same lines in
/// reverse), so the dots go there and back.
List<List<LatLng>> flowLines(List<List<LatLng>> lines, {required bool outAndBack}) => [
  ...lines,
  if (outAndBack)
    for (final line in lines.reversed) line.reversed.toList(),
];

/// Where the dots are [elapsed] into the animation, for [path] seen at [zoom].
List<LatLng> flowDots(FlowPath path, Duration elapsed, double zoom) {
  final spacing = flowSpacingPx * metresPerPixel(zoom, path.latitude);
  final progress = elapsed.inMicroseconds / flowPeriod.inMicroseconds;
  return path.dots(progress * spacing, spacing);
}
