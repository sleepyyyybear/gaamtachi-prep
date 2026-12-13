import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/help_topics.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/setup_validation.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/vi.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

void main() {
  setUp(() => L10n.lang = AppLang.en);
  tearDown(() => L10n.lang = AppLang.en);

  group('tr', () {
    test('English returns the key and fills in values', () {
      expect(tr('Saved'), 'Saved');
      expect(tr('{n} pills left', {'n': 5}), '5 pills left');
    });

    test(
      'Vietnamese returns the line, fills in values, and falls back to English',
      () {
        L10n.lang = AppLang.vi;
        expect(tr('Saved'), 'Đã lưu');
        expect(tr('{n} pills left', {'n': 5}), 'Còn 5 viên');
        expect(
          tr('Some line nobody translated'),
          'Some line nobody translated',
        );
        expect(tr('Some {x} line', {'x': 1}), 'Some 1 line');
      },
    );

    test(
      'every line keeps the same {values} as its English key and is not empty',
      () {
        final names = RegExp(r'\{\w+\}');
        kVi.forEach((k, v) {
          expect(v.trim().isNotEmpty, isTrue, reason: k);
          expect(
            names.allMatches(v).map((m) => m[0]).toList()..sort(),
            names.allMatches(k).map((m) => m[0]).toList()..sort(),
            reason: k,
          );
        });
      },
    );

    test('names of the languages and the pet are never translated', () {
      L10n.lang = AppLang.vi;
      expect(tr('English'), 'English');
      expect(tr('Tiếng Việt'), 'Tiếng Việt');
      expect(tr('Gaâmtachi'), 'Gaâmtachi');
    });

    test('appearance labels are translated into Vietnamese', () {
      L10n.lang = AppLang.vi;
      expect(tr('Appearance'), 'Giao diện');
      expect(tr('System'), 'Theo hệ thống');
      expect(tr('Light'), 'Sáng');
      expect(tr('Dark'), 'Tối');
    });
  });

  group('safety wording exists in Vietnamese', () {
    test('every help topic line', () {
      for (final t in kHelpTopics) {
        for (final line in [
          t.chip,
          t.title,
          t.body,
          if (t.next != null) t.next!,
        ]) {
          expect(kVi.containsKey(line), isTrue, reason: line);
        }
      }
    });

    test('the fixed chat lines and reminder texts', () {
      for (final k in [
        kDefaultReminderText,
        kSupplyReminderText,
        kTestReminderText,
        'Hi! I can answer questions about taking your pills, but my AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.',
        'AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.',
        'Oh no, are you okay? Let\'s find the right help.',
        'This matters more than an answer from me. Let\'s find the right help.',
        'That sounds heavy. I\'m here, and you don\'t have to rush. If you want to talk to someone, tap Help any time.',
      ]) {
        expect(kVi.containsKey(k), isTrue, reason: k);
      }
    });
  });

  group('store', () {
    test('appearance defaults to system and saves each selected mode', () {
      final s = AppStore(seedDemo: false);
      expect(s.appearanceMode, AppearanceMode.system);

      for (final mode in AppearanceMode.values) {
        s.setAppearanceMode(mode);
        expect(s.appearanceMode, mode);
        expect(s.log.last.type, EventType.settingChanged);
        expect(s.log.last.payload, {'key': 'themeMode', 'value': mode.name});
      }
    });

    test('language defaults to Vietnamese and saves an explicit choice', () {
      final s = AppStore(seedDemo: false);
      expect(s.lang, AppLang.vi);
      s.setLanguage(AppLang.en);
      expect(L10n.lang, AppLang.en);
      expect(s.lang, AppLang.en);
      s.setLanguage(AppLang.vi);
      expect(s.lang, AppLang.vi);
      expect(AppStore(seedDemo: false).lang, AppLang.vi);
    });

    test('device language does not override the Vietnamese default or a choice', () {
      final s = AppStore(seedDemo: false)..useDeviceLanguage('en');
      expect(s.lang, AppLang.vi);
      s.setLanguage(AppLang.en);
      s.useDeviceLanguage('vi');
      expect(s.lang, AppLang.en);
      expect(
        (AppStore(seedDemo: false)..useDeviceLanguage('fr')).lang,
        AppLang.vi,
      );
    });

    test('messages and statuses follow the language', () {
      final s = AppStore(seedDemo: false);
      s.setLanguage(AppLang.en);
      s.drafts['pills'] = '12';
      s.startEvent();
      expect(s.scheduleTitle, 'Pills around sex (2-1-1)');
      s.setLanguage(AppLang.vi);
      expect(s.scheduleTitle, 'Uống thuốc quanh lúc quan hệ (2-1-1)');
      expect(SetupValidator.pills('0'), 'Hãy nhập số viên thuốc trong lọ.');
    });

    test('dates are written the local way', () {
      final s = AppStore(seedDemo: false);
      s.setLanguage(AppLang.en);
      s.drafts['testDate'] = '2026-10-23';
      s.saveTest();
      expect(s.lastTestText, 'Oct 23');
      s.setLanguage(AppLang.vi);
      expect(s.lastTestText, '23 thg 10');
    });

    test('reminder wording is Vietnamese when the app is', () {
      L10n.lang = AppLang.vi;
      expect(ReminderPlanner.cleanWording(null), 'Đến giờ cho thú cưng ăn rồi');
    });

    test('what the person types is never changed', () {
      final s = AppStore(seedDemo: false);
      s.setLanguage(AppLang.vi);
      s.sendPet('Scarf');
      expect(s.petChat.firstWhere((m) => m.who == 'me').text, 'Scarf');
    });
  });

  group('widgets', () {
    Widget host(AppStore s, Widget child) => StoreScope(
      store: s,
      child: MaterialApp(
        home: Scaffold(
          body: LangScope(lang: L10n.lang, child: child),
        ),
      ),
    );

    testWidgets('a button shows the Vietnamese text', (t) async {
      final s = AppStore(seedDemo: false)..setLanguage(AppLang.vi);
      await t.pumpWidget(host(s, const WBtn('Save')));
      expect(find.text('Lưu'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('a language scope overrides the global default', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(
        StoreScope(
          store: s,
          child: const LangScope(
            lang: AppLang.en,
            child: MaterialApp(home: Scaffold(body: WBtn('Save'))),
          ),
        ),
      );
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Lưu'), findsNothing);
      s.dispose();
    });

    testWidgets('the language picker switches the store', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WLanguagePicker()));
      await t.tap(find.text('Tiếng Việt'));
      await t.pump();
      expect(s.lang, AppLang.vi);
    });

    testWidgets('the appearance picker shows and updates the selected mode', (
      t,
    ) async {
      final s = AppStore(seedDemo: false)..setLanguage(AppLang.en);
      await t.pumpWidget(host(s, const WAppearancePicker()));
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);

      await t.tap(find.text('Dark'));
      await t.pump();

      expect(s.appearanceMode, AppearanceMode.dark);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    });
  });
}
