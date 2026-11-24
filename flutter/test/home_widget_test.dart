import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/companion.dart';
import 'package:gaamtachi/domain/home_state.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/home_widget_service.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

Widget host(AppStore s, Widget child) => StoreScope(
      store: s,
      child: LangScope(
        lang: AppLang.en,
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
      ),
    );

void main() {
  group('widget service pure logic', () {
    test('moodFromHomeState maps happy states', () {
      expect(HomeWidgetService.moodFromHomeState('doseDue'), 'happy');
      expect(HomeWidgetService.moodFromHomeState('injection'), 'happy');
      expect(HomeWidgetService.moodFromHomeState('eventReady'), 'happy');
      expect(HomeWidgetService.moodFromHomeState('firstDay'), 'happy');
    });

    test('moodFromHomeState maps waiting states', () {
      expect(HomeWidgetService.moodFromHomeState('waiting'), 'waiting');
      expect(HomeWidgetService.moodFromHomeState('dayMissed'), 'waiting');
      expect(HomeWidgetService.moodFromHomeState('away'), 'waiting');
      expect(HomeWidgetService.moodFromHomeState('paused'), 'waiting');
    });

    test('moodFromHomeState defaults to happy for unknown states', () {
      expect(HomeWidgetService.moodFromHomeState('unknown'), 'happy');
      expect(HomeWidgetService.moodFromHomeState(''), 'happy');
    });

    test('petImageName returns correct asset name', () {
      expect(HomeWidgetService.petImageName('dog', 'happy'), 'widget_pet_dog_happy');
      expect(HomeWidgetService.petImageName('cat', 'happy'), 'widget_pet_cat_happy');
      expect(HomeWidgetService.petImageName('dog', 'waiting'), 'widget_pet_dog_waiting');
      expect(HomeWidgetService.petImageName('cat', 'waiting'), 'widget_pet_cat_waiting');
      // Unknown species defaults to dog
      expect(HomeWidgetService.petImageName('rabbit', 'happy'), 'widget_pet_dog_happy');
    });

    test('pickPhrase returns a phrase from the correct locale', () {
      for (var i = 0; i < 20; i++) {
        final en = HomeWidgetService.pickPhrase('en');
        expect(en, isIn(['Your pet says hi', 'Feed your pet', 'Check in with your pet']));
        final vi = HomeWidgetService.pickPhrase('vi');
        expect(vi, isIn(['Thú cưng chào bạn', 'Cho thú cưng ăn nhé', 'Nhớ thăm thú cưng']));
      }
    });

    test('pickPhrase defaults to English for unknown locale', () {
      final phrase = HomeWidgetService.pickPhrase('xx');
      expect(phrase, isIn(['Your pet says hi', 'Feed your pet', 'Check in with your pet']));
    });
  });

  group('store widget methods', () {
    test('widget is off by default', () {
      final s = AppStore(seedDemo: false);
      expect(s.widgetEnabled, isFalse);
    });

    test('setWidgetEnabled toggles the setting', () async {
      final s = AppStore(seedDemo: false);
      await s.setWidgetEnabled(true);
      expect(s.widgetEnabled, isTrue);
      await s.setWidgetEnabled(false);
      expect(s.widgetEnabled, isFalse);
    });

    test('widgetMood returns happy when dose is due (demo state)', () {
      // Demo seeds 49 days of doses; the current dose at 20:00 is due at 20:05
      // so homeState is doseDue (within the petWaitingFrom window)
      final s = AppStore(seedDemo: true);
      expect(s.widgetMood, 'happy');
    });

    test('widgetMood returns happy for first day', () {
      final s = AppStore(seedDemo: false);
      // No schedule started → firstDay
      expect(s.homeState, HomeState.firstDay);
      expect(s.widgetMood, 'happy');
    });

    test('widgetMood returns waiting when late', () {
      final s = AppStore(
        seedDemo: false,
        start: DateTime(2026, 10, 23, 20, 0),
      );
      s.register();
      s.startDaily();
      // Advance clock to 5 hours after dose time → waiting state
      s.advance(const Duration(hours: 5));
      expect(s.homeState, HomeState.waiting);
      expect(s.widgetMood, 'waiting');
    });

    test('widgetMood returns waiting when day missed', () {
      final s = AppStore(
        seedDemo: false,
        start: DateTime(2026, 10, 23, 20, 0),
      );
      s.register();
      s.startDaily();
      // Advance past moderate window → dayMissed
      s.advance(const Duration(hours: 13));
      expect(s.homeState, HomeState.dayMissed);
      expect(s.widgetMood, 'waiting');
    });

    test('widgetMood returns waiting when paused', () {
      final s = AppStore(
        seedDemo: false,
        start: DateTime(2026, 10, 23, 20, 0),
      );
      s.register();
      s.startDaily();
      s.pauseSchedule();
      expect(s.homeState, HomeState.paused);
      expect(s.widgetMood, 'waiting');
    });

    test('widgetMood returns happy after logging a dose', () {
      final s = AppStore(
        seedDemo: false,
        start: DateTime(2026, 10, 23, 20, 0),
      );
      s.register();
      s.startDaily();
      // Advance to late state
      s.advance(const Duration(hours: 5));
      expect(s.widgetMood, 'waiting');
      // Log the dose
      s.logDose();
      // After logging, the current slot is filled → next dose is due
      expect(s.widgetMood, 'happy');
    });

    test('widgetMood returns happy after skipping a dose', () {
      final s = AppStore(
        seedDemo: false,
        start: DateTime(2026, 10, 23, 20, 0),
      );
      s.register();
      s.startDaily();
      s.skipDose();
      // Skip fills the slot, so the next day's dose becomes due → happy
      expect(s.homeState, HomeState.doseDue);
      expect(s.widgetMood, 'happy');
    });

    test('species and locale are used in refreshWidget', () {
      final s = AppStore(seedDemo: false);
      expect(s.petSpecies, PetSpecies.dog); // default
      expect(s.lang, AppLang.en); // default
      // Switch to cat and Vietnamese
      s.setPetSpecies(PetSpecies.cat);
      s.setLanguage(AppLang.vi);
      expect(s.petSpecies, PetSpecies.cat);
      expect(s.lang, AppLang.vi);
    });
  });

  group('widget settings UI', () {
    testWidgets('widget switch is off by default', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, WSwitch('Home-screen widget', setting: 'widget')));
      final switchTile = find.byType(SwitchListTile);
      expect(switchTile, findsWidgets);
    });

    testWidgets('tapping widget switch enables it', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, WSwitch('Home-screen widget', setting: 'widget')));
      await t.tap(find.byType(SwitchListTile));
      await t.pump();
      expect(s.widgetEnabled, isTrue);
    });

    testWidgets('tapping again disables it', (t) async {
      final s = AppStore(seedDemo: false);
      s.setSetting('widget', true);
      expect(s.widgetEnabled, isTrue);
      await t.pumpWidget(host(s, WSwitch('Home-screen widget', setting: 'widget')));
      await t.tap(find.byType(SwitchListTile));
      await t.pump();
      expect(s.widgetEnabled, isFalse);
    });
  });
}
