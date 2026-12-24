/// The departure comparison ("Fascia meno esposta") for a chosen day, from one
/// `POST /v1/route/days` answer: no interpolation, and no reuse of the walking forecast.
library;

import 'dart:math';

import 'package:dio/dio.dart';

import '../../api/generated/aret_api.dart';
import '../route/route_view.dart';
import 'route_rain.dart';

/// Each departure is checked together with the next one, this much later: a late start must not
/// turn a quiet window into a wet one.
const delayMargin = Duration(minutes: 30);

/// Why a comparison can or cannot suggest a departure.
enum Outlook { tooLate, incomplete, adverse, compared }

/// Peaks over a departure and its delayed twin.
typedef Departure = ({DateTime start, num probability, num mm, bool storms, bool rain});

/// An advisory about exposure to precipitation, never about safety.
class Comparison {
  const Comparison(
    this.outlook, {
    this.best,
    this.alerts = const [],
    this.count = 0,
    this.storms = false,
    this.rain = false,
  });
  final Outlook outlook;
  final Departure? best;
  final List<RouteAlert> alerts;
  final int count;
  final bool storms, rain;
}

bool _demo(Credit credit) => credit.attribution.startsWith('DEMO');

/// Identifies missing precipitation or storm data at a named passage, even if the
/// server marked the aggregate as covered.
PlaceKind? missingPassage(RouteDeparture d) {
  for (final kind in [PlaceKind.start, PlaceKind.highPoint, PlaceKind.end]) {
    final p = d.places.where((p) => p.place == kind).firstOrNull;
    if (p == null ||
        p.arrival.isBefore(d.start) ||
        p.arrival.isAfter(d.end) ||
        (kind == PlaceKind.start && !p.arrival.isAtSameMomentAs(d.start)) ||
        (kind == PlaceKind.end && !p.arrival.isAtSameMomentAs(d.end)) ||
        p.weatherCode == null ||
        p.probabilityPct == null ||
        p.probabilityPct! < 0 ||
        p.probabilityPct! > 100 ||
        p.precipitationMm == null ||
        p.precipitationMm! < 0) {
      return kind;
    }
  }
  return null;
}

/// A departure the comparison may use: current data for every sample, sane numbers.
bool _usable(RouteDeparture d, RouteDaysAnswer answer, RouteView route) {
  final pct = d.maxProbabilityPct, mm = d.maxPrecipitationMm;
  final end = d.places.where((p) => p.place == PlaceKind.end).firstOrNull;
  return end != null &&
      (end.distanceM - route.lengthM).abs() <= 1 &&
      d.end.difference(d.start) == Duration(minutes: answer.durationMin) &&
      missingPassage(d) == null &&
      answer.forecastUntil != null &&
      d.end.isBefore(answer.forecastUntil!) &&
      d.status == ForecastStatus.ok &&
      d.covered &&
      pct != null &&
      pct.isFinite &&
      pct >= 0 &&
      pct <= 100 &&
      mm != null &&
      mm.isFinite &&
      mm >= 0;
}

/// Whether [route] itself can be compared: a profile that matches the card, and a loop that
/// really returns.
bool _routeUsable(RouteView route) {
  if (route.shape == 'one way') return false;
  if (route.positions.isNotEmpty && route.positions.first != route.positions.last) {
    return false;
  }
  if (route.durationMin <= 0 ||
      route.lengthM <= 0 ||
      route.samples.length < 2 ||
      route.positions.length != route.samples.length ||
      route.samples.first.distance != 0 ||
      (route.samples.last.distance - route.lengthM).abs() > 1) {
    return false;
  }
  for (var i = 1; i < route.samples.length; i++) {
    if (route.samples[i].distance <= route.samples[i - 1].distance) return false;
  }
  return true;
}

/// The bulletin uses Italian civil days, even on devices in another time zone.
/// EU summer time runs from the last Sunday in March to the last Sunday in October at 01 UTC.
String italianDate(DateTime instant) {
  final utc = instant.toUtc();
  DateTime transition(int month) {
    final last = DateTime.utc(utc.year, month + 1, 0, 1);
    return last.subtract(Duration(days: last.weekday % 7));
  }

  final summer = !utc.isBefore(transition(3)) && utc.isBefore(transition(10));
  return utc.add(Duration(hours: summer ? 2 : 1)).toIso8601String().substring(0, 10);
}

