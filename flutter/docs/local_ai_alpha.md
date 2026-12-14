# Local AI setup and availability

On-device Gaâmtachi Chat is available only when the device meets the local inference hardware requirements and the app is not running on web. There is no `LOCAL_AI_ALPHA` build flag. AI Advisor is the default chat mode. On an eligible device, the user opens the model picker from the chat composer, chooses Gaâmtachi, and confirms a warning before setup begins. Normal app startup and onboarding do not load or provision local chat models.

## What controls availability

- `DeviceProfile.isSupportedForLlm` and `DeviceProfiler.resolveBackend` determine hardware eligibility; `AppStore.supportsPetChat` additionally excludes web. Unsupported devices and web hide the model switcher and cannot enter Pet Chat setup, download models, or load the local embedding, LLM and RAG components.
- After the user confirms setup, the app verifies the packaged knowledge bundle, loads already provisioned models or downloads missing ones, verifies them, and shows setup progress before enabling chat.
- Setup can be cancelled from the progress screen to return to AI Advisor. Active downloads are aborted and partial files are cleaned up. A native model initialization already in progress cannot be preempted; it is prevented from activating the cancelled Pet session and its resources are released when it completes.
- Model setup remains lazy: app startup, onboarding, FAQ use and the separate remote AI Advisor do not initialize local chat models. AI Advisor is the default chat mode, and the FAQ remains in its separate tab.
- The optional semantic safety-net loader is independent of Pet Chat and remains controlled by the model manifest.

## Build and test

Run commands from the `flutter/` directory. Local AI availability needs no build define; the Advisor API origin comes from platform runtime configuration:

```sh
flutter run
```

Build an Android app bundle:

```sh
flutter build appbundle --release
```

Run the focused setup, cancellation and hardware eligibility tests:

```sh
flutter test test/model_integration_test.dart
flutter test test/lazy_model_routing_test.dart
flutter test test/model_setup_test.dart
flutter test test/chat_model_setup_test.dart
```