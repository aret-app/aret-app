import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// A canned answer: status and JSON body.
typedef Canned = ({int status, Object body});

/// Answers requests by path from [routes]; remembers every request.
class FakeApi implements HttpClientAdapter {
  FakeApi(this.routes);

  final Map<String, Canned Function(RequestOptions request)> routes;
  final requests = <RequestOptions>[];

  /// A Dio pointed at the local stack that answers from [routes]. Answers are decoded on the test's
  /// isolate: Dio's background isolate for large ones never runs under the widget-test clock.
  Dio dio() => Dio(BaseOptions(baseUrl: 'http://127.0.0.1:8080'))
    ..httpClientAdapter = this
    ..transformer = FusedTransformer.sync();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final route = routes[options.uri.path];
    final canned = route == null
        ? (status: 404, body: {'title': 'Not Found', 'status': 404, 'type': 'about:blank'})
        : route(options);
    return ResponseBody.fromString(
      jsonEncode(canned.body),
      canned.status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The JSON body of a request (the generated client sends it encoded).
Map<String, Object?> jsonBody(RequestOptions request) {
  final data = request.data;
  return (data is String ? jsonDecode(data) : data) as Map<String, Object?>;
}

/// A fixture from `test/fixtures/` (real answers of the local stack, public OSM-derived data).
Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map<String, Object?>;

/// The `POST /v1/route/days` fixture (weather-svc's demo, for the tour fixture) moved by whole days
/// so that its first day is [today]'s date: its departures stay ahead whenever the tests run.
Map<String, Object?> daysFixture({DateTime? today}) {
  final answer = fixture('route_days_answer');
  final first = DateTime.parse('${((answer['days']! as List).first as Map)['date']}T00:00:00Z');
  final now = today ?? DateTime.now();
  final shift = DateTime.utc(now.year, now.month, now.day).difference(first);
  Object? move(Object? value) => switch (value) {
    final Map<String, Object?> map => {for (final e in map.entries) e.key: move(e.value)},
    final List<Object?> list => [for (final item in list) move(item)],
    final String text when RegExp(r'^\d{4}-\d{2}-\d{2}T').hasMatch(text) => DateTime.parse(
      text,
    ).add(shift).toUtc().toIso8601String(),
    final String text when RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) => DateTime.parse(
      '${text}T00:00:00Z',
    ).add(shift).toIso8601String().substring(0, 10),
    _ => value,
  };
  return move(answer)! as Map<String, Object?>;
}
