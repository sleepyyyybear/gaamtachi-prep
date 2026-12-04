# Local AI alpha gate

The on-device Gaâmtachi chat feature is an alpha feature and is disabled by default. Public builds must not define `LOCAL_AI_ALPHA=true`.

## What the flag controls

`kLocalAiAlphaEnabled` is a compile-time Dart flag declared in `lib/models/device_profile.dart`:

- Default builds use `bool.fromEnvironment('LOCAL_AI_ALPHA', defaultValue: false)`.
- With the default off, the model loader skips the local chat embedding, LLM and RAG entries. `AppStore` also refuses local model setup and provisioning.
- The chat screen shows the FAQ fallback even on hardware that can run local inference. Direct model setup routes cannot install or download models, and Performance settings do not advertise local setup.
- Define the flag as `true` to restore the existing local chat and model setup behavior on supported devices.

The flag does not change `DeviceProfiler.resolveBackend`; hardware capability reporting remains independent. The optional semantic safety-net loader, FAQ content and remote AI Advisor are not controlled by this flag.

This is a build-time behavior gate, not code stripping or a security boundary. The local AI implementation remains in the application binary.

## Build and test

Run the app with local AI enabled for alpha evaluation:

```sh
flutter run --dart-define=LOCAL_AI_ALPHA=true
```

Build an Android alpha app bundle explicitly:

```sh
flutter build appbundle --dart-define=LOCAL_AI_ALPHA=true
```

Run focused tests in the default configuration and with alpha enabled:

```sh
flutter test test/model_integration_test.dart
flutter test test/lazy_model_routing_test.dart
flutter test --dart-define=LOCAL_AI_ALPHA=true test/model_integration_test.dart
flutter test --dart-define=LOCAL_AI_ALPHA=true test/lazy_model_routing_test.dart
```

For public releases, use the normal release build command without `--dart-define=LOCAL_AI_ALPHA=true`; the default remains disabled.