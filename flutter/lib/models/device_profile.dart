import 'dart:io' show Platform;

/// High-level device platform kind.
enum DevicePlatformKind {
  ios,
  android,
  macos,
  linux,
  windows,
  other,
}

/// On-device LLM execution backend.
enum LlmBackendType {
  /// Core ML execution targeting Apple Neural Engine (ANE) / GPU (iOS).
  coreMl,

  /// MLX Swift execution targeting Apple Silicon Metal (iOS/macOS).
  mlxSwift,

  /// Google LiteRT-LM execution targeting Android NPU/GPU.
  liteRtLm,

  /// Cross-platform CPU/Metal/Vulkan execution via llama.cpp (GGUF).
  llamaCpp,

  /// Execution disabled (e.g. low memory or unsupported platform).
  disabled,
}

/// Snapshot of the device's hardware specs and runtime capabilities.
class DeviceProfile {
  const DeviceProfile({
    required this.platform,
    required this.totalMemoryMb,
    this.socModel,
    this.hasNeuralEngine = false,
    this.hasNpu = false,
  });

  /// The operating platform of the device.
  final DevicePlatformKind platform;

  /// Approximate total system physical memory in Megabytes.
  final int totalMemoryMb;

  /// System-on-Chip identifier (e.g. "Apple A17 Pro", "Snapdragon 8 Gen 3").
  final String? socModel;

  /// Whether the hardware features an Apple Neural Engine.
  final bool hasNeuralEngine;

  /// Whether the hardware features a modern NPU with vendor driver acceleration.
  final bool hasNpu;

  /// Minimum RAM required to host a ~0.8B-1B 4-bit quant (IQ4_NL) safely
  /// without triggering aggressive OS memory pressure kills.
  static const int minMemoryForLlmMb = 3800;

  /// Minimum RAM required for flagship high-throughput native runtimes.
  static const int minMemoryForNativeMb = 6144;

  /// Whether this profile has sufficient memory to attempt local inference.
  bool get hasSufficientMemory => totalMemoryMb >= minMemoryForLlmMb;
}

/// Evaluates device profiles and selects the optimal LLM backend.
class DeviceProfiler {
  const DeviceProfiler._();

  /// Resolves the optimal backend given a [profile].
  ///
  /// * If [forceLlamaCpp] is true, bypasses native accelerators and returns
  ///   [LlmBackendType.llamaCpp] if memory permits.
  /// * If [preferEfficiency] is true (default), chooses Core ML (ANE) over MLX Swift (GPU)
  ///   on eligible Apple devices to minimize power consumption and heat.
  static LlmBackendType resolveBackend(
    DeviceProfile profile, {
    bool preferEfficiency = true,
    bool forceLlamaCpp = false,
  }) {
    if (!profile.hasSufficientMemory) {
      return LlmBackendType.disabled;
    }

    if (forceLlamaCpp) {
      return LlmBackendType.llamaCpp;
    }

    switch (profile.platform) {
      case DevicePlatformKind.ios:
        if (profile.hasNeuralEngine && profile.totalMemoryMb >= DeviceProfile.minMemoryForNativeMb) {
          return preferEfficiency ? LlmBackendType.coreMl : LlmBackendType.mlxSwift;
        }
        return LlmBackendType.llamaCpp;

      case DevicePlatformKind.android:
        if (profile.hasNpu && profile.totalMemoryMb >= 7500) {
          return LlmBackendType.liteRtLm;
        }
        return LlmBackendType.llamaCpp;

      case DevicePlatformKind.macos:
        // Desktop macOS can run MLX or llama.cpp
        if (profile.hasNeuralEngine && !preferEfficiency) {
          return LlmBackendType.mlxSwift;
        }
        return LlmBackendType.llamaCpp;

      case DevicePlatformKind.linux:
      case DevicePlatformKind.windows:
      case DevicePlatformKind.other:
        return LlmBackendType.llamaCpp;
    }
  }

  /// Detects the host platform kind from `dart:io`.
  static DevicePlatformKind detectHostPlatform() {
    try {
      if (Platform.isIOS) return DevicePlatformKind.ios;
      if (Platform.isAndroid) return DevicePlatformKind.android;
      if (Platform.isMacOS) return DevicePlatformKind.macos;
      if (Platform.isLinux) return DevicePlatformKind.linux;
      if (Platform.isWindows) return DevicePlatformKind.windows;
    } catch (_) {
      // In web or restricted sandbox
    }
    return DevicePlatformKind.other;
  }

  /// Probes the device and returns a baseline [DeviceProfile].
  static DeviceProfile current({
    int totalMemoryMb = 8192,
    bool? hasNeuralEngine,
    bool? hasNpu,
  }) {
    final platform = detectHostPlatform();
    return DeviceProfile(
      platform: platform,
      totalMemoryMb: totalMemoryMb,
      hasNeuralEngine: hasNeuralEngine ??
          (platform == DevicePlatformKind.ios || platform == DevicePlatformKind.macos),
      hasNpu: hasNpu ?? (platform == DevicePlatformKind.android),
    );
  }
}
