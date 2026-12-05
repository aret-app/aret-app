/// App-wide providers: configuration, settings storage and the API client.
library;

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/generated/aret_api.dart';
import '../features/account/account.dart';
import 'config.dart';
import 'language.dart';
import 'request_log.dart';
import 'settings_store.dart';

export 'settings_store.dart' show sharedPreferencesProvider;

/// The build configuration.
final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment());

/// The backend address in use: the build's, or in dev builds the one set in the app.
final apiBaseUrlProvider = NotifierProvider<ApiBaseUrl, String>(ApiBaseUrl.new);

/// Holds the backend address; dev builds may change it (e.g. to the beta server).
class ApiBaseUrl extends Notifier<String> {
  static const _key = 'dev.apiBaseUrl';

  @override
  String build() {
    final config = ref.watch(appConfigProvider);
    if (!config.isDev) return config.apiBaseUrl;
    return ref.watch(sharedPreferencesProvider).getString(_key) ?? config.apiBaseUrl;
  }

  /// Uses [address] from now on (dev builds only); false if it isn't an http(s) URL.
  Future<bool> set(String address) async {
    final config = ref.read(appConfigProvider);
    final normalised = normaliseBaseUrl(address);
    if (!config.isDev || normalised == null) return false;
    await ref.read(sharedPreferencesProvider).setString(_key, normalised);
    state = normalised;
    return true;
  }

  /// Back to the build's address.
  Future<void> reset() async {
    await ref.read(sharedPreferencesProvider).remove(_key);
    state = ref.read(appConfigProvider).apiBaseUrl;
  }
}

/// The HTTP client, pointed at the backend's gateway. Dev builds log its calls
/// ([requestLogProvider]).
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: ref.watch(apiBaseUrlProvider),
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final language =
            ref.read(languageProvider) ??
            resolveLanguage(
              WidgetsBinding.instance.platformDispatcher.locales,
              aretLocales,
            ).languageCode;
        options.headers.putIfAbsent('Accept-Language', () => language);
        handler.next(options);
      },
    ),
  );
  if (ref.watch(appConfigProvider).isDev) {
    dio.interceptors.add(requestLogInterceptor(ref.read(requestLogProvider.notifier)));
  }
  ref.onDispose(dio.close);
  return dio;
});

/// Whether a call to [path] needs the hiker's login: every API call except the health checks
/// (Aret needs an account).
bool needsLogin(String path) => path.startsWith('/api/') && !path.endsWith('/health');

/// The Aret API, generated from the backend's OpenAPI contract. Calls that need a login carry
/// the session JWT (10 minutes, renewed by the account).
final aretApiProvider = Provider<AretApi>((ref) {
  final dio = ref.watch(dioProvider);
  final login = InterceptorsWrapper(
    onRequest: (options, handler) async {
      if (needsLogin(options.path) && !options.headers.containsKey('Authorization')) {
        final token = await ref.read(accountProvider.notifier).jwt();
        if (token != null) options.headers['Authorization'] = 'Bearer $token';
      }
      handler.next(options);
    },
  );
  dio.interceptors.add(login);
  ref.onDispose(() => dio.interceptors.remove(login));
  return AretApi(dio);
});
