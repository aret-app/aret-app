/// Rain along a route, worked out on the phone: the requests to weather-svc (`POST /v1/route` and
/// `POST /v1/route/days`) at the standard CAI pace, where its answer's moments are on the route, and
/// the 15-minute updates while walking, computed from the hourly forecasts of the cells the route
/// crosses (fetched once, then only every [ForecastCache.maxAge]) the way weather-svc computes its
/// answer.
library;

import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart';

import '../../api/generated/aret_api.dart';
import '../map/route_flow.dart';
import '../route/route_view.dart';

/// Rain counts as likely from this chance on, percent: weather-svc's `LIKELY_PCT`
/// (aret-backend `services/weather/src/route.rs`).
const likelyPct = 50;

/// Distance between samples along the route, metres (weather-svc's `SAMPLE_STEP_M`).
const sampleStepM = 500.0;

/// Distance between the places whose forecast is fetched when an answer doesn't list its cells
/// (weather-svc before it did).
const forecastStepM = 10000.0;

List<List<double>> _points(RouteView route) => [
  for (final (i, sample) in route.samples.indexed)
    [
      _round(route.positions[i].longitude, 6),
      _round(route.positions[i].latitude, 6),
      _round(sample.ele, 1),
    ],
];

/// The request for all of [route], setting off at [start] at the standard CAI pace (pace 1: the
/// DIN 33466 times of the route cards). Sends the card's time and length, so the arrivals agree
/// with the card.
RouteRainRequest rainRequest(RouteView route, DateTime start) => RouteRainRequest(
  points: _points(route),
  start: start.toUtc(),
  pace: 1,
  walkingMin: route.durationMin,
  lengthM: route.lengthM,
);

/// The request for [route]'s departures of today and the next four days, at the CAI pace.
RouteDaysRequest daysRequest(RouteView route) =>
    RouteDaysRequest(points: _points(route), walkingMin: route.durationMin, lengthM: route.lengthM);

/// Whether [status] is weather-svc's `unavailable`: no data, never "no rain".
bool isUnavailable(ForecastStatus status) => status == ForecastStatus.unavailable;

double _round(double value, int decimals) {
  final factor = math.pow(10, decimals);
  return (value * factor).round() / factor;
}

/// The profile sample of [route] nearest to [position], kept at least one sample before the end
/// (a route needs two points).
// shortcut: an out-and-back passes each point twice and this may pick the way out on the way back
// (later arrivals, more of the route checked); track progress if hikers find it confusing.
int nearestPoint(RouteView route, LatLng position) {
  var best = 0;
  var bestMetres = double.infinity;
  for (final (i, point) in route.positions.indexed) {
    final metres = metresBetween(point, position);
    if (metres < bestMetres) (best, bestMetres) = (i, metres);
  }
  return math.min(best, math.max(0, route.positions.length - 2));
}

/// The share of [route]'s length left from profile sample [from] on.
double remainingShare(RouteView route, int from) {
  final samples = route.samples;
  if (samples.length < 2) return 0;
  final whole = samples.last.distance - samples.first.distance;
  return whole > 0 ? (samples.last.distance - samples[from].distance) / whole : 0;
}

/// Where [distanceM] metres along [route] is, counted from profile sample [from] in the card's
/// metres (an answer's `distance_m`, scaled to `length_m`); null for a route without profile.
LatLng? whereOnRoute(RouteView route, num distanceM, {int from = 0}) {
  final samples = route.samples;
  if (samples.isEmpty) return null;
  final profile = samples.last.distance - samples.first.distance;
  final perCardMetre = route.lengthM > 0 ? profile / route.lengthM : 1.0;
  final start = samples[from].distance;
  return _along(route, (start + distanceM * perCardMetre).clamp(start, samples.last.distance));
}

/// The point [distance] metres along [route]'s profile, between its two samples.
LatLng _along(RouteView route, double distance) {
  final samples = route.samples;
  final positions = route.positions;
  for (var i = 1; i < samples.length; i++) {
    if (samples[i].distance >= distance) {
      final span = samples[i].distance - samples[i - 1].distance;
      return _between(
        positions[i - 1],
        positions[i],
        span > 0 ? (distance - samples[i - 1].distance) / span : 0,
      );
    }
  }
  return positions.last;
}

