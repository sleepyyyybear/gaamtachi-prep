---
sessionId: session-261202-181432-1met
---

# Requirements

### Overview & Goals
Unify the app’s appearance behind a user-selectable **System**, **Light**, or **Dark** mode. Apply the selection consistently to every screen, including the mission screens that currently force dark mode.

### Functional Requirements
- Add an Appearance choice under Settings with a clearly selected current option.
- Apply changes immediately across the app and persist the choice through the existing settings/event flow.
- Default users without a saved choice to **System**, which follows the device brightness.
- Provide translated labels for the new controls in the app’s existing English/Vietnamese localization setup.
- Keep foreground and semantic surface colors legible in both themes.

# Technical Design

### Current Implementation
- `lib/app/app.dart` supplies only `theme: buildTheme(dark: false)` to `MaterialApp`; `_onStore` currently rebuilds the root for language and lock-related changes, not appearance preferences.
- `lib/app/theme.dart` already defines light and dark palettes through `buildTheme({required bool dark})`.
- `WScaffold` in `lib/ui/kit.dart` wraps each screen in a theme with `dark` defaulting to `false`; three screens in `lib/ui/screens/mission.dart` explicitly set `dark: true`. Shared UI helpers already derive several colors from `Theme.of(context).brightness`, while other semantic-color widgets use fixed light palette values.
- `AppStore.setSetting` persists preferences as `settingChanged` events. `SettingsScreen`, `LanguageScreen`, `WLanguagePicker`, `lib/app/routes.dart`, and the routes in `GaamtachiApp` provide an established pattern for adding a dedicated preference screen. Vietnamese translations are maintained in `lib/l10n/vi.dart`.

### Key Decisions
- Store a typed three-state appearance preference in `AppStore`, backed by the existing `themeMode` setting key; an absent setting resolves to system mode.
- Make the root `MaterialApp` the single authority for theme selection. Remove screen-level theme forcing so the user's choice governs all routes.
- Reuse the dedicated settings-screen and selectable-picker pattern used for language rather than adding a new preference service.

### Proposed Changes
Add the Appearance entry and selection screen, persist selection through `AppStore`, and connect it to `MaterialApp.themeMode` with both existing palettes supplied. Ensure the root reacts to preference changes. Remove `WScaffold`’s local theme wrapper and explicit dark flags, then adapt remaining fixed foreground/background styling in shared widgets and affected custom widgets to the active brightness while retaining semantic distinctions.

### Architecture Diagram
```mermaid
graph LR
SettingsScreen --> AppStore
AppStore --> GaamtachiApp
GaamtachiApp --> MaterialApp
PlatformBrightness --> MaterialApp
MaterialApp --> WScaffold
WScaffold --> AllScreens
```

### Files
- Update `lib/store/app_store.dart`, `lib/app/app.dart`, `lib/app/routes.dart`, `lib/ui/kit.dart`, `lib/ui/screens/settings.dart`, and `lib/app/theme.dart`.
- Add translated appearance and mode labels in `lib/l10n/vi.dart`.
- Add or extend tests under `test/` for preference and app-wide behavior.

# Testing

### Validation Approach
- Verify the setting defaults to system, updates when a user selects each mode, and is replayed from the existing persisted settings flow.
- Widget-test that selecting a mode updates the app theme immediately, that system mode follows platform brightness, and mission routes no longer override the selected mode.
- Check representative shared semantic surfaces and text colors in light and dark modes, and confirm new labels follow English/Vietnamese localization conventions.

# Delivery Steps

### ✓ Step 1: Add persisted appearance preference and settings selection
Users can choose and save System, Light, or Dark from Settings.

- Add a typed three-state preference to `lib/store/app_store.dart`, backed by the existing `setSetting` event flow and defaulting to System when unset.
- Add an Appearance row and dedicated selection screen in `lib/ui/screens/settings.dart`, with a picker in `lib/ui/kit.dart` following `WLanguagePicker`.
- Register the screen in `lib/app/routes.dart` and the route table in `lib/app/app.dart`.
- Add Vietnamese translations in `lib/l10n/vi.dart` and tests for the default, selection, and persisted preference behavior.

### ✓ Step 2: Apply appearance globally and validate theme changes
The selected mode controls every screen immediately, with System following device brightness.

- Configure `MaterialApp` in `lib/app/app.dart` with the existing light and dark themes and the selected theme mode; ensure its store listener rebuilds on mode changes.
- Remove the forced local theme wrapper and `dark` override from `WScaffold` in `lib/ui/kit.dart`, including the explicit dark flags in `lib/ui/screens/mission.dart`.
- Update remaining fixed light-palette styling in shared and affected custom widgets to maintain readable contrast under either brightness.
- Add widget coverage for immediate switching, system brightness, and a mission screen inheriting the global choice; run relevant Flutter tests and analysis.