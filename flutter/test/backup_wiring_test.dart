import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/backup_wiring.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

Widget _host(AppStore store, Widget child) => StoreScope(
  store: store,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(home: Scaffold(body: child)),
  ),
);

void main() {
  test(
    'Apple login follows its flag without changing iCloud backup choices',
    () {
      final identities = advisorIdentitiesForPlatform(
        isIOS: true,
        googleConfigured: true,
        appleSignInEnabled: kAppleSignInEnabled,
        googleIdentity: FakeIdentity(IdentityKind.google),
        appleIdentity: FakeIdentity(IdentityKind.apple),
      );

      expect(
        identities.keys,
        kAppleSignInEnabled
            ? [IdentityKind.google, IdentityKind.apple]
            : [IdentityKind.google],
      );
      expect(backupChoicesForPlatform(isIOS: true, backupEnabled: true), [
        BackupProviderKind.drive,
        BackupProviderKind.icloud,
      ]);
    },
  );

  test('Apple login can be opted in for iOS without changing Google', () {
    final identities = advisorIdentitiesForPlatform(
      isIOS: true,
      googleConfigured: true,
      appleSignInEnabled: true,
      googleIdentity: FakeIdentity(IdentityKind.google),
      appleIdentity: FakeIdentity(IdentityKind.apple),
    );

    expect(identities.keys, [IdentityKind.google, IdentityKind.apple]);
  });

  test(
    'Apple login stays unavailable on non-iOS even when its flag is enabled',
    () {
      final identities = advisorIdentitiesForPlatform(
        isIOS: false,
        googleConfigured: true,
        appleSignInEnabled: true,
        googleIdentity: FakeIdentity(IdentityKind.google),
        appleIdentity: FakeIdentity(IdentityKind.apple),
      );

      expect(identities.keys, [IdentityKind.google]);
    },
  );

  testWidgets('onboarding and Advisor consent share the Apple login gate', (
    tester,
  ) async {
    final identities = advisorIdentitiesForPlatform(
      isIOS: true,
      googleConfigured: true,
      appleSignInEnabled: kAppleSignInEnabled,
      googleIdentity: FakeIdentity(IdentityKind.google),
      appleIdentity: FakeIdentity(IdentityKind.apple),
    );
    final store = AppStore(
      seedDemo: false,
      session: AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: identities,
      ),
    );

    await tester.pumpWidget(_host(store, const WLogin()));
    expect(
      find.text('Continue with Apple'),
      kAppleSignInEnabled ? findsOneWidget : findsNothing,
    );

    await tester.pumpWidget(_host(store, const WAdvisorAgree()));
    await tester.pumpAndSettle();
    expect(
      find.text('Agree and sign in with Apple'),
      kAppleSignInEnabled ? findsOneWidget : findsNothing,
    );
    store.dispose();
  });
}
