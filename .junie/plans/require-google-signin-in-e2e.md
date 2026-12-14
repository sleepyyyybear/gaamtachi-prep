---
sessionId: session-261214-083613-fnka
---

# Requirements

### Overview & Goals
Update `flutter/integration_test/app_e2e_test.dart` so end-to-end user flows reflect the current requirement: users sign in with Google before onboarding; there is no continue-without-login path.

### Scope
- **In scope:** use the deterministic Google identity fixture for app-start journeys, cover the successful sign-in transition and prevent failed sign-in from entering onboarding, stop feature journeys from silently treating direct route launches as anonymous access, and ensure Android metadata reaches the Google sign-in configuration.
- **Retained exception:** the dedicated “every registered screen route builds on device” test may continue constructing routes directly because it is route-render smoke coverage, not a user journey.
- **Out of scope:** real Google OAuth/network calls and changes to unrelated test files.

# Technical Design

### Current Implementation
- `app_e2e_test.dart:82–108` builds `AppStore` with a `FakeIdentity(IdentityKind.google)` and a mocked Advisor session endpoint; `_launch` defaults to `R.main` (`:109–117`).
- `_completeOnboarding` (`:299–303`) already taps “Continue with Google” and then “Continue” on companion selection. The default-app test (`:1268–1296`) verifies the welcome screen and successful transition.
- Several feature tests instead start at named routes such as `R.help`, `R.clinicList`, `R.logExposure`, `R.homeNew`, `R.petMemory`, and `R.checkin` (for example `:535–568`, `:588–590`); the final registered-route smoke test intentionally covers route construction.
- In `flutter/lib/ui/account_widgets.dart:43–61`, `WLogin` calls `AppStore.signInAtStart` and navigates to `R.companion` only after success. `flutter/lib/store/app_store.dart:1871–1900` rejects unavailable sign-in and returns success only after the identity session signs in.

### Proposed Changes
- Keep authentication deterministic and offline by using the existing fake Google identity; do not invoke a real Google account or provider UI.
- Make the sign-in/onboarding helper the common starting path for end-to-end journeys. For tests that need a particular screen, first complete the Google flow, then use the appropriate in-test navigation to reach the target screen.
- Extend the startup regression coverage to establish that Google is the sign-in path and unsuccessful/cancelled Google sign-in does not reach companion onboarding.
- Keep direct route construction confined to the registered-route build smoke test, with its purpose clearly separated from user-access assertions.
- On Android, explicitly request package metadata before reading the Google server client ID, and verify the production sign-in configuration on a device.

### Risks
- Tests that start at a target route may become slower after authenticating first; keep route-only rendering assertions in the dedicated smoke test to avoid duplicating auth coverage unnecessarily.
- The in-test identity must remain a fake so the suite is repeatable and does not depend on network, OAuth configuration, or user credentials.

# Testing

### Validation Approach
- Run the `app_e2e_test.dart` integration suite on its configured Flutter test device and confirm the default app starts at Welcome, successful fake Google sign-in reaches companion selection, and onboarding continues to Home.
- Confirm fake Google sign-in failure/cancellation leaves the user at the welcome/sign-in screen and does not expose onboarding.
- Confirm feature journeys establish a signed-in session before their target-screen assertions, while the registered-route smoke test continues to verify that each route builds without asserting login behavior.
- On an Android device, verify the production configuration exposes the Google button on Welcome.

# Delivery Steps

### ✓ Step 1: Strengthen Google sign-in fixture and startup coverage
The integration suite proves that successful Google sign-in is required before onboarding and that failed sign-in cannot advance.

- Refine the `_newStore` fixture in `flutter/integration_test/app_e2e_test.dart` to retain its `FakeIdentity(IdentityKind.google)` for deterministic sign-in assertions.
- Consolidate the existing `_completeOnboarding` behavior into a reusable sign-in/onboarding helper that taps “Continue with Google” before companion selection.
- Extend the default-start test to assert the Google-only entry path and verify that a failed or cancelled identity does not navigate to `R.companion`.

### ✓ Step 2: Run feature journeys from an authenticated app state
Feature-focused integration tests no longer represent named-route launches as anonymous user journeys.

- Update tests currently starting at `R.help`, `R.clinicList`, `R.logExposure`, `R.homeNew`, and other feature routes to complete the visible Google sign-in flow first.
- Reach target screens after authentication, retaining each test's existing screen-specific assertions and deterministic store fixtures.
- Keep direct route construction isolated to the registered-route smoke test, which validates rendering only and makes no claim about user access.

### ✓ Step 3: Validate mandatory sign-in behavior across the integration suite
The updated suite distinguishes successful authenticated journeys from route-render smoke coverage and guards against a return of guest onboarding.

- Run the Flutter integration test file on the configured test device.
- Verify onboarding and feature flows pass with the fake Google identity, and sign-in failure remains on Welcome.
- Verify all registered routes still build in the dedicated smoke test without adding a real-provider or network dependency.

### ✓ Step 4: Restore Android Google sign-in configuration
The Android welcome screen receives the configured Google client ID and presents the sign-in button.

- Request package metadata with `GET_META_DATA` in `MainActivity` before reading the Google client ID.
- Add an Android integration regression assertion that uses `loadNativeSignInConfig()` and verifies the Welcome screen offers Google sign-in.
- Run the focused assertion and the full integration suite on the Xiaomi device, then complete static checks.