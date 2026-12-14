---
sessionId: session-261214-084640-rcix
---

# Requirements

### Goal
Remove `--dart-define` as the source of Google and Apple sign-in configuration across Android, iOS, and web, while keeping Google Sign-In correctly configured for the Advisor backend.

### Scope
- **Mobile:** Use native build configuration for Google on Android and iOS, and for Apple enablement on iOS. Apple sign-in remains unavailable on Android.
- **Web:** Remove the Google client ID Dart define and load its public client ID from same-origin runtime configuration. Support Cloudflare Pages and on-prem hosting with the same response contract.
- **Unchanged:** Other build-time settings such as `ADVISOR_BASE_URL`, and backend `GOOGLE_CLIENT_IDS` audience validation, remain independently configured.

### Acceptance Criteria
- Native mobile builds enable Google only when its required native configuration is present; Apple visibility follows the iOS native enable setting.
- Web Google setup no longer depends on a Flutter compile-time define; missing/invalid runtime config leaves the app usable without Google sign-in.
- Runtime web config contains only public OAuth identifiers, never backend credentials or secrets.
- After implementation, update `README.md` and add a focused `docs/sign_in_configuration.md` guide explaining the iOS, Android, Cloudflare Pages, and on-prem configuration paths; link the README to the guide.

# Technical Design

### Current Implementation
`lib/app/advisor_config.dart` reads `GOOGLE_CLIENT_ID` with `String.fromEnvironment`; `lib/app/identity_wiring.dart` uses it for `GoogleIdentity` and reads `APPLE_SIGN_IN_ENABLED` with `bool.fromEnvironment`. `lib/app/bootstrap_io.dart` opens the mobile session synchronously. `lib/app/bootstrap_web.dart` initializes browser Google sign-in from the same Dart define. iOS already has Xcode OAuth build settings and plist substitutions in `ios/Runner/Info.plist`; `ios/Runner/AppDelegate.swift` currently registers plugins for an implicit Flutter engine. Android has no Google OAuth setting in `android/app/build.gradle.kts`; `android/app/src/main/kotlin/com/gaamtachi/gaamtachi/MainActivity.kt` already registers a method channel for privacy settings. The README documents the current Dart defines and Cloudflare Pages deployment. Existing `docs/clinic_research.md` and `docs/local_ai_alpha.md` do not cover sign-in configuration, so add a dedicated guide under `docs/`.

### Key Decisions
- **Mobile configuration:** Keep native build settings as the source of truth and expose a small typed configuration response to Dart over platform channels. Extend the existing Android channel pattern and register the iOS channel with the implicit Flutter engine; this avoids duplicating provider IDs in Dart.
- **Web configuration:** Define a host-neutral same-origin runtime config contract at `/app-config.json`. Cloudflare Pages supplies it through a Function backed by a public environment variable; on-prem hosts serve a static file or equivalent endpoint with the same JSON shape. The Flutter web bundle remains host-independent.
- **Provider activation:** Configure the Google server/web client ID for native Google initialization, and retain an explicit native iOS Apple enable flag so Apple remains opt-in as it is today.
- **Documentation:** Update the README with a concise setup summary and link to a new `docs/sign_in_configuration.md` guide for platform-specific setup and deployment details after the implementation stages.

### Data Contracts
- Mobile channel returns a typed config containing `googleServerClientId` and `appleSignInEnabled`; Android returns Apple disabled, while iOS reads its plist-backed setting.
- Web `/app-config.json` contains `googleWebClientId`. Missing or invalid config is treated as Google unavailable rather than a bootstrap failure.
- OAuth client IDs are public identifiers. Do not include service-account keys or other secrets in mobile build settings or the web response.

### Architecture
```mermaid
graph LR
 X[Xcode settings and plist] --> I[iOS config channel]
 G[Android Gradle config] --> A[Android config channel]
 P[Pages env or on-prem JSON] --> W[Web runtime config loader]
 I --> D[Dart identity wiring]
 A --> D
 W --> D
 D --> S[Google and Apple identity providers]
```

