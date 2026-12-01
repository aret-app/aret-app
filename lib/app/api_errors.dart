/// Turning API failures into something to show.
library;

import 'package:dio/dio.dart';

/// The problem+json `detail` of a failed call (RFC 9457), or a short reason.
String describeApiError(Object error) {
  if (error is! DioException) return 'Something went wrong.';
  final data = error.response?.data;
  if (data is Map && data['detail'] is String) return data['detail'] as String;
  final status = error.response?.statusCode;
  if (status == 429) return 'Too many requests: wait a moment and try again.';
  if (status != null) return 'The server answered HTTP $status.';
  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.sendTimeout => 'The server took too long to answer.',
    _ => 'Can\'t reach the server.',
  };
}
