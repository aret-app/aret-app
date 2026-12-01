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

  /// A Dio pointed at the local stack that answers from [routes].
  Dio dio() => Dio(BaseOptions(baseUrl: 'http://127.0.0.1:8080'))..httpClientAdapter = this;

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
