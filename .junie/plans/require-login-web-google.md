---
sessionId: session-261206-203819-eevn
---

# Requirements

### Goal
Require Google or Apple sign-in before a new user can enter the onboarding flow, add Google sign-in for web, and keep Apple sign-in hidden behind a default-off feature flag until it is tested.

### Scope
- Remove the “Continue without signing in” route and copy; failed or unavailable sign-in must not advance into the app.
- Provide web Google sign-in so browser users are not stranded by the current empty identity-provider list. Keep web cloud backup off; web Google login authenticates access only.
- Read the Google OAuth client ID consumed by Flutter from a Dart build variable, following the existing `LOCAL_AI_ALPHA` convention; do not hard-code it in the app.
- Hide Apple sign-in in both onboarding and Advisor-consent choices by default. Apple sign-in availability is independent of the backup flag.
- Put all cloud-backup UI and execution behind a separate default-off `BACKUP_ENABLED` Dart build flag; enabling it restores the existing Drive/iCloud features where supported. Do not delete local data or cloud backups when the flag is off.
- Hide the Phone performance entry on the Settings page when `LOCAL_AI_ALPHA` is false; show it when enabled. Keep the scope to the Settings entry only, without changing `PerformanceScreen` itself or its direct route.
- Update affected tests, translations, and product documentation. Preserve the existing `AdvisorSession` token exchange and native Google sign-in behavior; backend `GOOGLE_CLIENT_IDS` remains server-side configuration.

### Acceptance Criteria
- A new user reaches the companion/onboarding flow only after successful sign-in; cancellation or failure stays on the sign-in screen with appropriate feedback.
- Web Google sign-in produces an identity token accepted by the existing server session exchange; no guest continuation remains.
- Flutter obtains the Google OAuth client ID from a documented `--dart-define` build variable; an omitted value is handled as unavailable configuration rather than using a hard-coded placeholder.
- The default build does not offer Apple sign-in or cloud backup. Enabling `APPLE_SIGN_IN_ENABLED` exposes Apple login only; enabling `BACKUP_ENABLED` exposes supported backup UI and provider functionality independently.
- With backup disabled, existing local event storage remains available, no cloud provider access or background upload occurs, and existing backup data is not erased; enabling backup restores existing behavior.
- The Settings page omits the Phone performance entry when `LOCAL_AI_ALPHA` is false and exposes it when enabled; the screen and direct route remain unchanged.

# Technical Design

### Initial Implementation (before this plan's changes)
`SettingsScreen` in `flutter/lib/ui/screens/settings.dart` imports `kLocalAiAlphaEnabled` from `device_profile.dart`, but currently always displays the `Phone performance` row that routes to `R.performance`. `PerformanceScreen` already gates its on-device model setup section with the same flag; its existing content and route are distinct from whether the Settings entry is shown.
`WLogin` in `flutter/lib/ui/backup_widgets.dart` builds buttons from `AppStore.advisorSignInChoices`, starts authentication through `signInAtStart()`, and currently routes guest users through `startWithoutAccount()`. `AppStore` defines those choices from `AdvisorSession.available`; `AdvisorSession.signIn()` exchanges the provider ID token with `POST /v1/auth/google` or `/v1/auth/apple`.

Native `openAdvisorSession()` in `flutter/lib/app/backup_wiring.dart` wires `GoogleIdentity` and adds `AppleIdentity` on iOS. The same Google identity also supports Drive backup, while `backupChoicesForThisPhone()` exposes Drive/iCloud providers. `openProductionStore()` in `flutter/lib/app/bootstrap_io.dart` opens `BackupService`, starts `WorkmanagerBackgroundBackup`, and calls `syncBackup()` at startup. `AppStore` schedules background work from persisted backup consent; `WBackup` in `flutter/lib/ui/backup_widgets.dart` renders backup controls, and `flutter/lib/ui/screens/settings.dart` exposes the Backup entry and encrypted-backup switch. The SQLCipher event repository is obtained through `BackupService.repo`, so local event persistence must continue when cloud backup is disabled. `kGoogleServerClientId` is currently a hard-coded placeholder in `backup_wiring.dart`; `flutter/lib/models/device_profile.dart` and `flutter/lib/services/llm_trace.dart` demonstrate compile-time Dart environment configuration. Conditional bootstrap in `flutter/lib/app/bootstrap.dart` selects `bootstrap_io.dart` or `bootstrap_web.dart`; web currently creates an empty identity map and no backup choices. `google_identity.dart` uses the native-style `authenticate()` flow, so web needs a supported browser-specific Google button/token adapter. The backend already validates Google token audiences against `GOOGLE_CLIENT_IDS` and exposes the existing auth endpoint.