### Risks
- Register the iOS config channel on the implicit Flutter engine without disrupting generated plugin registration.
- Ensure the server/web OAuth client ID remains the same audience expected by the Advisor backend; verify the iOS reversed callback scheme separately.
- Local web serving must supply the documented config fixture or intentionally exercise the no-Google fallback.

# Testing

### Validation Approach
- Update focused identity-wiring tests to pass explicit config values instead of compile-time flags and verify provider availability per platform.
- Test native config parsing and channel responses for configured and missing values; verify Android never exposes Apple sign-in.
- Test web runtime-config parsing, successful Google initialization, and graceful operation when the config document is missing or malformed.
- Run Flutter analysis and relevant Flutter tests; validate `ios/Runner/Info.plist` with `plutil -lint` and build Android/iOS targets where the available signing and SDK environment permits.
- Verify the Pages Function response and an on-prem static/endpoint fixture use the same JSON contract.

# Delivery Steps

### ✓ Step 1: Expose native sign-in configuration on iOS and Android
The two mobile platforms expose their provider settings to Flutter from native build configuration.

- Keep the existing iOS Google client-ID and reversed-scheme build settings in `ios/Runner.xcodeproj/project.pbxproj` and their substitutions in `ios/Runner/Info.plist`; add a native Apple enable setting and plist value.
- Add an Android Gradle property/resource for the Google server/web client ID in `android/app/build.gradle.kts`.
- Add a config method to the existing Android method channel in `android/app/src/main/kotlin/com/gaamtachi/gaamtachi/MainActivity.kt` and register the corresponding config method with the iOS implicit engine in `ios/Runner/AppDelegate.swift`.
- Validate plist expansion and native config responses for unset and configured values; preserve existing plugin registration.

### ✓ Step 2: Refactor mobile identity wiring to consume native config
Android and iOS sign-in providers are selected from native configuration, with no Google or Apple Dart defines required.

- Replace `kGoogleOAuthClientId` and `kAppleSignInEnabled` compile-time configuration in `lib/app/advisor_config.dart` and `lib/app/identity_wiring.dart` with an explicit typed sign-in config.
- Load native configuration before constructing the mobile Advisor session in `lib/app/bootstrap_io.dart`, then pass the server client ID to `GoogleIdentity` and use the iOS Apple flag for provider registration.
- Update `test/identity_wiring_test.dart` and related focused tests for Google configured/unconfigured states, Apple opt-in, and non-iOS behavior.
- Run focused tests and Flutter analysis to confirm missing native config does not break app startup.

### ✓ Step 3: Add host-neutral web runtime OAuth configuration
Flutter web obtains its Google client ID at runtime from the same-origin config contract, independent of Cloudflare or on-prem hosting.

- Add a runtime config loader used by `lib/app/bootstrap_web.dart` to fetch `/app-config.json` before initializing `GoogleSignIn`; remove the Google compile-time define from `lib/app/advisor_config.dart` usage.
- Add a Cloudflare Pages Function that returns the public Google client ID from a Pages environment variable, following the existing `functions/v1/[[path]].ts` conventions.
- Define the same JSON response shape for on-prem static files or equivalent endpoints, and preserve a safe no-Google fallback for local environments without the config document.
- Test valid, missing, and malformed runtime config behavior, including the Pages response and a host-neutral fixture.

### ✓ Step 4: Update README and add sign-in configuration documentation
After the implementation stages, the README and a focused `docs/` guide explain the new configuration without instructing users to pass Google or Apple sign-in defines.

- Update iOS setup guidance in `README.md` for Xcode OAuth build settings, plist substitutions, and the Apple enable setting.
- Document Android Gradle configuration and explain that Apple sign-in is iOS-only.
- Replace web `GOOGLE_CLIENT_ID` build-define examples with Cloudflare Pages runtime-variable setup and the equivalent on-prem `/app-config.json` provisioning steps.
- Add `docs/sign_in_configuration.md` with the complete cross-platform setup, runtime-config contract, deployment instructions, and safe handling of public OAuth identifiers versus secrets; link to it from the README.
- Keep unrelated `ADVISOR_BASE_URL` instructions and backend `GOOGLE_CLIENT_IDS` audience configuration intact.