LatLng _between(LatLng a, LatLng b, double t) => LatLng(
  a.latitude + (b.latitude - a.latitude) * t,
  a.longitude + (b.longitude - a.longitude) * t,
);

/// The places whose forecast covers [route]: the centres of the cells weather-svc listed in
/// [answer], or else its start, every [forecastStepM] and its end.
List<LatLng> forecastPlaces(RouteView route, [RouteRainAnswer? answer]) {
  if (answer != null && answer.cells.isNotEmpty) {
    return [for (final cell in answer.cells) LatLng(cell.lat.toDouble(), cell.lon.toDouble())];
  }
  final samples = route.samples;
  if (samples.isEmpty) return const [];
  return [
    for (var d = samples.first.distance; d < samples.last.distance; d += forecastStepM)
      _along(route, d),
    route.positions.last,
  ];
}

/// The forecasts of the grid cells a route crosses, kept in memory.
class ForecastCache {
  /// Gets one place's forecast with [fetch] (`GET /v1/forecast`).
  ForecastCache(this.fetch);

  final Future<ForecastAnswer> Function(LatLng place) fetch;

  /// weather-svc keeps a cell for 3 hours, one model update: fetching again every 3 picks the
  /// next one up soon enough.
  static const maxAge = Duration(hours: 3);

  /// One forecast per grid cell.
  List<ForecastAnswer> cells = const [];
  DateTime? _fetched;

  /// The cells of [places], fetched when none are kept, when they are older than [maxAge] at [now],
  /// or when [until] is past their last hour. Without signal the cells kept so far stay.
  Future<List<ForecastAnswer>> forPlaces(
    List<LatLng> places, {
    required DateTime now,
    required DateTime until,
  }) async {
    final fetched = _fetched;
    final fresh =
        fetched != null &&
        now.difference(fetched) < maxAge &&
        cells.isNotEmpty &&
        cells.every((cell) => cell.hours.isNotEmpty && !cell.hours.last.time.isBefore(until));
    if (fresh) return cells;
    final answers = await Future.wait([
      // A place outside the region has no forecast: the others still count
      for (final place in places)
        fetch(place).then<ForecastAnswer?>((answer) => answer, onError: (Object _) => null),
    ]);
    // A cell without hours (`unavailable`) is no forecast: the ones kept stay
    final found = answers.nonNulls.where((answer) => answer.hours.isNotEmpty).toList();
    if (found.isEmpty) return cells;
    final seen = <(num, num)>{};
    cells = [
      for (final cell in found)
        if (seen.add((cell.lon, cell.lat))) cell,
    ];
    _fetched = now;
    return cells;
  }
}

/// DIN 33466: the longer of the horizontal and vertical times plus half the shorter, hours.
double _dinHours(double metres, double up, double down) {
  final horizontal = metres / 4000;
  final vertical = up / 300 + down / 500;
  return math.max(horizontal, vertical) + math.min(horizontal, vertical) / 2;
}

/// Per profile sample from [from] on: metres and DIN hours from there, as weather-svc's
/// `timeline` (climbs under 3 m are noise; each stretch takes its share of its DIN effort).
List<({double metres, double hours})> routeTimeline(RouteView route, int from) {
  final stretches = <({double metres, double up, double down})>[];
  var reference = route.samples[from].ele;
  for (var i = from + 1; i < route.samples.length; i++) {
    final metres = metresBetween(route.positions[i - 1], route.positions[i]);
    final change = route.samples[i].ele - reference;
    if (change.abs() >= 3) reference = route.samples[i].ele;
    stretches.add((metres: metres, up: change >= 3 ? change : 0, down: change <= -3 ? -change : 0));
  }
  final effort = stretches.fold(0.0, (sum, s) => sum + _dinHours(s.metres, s.up, s.down));
  final whole = _dinHours(
    stretches.fold(0.0, (sum, s) => sum + s.metres),
    stretches.fold(0.0, (sum, s) => sum + s.up),
    stretches.fold(0.0, (sum, s) => sum + s.down),
  );
  final timeline = [(metres: 0.0, hours: 0.0)];
  var (metres, done) = (0.0, 0.0);
  for (final s in stretches) {
    metres += s.metres;
    done += _dinHours(s.metres, s.up, s.down);
    timeline.add((metres: metres, hours: effort > 0 ? whole * done / effort : 0.0));
  }
  return timeline;
}

