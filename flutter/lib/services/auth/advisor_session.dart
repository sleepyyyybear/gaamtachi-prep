import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'identity.dart';

/// A server session for the Advisor: an opaque `gs1.` token. The server holds only its hash
/// and a hash of the person's Google or Apple subject; it never sees an email or a name.
class AdvisorSessionData {
  const AdvisorSessionData(this.token, this.expiresAt, this.kind);
  final String token;
  final DateTime expiresAt;
  final IdentityKind kind;

  Map<String, Object?> toJson() => {
    't': token,
    'e': expiresAt.toUtc().toIso8601String(),
    'k': kind.name,
  };

  static AdvisorSessionData? fromJson(Map<String, Object?> j) {
    final t = j['t'];
    final e = DateTime.tryParse('${j['e']}');
    final k = IdentityKind.values.where((x) => x.name == j['k']);
    if (t is! String || e == null || k.isEmpty) return null;
    return AdvisorSessionData(t, e, k.first);
  }
}

abstract class SessionStore {
  Future<AdvisorSessionData?> read();
  Future<void> write(AdvisorSessionData s);
  Future<void> clear();
}

class InMemorySessionStore implements SessionStore {
  AdvisorSessionData? _s;
  @override
  Future<AdvisorSessionData?> read() async => _s;
  @override
  Future<void> write(AdvisorSessionData s) async => _s = s;
  @override
  Future<void> clear() async => _s = null;
}

