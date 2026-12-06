/// The account: signing up, verifying the email, logging in and out, recovery, changing the
/// username or password, and deleting the account (ADR-0008, ADR-0020, ADR-0021).
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../app/providers.dart';
import 'kratos.dart';

/// Where a native session token is kept between launches (phones: Keychain / Keystore), with the
/// last known account, so the app opens without signal.
abstract class SessionStore {
  Future<String?> read();
  Future<void> write(String token);

  /// The last known account ([KratosSession.toJson], as JSON).
  Future<String?> readAccount();
  Future<void> writeAccount(String json);

  /// Forgets the token and the account.
  Future<void> delete();
}

/// The platform's secure storage.
class SecureSessionStore implements SessionStore {
  static const _token = 'kratos.sessionToken';
  static const _account = 'kratos.account';
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: _token);

  @override
  Future<void> write(String token) => _storage.write(key: _token, value: token);

  @override
  Future<String?> readAccount() => _storage.read(key: _account);

  @override
  Future<void> writeAccount(String json) => _storage.write(key: _account, value: json);

  @override
  Future<void> delete() async {
    await _storage.delete(key: _token);
    await _storage.delete(key: _account);
  }
}

/// Where session tokens are kept (overridden in tests).
final sessionStoreProvider = Provider<SessionStore>((ref) => SecureSessionStore());

/// Kratos: browser flows on the web, native flows elsewhere.
final kratosProvider = Provider<KratosClient>(
  (ref) => KratosClient(ref.watch(dioProvider), browser: kIsWeb),
);

/// A privileged action (changing the password, deleting the account) needs the password again:
/// the last one was entered more than 15 minutes ago.
class NeedsFreshLogin implements Exception {
  const NeedsFreshLogin();
}

/// The signed-in account, or null.
final accountProvider = AsyncNotifierProvider<AccountController, KratosSession?>(
  AccountController.new,
);

/// Everything an account can do.
class AccountController extends AsyncNotifier<KratosSession?> {
  KratosClient get _kratos => ref.read(kratosProvider);
  SessionStore get _store => ref.read(sessionStoreProvider);

  String? _jwt;
  DateTime? _jwtExpires;

  /// The verification flow that has the latest emailed code.
  String? verificationFlowId;

  @override
  Future<KratosSession?> build() async {
    _jwt = null; // a rebuild means another server (dev builds): its JWT isn't for this one
    final kratos = ref.watch(kratosProvider);
    if (kratos.browser) return kratos.whoami();
    kratos.sessionToken ??= await _store.read();
    try {
      final session = await kratos.whoami();
      if (session == null) {
        // Kratos says the session is over (expired, logged out elsewhere, password changed)
        kratos.sessionToken = null;
        await _store.delete();
      } else {
        await _store.writeAccount(jsonEncode(session.toJson()));
      }
      return session;
    } on DioException {
      // No signal (or the server is down): still signed in as far as we know. The app works with
      // what it has; the next call that reaches Kratos checks the session again.
      final saved = kratos.sessionToken == null ? null : await _store.readAccount();
      if (saved == null) rethrow;
      return KratosSession.fromJson(jsonDecode(saved) as Map<String, Object?>);
    }
  }

  Future<void> _signedIn() async {
    final token = _kratos.sessionToken;
    if (!_kratos.browser && token != null) await _store.write(token);
    _jwt = null;
    await _show(await _kratos.whoami());
  }

  /// Shows [session] (and remembers it for starts without signal), or signs out when Kratos said
  /// there is none.
  Future<void> _show(KratosSession? session) async {
    if (session == null) return _sessionEnded();
    if (!_kratos.browser) await _store.writeAccount(jsonEncode(session.toJson()));
    state = AsyncData(session);
  }

  /// Kratos said the session is over: forget it here too, and the router shows the login page.
  Future<void> _sessionEnded() async {
    _kratos.sessionToken = null;
    await _store.delete();
    _jwt = null;
    verificationFlowId = null;
    state = const AsyncData(null);
  }

  /// Creates an account and signs in; Kratos emails a verification code.
  Future<KratosResult> register({
    required String email,
    required String username,
    required String password,
  }) async {
    final flow = await _kratos.start('registration');
    final result = await _kratos.submit(flow, {
      'method': 'password',
      // Usernames are lowercase (ADR-0021): fold what was typed rather than refuse it
      'traits': {'email': email.trim(), 'username': username.trim().toLowerCase()},
      'password': password,
    });
    if (result.ok) {
      verificationFlowId = result.continueWith('show_verification_ui');
      await _signedIn();
    }
    return result;
  }

  /// Logs in with email or username. With [refresh], checks the password again for the current
  /// session (updating its login time) without logging out.
  Future<KratosResult> login(String identifier, String password, {bool refresh = false}) async {
    final flow = await _kratos.start('login', query: {if (refresh) 'refresh': 'true'});
    final result = await _kratos.submit(flow, {
      'method': 'password',
      'identifier': identifier.trim().toLowerCase(),
      'password': password,
    });
    if (result.ok) await _signedIn();
    return result;
  }

  /// Logs out on this device, also offline (the server's session then just expires).
  Future<void> logout() async {
    try {
      await _kratos.logout();
    } on DioException {
      _kratos.sessionToken = null;
    }
    await _store.delete();
    _jwt = null;
    verificationFlowId = null;
    state = const AsyncData(null);
  }

  /// Emails a new verification code.
  Future<KratosResult> sendVerificationCode() async {
    final email = state.value?.email;
    final flow = await _kratos.start('verification');
    final result = await _kratos.submit(flow, {'method': 'code', 'email': email});
    if (result.ok) verificationFlowId = result.json['id'] as String?;
    return result;
  }

