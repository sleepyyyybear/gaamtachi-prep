# Local AI alpha gate

The on-device Gaâmtachi Chat stack is alpha-only and disabled by default. Public builds must not define `LOCAL_AI_ALPHA=true`.

## What the flag controls

`kLocalAiAlphaEnabled` in `flutter/lib/models/device_profile.dart` is defined by the compile-time Dart flag `LOCAL_AI_ALPHA`, using `bool.fromEnvironment('LOCAL_AI_ALPHA', defaultValue: false)`:

- Default builds skip loading the local Chat embedding, LLM and RAG models. Local setup and provisioning are disabled, and `AskScreen` shows reviewed FAQs in the existing Chat slot, even on hardware that supports inference.
- The compile-time flag is necessary but not sufficient for local Chat: `DeviceProfiler.resolveBackend` resolves device capability independently, and a disabled inference backend keeps the FAQ fallback active.
- In an opted-in alpha build with a supported backend, opening Chat starts the existing model setup flow. `AppStore` requires the model manifest, bundle installer and installed-state check; previously provisioned models can be loaded, while missing models are provisioned and verified.
- The optional semantic safety-net path, FAQ content and separately opted-in remote AI Advisor are independent of this flag.

This is a build-time behavior gate, not code stripping or a security boundary; the local AI implementation remains in the application binary. See the [revised architecture and product specification](Gaa%CC%82mtachi%20%E2%80%94%20Revised%20Architecture%20%26%20Product%20Specification.md) and [Flutter README](../flutter/README.md#feature-36-the-models-plugged-in-qwen3-model2vec-and-gliner).

## Build and test

Run commands from the `flutter/` directory. For alpha evaluation, explicitly opt in:

```sh
flutter run --dart-define=LOCAL_AI_ALPHA=true
flutter build appbundle --release --dart-define=LOCAL_AI_ALPHA=true
```

Run the focused loader, routing and setup tests in the default configuration and with alpha enabled:

```sh
flutter test test/model_integration_test.dart
flutter test test/lazy_model_routing_test.dart
flutter test test/model_setup_test.dart
flutter test test/chat_model_setup_test.dart

flutter test --dart-define=LOCAL_AI_ALPHA=true test/model_integration_test.dart
flutter test --dart-define=LOCAL_AI_ALPHA=true test/lazy_model_routing_test.dart
flutter test --dart-define=LOCAL_AI_ALPHA=true test/model_setup_test.dart
flutter test --dart-define=LOCAL_AI_ALPHA=true test/chat_model_setup_test.dart
```

For public releases, use the normal release build command without `--dart-define=LOCAL_AI_ALPHA=true`; the default remains disabled.