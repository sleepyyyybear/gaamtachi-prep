import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AppStore _store({AdvisorSession? session}) {
  final store = AppStore(seedDemo: false, session: session);
  store.setLanguage(AppLang.en);
  return store;
}

void main() {
  L10n.lang = AppLang.en;
  group('Advisor sign-in and consent', () {
    late FakeIdentity google;
    late List<http.Request> seen;
    late int consentStatus;

    AdvisorSession session({InMemorySessionStore? store}) => AdvisorSession(
      baseUrl: Uri.parse('https://advisor.test'),
      identities: {IdentityKind.google: google},
      store: store ?? InMemorySessionStore(),
      client: MockClient((r) async {
        seen.add(r);
        if (r.url.path == '/v1/auth/google') {
          return http.Response(
            jsonEncode({'sessionToken': 'gs1.t', 'expiresIn': 86400}),
            200,
          );
        }
        if (r.url.path == '/v1/advisor/consent') {
          return http.Response('', consentStatus);
        }
        return http.Response('', 204);
      }),
    );

    setUp(() {
      google = FakeIdentity(IdentityKind.google);
      seen = [];
      consentStatus = 204;
    });

    test(
      'without a session service (prototype) agreeing only records the choice on the phone',
      () async {
        final s = _store();
        expect(await s.agreeToAdvisor(), isNull);
        expect(s.advisorConsented, isTrue);
      },
    );

    test(
      'agreeing signs in, tells the server, then records it on the phone',
      () async {
        final s = _store(session: session());
        expect(s.advisorSignInChoices, [IdentityKind.google]);
        expect(await s.advisorSignedIn(), isFalse);
        expect(await s.agreeToAdvisor(IdentityKind.google), isNull);
        expect(seen.map((r) => r.url.path), [
          '/v1/auth/google',
          '/v1/advisor/consent',
        ]);
        expect(s.advisorConsented, isTrue);
        expect(await s.advisorSignedIn(), isTrue);
      },
    );

    test('a signed-in person is not asked to sign in again', () async {
      final s = _store(session: session());
      await s.agreeToAdvisor(IdentityKind.google);
      s.setConsent('advisor', false);
      await Future<void>.delayed(Duration.zero);
      expect(await s.agreeToAdvisor(), isNull);
      expect(google.signIns, 1);
    });

    test('cancelling the sign-in records nothing', () async {
      final s = _store(session: session());
      google.failWith = const IdentityCancelled();
      final m = await s.agreeToAdvisor(IdentityKind.google);
      expect(m, contains('cancelled'));
      expect(s.advisorConsented, isFalse);
      expect(s.log.where((e) => e.type == EventType.consentChanged), isEmpty);
    });

    test(
      'a server that refuses the consent records nothing on the phone either',
      () async {
        consentStatus = 500;
        final s = _store(session: session());
        final m = await s.agreeToAdvisor(IdentityKind.google);
        expect(m, contains('not working'));
        expect(s.advisorConsented, isFalse);
      },
    );

    test('offline: a message and nothing recorded', () async {
      final s = _store(
        session: AdvisorSession(
          baseUrl: Uri.parse('https://advisor.test'),
          identities: {IdentityKind.google: google},
          client: MockClient(
            (r) async => throw http.ClientException('no route'),
          ),
        ),
      );
      expect(await s.agreeToAdvisor(IdentityKind.google), contains('online'));
      expect(s.advisorConsented, isFalse);
    });

    test(
      'withdrawing is told to the server, and the phone stops at once',
      () async {
        final s = _store(session: session());
        await s.agreeToAdvisor(IdentityKind.google);
        seen.clear();
        s.setConsent('advisor', false);
        expect(s.advisorConsented, isFalse);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(seen.single.url.path, '/v1/advisor/consent');
        expect(jsonDecode(seen.single.body), {'granted': false});
      },
    );

    test('withdrawing with a dead server still works on the phone', () async {
      final s = _store(session: session());
      await s.agreeToAdvisor(IdentityKind.google);
      consentStatus = 500;
      s.setConsent('advisor', false);
      await Future<void>.delayed(Duration.zero);
      expect(s.advisorConsented, isFalse);
    });

    test(
      'deleting Advisor data erases on the server, then turns the Advisor off',
      () async {
        final s = _store(session: session());
        await s.agreeToAdvisor(IdentityKind.google);
        seen.clear();
        expect(await s.deleteAdvisorData(), isNull);
        expect(seen.single.method, 'DELETE');
        expect(s.advisorConsented, isFalse);
      },
    );

    test(
      'deleting needs a live session; without one nothing changes',
      () async {
        final s = _store(session: session());
        await s.agreeToAdvisor(IdentityKind.google);
        await s.session!.expire();
        seen.clear();
        expect(await s.deleteAdvisorData(), contains('Sign in again'));
        expect(seen, isEmpty);
        expect(s.advisorConsented, isTrue);
      },
    );

    test('erasing this phone ends the Advisor session', () async {
      final store = InMemorySessionStore();
      final s = _store(session: session(store: store));
      await s.agreeToAdvisor(IdentityKind.google);
      s.eraseThisPhone();
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(await store.read(), isNull);
    });
  });
}
