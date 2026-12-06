import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/history.dart';
import 'package:gaamtachi/app/backup_flags.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/services/reminder_scheduler.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/settings.dart';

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

Widget fullScreenHost(AppStore s, Widget child) => StoreScope(
  store: s,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(home: child),
  ),
);

void main() {
  group('consent history', () {
    test('lists changes newest first, with no text', () {
      final s = AppStore(seedDemo: false);
      s.setConsent('backup', true);
      s.setConsent('advisor', true);
      s.setConsent('advisor', false);
      final h = s.consentHistory;
      expect(h.map((c) => '${c.scope}:${c.agreed}').toList(), [
        'advisor:false',
        'advisor:true',
        'backup:true',
      ]);
      expect(s.consentNow('advisor'), false);
      expect(s.consentNow('humanReview'), isNull);
      for (final e in s.log.where((e) => e.type == EventType.consentChanged)) {
        expect(e.payload.keys.toSet(), {'scope', 'value'});
      }
    });

    testWidgets('shows what was agreed and a log', (t) async {
      final s = AppStore(seedDemo: false);
      s.setConsent('advisor', true);
      await t.pumpWidget(host(s, const WConsentHistory()));
      expect(find.textContaining('Agreed'), findsWidgets);
      expect(find.text('Asked each time'), findsOneWidget);
      expect(find.textContaining('You agreed: AI Advisor'), findsOneWidget);
      await t.tap(find.text('Withdraw AI Advisor consent'));
      await t.pump();
      expect(s.consentNow('advisor'), false);
      expect(find.textContaining('You withdrew: AI Advisor'), findsOneWidget);
    });
  });

  testWidgets('Settings and Privacy expose backup controls only when enabled', (
    t,
  ) async {
    final phone = Phone(InMemoryBackupProvider());
    final store = AppStore(
      repo: phone.repo,
      backup: phone.service,
      backupChoices: const [BackupProviderKind.drive],
      seedDemo: false,
    );

    expect(store.backupAvailable, kBackupEnabled);
    await t.pumpWidget(fullScreenHost(store, const SettingsScreen()));
    if (kBackupEnabled) {
      await t.scrollUntilVisible(
        find.text('Backup'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    }
    expect(find.text('Backup'), kBackupEnabled ? findsOneWidget : findsNothing);
    expect(
      find.text('My devices'),
      kBackupEnabled ? findsOneWidget : findsNothing,
    );

    await t.pumpWidget(fullScreenHost(store, const PrivacyScreen()));
    if (kBackupEnabled) {
      await t.scrollUntilVisible(
        find.text('Encrypted backup'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    }
    expect(
      find.text('Encrypted backup'),
      kBackupEnabled ? findsOneWidget : findsNothing,
    );

    store.dispose();
  });

  group('how firm Gaâmtachi is', () {
    test('standard unless changed, and bad values are ignored', () {
      final s = AppStore(seedDemo: false);
      expect(s.petTone, 'standard');
      s.setPetTone('loud');
      expect(s.petTone, 'standard');
      s.setPetTone('gentle');
      expect(s.petTone, 'gentle');
    });

    test(
      'changes only the extra nudges, never the reminder at dose time',
      () async {
        Future<(int, int)> counts(String tone) async {
          final rec = RecordingReminderScheduler();
          final s = AppStore(
            reminders: rec,
          ); // demo: daily dose at 20:00, now 20:05
          s.setPetTone(tone);
          await s.flush();
          final doses = rec.last
              .where((r) => r.kind == ReminderKind.dose)
              .length;
          final nudges = rec.last
              .where((r) => r.kind == ReminderKind.doseFollowUp)
              .length;
          return (doses, nudges);
        }

        final g = await counts('gentle');
        final st = await counts('standard');
        final sr = await counts('strict');
        expect(g.$2, 0);
        expect(st.$2, greaterThan(0));
        expect(sr.$2, greaterThan(st.$2));
        expect(g.$1, st.$1);
        expect(st.$1, sr.$1);
        expect(g.$1, greaterThan(0));
      },
    );

    testWidgets('tapping an option picks it', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WPetTone()));
      await t.tap(find.text('Gentle'));
      await t.pump();
      expect(s.petTone, 'gentle');
    });
  });

  group('journey', () {
    test('one step per milestone, all ahead on day zero', () {
      final s = AppStore(seedDemo: false);
      final j = s.journey;
      expect(j.map((x) => x.days).toList(), [7, 14, 30, 50, 100]);
      expect(j.every((x) => x.status == JourneyStatus.ahead), isTrue);
      expect(j.first.freeze, isTrue);
      expect(j[1].freeze, isFalse);
      expect(j.first.daysLeft, 7);
    });
  });

  group('backup line and log out', () {
    test('backup status', () {
      final s = AppStore(seedDemo: false);
      expect(s.backupIsOn, isFalse);
      expect(s.backupStatus, 'Off');
    });

    test('log out erases this phone and goes to the first screen', () async {
      final s = AppStore(seedDemo: false);
      s.drafts['alias'] = 'An';
      s.register();
      expect(s.log, isNotEmpty);
      expect(await s.logOut(), LogOutOutcome.done);
      expect(s.log, isEmpty);
    });

    testWidgets('the log out screen warns when there is no backup', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WLogOut()));
      expect(find.textContaining('cannot be restored'), findsOneWidget);
    });
  });
}
