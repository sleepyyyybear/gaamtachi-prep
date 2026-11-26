---
sessionId: session-261126-003937-1kvh
---

# Requirements

### Overview & Goals
Update the companion end-to-end journey in `flutter/integration_test/app_e2e_test.dart` and its BDD specification to verify the app’s actual device-dependent entry: eligible devices open Gaâmtachi Chat, while devices whose inference backend is disabled open FAQs. The journey must use real app setup and inference with no fake engine or forced device profile.

### Scope
- Replace the direct `R.ask` chat test with a route through the existing Room feature tab.
- Reuse the production store bootstrap and existing test interaction helpers where practical.
- Update `docs/Gaâmtachi — End-to-End User Journey Test Specification.md` to document the Chat/FAQ branch and deferred setup accurately.
- Keep other deterministic adherence, safety, and widget journeys intact; do not change app behavior, device eligibility policy, or FAQ content.

### Acceptance Criteria
- The target journey does not inject a fake LLM or a test `DeviceProfile`; branch selection follows the production `AppStore.inferenceBackend`.
- When inference is available, the test opens the existing chat, allows normal model setup/readiness, sends a pet message, and verifies a real response.
- When inference is disabled, the test opens the separate FAQ screen and verifies its searchable, expandable FAQ experience without starting model setup.
- The test navigates from the existing feature tab rather than forcing `R.ask` or `R.faq` directly.
- The BDD specification describes Pet Chat as conditional on inference availability, includes the FAQ alternative, and states that model setup occurs only after eligible users open Chat.

# Technical Design

### Current Implementation
`flutter/lib/main.dart` initializes the app through `openProductionStore()` and `initialRouteForStore()`. `AppStore` defaults to `DeviceProfiler.current()` and exposes the same resolved choice through `inferenceBackend`; `flutter/lib/ui/screens/bong.dart` uses it to select Chat/`R.ask` or FAQs/`R.faq`. `AskScreen` in `flutter/lib/ui/screens/chat.dart` shows the normal `ModelSetupPanel` until real model and knowledge readiness checks pass, and `FaqScreen` in `flutter/lib/ui/screens/faq.dart` is already a separate reviewed, localized, searchable, expandable screen. In `flutter/integration_test/app_e2e_test.dart`, Feature 7 currently starts `R.ask` directly, and the shared `_newStore()` fixture injects `_TestLlmEngine`. `docs/Gaâmtachi — End-to-End User Journey Test Specification.md` currently states that pet chat is available without an eligibility branch (around lines 728–735) and that model weights are already loaded in the Feature 10 background (around lines 748–752).

### Key Decisions
- For the companion journey, create the store through the production bootstrap and use its actual `inferenceBackend`; do not inject a `DeviceProfile`, local model, or canned answer.
- Enter via the existing Room feature tab so the test validates the same route and label selection users receive.
- Preserve the existing synthetic store/time setup for unrelated BDD flows; keep the requested no-mock guarantee focused on the device-dependent Chat/FAQ journey and remove the fake LLM from this integration file.

### Proposed Changes
Update `flutter/integration_test/app_e2e_test.dart` to use the production store for the companion journey, open the Room screen, and tap the feature-tab label selected by the real backend. On eligible devices, let the app perform its normal setup and send a short message through the actual pet-chat pipeline; on ineligible devices, validate the FAQ screen’s search and expansion behavior. In the BDD specification, revise the Pet Chat scenario to distinguish the eligible Chat route from the disabled-backend FAQ route, update the Feature 10 precondition to describe setup starting on Chat entry rather than models being preloaded, and align the relevant traceability row with the actual integration test. Keep app routes, screens, eligibility logic, and unrelated BDD journeys unchanged.

### File Structure
- `flutter/integration_test/app_e2e_test.dart` — use production bootstrap for the device-dependent companion scenario, remove the fake LLM, and branch through the existing Room tab.
- `docs/Gaâmtachi — End-to-End User Journey Test Specification.md` — update the Pet Chat/FAQ scenarios, lazy model setup assumptions, and the corresponding test traceability entry.

### Architecture Diagram
```mermaid
graph LR
A[Production bootstrap] --> B[AppStore device profile]
B --> C{inferenceBackend}
C -->|available| D[Room Chat tab]
D --> E[Real setup and pet chat]
C -->|disabled| F[Room FAQs tab]
F --> G[Reviewed FAQ screen]
```

### Risks
- On an eligible device without provisioned model assets, this is a genuine setup/download/inference run and can take substantially longer or require network access; the test must wait for actual readiness rather than substitute a fake response.
- One physical device exercises only the branch selected by its production profile; the test must not force eligibility merely to manufacture the other branch.

# Testing

### Validation Approach
Run the companion journey as a Flutter integration test on a real supported device/runtime using production bootstrap and actual model services. Do not inject a fake LLM or a synthetic device profile for this journey.

### Key Scenarios
- An available production backend selects Chat from Room; normal setup reaches readiness, a message is sent, and a non-empty pet response is rendered.
- A disabled production backend selects FAQs from Room; the FAQ screen opens, a reviewed entry can be searched and expanded, and no model setup is started.
- The test does not assert a fixed generated answer; it verifies the real response path without relying on model wording.
- The BDD document no longer assumes Pet Chat or model readiness is unconditional and traces the companion integration coverage to the actual test file.
- Existing adherence and safety journeys continue using their current deterministic test stores and remain unaffected.

# Delivery Steps

### ✓ Step 1: Use production initialization for the companion integration journey
The targeted companion journey uses the production `AppStore` and no fake model or injected device profile.

- In `flutter/integration_test/app_e2e_test.dart`, use `openProductionStore()` for the device-dependent Chat/FAQ test, following the production wiring in `flutter/lib/main.dart`.
- Remove `_TestLlmEngine` and its injection from the integration-test store helper; retain the existing deterministic test stores for unrelated feature journeys.
- Ensure the production store is flushed and disposed by the test cleanup path.

### ! Step 2: Exercise the device-selected Chat or FAQ tab
The companion integration test navigates through Room and verifies the real Chat or FAQ destination selected by the device’s production inference backend.

- Start at `R.petRoom`, reuse `_tapBottomNav`/existing interaction helpers, and select the visible Chat or FAQs tab based on `store.inferenceBackend`.
- For an available backend, allow the existing setup UI to finish using real assets and inference, submit a short pet-chat message, and assert a real non-empty response without matching canned wording.
- For a disabled backend, assert `FaqScreen` opens, search and expand a reviewed localized entry, and verify that no chat/model setup is triggered.
- Run the integration test on the available device; do not mock eligibility just to force the alternate branch.

### ✓ Step 3: Align the BDD journey specification with runtime behavior
The end-to-end specification documents the same device-dependent Chat/FAQ journey and lazy model setup exercised by the integration test.

- In `docs/Gaâmtachi — End-to-End User Journey Test Specification.md`, revise the Pet Chat scenario to state that eligible devices enter Chat and disabled inference opens the separate searchable FAQ screen.
- Update the Feature 10 background/setup preconditions so model verification, provisioning, and loading occur after an eligible user opens Chat, rather than being assumed complete at app entry.
- Update the relevant BDD traceability row to point to `flutter/integration_test/app_e2e_test.dart`; leave unrelated aspirational AI scenarios and other journey specifications unchanged.