# Local AI setup and availability

On-device Gaâmtachi Chat is available on devices that meet the local inference hardware requirements. There is no `LOCAL_AI_ALPHA` build flag. The user starts setup by selecting Pet Chat; normal app startup and onboarding do not load or provision local chat models.

## What controls availability

- `DeviceProfile.isSupportedForLlm` and `DeviceProfiler.resolveBackend` determine whether local inference can run. Unsupported devices cannot enter Pet Chat setup, download models, or load the local embedding, LLM and RAG components.
- On supported devices, setup verifies the packaged knowledge bundle, loads already provisioned models or downloads missing ones, and verifies them before enabling chat.
- Model setup remains lazy: app startup, onboarding, FAQ use and the separate remote AI Advisor do not initialize local chat models.
- The optional semantic safety-net loader is independent of Pet Chat and remains controlled by the model manifest. See the [revised architecture and product specification](Gaa%CC%82mtachi%20%E2%80%94%20Revised%20Architecture%20%26%20Product%20Specification.md) and [Flutter README](../flutter/README.md#feature-36-the-models-plugged-in-qwen3-model2vec-and-gliner).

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