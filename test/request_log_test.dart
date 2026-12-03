import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/request_log.dart';
import 'package:aret/features/me/request_log_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

void main() {
  late ProviderContainer container;
  late Dio dio;
  List<LoggedRequest> log() => container.read(requestLogProvider);

  setUp(() {
    container = ProviderContainer();
    dio = FakeApi({
      '/api/places/v1/search': (_) => (status: 200, body: <Object>[]),
      '/kratos/self-service/login/api': (_) => (status: 400, body: {'error': 'bad'}),
    }).dio()..interceptors.add(requestLogInterceptor(container.read(requestLogProvider.notifier)));
  });
  tearDown(() => container.dispose());

  test('records method, address, answer and time; newest first', () async {
    await dio.get<Object?>('/api/places/v1/search', queryParameters: {'q': 'pania'});
    await dio
        .get<Object?>('/api/missing')
        .catchError((_) => Response<Object?>(requestOptions: RequestOptions()));
    final [missing, search] = log();
    expect(
      (search.method, search.address, search.status),
      ('GET', '/api/places/v1/search?q=pania', 200),
    );
    expect(search.ok, isTrue);
    expect(search.took.isNegative, isFalse);
    expect((missing.address, missing.status, missing.ok), ('/api/missing', 404, false));
  });

  test('only dev builds log, even when both builds set a language header', () async {
    SharedPreferences.setMockInitialValues({'ui.language': 'it'});
    final preferences = await SharedPreferences.getInstance();

    Future<List<LoggedRequest>> loggedCalls(Flavor flavor) async {
      final app = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            AppConfig(flavor: flavor, apiBaseUrl: 'http://127.0.0.1:8080'),
          ),
          sharedPreferencesProvider.overrideWithValue(preferences),
        ],
      );
      addTearDown(app.dispose);
      final client = app.read(dioProvider);
      client.httpClientAdapter = FakeApi({
        '/api/places/v1/places': (request) {
          expect(request.headers['Accept-Language'], 'it');
          return (status: 200, body: <Object>[]);
        },
      });
      await client.get<Object?>('/api/places/v1/places');
      return app.read(requestLogProvider);
    }

    expect(await loggedCalls(Flavor.dev), hasLength(1));
    expect(await loggedCalls(Flavor.prod), isEmpty);
  });

  test('never shows secrets: tokens and codes in the address are hidden', () {
    expect(
      loggedAddress(Uri.parse('http://x/kratos/self-service/logout?token=abc&flow=1')),
      '/kratos/self-service/logout?token=…&flow=1',
    );
    expect(loggedAddress(Uri.parse('http://x/a?code=123456')), '/a?code=…');
    expect(loggedAddress(Uri.parse('http://x/api/weather/v1/radar')), '/api/weather/v1/radar');
  });

  test('no answer: the reason instead of a status', () async {
    final offline = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))
      ..httpClientAdapter = _Unreachable()
      ..interceptors.add(requestLogInterceptor(container.read(requestLogProvider.notifier)));
    await offline
        .get<Object?>('/api/identity/health')
        .catchError((_) => Response<Object?>(requestOptions: RequestOptions()));
    expect(log().single.status, isNull);
    expect(log().single.error, isNotEmpty);
    expect(log().single.ok, isFalse);
  });

  test('keeps the latest ${RequestLog.size}; clear empties it', () {
    final notifier = container.read(requestLogProvider.notifier);
    for (var i = 0; i < RequestLog.size + 5; i++) {
      notifier.add(
        LoggedRequest(
          at: DateTime(2026),
          method: 'GET',
          address: '/$i',
          status: 200,
          took: Duration.zero,
        ),
      );
    }
    expect(log(), hasLength(RequestLog.size));
    expect(log().first.address, '/${RequestLog.size + 4}');
    notifier.clear();
    expect(log(), isEmpty);
  });

  testWidgets('the developer tools list the calls and clear them', (tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: RequestLogView())),
      ),
    );
    expect(find.text('No calls yet.'), findsOneWidget);
    container
        .read(requestLogProvider.notifier)
        .add(
          LoggedRequest(
            at: DateTime(2026, 12, 1, 9, 5, 7),
            method: 'POST',
            address: '/kratos/self-service/login?flow=1',
            status: 400,
            took: const Duration(milliseconds: 42),
          ),
        );
    await tester.pump();
    expect(
      find.text('09:05:07  POST /kratos/self-service/login?flow=1 → 400 · 42 ms'),
      findsOneWidget,
    );
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(find.text('No calls yet.'), findsOneWidget);
  });
}

class _Unreachable implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => throw DioException.connectionError(requestOptions: options, reason: 'connection refused');

  @override
  void close({bool force = false}) {}
}