class SecureSessionStore implements SessionStore {
  SecureSessionStore({FlutterSecureStorage? storage})
    : _s =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions.defaultOptions,
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );
  final FlutterSecureStorage _s;
  static const _k = 'advisor_session_v1';

  @override
  Future<AdvisorSessionData?> read() async {
    final v = await _s.read(key: _k);
    if (v == null) return null;
    try {
      return AdvisorSessionData.fromJson(
        Map<String, Object?>.from(jsonDecode(v) as Map),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(AdvisorSessionData s) =>
      _s.write(key: _k, value: jsonEncode(s.toJson()));

  @override
  Future<void> clear() => _s.delete(key: _k);
}

/// The sign-in or the call failed in a way the screen can name.
enum SessionProblem { cancelled, offline, rejected, rateLimited, server }

class SessionException implements Exception {
  const SessionException(this.problem);
  final SessionProblem problem;
  @override
  String toString() => 'SessionException: ${problem.name}';
}

/// Everything the phone says to the backend about who it is. Calls, per the OpenAPI file:
///   POST /v1/auth/google | /v1/auth/apple  {idToken|identityToken, nonce?} -> {sessionToken, expiresIn}
///   POST /v1/auth/logout                   (bearer) -> 204
///   PUT  /v1/advisor/consent               (bearer) {granted} -> 204
///   DELETE /v1/advisor/data                (bearer) -> 204
///
/// The ID token is used once and never kept. Only the session token is stored (secure storage).
class AdvisorSession {
  AdvisorSession({
    required this.baseUrl,
    required this.identities,
    SessionStore? store,
    http.Client? client,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 15),
  }) : store = store ?? InMemorySessionStore(),
       _http = client ?? http.Client(),
       _now = now ?? DateTime.now;

  final Uri baseUrl;
  final Map<IdentityKind, IdentityPort> identities;
  final SessionStore store;
  final http.Client _http;
  final DateTime Function() _now;
  final Duration timeout;

  Uri _url(String path) => baseUrl.replace(
    path: '${baseUrl.path.replaceAll(RegExp(r'/+$'), '')}$path',
  );

  /// Providers this phone offers (the Apple one is left out on Android).
  List<IdentityKind> get available => identities.keys.toList();

  /// The stored token while it is still valid, else null. Never opens a screen.
  Future<String?> token() async {
    final s = await store.read();
    if (s == null) return null;
    if (!s.expiresAt.isAfter(_now().add(const Duration(minutes: 1)))) {
      return null;
    }
    return s.token;
  }

  Future<bool> get signedIn async => await token() != null;

  /// Which provider the current session came from, or null.
  Future<IdentityKind?> get kind async => (await store.read())?.kind;

  Future<http.Response> getAuthenticated(
    String path, {
    Map<String, String>? queryParameters,
  }) => _authed(
    (token) => _http.get(
      _url(path).replace(queryParameters: queryParameters),
      headers: {'authorization': 'Bearer $token'},
    ),
  );

  Future<http.Response> putAuthenticatedJson(String path, Object body) =>
      _authed(
        (token) => _http.put(
          _url(path),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
          body: jsonEncode(body),
        ),
      );

  /// Interactive sign-in with [kind], then the one-time exchange. Stores the session.
  Future<void> signIn(IdentityKind kind) async {
    final port = identities[kind];
    if (port == null) throw const SessionException(SessionProblem.rejected);
    final IdentityToken id;
    try {
      id = await port.signIn();
    } on IdentityCancelled {
      throw const SessionException(SessionProblem.cancelled);
    } on IdentityFailed {
      throw const SessionException(SessionProblem.server);
    }
    final isGoogle = kind == IdentityKind.google;
    final r = await _send(
      () => _http.post(
        _url(isGoogle ? '/v1/auth/google' : '/v1/auth/apple'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          isGoogle ? 'idToken' : 'identityToken': id.token,
          if (id.nonce != null) 'nonce': id.nonce,
        }),
      ),
    );
    if (r.statusCode != 200) throw SessionException(_problem(r.statusCode));
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      final t = j['sessionToken'];
      final secs = j['expiresIn'];
      if (t is! String || !t.startsWith('gs1.') || secs is! int) {
        throw const FormatException();
      }
      await store.write(
        AdvisorSessionData(t, _now().add(Duration(seconds: secs)), kind),
      );
    } on FormatException {
      throw const SessionException(SessionProblem.server);
    }
  }

  /// Records consent (or withdrawal) on the server. A 401 means the session is gone: it is
  /// cleared and the caller signs in again.
  Future<void> setConsent(bool granted) async {
    final r = await _authed(
      (t) => _http.put(
        _url('/v1/advisor/consent'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $t',
        },
        body: jsonEncode({'granted': granted}),
      ),
    );
    if (r.statusCode != 204) throw SessionException(_problem(r.statusCode));
  }

  /// Erases what the server holds for this person (backup events, consent and monthly counts),
  /// then drops the session. Idempotent.
  Future<void> deleteData() async {
    final r = await _authed(
      (t) => _http.delete(
        _url('/v1/advisor/data'),
        headers: {'authorization': 'Bearer $t'},
      ),
    );
    if (r.statusCode != 204) throw SessionException(_problem(r.statusCode));
    await store.clear();
  }

  /// Ends the session on the server (best effort) and here.
  Future<void> logout() async {
    final t = await token();
    if (t != null) {
      try {
        await _http
            .post(
              _url('/v1/auth/logout'),
              headers: {'authorization': 'Bearer $t'},
            )
            .timeout(timeout);
      } catch (_) {
        // The token expires on its own.
      }
    }
    await store.clear();
  }

  /// Called by the gateway when a request got 401: forget the token so the next call asks for
  /// a fresh sign-in.
  Future<void> expire() => store.clear();

  Future<http.Response> _authed(
    Future<http.Response> Function(String token) call,
  ) async {
    final t = await token();
    if (t == null) throw const SessionException(SessionProblem.rejected);
    final r = await _send(() => call(t));
    if (r.statusCode == 401) await store.clear();
    return r;
  }

  Future<http.Response> _send(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(timeout);
    } catch (_) {
      throw const SessionException(SessionProblem.offline);
    }
  }

  SessionProblem _problem(int code) {
    if (code == 401 || code == 403) return SessionProblem.rejected;
    if (code == 429) return SessionProblem.rateLimited;
    return SessionProblem.server;
  }
}
