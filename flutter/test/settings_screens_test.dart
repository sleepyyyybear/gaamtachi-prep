import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/history.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/services/reminder_scheduler.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/settings.dart';

Widget host(AppStore s, Widget child) {
  L10n.lang = AppLang.en;
  return StoreScope(
    store: s,
    child: LangScope(
      lang: AppLang.en,
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

Widget fullScreenHost(AppStore s, Widget child, {AppLang lang = AppLang.en}) {
  L10n.lang = lang;
  return StoreScope(
    store: s,
    child: LangScope(
      lang: lang,
      child: MaterialApp(home: child),
    ),
  );
}

void main() {
  testWidgets('privacy switch defaults are correct', (t) async {
    final store = AppStore(seedDemo: false);
    await t.pumpWidget(fullScreenHost(store, const PrivacyScreen()));

    final hideSwitch = find.ancestor(
      of: find.text('Hide the app when I leave it'),
      matching: find.byType(SwitchListTile),
    );
    expect(t.widget<SwitchListTile>(hideSwitch).value, isFalse);
    expect(find.text('Pet sounds and voice'), findsNothing);

    store.dispose();
  });

  testWidgets('settings hides account deletion and history, and renames pet', (
    t,
  ) async {
    final store = AppStore(seedDemo: false);
    await t.pumpWidget(fullScreenHost(store, const SettingsScreen()));

    expect(find.text('Change pet'), findsOneWidget);
    expect(find.text('Change animal or name'), findsNothing);
    expect(find.text('My history and settings'), findsNothing);
    expect(find.text('Delete my account and data'), findsNothing);
    await t.scrollUntilVisible(
      find.text('Log out'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Log out'), findsOneWidget);
    expect(find.byType(WLogOut), findsOneWidget);
    store.dispose();
  });

  testWidgets('pet settings labels are translated into Vietnamese', (t) async {
    final store = AppStore(seedDemo: false);
    await t.pumpWidget(
      fullScreenHost(store, const SettingsScreen(), lang: AppLang.vi),
    );

    expect(find.text('Đổi thú cưng'), findsOneWidget);
    expect(find.text('Cài đặt thú cưng'), findsOneWidget);

    await t.pumpWidget(
      fullScreenHost(store, const PetToneScreen(), lang: AppLang.vi),
    );
    expect(find.text('Cài đặt thú cưng'), findsNWidgets(2));

    store.dispose();
  });

  group('consent history', () {
    test('lists changes newest first, with no text', () {
      final s = AppStore(seedDemo: false);
      s.setConsent('advisor', true);
      s.setConsent('advisor', false);
      final h = s.consentHistory;
      expect(h.map((c) => '${c.scope}:${c.agreed}').toList(), [
        'advisor:false',
        'advisor:true',
      ]);
      expect(s.consentNow('advisor'), false);
      expect(s.consentNow('humanReview'), isNull);
      for (final e in s.log.where((e) => e.type == EventType.consentChanged)) {
        expect(e.payload.keys.toSet(), {'scope', 'value'});
      }
    });

    testWidgets('shows what was agreed and a log', (t) async {
      final s = AppStore(seedDemo: false);
      s.setLanguage(AppLang.en);
      s.setConsent(
        'backup',
        true,
      ); // Simulate a legacy provider-backup consent event.
      s.setConsent('advisor', true);
      await t.pumpWidget(host(s, const WConsentHistory()));
      expect(find.text('Backup'), findsNothing);
      expect(find.textContaining('Agreed'), findsWidgets);
      expect(find.text('Asked each time'), findsOneWidget);
      expect(find.textContaining('You agreed: AI Advisor'), findsOneWidget);
      await t.tap(find.text('Withdraw AI Advisor consent'));
      await t.pump();
      expect(s.consentNow('advisor'), false);
      expect(find.textContaining('You withdrew: AI Advisor'), findsOneWidget);
    });
  });

  testWidgets('Settings and Privacy have no cloud-provider backup controls', (
    t,
  ) async {
    final store = AppStore(seedDemo: false);
    await t.pumpWidget(fullScreenHost(store, const SettingsScreen()));
    for (final label in [
      'How Gaâmtachi works',
      'Consent history',
      'What Gaâmtachi remembers',
      'AI Advisor',
      'What the Advisor remembers',
      'Phone performance',
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text('Backup'), findsNothing);
    expect(find.text('My devices'), findsNothing);

    store.setSetting('widget', false);
    await t.pumpWidget(fullScreenHost(store, const PrivacyScreen()));
    expect(store.widgetEnabled, isTrue);
    expect(find.text('Home-screen widget'), findsNothing);
    expect(find.text('Add the widget'), findsNothing);
    expect(find.text('Encrypted backup'), findsNothing);
    expect(find.text('Sends my reminders'), findsOneWidget);

    store.dispose();
  });

  group('pet settings', () {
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

    testWidgets('includes pet sounds and voice without the old explanation', (
      t,
    ) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(fullScreenHost(s, const PetToneScreen()));

      final soundsSwitch = find.ancestor(
        of: find.text('Pet sounds and voice'),
        matching: find.byType(SwitchListTile),
      );
      expect(find.text('Pet settings'), findsWidgets);
      expect(t.widget<SwitchListTile>(soundsSwitch).value, isTrue);
      expect(find.text('On by default'), findsOneWidget);
      expect(
        find.text(
          'This only changes the extra nudges. The reminder at dose time is always sent.',
        ),
        findsNothing,
      );

      await t.tap(soundsSwitch);
      await t.pump();
      expect(s.p.settings['petSounds'], isFalse);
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

  group('account status and log out', () {
    test('log out erases this phone and goes to the first screen', () async {
      final s = AppStore(seedDemo: false);
      s.drafts['alias'] = 'An';
      s.register();
      expect(s.log, isNotEmpty);
      expect(await s.logOut(), LogOutOutcome.done);
      expect(s.log, isEmpty);
    });
  });
}
