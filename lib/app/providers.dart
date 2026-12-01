/// App-wide providers: configuration, settings storage and the API client.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/generated/aret_api.dart';
import 'config.dart';

/// The build configuration.
final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment());

/// Settings storage; overridden in `main` with the loaded instance.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('override sharedPreferencesProvider in main'),
);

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

/// The HTTP client, pointed at the backend's gateway.
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: ref.watch(apiBaseUrlProvider),
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

/// The Aret API, generated from the backend's OpenAPI contract.
final aretApiProvider = Provider<AretApi>((ref) => AretApi(ref.watch(dioProvider)));
