import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/embedding_model.dart';
import 'package:http/http.dart' as http;

class OpenAiCompatibleException implements Exception {
  const OpenAiCompatibleException(this.message);

  final String message;

  @override
  String toString() => message;
}

class OpenAiCompatibleModelConfig {
  static const defaultChatModelId = 'VisionPsy2-850M-q4_k_m-imat';
  static const defaultEmbeddingModelId = 'embeddinggemma-2-UD-Q4_K_XL';

  const OpenAiCompatibleModelConfig({
    required this.baseUrl,
    required this.chatModelId,
    required this.embeddingModelId,
    required this.apiKey,
  });

  final String baseUrl;
  final String chatModelId;
  final String embeddingModelId;
  final String? apiKey;

  factory OpenAiCompatibleModelConfig.fromEnvironment(
    Map<String, String> environment,
  ) {
    String requiredValue(String name) {
      final value = environment[name]?.trim();
      if (value == null || value.isEmpty) {
        throw StateError('Set $name in the environment before evaluation.');
      }
      return value;
    }

    final baseUrl = requiredValue('OPENAI_API_URL');
    OpenAiCompatibleEndpoint.validateBaseUrl(baseUrl);
    final configuredChatModel = environment['OPENAI_CHAT_MODEL']?.trim();
    final configuredEmbeddingModel = environment['OPENAI_EMBEDDING_MODEL']
        ?.trim();
    return OpenAiCompatibleModelConfig(
      baseUrl: baseUrl,
      chatModelId: configuredChatModel == null || configuredChatModel.isEmpty
          ? defaultChatModelId
          : configuredChatModel.replaceFirst(
              RegExp(r'\.gguf$', caseSensitive: false),
              '',
            ),
      embeddingModelId:
          configuredEmbeddingModel == null || configuredEmbeddingModel.isEmpty
          ? defaultEmbeddingModelId
          : configuredEmbeddingModel,
      apiKey: environment['OPENAI_API_KEY']?.trim(),
    );
  }
}

class OpenAiCompatibleEndpoint {
  OpenAiCompatibleEndpoint.fromBaseUrl(
    String baseUrl, {
    this.apiKey,
    this.requestTimeout = const Duration(minutes: 3),
    http.Client? client,
  }) : baseUri = _parseBaseUri(baseUrl),
       _client = client ?? http.Client();

  final Uri baseUri;
  final String? apiKey;
  final Duration requestTimeout;
  final http.Client _client;
  bool _closed = false;

  Uri get chatCompletionsUri => _routeUri('chat/completions');
  Uri get embeddingsUri => _routeUri('embeddings');

  static Uri validateBaseUrl(String value) => _parseBaseUri(value);

  static Uri _parseBaseUri(String value) {
    final trimmed = value.trim();
    final uri = Uri.tryParse(trimmed);
    if (trimmed.isEmpty ||
        uri == null ||
        !uri.isAbsolute ||
        !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw FormatException(
        'OPENAI_API_URL must be an absolute HTTP(S) base URI without '
        'credentials, query, or fragment.',
        value,
      );
    }
    return uri.replace(
      scheme: uri.scheme.toLowerCase(),
      path: uri.path.replaceFirst(RegExp(r'/+$'), ''),
    );
  }

  Uri _routeUri(String route) {
    final basePath = baseUri.path;
    return baseUri.replace(path: '$basePath/$route');
  }

  Future<Map<String, dynamic>> postJson(
    Uri uri,
    Map<String, Object?> payload,
  ) async {
    if (_closed) throw StateError('OpenAI-compatible endpoint is closed.');
    final headers = <String, String>{
      HttpHeaders.acceptHeader: ContentType.json.mimeType,
      HttpHeaders.contentTypeHeader: ContentType.json.mimeType,
    };
    final key = apiKey?.trim();
    if (key != null && key.isNotEmpty) {
      headers[HttpHeaders.authorizationHeader] = 'Bearer $key';
    }

    try {
      final response = await _client
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw OpenAiCompatibleException(
          'OpenAI-compatible endpoint returned HTTP ${response.statusCode}.',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const OpenAiCompatibleException(
          'Endpoint response must be a JSON object.',
        );
      }
      return decoded;
    } on OpenAiCompatibleException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } on Exception catch (error) {
      throw OpenAiCompatibleException(
        'OpenAI-compatible request to $uri failed: $error',
      );
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close();
  }
}

