/// Today's route comparison. No interpolation or reuse of the walking forecast.
library;

import 'dart:math';

import 'package:dio/dio.dart';

import '../../api/generated/aret_api.dart';
import '../route/route_view.dart';
import 'route_rain.dart';

/// Test the entire route again this much later, including its final point.
const delayMargin = Duration(minutes: 30);

/// Why a comparison can or cannot suggest a departure.
enum Outlook { tooLate, incomplete, adverse, compared }

/// Peaks over all samples of the scheduled and delayed walks.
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

/// Whole half hours, from at least five minutes ahead. The final start is a probe only.
List<DateTime> probes(DateTime now, int minutes) {
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final earliest = now.add(const Duration(minutes: 5));
  var time = DateTime.fromMillisecondsSinceEpoch(
    ((earliest.millisecondsSinceEpoch + delayMargin.inMilliseconds - 1) ~/
            delayMargin.inMilliseconds) *
        delayMargin.inMilliseconds,
  );
  final starts = <DateTime>[];
  while (starts.length < 5 && time.add(Duration(minutes: minutes)).isBefore(midnight)) {
    starts.add(time);
    time = time.add(delayMargin);
  }
  return starts;
}

bool _covers(RouteRainAnswer a, DateTime start, RouteView route, DateTime run) {
  final s = a.samples;
  if (a.stale ||
      a.beyondForecast ||
      !a.alertsChecked ||
      a.fetchedAt != run ||
      a.data.attribution.startsWith('DEMO') ||
      a.alertsData.attribution.startsWith('DEMO') ||
      s.length < 2 ||
      s.first.arrival != start.toUtc() ||
      a.durationMin != (route.durationMin / 5).round() * 5 ||
      s.last.arrival.difference(start.add(Duration(minutes: route.durationMin))).abs() >
          const Duration(seconds: 1) ||
      s.length != (route.lengthM / sampleStepM).ceil() + 1) {
    return false;
  }
  for (final (i, p) in s.indexed) {
    final pct = p.probabilityPct, mm = p.precipitationMm;
    if (p.distanceM != min(i * sampleStepM, route.lengthM).round() ||
        (i > 0 && p.arrival.isBefore(s[i - 1].arrival)) ||
        pct == null ||
        !pct.isFinite ||
        pct < 0 ||
        pct > 100 ||
        mm == null ||
        !mm.isFinite ||
        mm < 0) {
      return false;
    }
  }
  return true;
}

/// One session per route and forecast run. Serial transport, shared in-flight
/// computation, short-lived cache and cancellation on dismissal or run change.
class ExposureSession {
  ExposureSession(this.route, this.run, this.fetch, {this.now = DateTime.now});
  final RouteView route;
  final DateTime run;
  final DateTime Function() now;
  final Future<RouteRainAnswer> Function(RouteRainRequest, CancelToken) fetch;
  CancelToken _token = CancelToken();
  bool _running = false;

  /// Dismissal cancels only outstanding requests. Completed results stay cached.
  void dismiss() {
    if (!_running) return;
    _token.cancel();
    _pending = null;
    _token = CancelToken();
    _running = false;
  }

  Future<Comparison>? _pending;
  DateTime? _expires;

  /// Stop queued and in-flight work.
  void cancel() => _token.cancel();

  /// Opening the same page again within five minutes reuses this comparison.
  Future<Comparison> compare() {
    final time = now().toLocal();
    if (_pending != null && (_running || time.isBefore(_expires!))) return _pending!;
    _expires = time.add(const Duration(minutes: 5));
    _running = true;
    final token = _token;
    return _pending = _compare(time, token).whenComplete(() {
      if (token == _token) _running = false;
    });
  }

  Future<Comparison> _compare(DateTime time, CancelToken token) async {
    final starts = probes(time, route.durationMin);
    if (starts.length < 2) return const Comparison(Outlook.tooLate);
    if (route.shape != 'one way' &&
        route.positions.isNotEmpty &&
        route.positions.first != route.positions.last) {
      return const Comparison(Outlook.incomplete);
    }
    if (route.durationMin <= 0 ||
        route.lengthM <= 0 ||
        route.samples.length < 2 ||
        route.positions.length != route.samples.length ||
        route.samples.first.distance != 0 ||
        (route.samples.last.distance - route.lengthM).abs() > 1 ||
        run.isAfter(time) ||
        time.difference(run) > const Duration(hours: 12)) {
      return const Comparison(Outlook.incomplete);
    }
    for (var i = 1; i < route.samples.length; i++) {
      if (route.samples[i].distance <= route.samples[i - 1].distance) {
        return const Comparison(Outlook.incomplete);
      }
    }
    final answers = <RouteRainAnswer>[];
    final alerts = <String, RouteAlert>{};
    Comparison missing() => Comparison(Outlook.incomplete, alerts: alerts.values.toList());
    for (final start in starts) {
      if (token.isCancelled) return missing();
      try {
        final a = await fetch(rainRequest(route, start), token);
        if (token.isCancelled ||
            a.data.attribution.startsWith('DEMO') ||
            a.alertsData.attribution.startsWith('DEMO')) {
          return missing();
        }
        for (final alert in a.alerts) {
          alerts[alert.toJson().toString()] = alert;
        }
        if (!_covers(a, start, route, run)) return missing();
        answers.add(a);
      } on TypeError {
        // A malformed payload can fail the generated required-field casts.
        return missing();
      } on Exception {
        return missing();
      }
    }
    if (answers.length < 3 || !starts.first.isAfter(now())) return missing();
    final candidates = <Departure>[];
    for (var i = 0; i < answers.length - 1; i++) {
      final pair = answers.skip(i).take(2);
      final samples = pair.expand((a) => a.samples);
      final peak = samples.map((s) => s.probabilityPct!).reduce(max);
      candidates.add((
        start: starts[i],
        probability: peak,
        mm: samples.map((s) => s.precipitationMm!).reduce(max),
        storms: pair.any((a) => a.stormRiskFrom != null) || samples.any((s) => s.storm),
        rain: peak >= likelyPct || pair.any((a) => a.rainLikelyFrom != null),
      ));
    }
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
      alerts: alerts.values.toList(),
      storms: candidates.any((c) => c.storms),
      rain: candidates.any((c) => c.rain),
    );
  }
}
