import 'dart:async';
import 'package:flutter/services.dart';

import 'device_profile.dart';
import 'local_llm_engine.dart';

/// [LocalLlmEngine] implementation dispatching inference to native platform code
/// (e.g., Core ML on iOS ANE, MLX Swift on Apple Silicon, LiteRT-LM on Android NPU).
class NativePlatformLlmEngine implements LocalLlmEngine {
  NativePlatformLlmEngine({
    required this.backendType,
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _methodChannel = methodChannel ??
            const MethodChannel('com.gaamtachi.gaamtachi/native_llm'),
        _eventChannel = eventChannel ??
            const EventChannel('com.gaamtachi.gaamtachi/native_llm_stream');

  @override
  final LlmBackendType backendType;

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  bool _isLoaded = false;
  bool _disposed = false;

  @override
  bool get isLoaded => _isLoaded && !_disposed;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
    final success = await _methodChannel.invokeMethod<bool>('initialize', {
      'backend': backendType.name,
      'modelPath': modelPath,
      'config': config,
    });
    if (success != true) {
      throw StateError('Failed to initialize native backend: ${backendType.name}');
    }
    _isLoaded = true;
    _disposed = false;
  }

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) {
    if (!_isLoaded || _disposed) {
      throw StateError('NativePlatformLlmEngine is not loaded.');
    }

    final controller = StreamController<String>();

    // Start generation on method channel
    _methodChannel.invokeMethod<void>('startGeneration', {
      'messages': messages.map((m) => m.toJson()).toList(),
      'params': params.toJson(),
    }).catchError((error, stackTrace) {
      if (!controller.isClosed) {
        controller.addError(error, stackTrace);
        controller.close();
      }
    });

    // Listen to token stream events
    final subscription = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is String) {
          controller.add(event);
        } else if (event is Map && event['token'] != null) {
          controller.add(event['token'] as String);
        }
      },
      onError: (error) {
        if (!controller.isClosed) {
          controller.addError(error);
        }
      },
      onDone: () {
        if (!controller.isClosed) {
          controller.close();
        }
      },
    );

    controller.onCancel = () async {
      await subscription.cancel();
      await stop();
    };

    return controller.stream;
  }

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async {
    if (!_isLoaded || _disposed) {
      throw StateError('NativePlatformLlmEngine is not loaded.');
    }

    final result = await _methodChannel.invokeMethod<String>('complete', {
      'messages': messages.map((m) => m.toJson()).toList(),
      'params': params.toJson(),
    });

    return result ?? '';
  }

  @override
  Future<void> stop() async {
    if (!_isLoaded || _disposed) return;
    await _methodChannel.invokeMethod<void>('stop');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _isLoaded = false;
    await _methodChannel.invokeMethod<void>('dispose');
  }
}
