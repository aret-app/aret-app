/// Ory Kratos's self-service API (ADR-0008), through the gateway at `/kratos`.
///
/// Two modes (ADR-0022):
/// - **browser** (the web app): browser flows; the session is an HTTP-only cookie the app never
///   sees, every submission carries the flow's CSRF token, requests are sent with credentials;
/// - **api** (phones): native flows; the session is a token the app keeps in the Keychain or
///   Keystore and sends as `X-Session-Token`.
library;

import 'package:dio/dio.dart';

/// A self-service flow: `registration`, `login`, `verification`, `recovery` or `settings`.
class KratosFlow {
  const KratosFlow(this.kind, this.json);

  final String kind;

  /// The flow as Kratos sent it.
  final Map<String, Object?> json;

  String get id => json['id']! as String;

  /// `choose_method`, `sent_email`, `passed_challenge`, `success`… (verification, recovery,
  /// settings).
  String? get state => json['state'] as String?;

  /// The CSRF token browser flows must send back.
  String? get csrfToken {
    for (final node in _nodes(json)) {
      final attributes = node['attributes'] as Map<String, Object?>?;
      if (attributes?['name'] == 'csrf_token') return attributes?['value'] as String?;
    }
    return null;
  }
}

/// Kratos's answer to a submission.
class KratosResult {
  const KratosResult(this.status, this.json);

  final int status;

  /// The body: the flow again (with messages), a session, or an error.
  final Map<String, Object?> json;

  bool get ok => status >= 200 && status < 300;

  /// The session token of a native login or registration, or of a native recovery (handed over
  /// in a `set_ory_session_token` step).
  String? get sessionToken {
    if (json['session_token'] case final String token) return token;
    final steps = json['continue_with'] as List<Object?>? ?? const [];
    for (final step in steps.whereType<Map<String, Object?>>()) {
      if (step['action'] == 'set_ory_session_token') return step['ory_session_token'] as String?;
    }
    return null;
  }

  /// Kratos's error id, e.g. `session_refresh_required` (a privileged action needs the password
  /// again).
  String? get errorId => (json['error'] as Map<String, Object?>?)?['id'] as String?;

  /// The flow's state after the submission.
  String? get state => json['state'] as String?;

  /// The id of the flow a `continue_with` step points to (`show_verification_ui`,
  /// `show_settings_ui`), if any.
  String? continueWith(String action) {
    final steps = json['continue_with'] as List<Object?>? ?? const [];
    for (final step in steps.whereType<Map<String, Object?>>()) {
      if (step['action'] == action) {
        return (step['flow'] as Map<String, Object?>?)?['id'] as String?;
      }
    }
    return null;
  }

  /// Messages about the whole form (e.g. "The provided credentials are invalid").
  List<String> get messages => [
    ...((json['ui'] as Map<String, Object?>?)?['messages'] as List<Object?>? ?? const [])
        .whereType<Map<String, Object?>>()
        .map((m) => m['text']! as String),
    if (json['error'] case final Map<String, Object?> error)
      (error['reason'] ?? error['message'] ?? 'Error.') as String,
  ];

  /// Messages next to fields, by field name (`traits.email`, `password`, `identifier`, `code`…).
  Map<String, String> get fieldMessages => {
    for (final node in _nodes(json))
      if ((node['messages'] as List<Object?>?)?.isNotEmpty ?? false)
        ((node['attributes'] as Map<String, Object?>?)?['name'] as String? ??
            ''): (node['messages']! as List<Object?>)
            .whereType<Map<String, Object?>>()
            .map((m) => m['text'])
            .join(' '),
  };

  /// Everything Kratos said, for one line under a form.
  String get summary {
    final all = [...messages, ...fieldMessages.values];
    return all.isEmpty ? 'Kratos answered HTTP $status.' : all.join(' ');
  }
}

List<Map<String, Object?>> _nodes(Map<String, Object?> json) =>
    ((json['ui'] as Map<String, Object?>?)?['nodes'] as List<Object?>? ?? const [])
        .whereType<Map<String, Object?>>()
        .toList();

/// The signed-in identity, from `/sessions/whoami`.
class KratosSession {
  const KratosSession({
    required this.identityId,
    required this.email,
    required this.username,
    required this.verified,
    required this.expiresAt,
  });

  factory KratosSession.fromJson(Map<String, Object?> json) {
    final identity = json['identity']! as Map<String, Object?>;
    final traits = identity['traits'] as Map<String, Object?>? ?? const {};
    final addresses = identity['verifiable_addresses'] as List<Object?>? ?? const [];
    final first = addresses.whereType<Map<String, Object?>>().firstOrNull;
    return KratosSession(
      identityId: identity['id']! as String,
      email: traits['email'] as String? ?? '',
      username: traits['username'] as String?,
      verified: first?['verified'] == true,
      expiresAt: DateTime.tryParse(json['expires_at'] as String? ?? ''),
    );
  }