### Proposed Changes
- Gate only the `Phone performance` row in `SettingsScreen` on `kLocalAiAlphaEnabled`; do not change `PerformanceScreen` contents or route behavior.
- Add a browser Google sign-in UI and web `IdentityPort` adapter, wire it into `flutter/lib/app/bootstrap_web.dart`, and feed its ID token into the existing `AdvisorSession` exchange. Read the Google OAuth client ID used by Flutter from a compile-time Dart variable (e.g. `String.fromEnvironment('GOOGLE_CLIENT_ID')`), shared by native `serverClientId` and browser client configuration where applicable. If unset, treat Google sign-in as unavailable rather than falling back to a hard-coded placeholder. Keep backend `GOOGLE_CLIENT_IDS` as server-side audience configuration; do not add a new backend auth flow or web Drive backup.
- Add conditional browser-safe model-loader and model-downloader implementations at the shared `AppStore` import boundary, so web compilation excludes the native FFI-backed model stack while native behavior remains unchanged.
- Remove the guest action and `AppStore.startWithoutAccount()`. Keep the user on `WLogin` after failed authentication, and show an explicit unavailable message if a build has no providers or required Google configuration. Adjust login and backup-error copy so it no longer promises guest access or web backup.
- Add `APPLE_SIGN_IN_ENABLED` in native provider wiring using the existing `bool.fromEnvironment` pattern (`LOCAL_AI_ALPHA` / `LLM_TRACE_CONTENT`); default it to `false` and leave a code note that Apple login is awaiting testing. Gate only the Apple identity entry; whether iCloud backup is offered is controlled separately by the backup feature flag.
- Define the default-off `BACKUP_ENABLED` Dart flag in a platform-neutral shared module, re-exported by `flutter/lib/app/backup_wiring.dart` so web-safe UI/store code can use it without importing native IO wiring. When false, provide no backup choices, hide Backup navigation/toggles and backup-key entry points in `flutter/lib/ui/screens/settings.dart` and `flutter/lib/ui/backup_widgets.dart`, and guard direct backup routes/actions. Keep `BackupService.repo` available to bootstrap local SQLCipher storage, but do not expose the service to `AppStore`; skip startup sync and app-store scheduling, and make any already-registered Workmanager callback exit without opening a provider or uploading. Do not erase stored local/cloud backup state. When true, preserve existing supported Drive/iCloud behavior.
- Update onboarding, settings, and background-backup tests plus relevant Vietnamese strings, `flutter/README.md`, web-bootstrap comments, and `docs/Gaâmtachi — Revised Architecture & Product Specification.md` to document mandatory sign-in, Google web support, the Google client build variable, and the independent backup flag.

### Architecture Diagram
```mermaid
graph LR
  WLogin[WLogin] --> WebButton[Web Google button]
  WebButton --> WebIdentity[Web IdentityPort]
  WebIdentity --> Session[AdvisorSession]
  Session --> API[Existing Google auth endpoint]
  NativeWiring[Native provider wiring] --> Session
  AppleFlag[Apple feature flag] --> NativeWiring
  Session --> Choices[AppStore provider choices]
  Choices --> WLogin
  BackupFlag[Backup feature flag] --> BackupChoices[Backup choices and UI]
  BackupFlag --> BackupJobs[Startup and background jobs]
  BackupChoices --> BackupService[BackupService]
  BackupJobs --> BackupService
  BackupService --> LocalRepo[SQLCipher event repository]
  AlphaFlag[LOCAL_AI_ALPHA] --> PerformanceEntry[Settings performance entry]
```

### Risks
- Web OAuth requires the correct authorized origin and the build-supplied public client ID to be accepted by the backend audience configuration; keep the ID public-only and rely on backend token verification. Missing Flutter build configuration must not silently use a placeholder.
- Web sign-in must not imply Drive backup availability: `bootstrap_web.dart` keeps its empty backup choices, and the login copy must reflect that distinction.
- Hiding only the Backup settings row is insufficient: persisted consent and previously registered background tasks could continue cloud access. Gate the `AppStore` sync/scheduling paths and make the worker callback a no-op while disabled, without deleting local history or existing cloud backups.

# Testing

### Validation Approach
- Verify `SettingsScreen` conditionally displays the Phone performance row according to `kLocalAiAlphaEnabled`; retain the existing check that direct `R.performance` routing and screen contents are unaffected.
- Update `flutter/test/backup_screens_test.dart`, `flutter/test/intro_test.dart`, and onboarding coverage in `flutter/integration_test/app_e2e_test.dart` to assert that guest continuation is absent and sign-in is required before proceeding.
- Test the web identity adapter with a controlled Google credential and verify that `AdvisorSession` still sends the ID token to the existing endpoint; run Flutter checks with the Google client-ID build variable supplied and confirm the missing-variable path is unavailable/handled safely.
- Verify no-provider and failed/cancelled sign-in states remain on the login screen, and successful web sign-in proceeds without offering unsupported cloud backup.
- Verify Apple is omitted in the default configuration while Google remains available; Apple login and backup flags must be independently testable. Do not exercise the Apple sign-in flow in this change; the feature-flag note records that testing is deferred.
- With `BACKUP_ENABLED` unset, verify Backup navigation, toggles, and backup-key entry points are hidden, no backup provider is opened, startup sync/scheduling is skipped, a previously scheduled worker exits without cloud access, and local SQLCipher history remains available. With the flag enabled, verify supported providers and existing backup UI still work and stored backup state is not erased.
- Update stale guest-flow expectations and the offline backup error assertion in `flutter/test/store_cloud_test.dart`; add relevant store/background coverage and retain existing checks in `flutter/test/advisor_session_test.dart`.

