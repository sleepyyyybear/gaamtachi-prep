import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late DateTime now;
  late FakeIdentity google;
  late FakeIdentity apple;
  late List<http.Request> seen;
  late InMemorySessionStore store;

  AdvisorSession make(Future<http.Response> Function(http.Request r) handler) {
    seen = [];
    return AdvisorSession(
      baseUrl: Uri.parse('https://advisor.test'),
      identities: {IdentityKind.google: google, IdentityKind.apple: apple},
      store: store,
      client: MockClient((r) async {
        seen.add(r);
        return handler(r);
      }),
      now: () => now,
    );
  }

  http.Response session([int secs = 2592000, String token = 'gs1.abc']) =>
      http.Response(jsonEncode({'sessionToken': token, 'expiresIn': secs}), 200);

  setUp(() {
    now = DateTime.utc(2026, 11, 2, 12);
    google = FakeIdentity(IdentityKind.google, token: 'google-id-token');
    apple = FakeIdentity(IdentityKind.apple, token: 'apple-id-token', nonce: 'raw-nonce');
    store = InMemorySessionStore();
  });

  test('Google: the ID token is exchanged once and only the session is kept', () async {
    final s = make((r) async => session());
    expect(await s.token(), isNull);
    await s.signIn(IdentityKind.google);
    final r = seen.single;
    expect(r.method, 'POST');
    expect(r.url.path, '/v1/auth/google');
    expect(jsonDecode(r.body), {'idToken': 'google-id-token'});
    expect(await s.token(), 'gs1.abc');
    expect(await s.kind, IdentityKind.google);
    expect((await store.read())!.toJson().toString(), isNot(contains('google-id-token')));
  });

  test('Apple: the identity token goes with the raw nonce', () async {
    final s = make((r) async => session());
    await s.signIn(IdentityKind.apple);
    expect(seen.single.url.path, '/v1/auth/apple');
    expect(jsonDecode(seen.single.body), {'identityToken': 'apple-id-token', 'nonce': 'raw-nonce'});
    expect(await s.kind, IdentityKind.apple);
  });

  test('a session close to its end counts as expired', () async {
    final s = make((r) async => session(3600));
    await s.signIn(IdentityKind.google);
    expect(await s.signedIn, isTrue);
    now = now.add(const Duration(minutes: 59, seconds: 30)); // less than a minute left
    expect(await s.token(), isNull);
  });

  test('cancelling the sign-in sheet is not an error to show, and nothing is stored', () async {
    final s = make((r) async => session());
    google.failWith = const IdentityCancelled();
    await expectLater(s.signIn(IdentityKind.google), throwsA(predicate((e) => e is SessionException && e.problem == SessionProblem.cancelled)));
    expect(seen, isEmpty);
    expect(await s.token(), isNull);
  });

  test('a provider that gives no token is a server-side kind of failure', () async {
    final s = make((r) async => session());
    google.failWith = const IdentityFailed('no token');
    await expectLater(s.signIn(IdentityKind.google), throwsA(predicate((e) => e is SessionException && e.problem == SessionProblem.server)));
  });

  test('status codes from the exchange become problems', () async {
    for (final (code, problem) in [
      (401, SessionProblem.rejected),
      (429, SessionProblem.rateLimited),
      (500, SessionProblem.server),
    ]) {
      final s = make((r) async => http.Response('', code));
      await expectLater(s.signIn(IdentityKind.google), throwsA(predicate((e) => e is SessionException && e.problem == problem)), reason: '$code');
      expect(await s.token(), isNull);
    }
  });

  test('a reply that is not a session is refused', () async {
    for (final body in ['{}', '{"sessionToken":"abc","expiresIn":10}', '{"sessionToken":"gs1.x","expiresIn":"soon"}', 'not json']) {
      final s = make((r) async => http.Response(body, 200));
      await expectLater(s.signIn(IdentityKind.google), throwsA(isA<SessionException>()), reason: body);
      expect(await s.token(), isNull);
    }
  });

  test('no network is offline', () async {
    final s = make((r) async => throw http.ClientException('no route'));
    await expectLater(s.signIn(IdentityKind.google), throwsA(predicate((e) => e is SessionException && e.problem == SessionProblem.offline)));
  });

  test('an unknown provider is refused', () async {
    final s = AdvisorSession(
      baseUrl: Uri.parse('https://advisor.test'),
      identities: {IdentityKind.google: google},
      client: MockClient((r) async => session()),
    );
    expect(s.available, [IdentityKind.google]);
    await expectLater(s.signIn(IdentityKind.apple), throwsA(isA<SessionException>()));
  });

  group('after sign-in', () {
    late AdvisorSession s;
    setUp(() async {
      s = make((r) async {
        if (r.url.path.startsWith('/v1/auth/')) return r.url.path == '/v1/auth/logout' ? http.Response('', 204) : session();
        return http.Response('', 204);
      });
      await s.signIn(IdentityKind.google);
      seen.clear();
    });

    test('consent is a PUT with the bearer token', () async {
      await s.setConsent(true);
      final r = seen.single;
      expect(r.method, 'PUT');
      expect(r.url.path, '/v1/advisor/consent');
      expect(r.headers['authorization'], 'Bearer gs1.abc');
      expect(jsonDecode(r.body), {'granted': true});
    });

    test('deleting the data is a DELETE and ends the session here', () async {
      await s.deleteData();
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.path, '/v1/advisor/data');
      expect(await s.token(), isNull);
    });

    test('logout tells the server, then forgets the token', () async {
      await s.logout();
      expect(seen.single.url.path, '/v1/auth/logout');
      expect(seen.single.headers['authorization'], 'Bearer gs1.abc');
      expect(await s.token(), isNull);
    });

    test('logout offline still forgets the token', () async {
      final off = make((r) async => throw http.ClientException('x'));
      await store.write(AdvisorSessionData('gs1.abc', now.add(const Duration(days: 1)), IdentityKind.google));
      await off.logout();
      expect(await off.token(), isNull);
    });

    test('a 401 on consent drops the session so the app signs in again', () async {
      final bad = make((r) async => http.Response('', 401));
      await store.write(AdvisorSessionData('gs1.old', now.add(const Duration(days: 1)), IdentityKind.google));
      await expectLater(bad.setConsent(true), throwsA(predicate((e) => e is SessionException && e.problem == SessionProblem.rejected)));
      expect(await bad.token(), isNull);
    });

    test('calls without a session make no request', () async {
      await s.expire();
      await expectLater(s.setConsent(true), throwsA(isA<SessionException>()));
      await expectLater(s.deleteData(), throwsA(isA<SessionException>()));
      expect(seen, isEmpty);
    });
  });
}
