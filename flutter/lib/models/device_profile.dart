import 'dart:io' show File, Platform;

/// High-level device platform kind.
enum DevicePlatformKind { ios, android, macos, linux, windows, other }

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
    this.hasArmDotProd = true,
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

  /// Whether the CPU supports ARMv8.2+ dot-product instructions (`asimddp` / `dotprod`),
  /// required on Android (2021+ midrange) for acceptable quantized LLM throughput.
  final bool hasArmDotProd;

  /// Minimum RAM required on iOS (and desktop) to host a ~0.8B-1B 4-bit quant
  /// (IQ4_NL) safely without triggering aggressive OS memory pressure kills.
  static const int minMemoryForLlmMb = 3800;

  /// Minimum RAM required on Android (6 GB) to run local LLM inference safely.
  static const int minMemoryForAndroidLlmMb = 6144;

  /// Minimum RAM required for flagship high-throughput native runtimes.
  static const int minMemoryForNativeMb = 6144;

  /// Minimum Apple A-series SoC generation for iOS local LLM (A14 = iPhone 12).
  static const int minAppleASeriesForLlm = 14;

  /// Minimum iPhone hardware major identifier for local LLM (`iPhone13,*` = iPhone 12).
  static const int minIphoneMajorForLlm = 13;

  /// Minimum RAM required for local inference on this [platform].
  int get minMemoryRequiredMb => platform == DevicePlatformKind.android
      ? minMemoryForAndroidLlmMb
      : minMemoryForLlmMb;

  /// Whether this profile has sufficient memory to attempt local inference.
  bool get hasSufficientMemory => totalMemoryMb >= minMemoryRequiredMb;

  /// Whether this device meets the minimum hardware requirements for local LLM.
  ///
  /// * On Android: requires >= 6144 MB (6 GB) RAM and ARMv8.2+ `dotprod` (`hasArmDotProd`).
  /// * On iOS: requires >= 3800 MB RAM and iPhone 12 (`Apple A14 Bionic` / `iPhone13,*`)
  ///   or newer when [socModel] is known.
  bool get isSupportedForLlm {
    if (!hasSufficientMemory) return false;
    if (platform == DevicePlatformKind.android && !hasArmDotProd) {
      return false;
    }
    if (platform == DevicePlatformKind.ios && socModel != null) {
      final aMatch = RegExp(
        r'\bA(\d+)\b',
        caseSensitive: false,
      ).firstMatch(socModel!);
      if (aMatch != null) {
        final gen = int.tryParse(aMatch.group(1)!);
        if (gen != null && gen < minAppleASeriesForLlm) return false;
      }
      final iphoneMatch = RegExp(
        r'\biPhone(\d+),',
        caseSensitive: false,
      ).firstMatch(socModel!);
      if (iphoneMatch != null) {
        final major = int.tryParse(iphoneMatch.group(1)!);
        if (major != null && major < minIphoneMajorForLlm) return false;
      }
    }
    return true;
  }

  /// Whether this profile can run the Pet chat, which is unavailable on web.
  bool isSupportedForPetChat({required bool isWeb}) =>
      !isWeb && isSupportedForLlm;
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
    if (!profile.isSupportedForLlm) {
      return LlmBackendType.disabled;
    }

    if (forceLlamaCpp) {
      return LlmBackendType.llamaCpp;
    }

    switch (profile.platform) {
      case DevicePlatformKind.ios:
        if (profile.hasNeuralEngine &&
            profile.totalMemoryMb >= DeviceProfile.minMemoryForNativeMb) {
          return preferEfficiency
              ? LlmBackendType.coreMl
              : LlmBackendType.mlxSwift;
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
    bool? hasArmDotProd,
  }) {
    final platform = detectHostPlatform();
    return DeviceProfile(
      platform: platform,
      totalMemoryMb: totalMemoryMb,
      hasNeuralEngine:
          hasNeuralEngine ??
          (platform == DevicePlatformKind.ios ||
              platform == DevicePlatformKind.macos),
      hasNpu: hasNpu ?? (platform == DevicePlatformKind.android),
      hasArmDotProd:
          hasArmDotProd ??
          (platform == DevicePlatformKind.android
              ? _detectAndroidDotProd()
              : true),
    );
  }

  /// Checks `/proc/cpuinfo` on Android for the `asimddp` (ARMv8.2+ dotprod) flag.
  /// Returns `true` if `/proc/cpuinfo` is unavailable or has no `Features` line.
  static bool _detectAndroidDotProd() {
    try {
      final cpuInfo = File('/proc/cpuinfo').readAsStringSync();
      final featuresLines = cpuInfo
          .split('\n')
          .where((l) => l.toLowerCase().startsWith('features'));
      if (featuresLines.isEmpty) return true;
      return featuresLines.any(
        (l) => RegExp(r'\basimddp\b', caseSensitive: false).hasMatch(l),
      );
    } catch (_) {
      return true;
    }
  }
}