# Delivery Steps

### ✓ Step 1: Add web Google sign-in through the existing session contract
The web build offers Google sign-in and exchanges its ID token through the existing Advisor session endpoint.
- Add a browser-supported Google sign-in button and web `IdentityPort` adapter, using the provider-supported web UI/token flow.
- Read the Flutter Google OAuth client ID from a compile-time Dart variable, following `String.fromEnvironment` conventions; use it for native `serverClientId` and web client setup as applicable, and handle an unset value without a hard-coded placeholder.
- Wire the web identity into `flutter/lib/app/bootstrap_web.dart` while leaving web backup choices empty.
- Isolate native model-loader and downloader imports from the browser build with conditional facades and no-op web implementations; keep native model setup behavior unchanged.
- Document `flutter run/build --dart-define=GOOGLE_CLIENT_ID=<public-client-id>` usage in `flutter/README.md`; keep backend `GOOGLE_CLIENT_IDS` in server environment configuration and retain the existing `/v1/auth/google` contract.
- Validate token exchange and configured/missing build-variable behavior with adapter/session tests and run the Flutter web build checks.

### ✓ Step 2: Make sign-in mandatory in the onboarding entry flow
New users cannot enter onboarding through a guest route, and unavailable sign-in is explained clearly.
- Remove “Continue without signing in” from `flutter/lib/ui/backup_widgets.dart` and remove `AppStore.startWithoutAccount()` from `flutter/lib/store/app_store.dart`.
- Keep failed or cancelled sign-in on the entry screen; show an unavailable-provider message when no provider is wired or the required Google client ID is missing.
- Remove guest assurances and revise the backup lookup failure message; distinguish web sign-in from unsupported web backup.
- Update related tests in `flutter/test/backup_screens_test.dart`, `flutter/test/intro_test.dart`, `flutter/test/store_cloud_test.dart`, and `flutter/integration_test/app_e2e_test.dart`, plus `flutter/lib/l10n/vi.dart`, `flutter/README.md`, and the architecture documentation.

### ✓ Step 3: Gate Apple login behind a default-off feature flag
Apple identity login is hidden by default across provider-choice screens, independently of cloud-backup availability.
- Add the `APPLE_SIGN_IN_ENABLED` compile-time flag in `flutter/lib/app/backup_wiring.dart`, defaulting to `false` following existing `bool.fromEnvironment` conventions.
- Include `AppleIdentity` in the session identity map only when the flag is enabled on iOS; let the separate backup flag control whether iCloud backup is exposed.
- Add the requested code note that Apple sign-in testing is deferred, and verify Apple provider choices are controlled only by this login flag.

### ✓ Step 4: Hide cloud backup behind a default-off feature flag
The default build exposes no cloud-backup controls or background uploads while preserving local event storage and existing backup data.
- Add `BACKUP_ENABLED` as a default-false `bool.fromEnvironment` build flag in a platform-neutral shared module and re-export it from `flutter/lib/app/backup_wiring.dart`; document the opt-in `--dart-define` in `flutter/README.md`.
- Gate provider choices, Backup/settings navigation and switches, direct backup routes/actions, backup-key entry points, onboarding restore/key routing, and store-level sync/scheduling in `flutter/lib/app/bootstrap_io.dart`, `flutter/lib/store/app_store.dart`, `flutter/lib/ui/backup_widgets.dart`, and `flutter/lib/ui/screens/settings.dart`.
- Keep the SQLCipher event repository available from `BackupService.repo`, but pass no `BackupService` to `AppStore` when backup is off; suppress initial sync and ensure the Workmanager task is cancelled or safely returns without provider access while disabled.
- Verify disabled and enabled configurations, including that disabling backup neither deletes local history nor erases existing cloud backups, and update relevant UI/store/background tests.

### ✓ Step 5: Hide Phone performance from Settings outside the alpha build
The Settings page shows the Phone performance entry only when `LOCAL_AI_ALPHA` is enabled; the existing screen and route remain unchanged.
- In `flutter/lib/ui/screens/settings.dart`, conditionally include the `WRow('Phone performance', to: R.performance)` entry using the existing `kLocalAiAlphaEnabled` constant.
- Add Settings visibility assertions to the alpha-gated UI coverage in `flutter/test/lazy_model_routing_test.dart` or equivalent Settings widget tests, checking behavior in builds with and without the flag.
- Keep `PerformanceScreen` contents and direct `R.performance` route behavior unchanged; verify the existing route test continues to pass.