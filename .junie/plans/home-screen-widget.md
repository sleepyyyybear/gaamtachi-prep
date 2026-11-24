---
sessionId: session-261124-083054-1g9k
---

# Requirements

### Overview
Implement an optional home-screen widget for Android and iOS that shows the companion pet with a dynamic mood that reflects dose status, plus a neutral phrase. The pet's expression serves as a visual reminder to take pills: happy when on track, waiting when late or missed.

**Privacy trade-off**: unlike the original spec (lines 162–176), the widget now reveals dose status through the pet's expression. Anyone who can see the phone screen can tell if the user is on track or behind. The settings warning is updated to make this explicit.

### Spec Source
`docs/Gaâmtachi — Revised Architecture & Product Specification.md`, lines 162–176 ("Home-screen widget requirements") — modified per user request to include dynamic pet mood.

### Functional Requirements
- **Off by default** on both platforms. Toggle in "Privacy and reminders" screen.
- Shows the pet (dog or cat, matching the user's chosen species) with a **dynamic mood**:
  - **Happy** — dose is on track (due, taken on time, injection on schedule, event-ready with no active mission).
  - **Waiting** — dose is late, missed, away, or schedule is paused. The pet has worried eyebrows but is never upset.
- One neutral localized phrase ("Feed your pet", "Your pet says hi", or "Check in with your pet"). The phrase may rotate but must **never** depend on dose history, adherence, schedule, regimen, supply, clinic visits, mood, or any health state.
- No dates, times, streaks, counters, badges, progress bars, medication names, health icons, or warning states beyond the pet's expression.
- Tapping opens the app's neutral pet home screen — never a dose-log or PIN screen directly.
- No widget buttons or actions that log a dose.
- In-app fallback preview and instructions for adding the widget (neither platform allows auto-adding).
- Updated privacy warning in settings: "This puts your pet on your home screen. The pet's expression changes when a dose is late or missed, so anyone who can see your screen can tell your status."

### Privacy Requirements
- Widget receives only: schema version, locale, phrase identifier, pet-species identifier, **pet mood identifier**, last refresh time.
- **No** SQLCipher key, event log, dose data, reminder times, regimen, user name, account ID, PIN state, journal, AI memory, notification text, or medical data.
- If the display record is missing/invalid/stale, the widget renders a bundled generic happy dog and "Your pet says hi".
- Display record is deleted when the widget is disabled.

### Platform Support
- **iOS**: WidgetKit with App Group shared container. Small and medium layouts.
- **Android**: AppWidget with shared preferences. 2×2 and 4×2 cells.
- Both: light and dark appearance, Vietnamese and English, offline mode.

### Out of Scope
- Web (no home-screen widget concept).
- Interactive widget actions beyond tap-to-open.
- More than two moods (happy and waiting only — no sad, sick, or celebratory states).

# Technical Design

### Current Implementation
- The `PrivacyScreen` (`lib/ui/screens/settings.dart`, line 90) already has a placeholder `WSwitch('Home-screen widget', ...)` bound to setting `widget`.
- Pet species stored as `petSpecies` setting in `AppStore` (`lib/store/app_store.dart`, line 393–395).
- Language stored as `language` setting (`AppLang.en` / `AppLang.vi`, line 1398).
- Pet drawn with `CustomPainter` in `lib/ui/pet.dart` — no image assets exist for the pet.
- No `home_widget` or similar plugin in `pubspec.yaml`.
- No native widget code in Android or iOS projects.

### Key Decisions
- **`home_widget` package** for the Dart-to-native bridge. It abstracts both platforms with `SharedPreferences` (Android) and `UserDefaults` + App Group (iOS).
- **Static PNG assets** for the pet art. Pre-rendered images for each species × mood combination (dog-happy, dog-waiting, cat-happy, cat-waiting), placed in native asset directories. No Flutter rendering in the widget extension.
- **Phrase rotation**: The app writes a random phrase ID daily; the widget picks the phrase from a localized string table in the native extension.
- **Mood mapping**: The widget uses the same mood logic as the in-app home screens (`lib/ui/screens/home_states.dart`):
  - `happy` — HomeScreen (dose due), HomeInjectionScreen, HomeEventScreen, TakenScreen.
  - `waiting` — WaitingScreen (late), HomeMissedScreen, HomeAwayScreen, HomePausedScreen.
- **Privacy warning update**: The settings toggle description is updated to explicitly warn that the pet's expression reveals dose status.

### Data Flow
```
mermaid
graph LR
A[Flutter App] -->|home_widget.saveWidgetData| B[Display Record]
B -->|SharedPreferences| C[Android AppWidget]
B -->|UserDefaults + App Group| D[iOS WidgetKit]
C --> E[Happy pet PNG + neutral phrase]
D --> F[Happy pet PNG + neutral phrase]
```

### Display Record Schema
```dart
{
  'schema_version': 1,          // int, for future migration
  'locale': 'en' | 'vi',        // string
  'species': 'dog' | 'cat',     // string
  'mood': 'happy' | 'waiting',  // string, pet expression reflecting dose status
  'phrase_id': 0 | 1 | 2,       // int, index into phrase table
}
```

### File Structure
**New Dart files:**
- `lib/services/home_widget_service.dart` — writes the display record, handles enable/disable, refresh triggers

**New Android files:**
- `android/app/src/main/kotlin/com/gaamtachi/gaamtachi/GaamtachiWidget.kt` — AppWidget provider
- `android/app/src/main/res/xml/gaamtachi_widget_info.xml` — widget metadata (sizes, initial layout)
- `android/app/src/main/res/layout/gaamtachi_widget.xml` — RemoteViews layout (ImageView + TextView)
- `android/app/src/main/res/drawable-*` — pet PNG assets (dog/cat, light/dark)
- `android/app/src/main/res/values/strings_widget.xml` — English phrases
- `android/app/src/main/res/values-vi/strings_widget.xml` — Vietnamese phrases

**New iOS files:**
- `ios/GaamtachiWidget/` — WidgetKit extension target
  - `GaamtachiWidgetBundle.swift` — bundle entry
  - `GaamtachiWidget.swift` — small/medium widget view
  - `GaamtachiWidgetProvider.swift` — TimelineProvider
  - `Assets.xcassets/` — pet PNG assets (dog/cat, light/dark)
  - `Info.plist` — extension info
- `ios/Runner/` — update for App Group capability

**Modified files:**
- `flutter/pubspec.yaml` — add `home_widget` dependency
- `flutter/lib/main.dart` — initialize widget service on app start
- `flutter/lib/store/app_store.dart` — add `widgetEnabled` getter/setter and refresh trigger
- `flutter/lib/ui/screens/settings.dart` — wire the existing placeholder switch to real logic
- `flutter/android/app/src/main/AndroidManifest.xml` — register the AppWidget provider
- `flutter/ios/Runner/Info.plist` — add App Group entitlement
- `flutter/ios/Runner/entitlements/` — add App Group

### Widget Refresh Triggers
The app writes the display record after:
1. Onboarding complete (species chosen)
2. Locale change
3. App launch
4. Pet species change
5. Enabling/disabling the widget
6. Once daily while the app is available
7. After any dose event: taken, skipped, missed (slot closed), schedule pause/resume

The mood field is determined by checking which home state would be shown (`HomeRouterScreen` logic in `lib/ui/home_router.dart`):
- `happy`: HomeScreen (dose due), HomeInjectionScreen, HomeEventScreen, TakenScreen
- `waiting`: WaitingScreen (late), HomeMissedScreen, HomeAwayScreen, HomePausedScreen

### Native Widget Implementation
- **Android**: `AppWidgetProvider` reads from `SharedPreferences`, selects the correct pet drawable based on species + mood (e.g., `widget_pet_dog_happy` or `widget_pet_cat_waiting`), sets the ImageView and TextView. Tap opens the app via pending intent with `Intent.ACTION_MAIN`.
- **iOS**: WidgetKit `TimelineProvider` reads from `UserDefaults` in the App Group. Maps `phrase_id` to a localized string, `species` + `mood` to an image name. Returns a `Timeline` with entries spaced 1 hour apart. SwiftUI view shows the pet image and phrase. Tap opens the app via `URL` scheme.
- Both fall back to a generic happy dog + "Your pet says hi" if the data is missing.

# BDD Integration Test Plan

### Overview
The existing `integration_test/home_widget_e2e_test.dart` uses a benchmark reporter pattern but does not follow the BDD Gherkin style defined in `docs/Gaâmtachi — End-to-End User Journey Test Specification.md`. The spec has no Feature 11 for the home-screen widget.

This plan adds:
1. **Feature 11** to the BDD spec with Gherkin scenarios for the home-screen widget.
2. A **refactored integration test** that follows the BDD journey pattern with UI layer assertions and display record (event audit) assertions.
3. Entry in the **BDD Traceability & Quality Gate Matrix**.

### Feature 11: Home-Screen Widget Lifecycle (BDD Gherkin)

The new feature will be added to the spec after Feature 10, with the following Gherkin scenarios:

```
@critical @privacy @widget
Feature: Home-Screen Widget Lifecycle & Privacy Boundary

  Background:
    Given the app is installed fresh with a simulated clock at "2026-10-23 20:05:00"
    And the user has completed onboarding with daily regimen at "20:00"
    And the pet species is set to "dog"

  Scenario: Widget is off by default
    Given the user opens the "Privacy and reminders" screen
    Then the "Home-screen widget" switch is OFF
    And no widget display record exists in SharedPreferences/UserDefaults

  Scenario: Enable widget from settings
    Given the user is on the "Privacy and reminders" screen
    When the user taps the "Home-screen widget" switch to turn it ON
    Then the UI displays a privacy warning: "The pet's expression changes when a dose is late or missed"
    And the UI displays an "Add the widget" instructions card
    And the display record is written with schema version 1
    And the display record contains locale "en"
    And the display record contains species "dog"
    And the display record contains mood "happy"
    And the display record contains a phrase ID from the neutral phrase table
    And the display record contains NO health data, SQLCipher key, dose data, or reminder times

  Scenario: Mood transitions from happy to waiting (late dose)
    Given the widget is enabled with mood "happy"
    When the simulated clock advances 5 hours to "01:05" (late state)
    And the app refreshes the widget
    Then the home screen enters state "Home: dose waiting"
    And the display record mood is updated to "waiting"
    And the native widget would show a waiting pet image

  Scenario: Mood transitions from waiting to happy (dose taken)
    Given the widget is enabled with mood "waiting"
    And the home screen is in "Home: dose waiting" state
    When the user logs the dose via "I took it"
    And the app refreshes the widget
    Then the home screen returns to "Home: dose due" state
    And the display record mood is updated to "happy"
    And the native widget would show a happy pet image

  Scenario: Mood transitions to waiting (day missed)
    Given the widget is enabled with mood "happy"
    When the simulated clock advances past the moderate window to "14:00" the next day
    And the app refreshes the widget
    Then the home screen enters state "Home: a day missed"
    And the display record mood is updated to "waiting"

  Scenario: Mood transitions to waiting (schedule paused)
    Given the widget is enabled with mood "happy"
    When the user pauses the schedule
    And the app refreshes the widget
    Then the home screen enters state "Home: schedule paused"
    And the display record mood is updated to "waiting"

  Scenario: Species change updates widget
    Given the widget is enabled with species "dog"
    When the user changes pet species to "cat" in companion settings
    And the app refreshes the widget
    Then the display record species is updated to "cat"
    And the native widget would show a cat image

  Scenario: Locale change updates widget
    Given the widget is enabled with locale "en"
    When the user changes language to Vietnamese
    And the app refreshes the widget
    Then the display record locale is updated to "vi"
    And the native widget would show Vietnamese phrases

  Scenario: Disable widget clears display record
    Given the widget is enabled with a valid display record
    When the user taps the "Home-screen widget" switch to turn it OFF
    Then the display record is cleared (schema version 0)
    And the native widget falls back to generic happy dog

  @privacy
  Scenario: Privacy boundary verification
    Given the widget is enabled
    And the user has logged multiple doses and skips
    When the display record is read from SharedPreferences/UserDefaults
    Then the record contains ONLY: schema version, locale, species, mood, phrase ID
    And the record contains NO: SQLCipher key, event log, dose data, reminder times, regimen, user name, account ID, PIN state, journal, AI memory, notification text, or medical data

  Scenario: Phrase rotation is neutral
    Given the widget is enabled
    When the app refreshes the widget 20 times
    Then every phrase ID points to a neutral phrase from the table
    And no phrase depends on dose history, adherence, or health state

  Scenario: Fallback when display record is missing
    Given no display record exists in SharedPreferences/UserDefaults
    When the native widget extension reads the display record
    Then the widget renders a bundled generic happy dog
    And the widget displays "Your pet says hi" (English) or "Thú cưng chào bạn" (Vietnamese)
```

### Integration Test Structure

The refactored integration test will follow the BDD journey pattern from the spec:

**File**: `integration_test/journeys/widget_journey_test.dart` (new)

**Structure**:
- **TimeMachine harness** (from spec §3.2) — advances the simulated clock to trigger mood transitions.
- **WidgetAuditor** (new, similar to `EventAuditor` from spec §3.3) — reads the display record from SharedPreferences/UserDefaults via `HomeWidget.getWidgetData()`, verifies data integrity and privacy boundary.
- **UI layer assertions** — `expect(find.text(...))` for switch state, privacy warning, instructions card.
- **Display record assertions** — `WidgetAuditor.assertDisplayRecord()` for schema version, locale, species, mood, phrase ID.
- **Privacy boundary assertions** — `WidgetAuditor.assertNoHealthData()` — verifies the display record contains only the allowed fields.

**Mapping to Gherkin scenarios**:
| Gherkin Scenario | Test Method |
|---|---|
| Widget is off by default | `testWidgets('Widget is off by default', ...)` |
| Enable widget from settings | `testWidgets('Enable widget from settings', ...)` |
| Mood: happy → waiting (late) | `testWidgets('Mood transitions to waiting when late', ...)` |
| Mood: waiting → happy (taken) | `testWidgets('Mood transitions to happy when dose taken', ...)` |
| Mood: happy → waiting (missed) | `testWidgets('Mood transitions to waiting when day missed', ...)` |
| Mood: happy → waiting (paused) | `testWidgets('Mood transitions to waiting when paused', ...)` |
| Species change | `testWidgets('Species change updates widget', ...)` |
| Locale change | `testWidgets('Locale change updates widget', ...)` |
| Disable clears record | `testWidgets('Disable widget clears display record', ...)` |
| Privacy boundary | `testWidgets('Privacy boundary verification', ...)` |
| Phrase neutrality | `testWidgets('Phrase rotation is neutral', ...)` |
| Fallback | `testWidgets('Fallback when display record is missing', ...)` |

### Traceability Matrix Entry

Add to the BDD Traceability & Quality Gate Matrix (spec §4):

| BDD Feature ID | Product Spec Section | Critical Quality Gate | Automated Test File |
|---|---|---|---|
| **Feature 11: Home-Screen Widget** | Spec §6 (Privacy), §13 (Widget) | Gate 2 (Privacy Boundary & Mood Mapping) | `integration_test/journeys/widget_journey_test.dart` |

### Key Design Decisions

1. **Separate journey test file** — The existing `home_widget_e2e_test.dart` (benchmark reporter pattern) will remain for performance benchmarking. The new `widget_journey_test.dart` will follow the BDD pattern for readability and traceability.

2. **WidgetAuditor harness** — Mirrors the `EventAuditor` from the spec but reads from `HomeWidget.getWidgetData()` instead of the event log. Provides `assertDisplayRecord()`, `assertMood()`, `assertSpecies()`, `assertLocale()`, `assertPhraseId()`, and `assertNoHealthData()`.

3. **TimeMachine integration** — Uses the same `TimeMachine` harness from the spec to advance the clock, triggering mood transitions via `store.advance()`.

4. **Native widget rendering** — The test verifies the *data* the native widget would read (display record), not the native widget's rendering (which requires a device/emulator and cannot be tested from Flutter integration tests). The fallback behavior is verified by clearing the display record and reading it back.

# Delivery Steps

### ✓ Step 1: Add home_widget dependency and widget service
Add the `home_widget` package to `pubspec.yaml` and create the Dart service that manages the display record.
- Add `home_widget: ^0.6.0` (or latest) to `pubspec.yaml` dependencies.
- Create `lib/services/home_widget_service.dart` with:
  - `updateWidget()` — reads species, locale, current home state mood, picks a random phrase, writes the display record via `HomeWidget.saveWidgetData()`.
  - `enableWidget()` — registers the widget with the platform (calls `HomeWidget.registerWidgetBuilder()`).
  - `disableWidget()` — clears the display record and removes the widget where possible.
  - Phrase table: English and Vietnamese arrays of neutral phrases.
  - Mood determination: reads the current home state from the store to determine happy vs waiting mood (same logic as `HomeRouterScreen` in `lib/ui/home_router.dart`).
- Update `lib/store/app_store.dart`:
  - Add `bool get widgetEnabled => p.settings['widget'] == true`.
  - Add `setWidgetEnabled(bool on)` action that calls `home_widget_service.enable/disable()`.
  - Add `widgetMood` getter that returns 'happy' or 'waiting' based on current home state (dose due/taken = happy, late/missed/away/paused = waiting).
  - Call `updateWidget()` on app launch, locale change, species change, and after any dose event (taken, skipped, missed).
- Update `lib/ui/screens/settings.dart`:
  - Wire the existing `WSwitch('Home-screen widget', ...)` at line 90 to call `store.setWidgetEnabled()`.
  - Update the switch's description to: "This puts your pet on your home screen. The pet's expression changes when a dose is late or missed, so anyone who can see your screen can tell your status."
  - Add a "How to add the widget" info card with platform-specific instructions.

### ✓ Step 2: Implement Android AppWidget
Create the native Android home-screen widget that reads the display record and shows the pet with a phrase.
- Create `android/app/src/main/kotlin/com/gaamtachi/gaamtachi/GaamtachiWidget.kt`:
  - `AppWidgetProvider` subclass that reads from `SharedPreferences` (the keys written by `home_widget`).
  - Selects the correct pet drawable based on species + mood (e.g., `widget_pet_dog_happy`, `widget_pet_cat_waiting`).
  - Sets `ImageView` to the selected drawable and `TextView` to the localized phrase.
  - Falls back to generic happy dog + default phrase if data is missing.
  - Tap opens the app via pending intent with `Intent.ACTION_MAIN`.
- Create `android/app/src/main/res/xml/gaamtachi_widget_info.xml`:
  - Define 2×2 and 4×2 resize modes, minimum width/height.
- Create `android/app/src/main/res/layout/gaamtachi_widget.xml`:
  - `RemoteViews`-compatible layout: centered `ImageView` for the pet, `TextView` for the phrase, rounded background.
- Add pet PNG assets (2 species × 2 moods = 4 images):
  - `res/drawable/widget_pet_dog_happy.png` — smiling dog, closed eyes, open mouth.
  - `res/drawable/widget_pet_dog_waiting.png` — calm dog with worried eyebrows, small mouth.
  - `res/drawable/widget_pet_cat_happy.png` — smiling cat, closed eyes, wide mouth.
  - `res/drawable/widget_pet_cat_waiting.png` — calm cat with worried eyebrows, small mouth.
  - Each ~100×100px, matching the style from `lib/ui/pet.dart`.
- Add localized strings:
  - `res/values/strings_widget.xml` with phrase array (English).
  - `res/values-vi/strings_widget.xml` with phrase array (Vietnamese).
- Update `android/app/src/main/AndroidManifest.xml`:
  - Register `<receiver android:name=".GaamtachiWidget" android:exported="false">` with `<intent-filter android:name="android.appwidget.action.APPWIDGET_UPDATE">` and `<meta-data android:name="android.appwidget.provider" android:resource="@xml/gaamtachi_widget_info"/>`.

### ✓ Step 3: Implement iOS WidgetKit extension
Create the native iOS home-screen widget extension that reads the display record and shows the pet with a phrase.
- Create `ios/GaamtachiWidget/` as a new Xcode target (Widget Extension):
  - `GaamtachiWidgetBundle.swift` — `@main` bundle entry point.
  - `GaamtachiWidgetProvider.swift` — `TimelineProvider` that reads from `UserDefaults` suite (App Group). Maps `phrase_id` to a localized string, `species` + `mood` to an image name (e.g., `widget_pet_dog_happy`). Returns a `Timeline` with entries spaced 1 hour apart.
  - `GaamtachiWidget.swift` — SwiftUI `View` for small/medium sizes: centered pet `Image` (selected by species + mood), phrase `Text`, rounded background matching app theme. `NavigationLink` opens the app via URL scheme.
  - Fallback: generic happy dog + "Your pet says hi" if data is missing.
- Add pet PNG assets to `ios/GaamtachiWidget/Assets.xcassets/` (2 species × 2 moods = 4 images):
  - `widget_pet_dog_happy.png`, `widget_pet_dog_waiting.png`, `widget_pet_cat_happy.png`, `widget_pet_cat_waiting.png` (@1x/@2x/@3x).
  - Each matching the style from `lib/ui/pet.dart`.
- Configure App Group:
  - Update `ios/Runner/entitlements` to include `com.apple.security.application-groups` with group identifier (e.g., `group.com.gaamtachi.gaamtachi`).
  - The widget extension shares the same App Group.
- Update `ios/Runner/Info.plist` if needed for the App Group capability.
- Create the widget extension's `Info.plist` with bundle identifier and NSExtension point for WidgetKit.

### ✓ Step 4: Wire up refresh triggers and in-app preview
Connect all the refresh triggers and add an in-app preview with instructions for adding the widget.
- Update `lib/main.dart` to call `HomeWidgetService.initialize()` during app bootstrap, which registers the widget builder and performs the initial update.
- Update `lib/store/app_store.dart` to call `updateWidget()` after:
  - Onboarding complete (species chosen)
  - `setLanguage()` call
  - `setPetSpecies()` call
  - App foreground (in `didChangeAppLifecycleState`)
  - After any dose event: `logDose()`, `logSkip()`, dose missed (slot closed), schedule pause/resume
- Add a widget preview screen or card in `lib/ui/screens/settings.dart`:
  - Show a preview of what the widget looks like (using the same pet image and a sample phrase).
  - Platform-specific instructions: "Long-press your home screen → tap + → add Gaâmtachi" (iOS) / "Long-press your home screen → Widgets → add Gaâmtachi" (Android).
- Ensure the widget is disabled on app restore, logout, and device transfer (the `home_widget` package handles this by clearing data on disable).

### ✓ Step 5: Unit tests for widget service and store methods
Added comprehensive unit tests for the home-screen widget feature.
- `test/home_widget_test.dart` (new) — 19 tests:
  - Widget service pure logic: `moodFromHomeState()` for all states, `petImageName()` for all species×mood combos, `pickPhrase()` locale selection.
  - Store widget methods: widget off by default, toggle works, `widgetMood` covers all home states, species/locale switching.
  - Widget settings UI: `WSwitch` renders correctly, tapping enables/disables.
- `test/app_store_widget_test.dart` (new) — 38 tests:
  - `widgetEnabled` getter: off by default, true when set, false for null/false/non-boolean.
  - `widgetMood` getter: all home states including injection and eventReady, mood transitions, state changes after logDose/skipDose.
  - `setWidgetEnabled` method: enable, disable, multiple toggles.
  - `refreshWidget` method: does nothing when disabled, refreshes when enabled, works after species/language changes.
  - Widget refresh triggers: after setCompanion, setPetSpecies, setLanguage, logDose, skipDose.
  - Display record schema: correct species/locale strings, schema version, mood field.
  - Edge cases: demo data, mood consistency, state persistence.
- All 766 tests pass with no regressions.

### ✓ Step 6: Integration test for widget data flow
Created `integration_test/home_widget_e2e_test.dart` with 13 benchmark cases covering the complete widget lifecycle:
- Widget off by default, enable from settings UI, mood transitions (happy→waiting, waiting→happy), species change (dog→cat), locale change (en→vi), day missed, schedule paused, disable clears record, privacy boundary verification, mood determination logic coverage, pet image name mapping, phrase rotation neutrality.
- Performance SLA assertions: enable, refresh, disable operations must complete within 500ms.
- Benchmark reporter prints a detailed verification report at the end.

### ✓ Step 7: BDD journey test and spec update
Created the BDD-style integration test and updated the test specification document.
- `integration_test/journeys/widget_journey_test.dart` (new) — 12 BDD-style test scenarios following the Gherkin format from the spec:
  - TimeMachine harness using `store.advance()` for clock manipulation
  - WidgetAuditor harness for display record assertions (schema, locale, species, mood, phrase ID)
  - Privacy boundary verification via `assertNoHealthData()`
  - All 12 Gherkin scenarios from Feature 11 implemented as `testWidgets` calls
- `docs/Gaâmtachi — End-to-End User Journey Test Specification.md` — added Feature 11 with 12 Gherkin scenarios and updated the traceability matrix.
- `dart analyze` passes with no issues.