/// A page can remain open beyond the lifetime of the forecast.
bool outdated(RouteDaysAnswer answer, DateTime now) =>
    answer.stale ||
    answer.status == ForecastStatus.stale ||
    (answer.fetchedAt != null && now.difference(answer.fetchedAt!) > ForecastCache.maxAge);

/// Compares [day]'s departures of [answer] at [now]: each departure from five minutes ahead with
/// the next one [delayMargin] later; the least exposed of those without likely rain, storm risk or
/// alerts, by peak chance, then rain, then the earliest. Any missing, outdated or demo data, or
/// alerts not yet known, gives [Outlook.incomplete]: never a reassuring result.
Comparison compareDay(RouteView route, RouteDaysAnswer answer, RouteDay day, DateTime now) {
  final earliest = now.add(const Duration(minutes: 5));
  final starts = day.departures.where((d) => d.start.isAfter(earliest)).toList();
  final alerts = day.alerts;
  if (alerts.isNotEmpty) return Comparison(Outlook.adverse, alerts: alerts);
  if (starts.length < 2) return const Comparison(Outlook.tooLate);
  Comparison missing() => Comparison(Outlook.incomplete, alerts: alerts);
  if (!_routeUsable(route) ||
      outdated(answer, now) ||
      answer.fetchedAt == null ||
      starts.any((d) => italianDate(d.end) != day.date) ||
      answer.status != ForecastStatus.ok ||
      _demo(answer.data) ||
      _demo(answer.alertsData) ||
      !day.alertsChecked ||
      answer.durationMin != (route.durationMin / 5).round() * 5 ||
      starts.any((d) => !_usable(d, answer, route))) {
    return missing();
  }
  final candidates = <Departure>[];
  for (var i = 0; i < starts.length - 1; i++) {
    final pair = [starts[i], starts[i + 1]];
    if (pair[1].start.difference(pair[0].start) != delayMargin) return missing();
    final peak = pair.map((d) => d.maxProbabilityPct!).reduce(max);
    candidates.add((
      start: pair[0].start.toLocal(),
      probability: peak,
      mm: pair.map((d) => d.maxPrecipitationMm!).reduce(max),
      storms: pair.any(
        (d) =>
            d.stormRiskFrom != null ||
            d.places.any(
              (p) => p.storm || p.weatherCode == 95 || p.weatherCode == 96 || p.weatherCode == 99,
            ),
      ),
      rain: peak >= likelyPct || pair.any((d) => d.rainLikelyFrom != null),
    ));
  }
  if (candidates.length < 2) return missing();
  final eligible = candidates.where((c) => !c.rain && !c.storms).toList()
    ..sort((a, b) {
      final chance = a.probability.compareTo(b.probability);
      if (chance != 0) return chance;
      final amount = a.mm.compareTo(b.mm);
      return amount != 0 ? amount : a.start.compareTo(b.start);
    });
  return Comparison(
    eligible.isEmpty ? Outlook.adverse : Outlook.compared,
    best: eligible.firstOrNull,
    count: candidates.length,
    alerts: alerts,
    storms: candidates.any((c) => c.storms),
    rain: candidates.any((c) => c.rain),
  );
}

/// The departures of the next days for one route: one request, reused for five minutes, cancelled
/// when the page closes before it answers.
class PlanningSession {
  PlanningSession(this.route, this.fetch, {this.now = DateTime.now});
  final RouteView route;
  final DateTime Function() now;
  final Future<RouteDaysAnswer> Function(RouteDaysRequest, CancelToken) fetch;
  CancelToken _token = CancelToken();
  Future<RouteDaysAnswer>? _pending;
  DateTime? _expires;
  bool _running = false;

  /// The answer: the one asked within the last five minutes, or a new request. A failed one is
  /// asked again.
  Future<RouteDaysAnswer> load() {
    final time = now();
    final pending = _pending;
    if (pending != null && (_running || time.isBefore(_expires!))) return pending;
    _expires = time.add(const Duration(minutes: 5));
    _running = true;
    final token = _token;
    final request = fetch(daysRequest(route), token).whenComplete(() {
      if (token == _token) _running = false;
    });
    _pending = request;
    request.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_pending, request)) _pending = null;
      },
    );
    return request;
  }

  /// Leaving the page cancels only a request still running; an answer stays.
  void dismiss() {
    if (!_running) return;
    _token.cancel();
    _pending = null;
    _token = CancelToken();
    _running = false;
  }

  /// Stops the request for good.
  void cancel() => _token.cancel();
}