  /// Verifies the email with the emailed code; true when done.
  Future<KratosResult> verify(String code) async {
    final id = verificationFlowId;
    final KratosFlow flow;
    if (id != null) {
      flow = await _kratos.fetch('verification', id);
    } else {
      final sent = await sendVerificationCode();
      if (!sent.ok) return sent;
      flow = KratosFlow('verification', sent.json);
    }
    final result = await _kratos.submit(flow, {'method': 'code', 'code': code.trim()});
    if (result.state == 'passed_challenge') await _show(await _kratos.whoami());
    return result;
  }

  /// Recovery, step 1: emails a code if the address has an account (the answer is the same for
  /// unknown addresses). Returns the flow for step 2.
  Future<(KratosResult, KratosFlow?)> recoverySendCode(String email) async {
    final flow = await _kratos.start('recovery');
    final result = await _kratos.submit(flow, {'method': 'code', 'email': email.trim()});
    return (result, result.ok ? KratosFlow('recovery', result.json) : null);
  }

  /// Recovery, step 2: the code signs in; returns the settings flow for the new password (null if
  /// the code was wrong; after 5 wrong codes Kratos starts a new flow, needing a new code).
  Future<(KratosResult, String?)> recoveryCheckCode(KratosFlow flow, String code) async {
    final result = await _kratos.submit(flow, {'method': 'code', 'code': code.trim()});
    final settings = result.continueWith('show_settings_ui');
    if (settings != null) await _signedIn();
    return (result, settings);
  }

  /// Sets a new password (after recovery, or from the account screen). Other sessions are
  /// signed out (Kratos hook `revoke_active_sessions`).
  Future<KratosResult> setPassword(String password, {String? settingsFlowId}) async {
    final flow = settingsFlowId != null
        ? await _kratos.fetch('settings', settingsFlowId)
        : await _settingsFlow();
    final result = await _kratos.submit(flow, {'method': 'password', 'password': password});
    _checkPrivileged(result);
    return result;
  }

  /// Changes the username (at most once every 30 days, ADR-0021; identity-svc's web hook explains
  /// a refusal next to the field).
  Future<KratosResult> changeUsername(String username) async {
    final email = state.value?.email;
    final flow = await _settingsFlow();
    final result = await _kratos.submit(flow, {
      'method': 'profile',
      'traits': {'email': email, 'username': username.trim().toLowerCase()},
    });
    _checkPrivileged(result);
    if (result.state == 'success') await _show(await _kratos.whoami());
    return result;
  }

  Future<KratosFlow> _settingsFlow() async {
    try {
      return await _kratos.start('settings');
    } on KratosException catch (error) {
      if (error.result.errorId == 'session_refresh_required') throw const NeedsFreshLogin();
      rethrow;
    }
  }

  void _checkPrivileged(KratosResult result) {
    if (result.errorId == 'session_refresh_required' || result.status == 403) {
      throw const NeedsFreshLogin();
    }
  }

  /// A JWT for Aret's services, renewed 30 seconds before it expires; null when signed out.
  /// [fresh]: a new one even if the current one is still valid.
  Future<String?> jwt({bool fresh = false}) async {
    final expires = _jwtExpires;
    if (!fresh &&
        _jwt != null &&
        expires != null &&
        DateTime.now().isBefore(expires.subtract(const Duration(seconds: 30)))) {
      return _jwt;
    }
    if (fresh) return _newJwt();
    // Many callers at once (a screenful of map tiles on the web) share one request
    return _jwtCall ??= _newJwt().whenComplete(() => _jwtCall = null);
  }

  Future<String?>? _jwtCall;

  Future<String?> _newJwt() async {
    // Throws without signal: that call fails like any other, and the hiker stays signed in
    final token = await _kratos.jwt();
    if (token == null) {
      if (state.value != null) await _sessionEnded();
      return null;
    }
    _jwt = token;
    _jwtExpires = jwtExpiry(token);
    return token;
  }

  /// Deletes the account (ADR-0020): disabled at once, erased with all its data after 30 days.
  /// Returns when it will be erased. Throws [NeedsFreshLogin] when the password must be entered
  /// again first.
  Future<DateTime?> deleteAccount() async {
    // Always a new JWT: it carries the login time identity-svc checks
    final token = await jwt(fresh: true);
    if (token == null) throw StateError('not signed in');
    try {
      final answer = await ref
          .read(aretApiProvider)
          .account
          .deleteAccount(options: Options(headers: {'Authorization': 'Bearer $token'}));
      await _store.delete();
      _kratos.sessionToken = null;
      _jwt = null;
      verificationFlowId = null;
      state = const AsyncData(null);
      return answer.eraseAfter;
    } on DioException catch (error) {
      if (error.response?.statusCode == 403) throw const NeedsFreshLogin();
      rethrow;
    }
  }
}

/// When a JWT expires (its `exp` claim), or null if unreadable. The services check the signature;
/// the app only reads the time.
DateTime? jwtExpiry(String jwt) {
  final parts = jwt.split('.');
  if (parts.length != 3) return null;
  try {
    final payload = String.fromCharCodes(base64Url.decode(base64Url.normalize(parts[1])));
    final exp = RegExp(r'"exp"\s*:\s*(\d+)').firstMatch(payload)?.group(1);
    return exp == null ? null : DateTime.fromMillisecondsSinceEpoch(int.parse(exp) * 1000);
  } on FormatException {
    return null;
  }
}
