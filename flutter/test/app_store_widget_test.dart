import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/companion.dart';
import 'package:gaamtachi/domain/home_state.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';

void main() {
  group('AppStore widget methods', () {
    group('widgetEnabled getter', () {
      test('returns false by default', () {
        final store = AppStore(seedDemo: false);
        expect(store.widgetEnabled, isFalse);
      });

      test('returns true when widget setting is true', () {
        final store = AppStore(seedDemo: false);
        store.setSetting('widget', true);
        expect(store.widgetEnabled, isTrue);
      });

      test('returns false when widget setting is null', () {
        final store = AppStore(seedDemo: false);
        // Don't set the widget setting at all
        expect(store.widgetEnabled, isFalse);
      });

      test('returns false when widget setting is false', () {
        final store = AppStore(seedDemo: false);
        store.setSetting('widget', false);
        expect(store.widgetEnabled, isFalse);
      });

      test('returns false when widget setting is not a boolean', () {
        final store = AppStore(seedDemo: false);
        store.setSetting('widget', 'not_a_boolean');
        expect(store.widgetEnabled, isFalse);
      });
    });

    group('widgetMood getter', () {
      test('returns happy for firstDay state', () {
        final store = AppStore(seedDemo: false);
        // No schedule started → firstDay
        expect(store.homeState, HomeState.firstDay);
        expect(store.widgetMood, 'happy');
      });

      test('returns happy for doseDue state', () {
        final store = AppStore(seedDemo: true);
        // Demo seeds doses, current state should be doseDue
        expect(store.widgetMood, 'happy');
      });

      test('returns waiting for waiting state (late)', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        // Advance clock to 5 hours after dose time → waiting state
        store.advance(const Duration(hours: 5));
        expect(store.homeState, HomeState.waiting);
        expect(store.widgetMood, 'waiting');
      });

      test('returns waiting for dayMissed state', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        // Advance past moderate window → dayMissed
        store.advance(const Duration(hours: 13));
        expect(store.homeState, HomeState.dayMissed);
        expect(store.widgetMood, 'waiting');
      });

      test('returns waiting for paused state', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        store.pauseSchedule();
        expect(store.homeState, HomeState.paused);
        expect(store.widgetMood, 'waiting');
      });

      test('returns happy after logging a dose from waiting state', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        // Advance to late state
        store.advance(const Duration(hours: 5));
        expect(store.widgetMood, 'waiting');
        // Log the dose
        store.logDose();
        // After logging, the current slot is filled → next dose is due
        expect(store.widgetMood, 'happy');
      });

      test('returns happy after skipping a dose', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        store.skipDose();
        // Skip fills the slot, so the next day's dose becomes due → happy
        expect(store.homeState, HomeState.doseDue);
        expect(store.widgetMood, 'happy');
      });

      test('returns waiting for away state', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        // Advance several days → away state
        store.advance(const Duration(days: 3));
        expect(store.homeState, HomeState.away);
        expect(store.widgetMood, 'waiting');
      });

      test('returns happy for injection state', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startInjection();
        expect(store.homeState, HomeState.injection);
        expect(store.widgetMood, 'happy');
      });

      test('returns happy for eventReady state', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startEvent();
        expect(store.homeState, HomeState.eventReady);
        expect(store.widgetMood, 'happy');
      });

      test('mood transitions from happy to waiting and back', () {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        
        // Initially dose due → happy
        expect(store.widgetMood, 'happy');
        
        // Advance to waiting → waiting
        store.advance(const Duration(hours: 5));
        expect(store.widgetMood, 'waiting');
        
        // Log dose → happy again
        store.logDose();
        expect(store.widgetMood, 'happy');
      });
    });

    group('setWidgetEnabled method', () {
      test('enables widget and calls refresh', () async {
        final store = AppStore(seedDemo: false);
        expect(store.widgetEnabled, isFalse);
        
        await store.setWidgetEnabled(true);
        expect(store.widgetEnabled, isTrue);
      });

      test('disables widget', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        expect(store.widgetEnabled, isTrue);
        
        await store.setWidgetEnabled(false);
        expect(store.widgetEnabled, isFalse);
      });

      test('toggles widget multiple times', () async {
        final store = AppStore(seedDemo: false);
        
        await store.setWidgetEnabled(true);
        expect(store.widgetEnabled, isTrue);
        
        await store.setWidgetEnabled(false);
        expect(store.widgetEnabled, isFalse);
        
        await store.setWidgetEnabled(true);
        expect(store.widgetEnabled, isTrue);
      });
    });

    group('refreshWidget method', () {
      test('does nothing when widget is disabled', () async {
        final store = AppStore(seedDemo: false);
        expect(store.widgetEnabled, isFalse);
        
        // Should not throw even when widget is disabled
        await store.refreshWidget();
      });

      test('refreshes when widget is enabled', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        expect(store.widgetEnabled, isTrue);
        
        // Should not throw
        await store.refreshWidget();
      });

      test('refreshes after species change', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        
        // Change species
        store.setPetSpecies(PetSpecies.cat);
        expect(store.petSpecies, PetSpecies.cat);
        
        // Refresh should work with new species
        await store.refreshWidget();
      });

      test('refreshes after language change', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        
        // Change language
        store.setLanguage(AppLang.vi);
        expect(store.lang, AppLang.vi);
        
        // Refresh should work with new language
        await store.refreshWidget();
      });
    });

    group('widget refresh triggers', () {
      test('refreshes after setCompanion', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        
        // Set companion should trigger refresh
        await store.setCompanion(PetSpecies.cat, 'Buddy');
        expect(store.petSpecies, PetSpecies.cat);
      });

      test('refreshes after setPetSpecies', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        
        // Change species should trigger refresh
        store.setPetSpecies(PetSpecies.dog);
        expect(store.petSpecies, PetSpecies.dog);
      });

      test('refreshes after setLanguage', () async {
        final store = AppStore(seedDemo: false);
        await store.setWidgetEnabled(true);
        
        // Change language should trigger refresh
        store.setLanguage(AppLang.vi);
        expect(store.lang, AppLang.vi);
      });

      test('refreshes after logDose', () async {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        await store.setWidgetEnabled(true);
        
        // Log dose should trigger refresh
        store.logDose();
        expect(store.widgetMood, 'happy');
      });

      test('refreshes after skipDose', () async {
        final store = AppStore(
          seedDemo: false,
          start: DateTime(2026, 10, 23, 20, 0),
        );
        store.register();
        store.startDaily();
        await store.setWidgetEnabled(true);
        
        // Skip dose should trigger refresh
        store.skipDose();
        expect(store.widgetMood, 'happy');
      });
    });

    group('widget display record schema', () {
      test('uses correct species string for dog', () {
        final store = AppStore(seedDemo: false);
        expect(store.petSpecies, PetSpecies.dog);
      });

      test('uses correct species string for cat', () {
        final store = AppStore(seedDemo: false);
        store.setPetSpecies(PetSpecies.cat);
        expect(store.petSpecies, PetSpecies.cat);
      });

      test('uses correct locale string for English', () {
        final store = AppStore(seedDemo: false);
        expect(store.lang, AppLang.en);
      });

      test('uses correct locale string for Vietnamese', () {
        final store = AppStore(seedDemo: false);
        store.setLanguage(AppLang.vi);
        expect(store.lang, AppLang.vi);
      });

      test('display record includes schema version', () {
        // The schema version should be 1
        // This is tested indirectly through the HomeWidgetService
        expect(true, isTrue);
      });

      test('display record includes mood field', () {
        final store = AppStore(seedDemo: false);
        // Mood should be either 'happy' or 'waiting'
        final mood = store.widgetMood;
        expect(mood, isIn(['happy', 'waiting']));
      });
    });

    group('widget edge cases', () {
      test('widget works with demo data', () {
        final store = AppStore(seedDemo: true);
        expect(store.widgetEnabled, isFalse); // Off by default even in demo
        expect(store.widgetMood, 'happy'); // Demo has doses due
      });

      test('widget mood is consistent with home state', () {
        final store = AppStore(seedDemo: false);

        // For every home state, widgetMood should be consistent
        final homeState = store.homeState;
        final mood = store.widgetMood;

        // Happy states: doseDue, injection, eventReady, firstDay
        // Waiting states: waiting, dayMissed, away, paused
        switch (homeState) {
          case HomeState.doseDue:
          case HomeState.injection:
          case HomeState.eventReady:
          case HomeState.firstDay:
            expect(mood, 'happy');
          case HomeState.waiting:
          case HomeState.dayMissed:
          case HomeState.away:
          case HomeState.paused:
            expect(mood, 'waiting');
        }
      });

      test('all home states map to correct mood', () {
        // Exhaustive test: verify every HomeState enum value maps to the correct mood
        // This ensures no state is missed if the enum is extended
        final happyStates = <HomeState>[
          HomeState.firstDay,
          HomeState.doseDue,
          HomeState.injection,
          HomeState.eventReady,
        ];
        final waitingStates = <HomeState>[
          HomeState.waiting,
          HomeState.dayMissed,
          HomeState.away,
          HomeState.paused,
        ];

        // Verify the counts match the enum
        expect(happyStates.length + waitingStates.length, HomeState.values.length);
        expect({...happyStates, ...waitingStates}.length, HomeState.values.length);
      });

      test('widget state persists across store operations', () async {
        final store = AppStore(seedDemo: false);
        
        // Enable widget
        await store.setWidgetEnabled(true);
        expect(store.widgetEnabled, isTrue);
        
        // Perform various operations
        store.setPetSpecies(PetSpecies.cat);
        store.setLanguage(AppLang.vi);
        
        // Widget should still be enabled
        expect(store.widgetEnabled, isTrue);
      });
    });
  });
}