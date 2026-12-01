/// Dev builds: a log of the app's calls to the backend (method, address, answer, time), shown in
/// the developer tools. Never headers or bodies: they carry the session and the hiker's data.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One call and its answer.
class LoggedRequest {
  const LoggedRequest({
    required this.at,
    required this.method,
    required this.address,
    required this.took,
    this.status,
    this.error,
  });

  /// When it was sent.
  final DateTime at;
  final String method;

  /// Path and query, with secrets hidden ([loggedAddress]).
  final String address;

  /// The HTTP status, or null when no answer came.
  final int? status;

  /// Why no answer came (timeout, no connection…).
  final String? error;

  /// From sending to the answer.
  final Duration took;

  /// A 2xx or 3xx answer.
  bool get ok => status != null && status! < 400;
}

/// Query values never shown: Kratos's logout token, emailed codes, session tokens.
const _secretKeys = {'token', 'code', 'session_token', 'password'};

/// [uri]'s path and query for the log, with secret values replaced by `…`.
String loggedAddress(Uri uri) {
  if (uri.queryParameters.isEmpty) return uri.path;
  final query = [
    for (final MapEntry(:key, :value) in uri.queryParameters.entries)
      '$key=${_secretKeys.contains(key) ? '…' : value}',
  ].join('&');
  return '${uri.path}?$query';
}

/// The log, newest first, at most [RequestLog.size] calls.
final requestLogProvider = NotifierProvider<RequestLog, List<LoggedRequest>>(RequestLog.new);

/// Keeps the latest calls.
class RequestLog extends Notifier<List<LoggedRequest>> {
  /// Calls kept; older ones are dropped.
  static const size = 200;

  @override
  List<LoggedRequest> build() => const [];

  /// Adds [request] at the top.
  void add(LoggedRequest request) => state = [request, ...state.take(size - 1)];

  /// Empties the log.
  void clear() => state = const [];
}

/// Records every call made with the Dio it is added to into [log].
Interceptor requestLogInterceptor(RequestLog log) {
  const startKey = 'aret.requestLog.start';
  void record(RequestOptions options, {int? status, String? error}) {
    final start = options.extra[startKey] as DateTime? ?? DateTime.now();
    log.add(
      LoggedRequest(
        at: start,
        method: options.method,
        address: loggedAddress(options.uri),
        status: status,
        error: error,
        took: DateTime.now().difference(start),
      ),
    );
  }

  return InterceptorsWrapper(
    onRequest: (options, handler) {
      options.extra[startKey] = DateTime.now();
      handler.next(options);
    },
    onResponse: (response, handler) {
      record(response.requestOptions, status: response.statusCode);
      handler.next(response);
    },
    onError: (error, handler) {
      final status = error.response?.statusCode;
      record(
        error.requestOptions,
        status: status,
        error: status == null ? (error.message ?? error.type.name) : null,
      );
      handler.next(error);
    },
  );
}
