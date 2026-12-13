# Local AI setup and availability

On-device Gaâmtachi Chat is available only when the device meets the local inference hardware requirements and the app is not running on web. There is no `LOCAL_AI_ALPHA` build flag. AI Advisor is the default chat mode. On an eligible device, the user opens the model picker from the chat composer, chooses Gaâmtachi, and confirms a warning before setup begins. Normal app startup and onboarding do not load or provision local chat models.

## What controls availability

- `DeviceProfile.isSupportedForLlm` and `DeviceProfiler.resolveBackend` determine hardware eligibility; `AppStore.supportsPetChat` additionally excludes web. Unsupported devices and web hide the model switcher and cannot enter Pet Chat setup, download models, or load the local embedding, LLM and RAG components.
- After the user confirms setup, the app verifies the packaged knowledge bundle, loads already provisioned models or downloads missing ones, verifies them, and shows setup progress before enabling chat.
- Setup can be cancelled from the progress screen to return to AI Advisor. Active downloads are aborted and partial files are cleaned up. A native model initialization already in progress cannot be preempted; it is prevented from activating the cancelled Pet session and its resources are released when it completes.
- Model setup remains lazy: app startup, onboarding, FAQ use and the separate remote AI Advisor do not initialize local chat models.
- The optional semantic safety-net loader is independent of Pet Chat and remains controlled by the model manifest. The FAQ stays in a separate tab and the AI Advisor remains the default chat mode; neither initializes local chat models. See the [revised architecture and product specification](Gaa%CC%82mtachi%20%E2%80%94%20Revised%20Architecture%20%26%20Product%20Specification.md) and [Flutter README](../flutter/README.md#feature-36-the-models-plugged-in-visionpsy2-and-embeddinggemma-2).

## Build and test

Run commands from the `flutter/` directory; no build define is needed:

```sh
flutter run
flutter build appbundle --release
```

Run the focused loader, routing and setup tests:

```sh
flutter test test/model_integration_test.dart
flutter test test/lazy_model_routing_test.dart
flutter test test/model_setup_test.dart
flutter test test/chat_model_setup_test.dart
```