import 'device_profile.dart';

/// Role for a chat message.
enum LlmChatRole { system, user, assistant }

/// A single message in a conversation.
class LlmChatMessage {
  const LlmChatMessage({required this.role, required this.text});

  factory LlmChatMessage.system(String text) =>
      LlmChatMessage(role: LlmChatRole.system, text: text);

  factory LlmChatMessage.user(String text) =>
      LlmChatMessage(role: LlmChatRole.user, text: text);

  factory LlmChatMessage.assistant(String text) =>
      LlmChatMessage(role: LlmChatRole.assistant, text: text);

  final LlmChatRole role;
  final String text;

  Map<String, dynamic> toJson() => {'role': role.name, 'text': text};

  factory LlmChatMessage.fromJson(Map<String, dynamic> json) => LlmChatMessage(
    role: LlmChatRole.values.byName(json['role'] as String),
    text: json['text'] as String,
  );
}

/// Parameters governing text generation.
class LlmGenerationParams {
  const LlmGenerationParams({
    this.maxTokens = 128,
    this.temperature = 0.7,
    this.topK = 20,
    this.topP = 0.8,
    this.minP = 0.0,
    this.presencePenalty = 1.5,
    this.seed = 42,
    this.enableThinking = false,
    this.stopSequences = const [],
  });

  final int maxTokens;
  final double temperature;
  final int topK;
  final double topP;
  final double minP;
  final double presencePenalty;
  final int seed;
  final bool enableThinking;
  final List<String> stopSequences;

  Map<String, dynamic> toJson() => {
    'max_tokens': maxTokens,
    'temperature': temperature,
    'top_k': topK,
    'top_p': topP,
    'min_p': minP,
    'presence_penalty': presencePenalty,
    'seed': seed,
    'enable_thinking': enableThinking,
    'stop_sequences': stopSequences,
  };
}

/// Unified interface for on-device LLM inference engines (Core ML, MLX, LiteRT-LM, llama.cpp).
abstract interface class LocalLlmEngine {
  /// The underlying runtime backend driving this engine.
  LlmBackendType get backendType;

  /// Whether a model has been successfully loaded into memory.
  bool get isLoaded;

  /// Loads the model from [modelPath]. Optional runtime-specific [config] can be passed.
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  });

  /// Streams generated text tokens for the given conversation [messages].
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  });

  /// Completes generation for the given conversation [messages] and returns the final text.
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  });

  /// Requests the engine to abort any active generation immediately.
  Future<void> stop();

  /// Unloads the model and releases all allocated native resources.
  Future<void> dispose();
}

/// Local engines that can cooperatively interrupt model resolution while loading.
abstract interface class CancellableLocalLlmEngine {
  Future<void> initializeCancellable({
    required String modelPath,
    Map<String, dynamic> config = const {},
    required Future<void> cancellation,
  });
}
