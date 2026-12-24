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

/// A departure the comparison may use: current data for every sample, sane numbers.
bool _usable(RouteDeparture d) {
  final pct = d.maxProbabilityPct, mm = d.maxPrecipitationMm;
  return d.status == ForecastStatus.ok &&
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
  if (route.shape != 'one way' &&
      route.positions.isNotEmpty &&
      route.positions.first != route.positions.last) {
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

/// Compares [day]'s departures of [answer] at [now]: each departure from five minutes ahead with
/// the next one [delayMargin] later; the least exposed of those without likely rain, storm risk or
/// alerts, by peak chance, then rain, then the earliest. Any missing, outdated or demo data, or
/// alerts not yet known, gives [Outlook.incomplete]: never a reassuring result.
Comparison compareDay(RouteView route, RouteDaysAnswer answer, RouteDay day, DateTime now) {
  final earliest = now.add(const Duration(minutes: 5));
  final starts = day.departures.where((d) => d.start.isAfter(earliest)).toList();
  if (starts.length < 2) return const Comparison(Outlook.tooLate);
  final alerts = day.alerts;
  Comparison missing() => Comparison(Outlook.incomplete, alerts: alerts);
  if (!_routeUsable(route) ||
      answer.stale ||
      answer.status != ForecastStatus.ok ||
      _demo(answer.data) ||
      _demo(answer.alertsData) ||
      !day.alertsChecked ||
      answer.durationMin != (route.durationMin / 5).round() * 5 ||
      starts.any((d) => !_usable(d))) {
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
      storms: pair.any((d) => d.stormRiskFrom != null),
      rain: peak >= likelyPct || pair.any((d) => d.rainLikelyFrom != null),
    ));
  }
  if (candidates.length < 2) return missing();
  final eligible = candidates.where((c) => !c.rain && !c.storms && alerts.isEmpty).toList()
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