/// The forecast hour of [cell] holding [time] (each hour's values cover the hour before its
/// `time`), as weather-svc's `hour_index`.
ForecastHour? _hourAt(ForecastAnswer cell, DateTime time) {
  final hours = cell.hours;
  if (hours.isEmpty) return null;
  final first = hours.first.time.subtract(const Duration(hours: 1));
  if (!time.isAfter(first)) return null;
  return hours.where((hour) => !hour.time.isBefore(time)).firstOrNull;
}

/// The rest of [route] from profile sample [from], setting off at [start] at the CAI pace, with
/// the forecasts of [cells]: the same answer weather-svc would give for those points (the route's
/// DIN time and length scaled to the share left), but computed on the phone. The alerts are
/// [first]'s, the server's answer when the panel opened.
RouteRainAnswer localRouteRain({
  required RouteView route,
  required int from,
  required DateTime start,
  required List<ForecastAnswer> cells,
  required RouteRainAnswer first,
}) {
  if (route.samples.length < 2 || cells.isEmpty) return first;
  final share = remainingShare(route, from);
  final timeline = routeTimeline(route, from);
  final lineM = timeline.last.metres;
  final dinH = timeline.last.hours;
  // As weather-svc with `length_m` and `walking_min`: distances and times scaled to the card's
  final totalM = route.lengthM * share;
  final stretch = lineM > 0 ? totalM / lineM : 1.0;
  final scale = dinH > 0 ? route.durationMin * share / 60 / dinH : 1.0;

  final wanted = [for (var d = 0.0; d < totalM; d += sampleStepM) d, totalM];
  final samples = <RouteSample>[];
  var beyond = false;
  var segment = 0;
  for (final distance in wanted) {
    while (segment + 2 < timeline.length && timeline[segment + 1].metres * stretch < distance) {
      segment++;
    }
    final (a, b) = (timeline[segment], timeline[segment + 1]);
    final span = (b.metres - a.metres) * stretch;
    final t = span > 0 ? ((distance - a.metres * stretch) / span).clamp(0.0, 1.0) : 0.0;
    final at = _between(route.positions[from + segment], route.positions[from + segment + 1], t);
    final hours = (a.hours + (b.hours - a.hours) * t) * scale;
    final arrival = start.toUtc().add(Duration(seconds: (hours * 3600).round()));
    final cell = cells.reduce(
      (x, y) => metresBetween(_cellPoint(x), at) <= metresBetween(_cellPoint(y), at) ? x : y,
    );
    final hour = _hourAt(cell, arrival);
    if (cell.hours.isNotEmpty && arrival.isAfter(cell.hours.last.time)) beyond = true;
    samples.add(
      RouteSample(
        distanceM: distance.round(),
        arrival: arrival,
        precipitationMm: hour?.precipitationMm,
        probabilityPct: hour?.probabilityPct,
        storm: hour?.storm ?? false,
      ),
    );
  }
  RouteMoment moment(RouteSample s) => RouteMoment(distanceM: s.distanceM, arrival: s.arrival);
  final rain = samples.where((s) => (s.probabilityPct ?? 0) >= likelyPct).firstOrNull;
  final storm = samples.where((s) => s.storm).firstOrNull;
  final stale = cells.any((cell) => cell.stale);
  final fetched = cells.map((cell) => cell.fetchedAt).nonNulls;
  return RouteRainAnswer(
    samples: samples,
    durationMin: (route.durationMin * share / 5).round() * 5,
    rainLikelyFrom: rain == null ? null : moment(rain),
    stormRiskFrom: storm == null ? null : moment(storm),
    beyondForecast: beyond,
    status: samples.every((s) => s.probabilityPct == null)
        ? ForecastStatus.unavailable
        : stale
        ? ForecastStatus.stale
        : ForecastStatus.ok,
    reason: beyond ? UnavailableReason.beyondHorizon : null,
    fetchedAt: fetched.isEmpty ? null : fetched.reduce((x, y) => x.isBefore(y) ? x : y),
    stale: stale,
    cells: first.cells,
    data: cells.first.data,
    alerts: first.alerts,
    alertsChecked: first.alertsChecked,
    alertsData: first.alertsData,
  );
}

LatLng _cellPoint(ForecastAnswer cell) => LatLng(cell.lat.toDouble(), cell.lon.toDouble());
