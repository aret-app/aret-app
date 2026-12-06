import 'dart:convert';

import 'package:aret/features/account/account.dart';

import 'fake_api.dart';

/// A session token kept in memory.
class MemorySessionStore implements SessionStore {
  String? token;
  String? account;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String token) async => this.token = token;

  @override
  Future<String?> readAccount() async => account;

  @override
  Future<void> writeAccount(String json) async => account = json;

  @override
  Future<void> delete() async {
    token = null;
    account = null;
  }
}

/// A JWT whose payload expires at [exp] (unsigned: the app only reads the time).
String fakeJwt(DateTime exp) {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'ES256'})}.${part({'sub': 'id-1', 'aud': 'aret-api', 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

/// A flow as Kratos sends it, with an optional CSRF node and field messages.
Map<String, Object?> flow(
  String id, {
  String? state,
  Map<String, String> fieldErrors = const {},
  List<String> messages = const [],
}) => {
  'id': id,
  'state': ?state,
  'ui': {
    'action': 'http://127.0.0.1:8080/kratos/self-service/x?flow=$id',
    'messages': [
      for (final m in messages) {'id': 4000006, 'text': m, 'type': 'error'},
    ],
    'nodes': [
      {
        'type': 'input',
        'group': 'default',
        'attributes': {'name': 'csrf_token', 'type': 'hidden', 'value': 'csrf-$id'},
        'messages': <Object>[],
      },
      for (final MapEntry(:key, :value) in fieldErrors.entries)
        {
          'type': 'input',
          'group': 'default',
          'attributes': {'name': key, 'type': 'text'},
          'messages': [
            {'id': 4000002, 'text': value, 'type': 'error'},
          ],
        },
    ],
  },
};

/// The whoami answer for a signed-in hiker.
Map<String, Object?> whoami({
  bool verified = false,
  String username = 'mario',
  DateTime? expiresAt,
}) => {
  'active': true,
  'expires_at': (expiresAt ?? DateTime.now().add(const Duration(days: 30)))
      .toUtc()
      .toIso8601String(),
  'identity': {
    'id': 'id-1',
    'traits': {'email': 'mario@example.org', 'username': username},
    'verifiable_addresses': [
      {'value': 'mario@example.org', 'verified': verified},
    ],
  },
};

/// A Kratos that knows one account: `mario@example.org` / `mario`, password `right-password`,
/// verification code 123456, native mode (session tokens).
class FakeKratos {
  FakeKratos();

  bool signedIn = false;
  bool verified = false;
  String username = 'mario';
  int tokenizeCalls = 0;

  /// When the session ends; every login (a refresh too) moves it 30 days on, as Kratos does.
  DateTime expiresAt = DateTime.now().add(const Duration(days: 30));
  int deleteStatus = 202;

  late final FakeApi api = FakeApi({
    '/kratos/self-service/registration/api': (_) => (status: 200, body: flow('reg-1')),
    '/kratos/self-service/registration': (request) {
      final body = jsonBody(request);
      final traits = body['traits']! as Map<String, Object?>;
      if (traits['username'] == 'admin') {
        return (
          status: 400,
          body: flow(
            'reg-1',
            fieldErrors: {'traits.username': 'admin is reserved: choose another username.'},
          ),
        );
      }
      signedIn = true;
      username = traits['username']! as String;
      return (
        status: 200,
        body: {
          'session_token': 'token-1',
          'session': whoami(),
          'continue_with': [
            {
              'action': 'show_verification_ui',
              'flow': {'id': 'ver-1'},
            },
          ],
        },
      );
    },
    '/kratos/self-service/login/api': (_) => (status: 200, body: flow('login-1')),
    '/kratos/self-service/login': (request) {
      final body = jsonBody(request);
      if (body['password'] != 'right-password') {
        return (
          status: 400,
          body: flow(
            'login-1',
            messages: ['The provided credentials are invalid, check for spelling mistakes.'],
          ),
        );
      }
      signedIn = true;
      expiresAt = DateTime.now().add(const Duration(days: 30));
      return (
        status: 200,
        body: {
          'session_token': 'token-2',
          'session': whoami(expiresAt: expiresAt),
        },
      );
    },
    '/kratos/sessions/whoami': (request) {
      if (!signedIn || request.headers['X-Session-Token'] == null) {
        return (
          status: 401,
          body: {
            'error': {'code': 401, 'message': 'No valid session'},
          },
        );
      }
      if (request.uri.queryParameters['tokenize_as'] == 'aret') {
        tokenizeCalls++;
        return (
          status: 200,
          body: {
            ...whoami(verified: verified, username: username, expiresAt: expiresAt),
            'tokenized': fakeJwt(DateTime.now().add(const Duration(minutes: 10))),
          },
        );
      }
      return (
        status: 200,
        body: whoami(verified: verified, username: username, expiresAt: expiresAt),
      );
    },
    '/kratos/self-service/verification/flows': (_) =>
        (status: 200, body: flow('ver-1', state: 'sent_email')),
    '/kratos/self-service/verification': (request) {
      if (jsonBody(request)['code'] == '123456') {
        verified = true;
        return (status: 200, body: flow('ver-1', state: 'passed_challenge'));
      }
      return (
        status: 200,
        body: flow(
          'ver-1',
          state: 'sent_email',
          fieldErrors: {'code': 'The verification code is invalid or has already been used.'},
        ),
      );
    },
    '/kratos/self-service/logout/api': (_) {
      signedIn = false;
      return (status: 204, body: <String, Object?>{});
    },
    '/kratos/self-service/settings/api': (_) => (status: 200, body: flow('set-1')),
    '/kratos/self-service/settings': (request) {
      final traits = jsonBody(request)['traits'] as Map<String, Object?>?;
      if (traits?['username'] == 'mario_x') {
        return (
          status: 400,
          body: flow(
            'set-1',
            fieldErrors: {'traits.username': 'You changed your username less than 30 days ago.'},
          ),
        );
      }
      username = (traits?['username'] as String?) ?? username;
      return (status: 200, body: flow('set-1', state: 'success'));
    },
    '/api/identity/v1/account': (_) => deleteStatus == 403
        ? (
            status: 403,
            body: {
              'type': 'about:blank',
              'title': 'Forbidden',
              'status': 403,
              'detail': 'log in again: the last login is older than 15 minutes',
            },
          )
        : (status: 202, body: {'erase_after': '2026-12-31T12:00:00Z'}),
  });
}
