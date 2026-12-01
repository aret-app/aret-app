import 'dart:convert';
import 'dart:typed_data';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/api_errors.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers every request with [status] and [body], remembering the last request.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.status, this.body);

  final int status;
  final Object body;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('the generated client calls the gateway path and reads the answer', () async {
    final adapter = FakeAdapter(200, {
      'places': [
        {
          'id': 'node/3140315349',
          'kind': 'peak',
          'type': 'peak',
          'name': 'Pania della Croce',
          'ele': 1859,
          'position': [10.324105, 44.034456],
          'score': 1.8,
        },
      ],
      'data': {'attribution': '© OpenStreetMap contributors', 'license': 'ODbL-1.0'},
    });
    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:8080'))..httpClientAdapter = adapter;

    final answer = await AretApi(dio).places.searchPlaces(q: 'pania', limit: 8);

    expect(
      adapter.last!.uri.toString(),
      'http://127.0.0.1:8080/api/places/v1/places?q=pania&limit=8',
    );
    expect(answer.places.single.name, 'Pania della Croce');
    expect(answer.places.single.position, [10.324105, 44.034456]);
    expect(answer.data.license, 'ODbL-1.0');
  });

  test('shows the problem detail of a failed call', () async {
    final adapter = FakeAdapter(400, {
      'type': 'about:blank',
      'title': 'Bad Request',
      'status': 400,
      'detail': 'q must be 2 to 100 characters',
    });
    final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:8080'))..httpClientAdapter = adapter;

    final error = await AretApi(dio).places
        .searchPlaces(q: 'p')
        .then<Object?>((_) => null, onError: (Object e) => e);

    expect(describeApiError(error!), 'q must be 2 to 100 characters');
  });
}
