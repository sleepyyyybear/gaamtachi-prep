# Local AI alpha gate

The on-device Gaâmtachi chat stack is an alpha feature and is disabled by default. Public builds must not define `LOCAL_AI_ALPHA=true`.

## What the flag controls

`LOCAL_AI_ALPHA` is a compile-time Dart flag declared in `flutter/lib/models/device_profile.dart` and defaults to `false`:

- Default builds skip loading the local chat embedding, LLM and RAG models; the optional semantic safety-net path remains independent.
- Local setup and provisioning are unavailable, and the Chat screen uses the reviewed FAQ fallback, even on hardware that supports local inference.
- The hardware capability profiler is unchanged. The flag does not control FAQ content or the separate, opt-in remote AI Advisor.
- Alpha builds that explicitly set the flag can use the existing local chat and setup flow on supported devices.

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