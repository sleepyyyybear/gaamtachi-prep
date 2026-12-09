# Local AI setup and availability

On-device Gaâmtachi Chat is available on devices that meet the local inference hardware requirements. There is no `LOCAL_AI_ALPHA` build flag. The user starts setup by selecting Pet Chat; normal app startup and onboarding do not load or provision local chat models.

## What controls availability

- `DeviceProfile.isSupportedForLlm` and `DeviceProfiler.resolveBackend` determine whether local inference can run. Unsupported devices cannot enter Pet Chat setup, download models, or load the local embedding, LLM and RAG components.
- On supported devices, setup verifies the packaged knowledge bundle, loads already provisioned models or downloads missing ones, and verifies them before enabling chat.
- Model setup remains lazy: app startup, onboarding, FAQ use and the separate remote AI Advisor do not initialize local chat models.
- The optional semantic safety-net loader is independent of Pet Chat and remains controlled by the model manifest.

## Build and test

Run commands from the `flutter/` directory; no build define is needed:

```sh
flutter run
```

Build an Android app bundle:

```sh
flutter build appbundle --release
```

Run the focused setup and hardware eligibility tests:

```sh
flutter test test/model_integration_test.dart
flutter test test/lazy_model_routing_test.dart
flutter test test/model_setup_test.dart
flutter test test/chat_model_setup_test.dart
```