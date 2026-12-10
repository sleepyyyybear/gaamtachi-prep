import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/app/backup_flags.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/backup_support.dart';

const drive = BackupProviderKind.drive;

void main() {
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
        final s = AppStore(seedDemo: false);
        expect(await s.agreeToAdvisor(), isNull);
        expect(s.advisorConsented, isTrue);
      },
    );

    test(
      'agreeing signs in, tells the server, then records it on the phone',
      () async {
        final s = AppStore(seedDemo: false, session: session());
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
      final s = AppStore(seedDemo: false, session: session());
      await s.agreeToAdvisor(IdentityKind.google);
      s.setConsent('advisor', false);
      await Future<void>.delayed(Duration.zero);
      expect(await s.agreeToAdvisor(), isNull);
      expect(google.signIns, 1);
    });

    test('cancelling the sign-in records nothing', () async {
      final s = AppStore(seedDemo: false, session: session());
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
        final s = AppStore(seedDemo: false, session: session());
        final m = await s.agreeToAdvisor(IdentityKind.google);
        expect(m, contains('not working'));
        expect(s.advisorConsented, isFalse);
      },
    );

    test('offline: a message and nothing recorded', () async {
      final s = AppStore(
        seedDemo: false,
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
        final s = AppStore(seedDemo: false, session: session());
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
      final s = AppStore(seedDemo: false, session: session());
      await s.agreeToAdvisor(IdentityKind.google);
      consentStatus = 500;
      s.setConsent('advisor', false);
      await Future<void>.delayed(Duration.zero);
      expect(s.advisorConsented, isFalse);
    });

    test(
      'deleting Advisor data erases on the server, then turns the Advisor off',
      () async {
        final s = AppStore(seedDemo: false, session: session());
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
        final s = AppStore(seedDemo: false, session: session());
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
      final s = AppStore(seedDemo: false, session: session(store: store));
      await s.agreeToAdvisor(IdentityKind.google);
      s.eraseThisPhone();
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(await store.read(), isNull);
    });
  });

  group('backup through the store', () {
    // A long jitter keeps the automatic upload timer out of the way, so each test decides when to sync.
    AppStore storeOf(Phone p) => AppStore(
      repo: p.repo,
      backup: p.service,
      seedDemo: false,
      backupJitter: () => const Duration(hours: 1),
    );

    test(
      'turning backup on records consent, uploads, and shows the key',
      () async {
        final p = Phone(InMemoryBackupProvider());
        final s = storeOf(p);
        s.register();
        await s.flush();
        expect(s.backupIsOn, isFalse);
        expect(await s.enableBackup(drive), isNull);
        await s.flush();
        expect(s.backupIsOn, isTrue);
        expect(s.consentNow('backup'), isTrue);
        expect(await s.backupKeyText(), isNotNull);
        expect(await s.backupKeySaved(), isFalse);
        await s.markBackupKeySaved();
        expect(await s.backupKeySaved(), isTrue);
        expect(p.cloud.files.keys, contains('chunk-000000.bin'));
        s.dispose();
      },
    );

    test(
      'without a backup service the store says so and does nothing',
      () async {
        final s = AppStore(seedDemo: false);
        expect(await s.enableBackup(drive), contains('not available'));
        expect(await s.backupKeyText(), isNull);
        expect(
          await s.restoreFromBackup(drive, 'x'),
          contains('not available'),
        );
        expect(await s.deleteBackup(), isNull);
      },
    );

    test(
      'an existing backup is not overwritten and the message says how to restore',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final sa = storeOf(a);
        sa.register();
        await sa.flush();
        await sa.enableBackup(drive);
        final b = Phone(cloud);
        final sb = storeOf(b);
        expect(
          await sb.enableBackup(drive),
          contains('I already have a backup'),
        );
        expect(sb.backupIsOn, isFalse);
        sa.dispose();
        sb.dispose();
      },
    );

    test('restoring on a new phone brings the log back', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      final sa = storeOf(a);
      sa.register();
      sa.setSetting('petTone', 'gentle');
      await sa.flush();
      await sa.enableBackup(drive);
      final key = (await sa.backupKeyText())!;

      final b = Phone(cloud);
      final sb = storeOf(b);
      expect(
        await sb.restoreFromBackup(drive, 'AAAA-BBBB'),
        contains('not complete'),
      );
      expect(sb.log, isEmpty);
      expect(await sb.restoreFromBackup(drive, key), isNull);
      expect(sb.log.any((e) => e.type == EventType.accountCreated), isTrue);
      expect(sb.petTone, 'gentle');
      sa.dispose();
      sb.dispose();
    });

    test(
      'another phone taking over shows a notice; "Use this phone" clears it; nothing is erased',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final sa = storeOf(a);
        sa.register();
        await sa.flush();
        await sa.enableBackup(drive);
        final b = Phone(cloud);
        await storeOf(b).restoreFromBackup(drive, (await sa.backupKeyText())!);

        sa.setSetting('petTone', 'strict');
        await sa.flush();
        final r = await sa.syncBackup();
        expect(r!.ok, isFalse);
        expect(sa.backupDisplaced, isTrue);
        expect(sa.backupNotice, contains('Another phone'));
        expect(sa.log, isNotEmpty);

        expect(await sa.useThisPhone(), isNull);
        expect(sa.backupDisplaced, isFalse);
        sa.dispose();
      },
    );

    test(
      'a lapsed cloud sign-in gives a notice that names where to fix it',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final s = storeOf(a);
        s.register();
        await s.flush();
        await s.enableBackup(drive);
        cloud.failWith = const BackupAuthLost('expired');
        s.setSetting('petTone', 'gentle');
        await s.flush();
        await s.syncBackup();
        expect(s.backupNotice, contains('Settings > Backup'));
        s.dispose();
      },
    );

    test(
      'deleting the backup turns it off; offline it says so and keeps the key',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final s = storeOf(a);
        s.register();
        await s.flush();
        await s.enableBackup(drive);
        cloud.failWith = Exception('offline');
        expect(await s.deleteBackup(), contains('Could not reach'));
        expect(s.backupIsOn, isTrue);
        expect(await s.deleteBackup(), isNull);
        await s.flush();
        expect(s.backupIsOn, isFalse);
        expect(cloud.files, isEmpty);
        s.dispose();
      },
    );

    test(
      'log out uploads first, then erases the phone and its key; the cloud copy stays',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final s = storeOf(a);
        s.register();
        await s.flush();
        await s.enableBackup(drive);
        s.setSetting('petTone', 'strict');
        await s.flush();
        expect(await s.logOut(), LogOutOutcome.done);
        await s.flush();
        expect(s.log, isEmpty);
        expect(await a.keys.read(), isNull);
        expect(
          cloud.files.keys.where((n) => n.startsWith('chunk-')),
          hasLength(2),
        ); // the last upload went up as a second chunk
        s.dispose();
      },
    );

    test(
      'log out with no connection erases nothing; "log out anyway" does',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final s = storeOf(a);
        s.register();
        await s.flush();
        await s.enableBackup(drive);
        s.setSetting('petTone', 'strict');
        await s.flush();
        cloud.failWith = Exception('offline');
        expect(await s.logOut(), LogOutOutcome.couldNotUpload);
        expect(s.log, isNotEmpty);
        cloud.failWith = Exception('offline');
        expect(await s.logOut(force: true), LogOutOutcome.done);
        expect(s.log, isEmpty);
        s.dispose();
      },
    );
  }, skip: !kBackupEnabled);

  group('first screen sign-in', () {
    late FakeIdentity google;
    late FakeIdentity apple;
    late int exchangeStatus;

    AdvisorSession session() => AdvisorSession(
      baseUrl: Uri.parse('https://advisor.test'),
      identities: {IdentityKind.google: google, IdentityKind.apple: apple},
      client: MockClient(
        (r) async => r.url.path.startsWith('/v1/auth/')
            ? (exchangeStatus == 200
                  ? http.Response(
                      jsonEncode({'sessionToken': 'gs1.t', 'expiresIn': 86400}),
                      200,
                    )
                  : http.Response('', exchangeStatus))
            : http.Response('', 204),
      ),
    );

    AppStore make(Phone p, {List<BackupProviderKind>? choices}) => AppStore(
      repo: p.repo,
      backup: p.service,
      session: session(),
      seedDemo: false,
      backupChoices:
          choices ??
          const [BackupProviderKind.drive, BackupProviderKind.icloud],
      backupJitter: () => const Duration(hours: 1),
    );

    setUp(() {
      google = FakeIdentity(IdentityKind.google);
      apple = FakeIdentity(IdentityKind.apple);
      exchangeStatus = 200;
    });

    test(
      'a new person: signs in, the start is logged, a backup is turned on in the matching cloud',
      () async {
        final p = Phone(InMemoryBackupProvider());
        final s = make(p);
        final r = await s.signInAtStart(IdentityKind.google);
        await s.flush();
        expect(r.choice, StartChoice.done);
        expect(r.message, isNull);
        expect(
          s.log.where((e) => e.type == EventType.accountCreated),
          hasLength(1),
        );
        expect(s.backupIsOn, isTrue);
        expect(await s.backupProvider(), BackupProviderKind.drive);
        expect(await s.advisorSignedIn(), isTrue);
        expect(
          s.advisorConsented,
          isFalse,
        ); // signing in is not consent to the Advisor
        s.dispose();
      },
      skip: !kBackupEnabled,
    );

    test('Apple backs up to iCloud', () async {
      final p = Phone(InMemoryBackupProvider(kind: BackupProviderKind.icloud));
      final s = make(p);
      await s.signInAtStart(IdentityKind.apple);
      expect(await s.backupProvider(), BackupProviderKind.icloud);
      s.dispose();
    }, skip: !kBackupEnabled);

    test(
      'an existing backup is found: restore is offered, nothing is logged or turned on',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        final sa = AppStore(
          repo: a.repo,
          backup: a.service,
          seedDemo: false,
          backupJitter: () => const Duration(hours: 1),
        );
        sa.register();
        await sa.flush();
        await sa.enableBackup(drive);
        final key = (await sa.backupKeyText())!;

        final b = Phone(cloud);
        final sb = make(b);
        final r = await sb.signInAtStart(IdentityKind.google);
        expect(r.choice, StartChoice.restore);
        expect(r.kind, BackupProviderKind.drive);
        expect(sb.log, isEmpty);
        expect(sb.backupIsOn, isFalse);
        expect(await sb.restoreFromBackup(r.kind!, key), isNull);
        expect(
          sb.log.where((e) => e.type == EventType.accountCreated),
          hasLength(1),
        ); // the old one, not a second
        sa.dispose();
        sb.dispose();
      },
      skip: !kBackupEnabled,
    );

    test('a failed sign-in stays on the screen and records nothing', () async {
      final s = make(Phone(InMemoryBackupProvider()));
      google.failWith = const IdentityCancelled();
      final r = await s.signInAtStart(IdentityKind.google);
      expect(r.choice, StartChoice.failed);
      expect(r.message, contains('cancelled'));
      expect(s.log, isEmpty);
      exchangeStatus = 500;
      google.failWith = null;
      expect(
        (await s.signInAtStart(IdentityKind.google)).choice,
        StartChoice.failed,
      );
      expect(s.log, isEmpty);
    });

    test(
      'cloud trouble after sign-in: the person is told and can retry, nothing is logged',
      () async {
        final cloud = InMemoryBackupProvider();
        final p = Phone(cloud);
        final s = make(p);
        cloud.failWith = Exception('offline');
        var r = await s.signInAtStart(IdentityKind.google);
        expect(r.choice, StartChoice.failed);
        expect(r.message, contains('Check your connection'));
        cloud.failWith = const BackupAuthLost('denied');
        r = await s.signInAtStart(IdentityKind.google);
        expect(r.choice, StartChoice.failed);
        expect(r.message, contains('not allowed'));
        expect(s.log, isEmpty);
      },
      skip: !kBackupEnabled,
    );

    test(
      'a provider this phone does not offer just goes on without a backup',
      () async {
        final p = Phone(InMemoryBackupProvider());
        final s = make(p, choices: const [BackupProviderKind.drive]);
        final r = await s.signInAtStart(IdentityKind.apple);
        expect(r.choice, StartChoice.done);
        expect(s.backupIsOn, isFalse);
        expect(
          s.log.where((e) => e.type == EventType.accountCreated),
          hasLength(1),
        );
      },
    );

    test('a missing sign-in provider cannot create an account', () async {
      final s = AppStore(seedDemo: false);
      final result = await s.signInAtStart(IdentityKind.google);
      expect(result.choice, StartChoice.failed);
      expect(result.message, contains('not available'));
      expect(s.log.where((e) => e.type == EventType.accountCreated), isEmpty);
      expect(google.signIns + apple.signIns, 0);
    });
  });
}
