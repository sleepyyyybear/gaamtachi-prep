---
sessionId: session-261204-081057-cbru
---

# Requirements

### Goal
Add a compile-time, default-off gate for the local on-device chat feature so ordinary/public builds do not expose or initialize it; alpha builds can explicitly opt in.

### Scope
- Cover the local chat model path and its setup/provisioning UI, including its embedding and RAG dependencies.
- Keep hardware capability profiling independent of the release flag, as requested by the selected loader-boundary design.
- Preserve the optional semantic safety-net loader, FAQ fallback, and remote AI Advisor behavior.
- Document the flag and release default in the parent-level `../docs/` documentation and `README.md`.

### Acceptance Criteria
- The feature is disabled unless the build explicitly defines `LOCAL_AI_ALPHA=true`.
- Disabled builds do not provision or initialize the local chat model path and do not present its setup entry points.
- Enabling the flag retains the current local chat and setup behavior on supported devices.
- The independent safety-net path, FAQ content, and remote Advisor remain available.

# Technical Design

### Current Implementation
- `lib/services/llm_trace.dart` demonstrates the project convention for a default-off compile-time `bool.fromEnvironment` flag.
- `lib/models/device_profile.dart` resolves backend hardware capability; `lib/models/model_loader.dart` reads the manifest and loads optional safety-net, embedding, LLM, and RAG entries. The current manifest at `assets/models/manifest.json` contains the local chat `embedding`, `llm`, and `rag` entries.
- `AppStore` in `lib/store/app_store.dart` exposes setup capability and model provisioning; `AskScreen` in `lib/ui/screens/chat.dart` chooses FAQ, live chat, or `ModelSetupPanel`. `PerformanceScreen` in `lib/ui/screens/settings.dart` exposes the local setup action.

### Key Decision
Declare `kLocalAiAlphaEnabled` in `lib/models/device_profile.dart` using the existing compile-time flag convention and default it to `false`. Keep `DeviceProfiler.resolveBackend` hardware-only; enforce the flag in the loader, store setup/provisioning boundary, and UI so hardware-routing tests remain independent of release configuration.

### Proposed Changes
When the flag is off, `loadModels` skips the local chat `embedding`, `llm`, and `rag` paths while continuing to process an optional `safety_net` entry. `AppStore` blocks local model setup/provisioning, and chat/settings screens avoid exposing local setup; the chat screen falls back to FAQs even on hardware that supports an LLM. With the flag on, existing setup and local chat behavior remains intact.

### Architecture Diagram
```mermaid
graph LR
Flag[Build define] --> Config[device_profile.dart flag]
Config --> Store[AppStore setup gate]
Config --> Loader[model_loader.dart]
Store --> UI[Chat and settings UI]
Loader --> ChatModels[Embedding LLM and RAG]
Loader --> Safety[Optional safety net unchanged]
Profile[Hardware profile] --> Backend[Hardware backend resolution]
Backend --> Loader
```

### File Structure
- Modify `lib/models/device_profile.dart`, `lib/models/model_loader.dart`, `lib/store/app_store.dart`, `lib/ui/screens/chat.dart`, `lib/ui/screens/model_setup.dart`, and `lib/ui/screens/settings.dart`.
- Update `test/model_integration_test.dart`, `test/lazy_model_routing_test.dart`, and relevant assertions in `test/device_profile_test.dart` as needed.
- Add `../docs/local_ai_alpha.md` and update the local-model section of `README.md`.

### Risks
The flag is compile-time configuration, not a runtime permission or code-stripping mechanism. Release documentation must clearly say to omit `LOCAL_AI_ALPHA=true` from public builds; the default remains disabled.

# Testing

### Validation Approach
- Run relevant tests with the default configuration and with `--dart-define=LOCAL_AI_ALPHA=true` to verify both sides of the feature gate.
- Run the full Flutter test suite after the focused checks.

### Key Scenarios
- Default build: local chat model, embedding, and RAG are not initialized or provisioned; chat presents FAQs; local setup controls are absent.
- Alpha build: existing model setup and local chat paths remain available when configured and supported.
- Both configurations: optional safety-net loading, FAQ use, remote Advisor access, and hardware backend selection remain unchanged.

# Delivery Steps

### ✓ Step 1: Add default-off alpha flag and gate local model loading
The model loader skips local chat model assets by default while preserving optional safety-net loading.
- Declare `kLocalAiAlphaEnabled` in `lib/models/device_profile.dart` using `bool.fromEnvironment('LOCAL_AI_ALPHA', defaultValue: false)`.
- In `lib/models/model_loader.dart`, skip the local chat embedding, LLM, and RAG loading paths when the flag is off; leave safety-net handling intact and keep `DeviceProfiler.resolveBackend` hardware-only.
- Extend `test/model_integration_test.dart` to verify disabled and enabled loading behavior, including the independent safety-net path.

### ✓ Step 2: Gate setup and local chat entry points
Default builds no longer expose or start local model setup, while alpha builds retain current setup behavior.
- Update `lib/store/app_store.dart` to prevent setup/provisioning when the alpha flag is off.
- Update `lib/ui/screens/chat.dart` to show the FAQ fallback when local AI is disabled, including on supported hardware.
- Update `lib/ui/screens/model_setup.dart` and `lib/ui/screens/settings.dart` so direct setup routes and performance settings cannot start or advertise local model provisioning in disabled builds.
- Add or adjust `test/lazy_model_routing_test.dart` checks for the default-off and opt-in UI states, while retaining independent Advisor behavior.

### ✓ Step 3: Document alpha opt-in and public release default
The parent-level documentation explains how to build the alpha variant and confirms local AI stays disabled in public builds by default.
- Add `../docs/local_ai_alpha.md` describing `LOCAL_AI_ALPHA`, its default-off behavior, affected local chat/setup paths, and the explicit opt-in build define.
- Update the local-model documentation in `README.md` to reference the gate and distinguish alpha builds from public builds.
- Ensure the documented build commands and test configurations match the implemented flag.