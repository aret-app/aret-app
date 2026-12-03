/// Turning API failures into something to show.
library;

import 'package:dio/dio.dart';

/// The problem+json `detail` of a failed call (RFC 9457), or a short reason.
String describeApiError(Object error, {bool italian = false}) {
  if (error is! DioException) {
    return italian ? 'Si è verificato un errore.' : 'Something went wrong.';
  }
  final data = error.response?.data;
  if (data is Map && data['detail'] is String) return data['detail'] as String;
  final status = error.response?.statusCode;
  if (status == 429) {
    return italian
        ? 'Troppe richieste. Attendi un momento e riprova.'
        : 'Too many requests: wait a moment and try again.';
  }
  if (status != null) {
    return italian
        ? 'Il server ha risposto con HTTP $status.'
        : 'The server answered HTTP $status.';
  }
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.sendTimeout =>
      italian ? 'Il server non ha risposto in tempo.' : 'The server took too long to answer.',
    _ => italian ? 'Impossibile raggiungere il server.' : 'Can\'t reach the server.',
  };
}
