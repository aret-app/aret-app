import 'dart:io';

import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/account/kratos.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';
import 'support/fake_kratos.dart';

void main() {
  late FakeKratos kratos;
  late MemorySessionStore store;
  late ProviderContainer container;
  AccountController account() => container.read(accountProvider.notifier);
  KratosSession? session() => container.read(accountProvider).value;

  setUp(() async {
    kratos = FakeKratos();
    store = MemorySessionStore();
    container = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(kratos.api.dio()),
        sessionStoreProvider.overrideWithValue(store),
      ],
    );
    expect(await container.read(accountProvider.future), isNull, reason: 'signed out at start');
  });
  tearDown(() => container.dispose());

  test('signs up, keeps the token, verifies the email', () async {
    final result = await account().register(
      email: ' mario@example.org ',
      username: 'Mario',
      password: 'right-password',
    );
    expect(result.ok, isTrue);
    final sent = jsonBody(
      kratos.api.requests.last.path == '/kratos/sessions/whoami'
          ? kratos.api.requests.firstWhere((r) => r.path == '/kratos/self-service/registration')
          : kratos.api.requests.last,
    );
    expect(sent['traits'], {'email': 'mario@example.org', 'username': 'mario'});
    expect(store.token, 'token-1', reason: 'native mode keeps the session token');
    expect(account().verificationFlowId, 'ver-1');
    expect(session()!.username, 'mario');
    expect(session()!.verified, isFalse);

    final wrong = await account().verify('000000');
    expect(wrong.fieldMessages['code'], contains('invalid'));
    final right = await account().verify('123456');
    expect(right.state, 'passed_challenge');
    expect(session()!.verified, isTrue);
  });

  test('refusals land next to their field', () async {
    final result = await account().register(
      email: 'a@example.org',
      username: 'admin',
      password: 'right-password',
    );
    expect(result.ok, isFalse);
    expect(result.fieldMessages['traits.username'], contains('reserved'));
    expect(session(), isNull);
  });

  test('logs in, restores the session at start, logs out', () async {
    final wrong = await account().login('mario', 'wrong');
    expect(wrong.messages.single, contains('credentials are invalid'));
    expect(session(), isNull);

    await account().login(' Mario ', 'right-password');
    expect(
      jsonBody(
        kratos.api.requests.lastWhere((r) => r.path == '/kratos/self-service/login'),
      )['identifier'],
      'mario',
    );
    expect(session()!.email, 'mario@example.org');
    expect(store.token, 'token-2');

    // A new start reads the token from the store
    final again = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(kratos.api.dio()),
        sessionStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(again.dispose);
    expect((await again.read(accountProvider.future))!.username, 'mario');

    await account().logout();
    expect(session(), isNull);
    expect(store.token, isNull);
  });

  test('logs out without a connection too', () async {
    await account().login('mario', 'right-password');
    kratos.api.routes['/kratos/self-service/logout/api'] = (_) =>
        throw const SocketException('offline');
    await account().logout();
    expect(session(), isNull);
    expect(store.token, isNull);
    expect(container.read(kratosProvider).sessionToken, isNull);
  });

  ProviderContainer restart() {
    final again = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(kratos.api.dio()),
        sessionStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(again.dispose);
    return again;
  }

  test('when Kratos ends the session, the app signs out and forgets it', () async {
    await account().login('mario', 'right-password');
    expect(store.account, isNotNull, reason: 'the account is remembered for starts without signal');
    kratos.signedIn = false; // expired, logged out elsewhere, or the password changed
    expect(await account().jwt(fresh: true), isNull);
    expect(session(), isNull, reason: 'the router now shows the login page');
    expect(store.token, isNull);
    expect(store.account, isNull);

    // At start too
    await account().login('mario', 'right-password');
    kratos.signedIn = false;
    expect(await restart().read(accountProvider.future), isNull);
    expect(store.token, isNull);
  });

  test('without signal the app opens signed in, and a call failing keeps the login', () async {
    await account().login('mario', 'right-password');
    kratos.api.routes['/kratos/sessions/whoami'] = (_) => throw const SocketException('no signal');

    // A start on the trail: the remembered account, the token kept for when the signal is back
    final offline = await restart().read(accountProvider.future);
    expect(offline!.username, 'mario');
    expect(store.token, 'token-2');

    // While using it: the call that needed a JWT fails, the hiker stays signed in
    await expectLater(account().jwt(fresh: true), throwsA(isA<DioException>()));
    expect(session(), isNotNull);
    expect(store.token, 'token-2');
  });

  test('a server error or the rate limit is not a logout', () async {
    await account().login('mario', 'right-password');
    for (final status in [429, 500, 503]) {
      kratos.api.routes['/kratos/sessions/whoami'] = (_) => (status: status, body: {'error': {}});
      await expectLater(
        account().jwt(fresh: true),
        throwsA(isA<DioException>()),
        reason: '$status',
      );
      expect(session(), isNotNull, reason: '$status');
      expect((await restart().read(accountProvider.future))!.username, 'mario', reason: '$status');
    }
    expect(store.token, 'token-2');

    // Nothing remembered (first start): an error, never "signed out" (no retries, to see it)
    store.account = null;
    final again = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(kratos.api.dio()),
        sessionStoreProvider.overrideWithValue(store),
      ],
      retry: (_, _) => null,
    );
    addTearDown(again.dispose);
    await expectLater(again.read(accountProvider.future), throwsA(isA<DioException>()));
    expect(again.read(accountProvider), isA<AsyncError<KratosSession?>>());
  });

  test('a JWT is reused until it is about to expire', () async {
    await account().login('mario', 'right-password');
    // Asked by many at once (map tiles): one request
    final together = await Future.wait([for (var i = 0; i < 5; i++) account().jwt()]);
    expect(together.toSet(), hasLength(1));
    final first = await account().jwt();
    final second = await account().jwt();
    expect(second, first);
    expect(kratos.tokenizeCalls, 1);
    expect(jwtExpiry(first!)!.isAfter(DateTime.now()), isTrue);
    await account().jwt(fresh: true);
    expect(kratos.tokenizeCalls, 2);
  });

  test('changes the username, or says why not', () async {
    await account().login('mario', 'right-password');
    final refused = await account().changeUsername('mario_x');
    expect(refused.fieldMessages['traits.username'], contains('30 days'));
    final done = await account().changeUsername('Mario_R');
    expect(done.state, 'success');
    expect(session()!.username, 'mario_r');
  });

  test('deleting needs a recent login, then signs out with the erase date', () async {
    await account().login('mario', 'right-password');
    kratos.deleteStatus = 403;
    await expectLater(account().deleteAccount(), throwsA(isA<NeedsFreshLogin>()));
    expect(session(), isNotNull);

    kratos.deleteStatus = 202;
    final eraseAfter = await account().deleteAccount();
    expect(eraseAfter, DateTime.utc(2026, 12, 31, 12));
    final delete = kratos.api.requests.lastWhere((r) => r.path == '/api/identity/v1/account');
    expect(delete.method, 'DELETE');
    expect(delete.headers['Authorization'], startsWith('Bearer '));
    expect(session(), isNull);
    expect(store.token, isNull);
  });

  test('browser mode sends the CSRF token and cookies, never a session token', () async {
    final api = FakeApi({
      '/kratos/self-service/login/browser': (_) => (status: 200, body: flow('login-9')),
      '/kratos/self-service/login': (_) => (status: 200, body: {'session': whoami()}),
    });
    final client = KratosClient(api.dio(), browser: true);
    final login = await client.start('login', query: {'refresh': 'true'});
    expect(api.requests.last.uri.queryParameters, {'refresh': 'true'});
    expect(api.requests.last.extra['withCredentials'], isTrue);

    final result = await client.submit(login, {'method': 'password'});
    expect(result.ok, isTrue);
    expect(jsonBody(api.requests.last)['csrf_token'], 'csrf-login-9');
    expect(api.requests.last.uri.queryParameters['flow'], 'login-9');
    expect(api.requests.last.headers.containsKey('X-Session-Token'), isFalse);
    expect(client.sessionToken, isNull);
  });

  test('reads Kratos answers', () {
    final recovery = KratosResult(200, {
      'continue_with': [
        {'action': 'set_ory_session_token', 'ory_session_token': 'token-r'},
        {
          'action': 'show_settings_ui',
          'flow': {'id': 'set-7'},
        },
      ],
    });
    expect(recovery.sessionToken, 'token-r');
    expect(recovery.continueWith('show_settings_ui'), 'set-7');
    expect(recovery.continueWith('show_verification_ui'), isNull);

    final refresh = KratosResult(403, {
      'error': {'id': 'session_refresh_required', 'reason': 'Login again'},
    });
    expect(refresh.errorId, 'session_refresh_required');
    expect(refresh.summary, 'Login again');
    expect(jwtExpiry('not-a-jwt'), isNull);
    expect(Options, isNotNull);
  });

  test('a 200 that is not a session is an error, never a logout', () async {
    await account().login('mario', 'right-password');
    // A proxy's page or a misconfigured server: 200, but no JWT and no identity
    kratos.api.routes['/kratos/sessions/whoami'] = (_) => (status: 200, body: {'page': 'Welcome'});
    await expectLater(account().jwt(fresh: true), throwsA(isA<DioException>()));
    expect(session(), isNotNull);
    expect(store.token, 'token-2');
    // At start too: the remembered account, not "signed out"
    expect((await restart().read(accountProvider.future))!.username, 'mario');
    expect(store.token, 'token-2');
  });

  test('requests needing a JWT at the same time share one renewal', () async {
    await account().login('mario', 'right-password');
    final before = kratos.tokenizeCalls;
    final tokens = await Future.wait([
      account().jwt(fresh: true),
      account().jwt(fresh: true),
      account().jwt(fresh: true),
    ]);
    expect(kratos.tokenizeCalls, before + 1);
    expect(tokens.toSet(), hasLength(1));
  });
}
