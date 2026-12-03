import 'dart:convert';
import 'dart:typed_data';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/api_errors.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/language.dart';
import 'package:aret/app/providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Locale;
import 'package:shared_preferences/shared_preferences.dart';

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
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('requests the selected language without recreating the API client', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await SharedPreferences.getInstance();
    binding.platformDispatcher.localesTestValue = const [Locale('it', 'IT')];
    addTearDown(binding.platformDispatcher.clearLocalesTestValue);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(storage),
        appConfigProvider.overrideWithValue(
          const AppConfig(flavor: Flavor.prod, apiBaseUrl: 'https://example.test'),
        ),
      ],
    );
    addTearDown(container.dispose);
    final dio = container.read(dioProvider);
    final adapter = FakeAdapter(200, {});
    dio.httpClientAdapter = adapter;
    await dio.get<Object?>('/api/places/v1/places');
    expect(adapter.last!.headers['Accept-Language'], 'it');
    await container.read(languageProvider.notifier).select('en');
    await dio.get<Object?>('/api/places/v1/places');
    expect(adapter.last!.headers['Accept-Language'], 'en');
    expect(container.read(dioProvider), same(dio));
  });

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

    final failure = error!;
    expect(describeApiError(failure), 'q must be 2 to 100 characters');
    expect(
      describeApiError(failure, italian: true),
      'Inserisci da 2 a 100 caratteri per la ricerca.',
    );
  });
}