  /// The same fields in whoami's shape, so [KratosSession.fromJson] reads them back (kept on the
  /// device to open the app without signal).
  Map<String, Object?> toJson() => {
    'identity': {
      'id': identityId,
      'traits': {'email': email, 'username': ?username},
      'verifiable_addresses': [
        {'verified': verified},
      ],
    },
    'expires_at': ?expiresAt?.toIso8601String(),
  };

  final String identityId;
  final String email;
  final String? username;

  /// Whether the email address is verified.
  final bool verified;
  final DateTime? expiresAt;
}

/// Talks to Kratos in one of the two modes.
class KratosClient {
  KratosClient(this._dio, {required this.browser});

  final Dio _dio;

  /// Browser flows (the web) or native flows (phones).
  final bool browser;

  /// The native session token (phones only), set after login or registration.
  String? sessionToken;

  Options _options() => Options(
    headers: {
      'Accept': 'application/json',
      if (!browser && sessionToken != null) 'X-Session-Token': sessionToken,
    },
    // Browser flows: send and receive Kratos's cookies (session, CSRF)
    extra: {if (browser) 'withCredentials': true},
    // Kratos answers 4xx with a flow full of messages: read it, don't throw
    validateStatus: (_) => true,
    responseType: ResponseType.json,
  );

  Map<String, Object?> _json(Response<Object?> response) => switch (response.data) {
    final Map<String, Object?> map => map,
    _ => const {},
  };

  /// Starts a flow (`?refresh=true` on a login checks the password again without logging out).
  Future<KratosFlow> start(String kind, {Map<String, String> query = const {}}) async {
    final response = await _dio.get<Object?>(
      '/kratos/self-service/$kind/${browser ? 'browser' : 'api'}',
      queryParameters: query,
      options: _options(),
    );
    final result = KratosResult(response.statusCode ?? 0, _json(response));
    if (!result.ok) throw KratosException(result);
    return KratosFlow(kind, result.json);
  }

  /// A flow started earlier (e.g. the verification flow registration started).
  Future<KratosFlow> fetch(String kind, String id) async {
    final response = await _dio.get<Object?>(
      '/kratos/self-service/$kind/flows',
      queryParameters: {'id': id},
      options: _options(),
    );
    final result = KratosResult(response.statusCode ?? 0, _json(response));
    if (!result.ok) throw KratosException(result);
    return KratosFlow(kind, result.json);
  }

  /// Submits [body] to [flow], adding the CSRF token in browser mode.
  Future<KratosResult> submit(KratosFlow flow, Map<String, Object?> body) async {
    final response = await _dio.post<Object?>(
      '/kratos/self-service/${flow.kind}',
      queryParameters: {'flow': flow.id},
      data: {...body, if (browser) 'csrf_token': flow.csrfToken},
      options: _options().copyWith(contentType: Headers.jsonContentType),
    );
    final result = KratosResult(response.statusCode ?? 0, _json(response));
    if (result.sessionToken != null) sessionToken = result.sessionToken;
    return result;
  }

  /// The current session, or null when signed out.
  Future<KratosSession?> whoami() async {
    final json = await _whoami(expect: 'identity');
    return json == null ? null : KratosSession.fromJson(json);
  }

  /// A JWT for Aret's services (tokenizer template `aret`, 10 minutes), or null when signed out.
  Future<String?> jwt() async =>
      (await _whoami(query: {'tokenize_as': 'aret'}, expect: 'tokenized'))?['tokenized'] as String?;

  /// Kratos's `/sessions/whoami`: null only when it says there is no valid session (401). Any other
  /// failure throws, it says nothing about the login: no signal, a server error, the rate limit, or
  /// a 200 without [expect] (a proxy's page, a misconfigured server).
  Future<Map<String, Object?>?> _whoami({
    Map<String, String>? query,
    required String expect,
  }) async {
    if (!browser && sessionToken == null) return null;
    final response = await _dio.get<Object?>(
      '/kratos/sessions/whoami',
      queryParameters: query,
      options: _options(),
    );
    if (response.statusCode == 401) return null;
    final json = _json(response);
    if (response.statusCode != 200 || json[expect] == null) {
      throw DioException.badResponse(
        statusCode: response.statusCode ?? 0,
        requestOptions: response.requestOptions,
        response: response,
      );
    }
    return json;
  }

  /// Ends the session.
  Future<void> logout() async {
    if (browser) {
      final start = await _dio.get<Object?>(
        '/kratos/self-service/logout/browser',
        options: _options(),
      );
      final token = _json(start)['logout_token'] as String?;
      if (token != null) {
        await _dio.get<Object?>(
          '/kratos/self-service/logout',
          queryParameters: {'token': token},
          options: _options(),
        );
      }
    } else if (sessionToken != null) {
      await _dio.delete<Object?>(
        '/kratos/self-service/logout/api',
        data: {'session_token': sessionToken},
        options: _options().copyWith(contentType: Headers.jsonContentType),
      );
    }
    sessionToken = null;
  }
}

/// Kratos refused to start or fetch a flow.
class KratosException implements Exception {
  const KratosException(this.result);

  final KratosResult result;

  @override
  String toString() => result.summary;
}
