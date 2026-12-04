# Local AI alpha gate

The on-device Gaâmtachi Chat feature is alpha-only and disabled by default. Public builds must not define `LOCAL_AI_ALPHA=true`.

## What the flag controls

`kLocalAiAlphaEnabled` in `lib/models/device_profile.dart` is defined by the compile-time Dart flag `LOCAL_AI_ALPHA`, using `bool.fromEnvironment('LOCAL_AI_ALPHA', defaultValue: false)`:

- Default builds skip loading the local Chat embedding, LLM and RAG models. `AppStore` disables local model setup and provisioning, and `AskScreen` shows reviewed FAQs in the existing Chat slot, even on hardware that supports inference.
- The compile-time flag is necessary but not sufficient for local Chat: `DeviceProfiler.resolveBackend` resolves device capability independently, and a disabled inference backend keeps the FAQ fallback active.
- In an opted-in alpha build with a supported backend, opening Chat starts the existing model setup flow. `AppStore` requires the model manifest, bundle installer and installed-state check; previously provisioned models can be loaded, while missing models are provisioned and verified.
- The optional semantic safety-net loader, FAQ content and separately opted-in remote AI Advisor are independent of this flag. Direct model setup routes cannot install or download models when the flag is off, and Performance settings do not advertise local setup.

This is a build-time behavior gate, not code stripping or a security boundary. The local AI implementation remains in the application binary.

## Build and test

Run commands from the `flutter/` directory. For alpha evaluation, explicitly opt in:

```sh
flutter run --dart-define=LOCAL_AI_ALPHA=true
```

Build an Android alpha app bundle explicitly:

```sh
flutter build appbundle --release --dart-define=LOCAL_AI_ALPHA=true
```

Run focused tests in the default configuration and with alpha enabled:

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