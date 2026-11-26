---
sessionId: session-261126-120716-12n6
---

# Requirements

### Overview & Goals
Preserve the companion experience while applying device eligibility only to AI pet chat: eligible devices see the Gaâmtachi chat tab, and ineligible devices see FAQs in that same tab location. AI Advisor remains available in either case.

### Functional Requirements
- Keep the companion feature navigation labeled `Chat` and routed to `R.ask` for all devices.
- Inside `AskScreen`, replace only the AI pet-chat tab/content with FAQs when `inferenceBackend` is disabled; do not hide or replace the AI Advisor tab.
- Keep FAQ content within the existing companion screen rather than exposing it as a separate destination.
- Preserve the existing localized FAQ search and answer behavior.

# Technical Design

### Current Implementation
`AppStore.inferenceBackend` resolves device eligibility through `DeviceProfiler.resolveBackend` in `flutter/lib/store/app_store.dart`. The companion feature navigation in `flutter/lib/ui/screens/bong.dart` now uses a stable `Chat` tab, and `AskScreen` in `flutter/lib/ui/screens/chat.dart` already selects FAQ content for disabled inference while retaining the AI Advisor tab. `FaqContent` in `flutter/lib/ui/screens/faq.dart` is reusable, but `flutter/lib/app/app.dart` still registers `R.faq` as a standalone `FaqScreen` destination.

### Proposed Changes
- Maintain the stable `Chat` navigation entry to `R.ask`; device eligibility must not change the Room/Chat/Shop/Rewards navigation.
- Keep the eligibility decision scoped to the pet-chat tab in `AskScreen`: show the FAQ tab/content when local inference is disabled and the Gaâmtachi chat tab/content otherwise; keep AI Advisor visible and independently routable in both states.
- Remove the obsolete standalone FAQ route and wrapper (`R.faq`/`FaqScreen`) while retaining `FaqContent` as the embedded, searchable FAQ component.
- Extend the existing checks in `flutter/test/faq_tab_routing_test.dart`, `flutter/test/faq_fallback_test.dart`, and `flutter/integration_test/app_e2e_test.dart` for both eligibility paths and locale-aware labels.

# Testing

### Validation Approach
- For disabled inference, verify navigation still enters `AskScreen` through `Chat`, FAQ content appears there, no standalone FAQ screen is used, and the AI Advisor tab remains visible and selectable without attempting local model setup.
- For eligible inference, verify the Gaâmtachi chat tab remains available alongside AI Advisor.
- Verify FAQ search, localized labels, and answer expansion continue working through the shared FAQ content component.
- Run the focused FAQ routing and fallback widget tests, then the app end-to-end test.

# Delivery Steps

### ✓ Step 1: Keep companion navigation stable and eligibility scoped to pet chat
The companion navigation always opens the Chat experience, where only the pet-chat tab changes based on local inference availability.
- In `flutter/lib/ui/screens/bong.dart`, keep the Room/Chat/Shop/Rewards tabs and route Chat to `R.ask` for every device profile.
- In `flutter/lib/ui/screens/chat.dart`, retain the eligibility-dependent pet-chat-versus-FAQ content and keep the AI Advisor tab visible and selectable regardless of eligibility.
- Extend `flutter/test/faq_tab_routing_test.dart` to assert the disabled and eligible flows, including AI Advisor access and that disabled devices do not trigger model setup.

### ✓ Step 2: Remove standalone FAQ routing and validate embedded FAQ behavior
FAQs are available only within the existing companion Chat screen, with localized FAQ interactions and end-to-end journeys covered.
- In `flutter/lib/app/app.dart` and `flutter/lib/app/routes.dart`, remove the unused standalone `R.faq` route registration and constant; keep `FaqContent` in `flutter/lib/ui/screens/faq.dart` for embedding in `AskScreen`.
- Update `flutter/test/faq_fallback_test.dart` to exercise the shared FAQ content without depending on a standalone `FaqScreen` wrapper.
- Update `flutter/integration_test/app_e2e_test.dart` to always enter via the Chat navigation item and verify FAQ or Gaâmtachi chat content based on inference eligibility, while retaining locale-aware assertions.
- Run the focused FAQ widget tests and app end-to-end test.

### ✓ Step 3: Update the end-to-end journey specification
Document the intended companion journey so the written scenario reflects stable Chat navigation, eligibility scoped to the pet-chat tab, and AI Advisor availability.
- Update `docs/Gaâmtachi — End-to-End User Journey Test Specification.md` first, preserving the specification's existing format and making the device-eligibility behavior explicit.

### ✓ Step 4: Align the integration journey test with the specification
Make the integration test follow the updated documented journey and validate its relevant companion paths.
- Update `flutter/integration_test/app_e2e_test.dart` to match the revised specification.
- Run the relevant integration test and formatting/diff checks.