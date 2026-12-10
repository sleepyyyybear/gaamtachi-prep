import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/app/backup_flags.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/data/backup/backup_key.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/services/privacy_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

import 'support/backup_support.dart';

Widget host(AppStore s, Widget child) => StoreScope(
  store: s,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  ),
);

AppStore storeOf(
  Phone p, {
  List<BackupProviderKind>? choices,
  PrivacyScreen? privacy,
}) => AppStore(
  repo: p.repo,
  backup: p.service,
  seedDemo: false,
  backupChoices: choices ?? const [BackupProviderKind.drive],
  backupJitter: () => const Duration(hours: 1),
  privacy: privacy ?? const NoopPrivacyScreen(),
);

Widget loginFlowHost(AppStore store) => StoreScope(
  store: store,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(
      onGenerateRoute: (settings) {
        final destination = switch (settings.name) {
          '/modelSetup' => 'Legacy model setup',
          R.companion => 'Companion destination',
          R.restore => 'Restore destination',
          _ => null,
        };
        if (destination == null) return null;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => Scaffold(body: Text(destination)),
        );
      },
      home: const Scaffold(body: WLogin()),
    ),
  ),
);

void main() {
  testWidgets(
    'backup screen, off: one button per place it can be kept, and the honest warning',
    (t) async {
      final s = storeOf(
        Phone(InMemoryBackupProvider()),
        choices: const [BackupProviderKind.drive, BackupProviderKind.icloud],
      );
      await t.pumpWidget(host(s, const WBackup()));
      await t.pumpAndSettle();
      expect(find.text('Back up with Google Drive'), findsOneWidget);
      expect(find.text('Back up with iCloud (Apple)'), findsOneWidget);
      expect(find.textContaining('cannot recover it'), findsOneWidget);
      expect(find.textContaining('optional'), findsOneWidget);
    },
    skip: !kBackupEnabled,
  );

  testWidgets('an Android phone is offered Google Drive only', (t) async {
    final s = storeOf(Phone(InMemoryBackupProvider()));
    await t.pumpWidget(host(s, const WBackup()));
    await t.pumpAndSettle();
    expect(find.text('Back up with Google Drive'), findsOneWidget);
    expect(find.textContaining('iCloud'), findsNothing);
  }, skip: !kBackupEnabled);

  testWidgets(
    'backup screen, on: where, status, key not saved warning, displaced notice',
    (t) async {
      final p = Phone(InMemoryBackupProvider());
      final s = storeOf(p);
      await t.runAsync(() async {
        s.register();
        await s.flush();
        await s.enableBackup(BackupProviderKind.drive);
      });
      await t.pumpWidget(host(s, const WBackup()));
      await t.pumpAndSettle();
      expect(find.text('Google Drive'), findsOneWidget);
      expect(find.textContaining('not saved your backup key'), findsOneWidget);
      expect(find.text('Back up now'), findsOneWidget);
      expect(find.text('Delete my backup'), findsOneWidget);
      expect(find.text('Use this phone'), findsNothing);
      s.backupDisplaced = true;
      s.touch();
      await t.pumpAndSettle();
      expect(find.text('Use this phone'), findsOneWidget);
      expect(find.textContaining('Nothing was erased'), findsOneWidget);
      s.dispose();
    },
    skip: !kBackupEnabled,
  );

  testWidgets(
    'the key screen shows 14 groups, keeps the window secure, and copies then clears',
    (t) async {
      final p = Phone(InMemoryBackupProvider());
      final privacy = RecordingPrivacyScreen();
      final s = storeOf(p, privacy: privacy);
      late String key;
      await t.runAsync(() async {
        s.register();
        await s.flush();
        await s.enableBackup(BackupProviderKind.drive);
        key = (await s.backupKeyText())!;
      });
      String? clipboard;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          if (call.method == 'Clipboard.getData') return {'text': clipboard};
          return null;
        },
      );
      await t.pumpWidget(host(s, const WBackupKey()));
      await t.pumpAndSettle();
      for (final g in key.split('-')) {
        expect(find.text(g), findsOneWidget);
      }
      await t.pump();
      expect(privacy.calls, contains(true));
      expect(find.textContaining('cannot recover it'), findsOneWidget);

      await t.tap(find.text('Copy the key'));
      await t.pump();
      expect(clipboard, key);
      expect(BackupKeyCodec.decode(clipboard!), isNotNull);
      await t.pump(const Duration(seconds: 61));
      await t.pump();
      expect(clipboard, '');

      await t.tap(find.text('I have saved my key'));
      await t.pumpAndSettle();
      expect(await s.backupKeySaved(), isTrue);
      s.dispose();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    },
    skip: !kBackupEnabled,
  );

  testWidgets('the key route is guarded when backup is unavailable', (t) async {
    final s = storeOf(Phone(InMemoryBackupProvider()));
    await t.pumpWidget(host(s, const WBackupKey()));
    await t.pumpAndSettle();
    expect(
      find.textContaining(kBackupEnabled ? 'no key' : 'unavailable'),
      findsOneWidget,
    );
    expect(find.text('Copy the key'), findsNothing);
  });

  testWidgets('restore: a bad key is explained and the phone is untouched', (
    t,
  ) async {
    final s = storeOf(Phone(InMemoryBackupProvider()));
    await t.pumpWidget(host(s, const WRestore()));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'ABCD-EFGH');
    await t.tap(find.text('Restore from Google Drive'));
    await t.pumpAndSettle();
    expect(find.textContaining('not complete'), findsOneWidget);
    expect(s.log, isEmpty);
  }, skip: !kBackupEnabled);

  testWidgets('disabled backup routes preserve local and cloud data', (
    t,
  ) async {
    final p = Phone(InMemoryBackupProvider());
    p.cloud.files['existing-backup'] = [1, 2, 3];
    await p.log('local-event');
    final cloudBefore = Map<String, List<int>>.from(p.cloud.files);
    final privacy = RecordingPrivacyScreen();
    final s = storeOf(p, privacy: privacy);

    await t.pumpWidget(host(s, const WBackup()));
    expect(find.text('Back up with Google Drive'), findsNothing);
    final privacyCallsBeforeKey = List<bool>.of(privacy.calls);
    await t.pumpWidget(host(s, const WBackupKey()));
    expect(find.text('Copy the key'), findsNothing);
    expect(privacy.calls, privacyCallsBeforeKey);
    await t.pumpWidget(host(s, const WRestore()));
    expect(find.byType(TextField), findsNothing);
    expect(privacy.calls, privacyCallsBeforeKey);
    expect(s.backup, isNull);
    expect(await p.repo.loadAll(), hasLength(1));
    expect(p.cloud.files, cloudBefore);
    s.dispose();
  }, skip: kBackupEnabled);

  testWidgets('the first screen requires sign-in with a provider', (t) async {
    final s = AppStore(
      seedDemo: false,
      session: AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: {
          IdentityKind.google: FakeIdentity(IdentityKind.google),
          IdentityKind.apple: FakeIdentity(IdentityKind.apple),
        },
        client: MockClient((r) async => http.Response('', 500)),
      ),
    );
    await t.pumpWidget(host(s, const WLogin()));
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Continue with Apple'), findsOneWidget);
    expect(find.text('Continue without signing in'), findsNothing);
    expect(find.textContaining('Sign in is required'), findsOneWidget);
    expect(find.textContaining('Google or Apple will know'), findsOneWidget);
  });

  testWidgets(
    'an Android phone shows Google only; a failed sign-in shows why and stays',
    (t) async {
      final s = AppStore(
        seedDemo: false,
        session: AdvisorSession(
          baseUrl: Uri.parse('https://advisor.test'),
          identities: {IdentityKind.google: FakeIdentity(IdentityKind.google)},
          client: MockClient((r) async => http.Response('', 500)),
        ),
      );
      await t.pumpWidget(host(s, const WLogin()));
      expect(find.text('Continue with Apple'), findsNothing);
      await t.tap(find.text('Continue with Google'));
      await t.pumpAndSettle();
      expect(find.textContaining('not working'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(s.log, isEmpty);
    },
  );

  testWidgets('cancelling sign-in stays on the welcome screen', (t) async {
    final google = FakeIdentity(IdentityKind.google)
      ..failWith = const IdentityCancelled();
    final s = AppStore(
      seedDemo: false,
      session: AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: {IdentityKind.google: google},
        client: MockClient((_) async => http.Response('', 500)),
      ),
    );
    await t.pumpWidget(loginFlowHost(s));

    await t.tap(find.text('Continue with Google'));
    await t.pumpAndSettle();

    expect(
      find.text('Sign-in was cancelled. Nothing was changed.'),
      findsOneWidget,
    );
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Companion destination'), findsNothing);
    expect(s.log, isEmpty);
    s.dispose();
  });

  testWidgets('with no sign-in provider, onboarding stays unavailable', (
    t,
  ) async {
    final s = AppStore(seedDemo: false);
    await t.pumpWidget(loginFlowHost(s));
    expect(
      find.text('Sign-in is not available in this build.'),
      findsOneWidget,
    );
    expect(find.text('Continue without signing in'), findsNothing);
    expect(find.text('Continue with Google'), findsNothing);
    expect(find.text('Continue with Apple'), findsNothing);
    expect(find.text('Companion destination'), findsNothing);
    s.dispose();
  });

  testWidgets('successful sign-in opens onboarding without model setup', (
    t,
  ) async {
    final s = AppStore(
      seedDemo: false,
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
      session: AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: {IdentityKind.google: FakeIdentity(IdentityKind.google)},
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'sessionToken': 'gs1.t', 'expiresIn': 86400}),
            200,
          ),
        ),
      ),
    );
    await t.pumpWidget(loginFlowHost(s));
    await t.tap(find.text('Continue with Google'));
    await t.pumpAndSettle();
    expect(find.text('Companion destination'), findsOneWidget);
    expect(find.text('Legacy model setup'), findsNothing);
    expect(
      s.log.any((event) => event.type == EventType.accountCreated),
      isTrue,
    );
    s.dispose();
  });

  testWidgets(
    'signing in with an existing backup opens restore without model setup',
    (t) async {
      final cloud = InMemoryBackupProvider();
      final existingPhone = Phone(cloud);
      final existingStore = storeOf(existingPhone);
      await t.runAsync(() async {
        existingStore.register();
        await existingStore.flush();
        await existingStore.enableBackup(BackupProviderKind.drive);
      });

      final phone = Phone(cloud);
      final store = AppStore(
        repo: phone.repo,
        backup: phone.service,
        seedDemo: false,
        backupChoices: const [BackupProviderKind.drive],
        backupJitter: () => const Duration(hours: 1),
        modelManifestJson: '{}',
        installModelBundle: () async {},
        isModelBundleInstalled: () async => true,
        session: AdvisorSession(
          baseUrl: Uri.parse('https://advisor.test'),
          identities: {IdentityKind.google: FakeIdentity(IdentityKind.google)},
          client: MockClient(
            (request) async => request.url.path.startsWith('/v1/auth/')
                ? http.Response(
                    jsonEncode({'sessionToken': 'gs1.t', 'expiresIn': 86400}),
                    200,
                  )
                : http.Response('', 204),
          ),
        ),
      );

      await t.pumpWidget(loginFlowHost(store));
      await t.tap(find.text('Continue with Google'));
      await t.pumpAndSettle();
      expect(find.text('Restore destination'), findsOneWidget);
      expect(find.text('Legacy model setup'), findsNothing);
      existingStore.dispose();
      store.dispose();
    },
    skip: !kBackupEnabled,
  );
}