class OpenAiCompatibleLlmEngine implements LocalLlmEngine {
  OpenAiCompatibleLlmEngine({required this.endpoint, required this.modelId});

  final OpenAiCompatibleEndpoint endpoint;
  final String modelId;
  bool _loaded = false;
  bool _disposed = false;

  @override
  LlmBackendType get backendType => LlmBackendType.llamaCpp;

  @override
  bool get isLoaded => _loaded && !_disposed;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
    if (_disposed) throw StateError('OpenAI-compatible engine is disposed.');
    if (modelId.trim().isEmpty) {
      throw ArgumentError.value(modelId, 'modelId', 'must not be empty');
    }
    _loaded = true;
  }

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async* {
    yield await complete(messages, params: params);
  }

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async {
    if (!isLoaded) throw StateError('OpenAI-compatible engine is not loaded.');
    final response = await endpoint.postJson(endpoint.chatCompletionsUri, {
      'model': modelId,
      'messages': messages
          .map(
            (message) => {'role': message.role.name, 'content': message.text},
          )
          .toList(),
      'max_tokens': params.maxTokens,
      'temperature': params.temperature,
      'top_p': params.topP,
      'presence_penalty': params.presencePenalty,
      'seed': params.seed,
      'chat_template_kwargs': {'enable_thinking': false},
      'top_k': params.topK,
      'min_p': params.minP,
      if (params.stopSequences.isNotEmpty) 'stop': params.stopSequences,
    });

    final choices = response['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw const OpenAiCompatibleException(
        'Chat response is missing choices[0].message.content.',
      );
    }
    final choice = choices.first as Map;
    final message = choice['message'];
    if (message is! Map || message['content'] is! String) {
      throw const OpenAiCompatibleException(
        'Chat response is missing choices[0].message.content.',
      );
    }
    return message['content'] as String;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    _loaded = false;
    _disposed = true;
  }
}

class OpenAiCompatibleEmbeddingModel implements EmbeddingModel {
  OpenAiCompatibleEmbeddingModel({
    required this.endpoint,
    required this.endpointModelId,
    required this.id,
    required this.dims,
  }) {
    if (endpointModelId.trim().isEmpty) {
      throw ArgumentError.value(
        endpointModelId,
        'endpointModelId',
        'must not be empty',
      );
    }
    if (dims <= 0) {
      throw ArgumentError.value(dims, 'dims', 'must be positive');
    }
  }

  final OpenAiCompatibleEndpoint endpoint;
  final String endpointModelId;

  @override
  final String id;

  @override
  final int dims;

  @override
  Future<List<double>?> embed(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final formatted = trimmed.startsWith('task: search result | query: ')
        ? trimmed
        : 'task: search result | query: $trimmed';
    final response = await endpoint.postJson(endpoint.embeddingsUri, {
      'model': endpointModelId,
      'input': formatted,
    });

    final data = response['data'];
    if (data is! List || data.isEmpty || data.first is! Map) {
      throw const OpenAiCompatibleException(
        'Embedding response is missing data[0].embedding.',
      );
    }
    final rawEmbedding = (data.first as Map)['embedding'];
    if (rawEmbedding is! List || rawEmbedding.length != dims) {
      throw OpenAiCompatibleException(
        'Embedding response must contain exactly $dims dimensions.',
      );
    }
    final vector = <double>[];
    for (final value in rawEmbedding) {
      if (value is! num || !value.toDouble().isFinite) {
        throw const OpenAiCompatibleException(
          'Embedding response contains a non-numeric or non-finite value.',
        );
      }
      vector.add(value.toDouble());
    }
    final norm = math.sqrt(
      vector.fold<double>(0, (sum, value) => sum + value * value),
    );
    if (norm == 0) {
      throw const OpenAiCompatibleException(
        'Embedding response vector has zero norm.',
      );
    }
    return vector.map((value) => value / norm).toList(growable: false);
  }
}
