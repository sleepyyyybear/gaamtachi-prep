import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/google_web_identity.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'a configured web identity returns the Google button ID token',
    () async {
      final idTokens = StreamController<String?>.broadcast();
      final identity = GoogleWebIdentity(
        clientId: 'web-client.apps.googleusercontent.com',
        idTokens: idTokens.stream,
        signOut: () async {},
      );
      final signInReady = identity.signIns.first;

      idTokens.add('web-google-id-token');

      await signInReady;
      final token = await identity.signIn();
      expect(token.kind, IdentityKind.google);
      expect(token.token, 'web-google-id-token');

      await identity.dispose();
      await idTokens.close();
    },
  );

  test('an omitted web client ID is unavailable', () async {
    final idTokens = StreamController<String?>.broadcast();
    final identity = GoogleWebIdentity(
      clientId: '',
      idTokens: idTokens.stream,
      signOut: () async {},
    );

    expect(identity.isConfigured, isFalse);
    await expectLater(identity.signIn(), throwsA(isA<IdentityFailed>()));

    await identity.dispose();
    await idTokens.close();
  });

  test(
    'AdvisorSession exchanges the web ID token through the existing endpoint',
    () async {
      final idTokens = StreamController<String?>.broadcast();
      final identity = GoogleWebIdentity(
        clientId: 'web-client.apps.googleusercontent.com',
        idTokens: idTokens.stream,
        signOut: () async {},
      );
      final seen = <http.Request>[];
      final session = AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: {IdentityKind.google: identity},
        client: MockClient((request) async {
          seen.add(request);
          return http.Response(
            jsonEncode({'sessionToken': 'gs1.web', 'expiresIn': 3600}),
            200,
          );
        }),
      );
      final signInReady = identity.signIns.first;

      idTokens.add('browser-id-token');

      await signInReady;
      await session.signIn(IdentityKind.google);
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/v1/auth/google');
      expect(jsonDecode(seen.single.body), {'idToken': 'browser-id-token'});

      await identity.dispose();
      await idTokens.close();
    },
  );
}
