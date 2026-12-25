/// Network session for the five-day forecast.
library;

import 'package:dio/dio.dart';

import '../../api/generated/aret_api.dart';
import '../route/route_view.dart';
import 'route_rain.dart';

export 'hike_exposure.dart';
export 'weather_policy.dart';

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
