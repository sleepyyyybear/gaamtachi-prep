---
sessionId: session-261204-132038-1mf3
---

# Requirements

### Overview & Goals
Update the product and technical documentation to reflect the current local-chat alpha gate and FAQ fallback, and add a concise product FAQ that explains these behaviors to readers.

### Scope
- Update `docs/Gaâmtachi — Product Overview for Investors.md` to state clearly that local AI chat is alpha-only, disabled in normal/public builds, and replaced by reviewed FAQs in the existing Chat feature slot.
- Keep `docs/local_ai_alpha.md` and `flutter/docs/local_ai_alpha.md` consistent about the flag, behavior, opt-in build commands, and release guidance.
- Update `docs/Gaâmtachi — Revised Architecture & Product Specification.md` with implementation-level detail and correct the obsolete standalone-FAQ-screen descriptions.
- Add `docs/FAQ.md` with product-level answers about the app, local-chat alpha status, the FAQ fallback, and the separate optional AI Advisor. Refer to the in-app clinical FAQ rather than copying and maintaining medical answers in another document.
- Do not change application behavior or clinical content.

### Acceptance Criteria
- Product-facing documentation accurately describes what users see in default/public builds and in eligible alpha builds.
- Technical documentation describes the compile-time gate, model setup/provisioning boundaries, device-backend eligibility, FAQ behavior, and independent AI Advisor path.
- No document claims that the FAQ fallback is a standalone screen.

# Technical Design

### Current Implementation
- `flutter/lib/models/device_profile.dart` defines `kLocalAiAlphaEnabled` using `bool.fromEnvironment('LOCAL_AI_ALPHA', defaultValue: false)`; device hardware capability resolution is separate.
- `flutter/lib/store/app_store.dart` gates local LLM/RAG use and model setup/provisioning on the compile-time flag. The optional semantic safety-net path is independent.
- `flutter/lib/ui/screens/chat.dart` (`AskScreen`) selects FAQ content when the flag is off or `inferenceBackend` is disabled. `FaqContent` is embedded in the Chat screen; the AI Advisor remains separately reachable.
- `flutter/lib/content/faq_entry.dart` and `faq_data.dart` define bilingual, authored entries and their review status. `flutter/lib/ui/screens/faq.dart` provides locale-aware search over reviewed entries and expandable answers.
- `docs/local_ai_alpha.md` and `flutter/docs/local_ai_alpha.md` both document the gate. The investor overview and architecture specification currently describe the FAQ as a separate screen, which conflicts with the implementation.

### Proposed Changes
Update the product overview and add a reader-facing FAQ without duplicating clinical advice. Align the two alpha guides and expand/correct the architecture specification so it documents the implementation's actual gate and fallback flow. In the technical specification, update the eligibility flow and lifecycle notes to show FAQs rendered in the same Chat screen when local chat is disabled or unsupported, with no local-chat setup started and the AI Advisor remaining independent.

# Validation

### Documentation Checks
- Compare every stated alpha/default behavior, FAQ placement, and Advisor distinction against `device_profile.dart`, `app_store.dart`, `chat.dart`, `faq.dart`, and `faq_data.dart`.
- Verify both alpha guides use valid build/test commands and consistently warn against enabling `LOCAL_AI_ALPHA=true` in public releases.
- Check cross-document links, headings, and terminology; confirm the technical flow diagram and prose agree with each other and the code.
- This is documentation-only work; no application tests are required unless a documentation check exposes an implementation mismatch.

# Delivery Steps

### ✓ Step 1: Clarify the product overview and document reader FAQs
The product introduction and a new product FAQ explain the local-chat alpha state and the normal-build experience accurately.
- Update `docs/Gaâmtachi — Product Overview for Investors.md` to distinguish the alpha-only local Chat feature from the FAQ fallback and the optional AI Advisor.
- Add `docs/FAQ.md` with concise product-level questions about the app, the local-chat alpha, what users see when it is off, and the Advisor's separate opt-in status.
- Link to the in-app FAQ source rather than copying clinical answers into a second maintained content set.

### ✓ Step 2: Align alpha guidance and detailed technical architecture
The alpha guides and architecture specification describe the same gate, model setup flow, and embedded FAQ fallback as the implementation.
- Update `docs/local_ai_alpha.md` and `flutter/docs/local_ai_alpha.md` consistently with `LOCAL_AI_ALPHA`, default-off behavior, supported-device eligibility, opt-in commands, focused tests, and public-release guidance.
- Revise `docs/Gaâmtachi — Revised Architecture & Product Specification.md` with concrete technical details grounded in `flutter/lib/models/device_profile.dart`, `flutter/lib/store/app_store.dart`, and `flutter/lib/ui/screens/chat.dart`.
- Correct its FAQ routing prose and diagram to show `FaqContent` inside `AskScreen`, available when alpha is disabled or the inference backend is unavailable, without initializing local chat models; keep AI Advisor separate.

### ✓ Step 3: Document FAQ implementation and check consistency
The FAQ documentation accurately describes the existing authored, bilingual FAQ experience and the documents agree on its purpose and fallback behavior.
- Document the FAQ source and display behavior using `flutter/lib/content/faq_entry.dart`, `flutter/lib/content/faq_data.dart`, and `flutter/lib/ui/screens/faq.dart` as references.
- State that search and answer display use reviewed entries and that clinical content remains governed by its review status; avoid introducing or altering clinical claims.
- Check document links and commands, then cross-check product claims and the architecture flow against `flutter/lib/ui/screens/chat.dart` and `flutter/lib/store/app_store.dart`.