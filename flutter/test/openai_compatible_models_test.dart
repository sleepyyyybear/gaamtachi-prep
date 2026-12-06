import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';

import '../tool/evaluation/openai_compatible_models.dart';

void main() {
  group('OpenAiCompatibleModelConfig', () {
    test('requires URL and defaults embedding model to the app model', () {
      expect(
        () => OpenAiCompatibleModelConfig.fromEnvironment(const {}),
        throwsStateError,
      );
      final config = OpenAiCompatibleModelConfig.fromEnvironment({
        'OPENAI_API_URL': 'https://endpoint.test/v1',
      });
      expect(config.embeddingModelId, 'embeddinggemma-2-UD-Q4_K_XL');
    });

    test('defaults chat model to the app model and accepts overrides', () {
      final defaults = OpenAiCompatibleModelConfig.fromEnvironment({
        'OPENAI_API_URL': 'https://endpoint.test/v1',
      });
      expect(defaults.chatModelId, 'VisionPsy2-850M-q4_k_m-imat');
      expect(defaults.embeddingModelId, 'embeddinggemma-2-UD-Q4_K_XL');

      final configured = OpenAiCompatibleModelConfig.fromEnvironment({
        'OPENAI_API_URL': 'https://endpoint.test/v1',
        'OPENAI_CHAT_MODEL': 'visionpsy2-router-alias',
        'OPENAI_EMBEDDING_MODEL': 'embedding-router-alias',
      });
      expect(configured.chatModelId, 'visionpsy2-router-alias');
      expect(configured.embeddingModelId, 'embedding-router-alias');

      final ggufConfigured = OpenAiCompatibleModelConfig.fromEnvironment({
        'OPENAI_API_URL': 'https://endpoint.test/v1',
        'OPENAI_CHAT_MODEL': 'VisionPsy2-850M-q4_k_m-imat.gguf',
      });
      expect(ggufConfigured.chatModelId, 'VisionPsy2-850M-q4_k_m-imat');
    });

    test('validates URL and accepts optional bearer credentials', () {
      expect(
        () => OpenAiCompatibleModelConfig.fromEnvironment({
          'OPENAI_API_URL': 'file:///tmp/api',
          'OPENAI_CHAT_MODEL': 'qwen',
          'OPENAI_EMBEDDING_MODEL': 'embeddinggemma',
        }),
        throwsFormatException,
      );
      final config = OpenAiCompatibleModelConfig.fromEnvironment({
        'OPENAI_API_URL': 'https://endpoint.test/v1/',
        'OPENAI_CHAT_MODEL': 'qwen',
        'OPENAI_EMBEDDING_MODEL': 'embeddinggemma',
        'OPENAI_API_KEY': 'secret',
      });
      expect(config.baseUrl, 'https://endpoint.test/v1/');
      expect(config.chatModelId, 'qwen');
      expect(config.embeddingModelId, 'embeddinggemma');
      expect(config.apiKey, 'secret');
    });
  });

  group('OpenAiCompatibleEndpoint', () {
    test('validates and normalizes API base URLs', () {
      final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
        ' https://example.test/v1/ ',
      );
      expect(endpoint.chatCompletionsUri.path, '/v1/chat/completions');
      expect(endpoint.embeddingsUri.path, '/v1/embeddings');
      endpoint.close();
    });

    for (final invalid in [
      '',
      '/v1',
      'ftp://example.test/v1',
      'https://user:pass@example.test/v1',
      'https://example.test/v1?key=value',
      'https://example.test/v1#fragment',
    ]) {
      test('rejects invalid base URL "$invalid"', () {
        expect(
          () => OpenAiCompatibleEndpoint.fromBaseUrl(invalid),
          throwsFormatException,
        );
      });
    }
  });

  test('sends chat completion messages, model, auth, and sampler fields', () {
    return _withServer(
      (request) async {
        final payload = await _readJsonRequest(request);
        expect(request.uri.path, '/v1/chat/completions');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer test-key',
        );
        expect(payload['model'], 'qwen-deployment');
        expect(payload['messages'], [
          {'role': 'system', 'content': 'System prompt'},
          {'role': 'user', 'content': 'Question'},
        ]);
        expect(payload['max_tokens'], 64);
        expect(payload['temperature'], 0.7);
        expect(payload['top_p'], 0.8);
        expect(payload['top_k'], 20);
        expect(payload['min_p'], 0.0);
        expect(payload['presence_penalty'], 1.5);
        expect(payload['seed'], 42);
        expect(payload['chat_template_kwargs'], {'enable_thinking': false});
        expect(payload['stop'], ['END']);
        await _respond(request, {
          'choices': [
            {
              'message': {'content': 'A safe answer.'},
            },
          ],
        });
      },
      (baseUri) async {
        final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
          baseUri.toString(),
          apiKey: 'test-key',
        );
        final engine = OpenAiCompatibleLlmEngine(
          endpoint: endpoint,
          modelId: 'qwen-deployment',
        );
        await engine.initialize(modelPath: 'remote');
        final answer = await engine.complete(
          [
            LlmChatMessage.system('System prompt'),
            LlmChatMessage.user('Question'),
          ],
          params: const LlmGenerationParams(
            maxTokens: 64,
            temperature: 0.7,
            topK: 20,
            topP: 0.8,
            minP: 0,
            presencePenalty: 1.5,
            seed: 42,
            stopSequences: ['END'],
          ),
        );
        expect(answer, 'A safe answer.');
        await engine.dispose();
        endpoint.close();
      },
    );
  });

  test('embeds formatted EmbeddingGemma queries and normalizes vectors', () {
    return _withServer(
      (request) async {
        final payload = await _readJsonRequest(request);
        expect(request.uri.path, '/v1/embeddings');
        expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
        expect(payload['model'], 'embedding-deployment');
        expect(payload['input'], 'task: search result | query: What is PrEP?');
        await _respond(request, {
          'data': [
            {
              'index': 0,
              'embedding': [3, 4],
            },
          ],
        });
      },
      (baseUri) async {
        final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
          baseUri.toString(),
        );
        final embedding = OpenAiCompatibleEmbeddingModel(
          endpoint: endpoint,
          endpointModelId: 'embedding-deployment',
          id: 'google/embeddinggemma-2',
          dims: 2,
        );
        expect(embedding.id, 'google/embeddinggemma-2');
        expect(embedding.dims, 2);
        expect(await embedding.embed('  What is PrEP?  '), [0.6, 0.8]);
        expect(await embedding.embed('   '), isNull);
        endpoint.close();
      },
    );
  });

  test('preserves an existing EmbeddingGemma query prefix', () {
    return _withServer(
      (request) async {
        final payload = await _readJsonRequest(request);
        expect(
          payload['input'],
          'task: search result | query: already formatted',
        );
        await _respond(request, {
          'data': [
            {
              'embedding': [1],
            },
          ],
        });
      },
      (baseUri) async {
        final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
          baseUri.toString(),
        );
        final embedding = OpenAiCompatibleEmbeddingModel(
          endpoint: endpoint,
          endpointModelId: 'embedding-deployment',
          id: 'embedding-id',
          dims: 1,
        );
        await embedding.embed('task: search result | query: already formatted');
        endpoint.close();
      },
    );
  });

  test('surfaces endpoint errors and invalid response dimensions', () async {
    await _withServer(
      (request) async {
        await _respond(request, {'error': 'unavailable'}, statusCode: 503);
      },
      (baseUri) async {
        final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
          baseUri.toString(),
        );
        final engine = OpenAiCompatibleLlmEngine(
          endpoint: endpoint,
          modelId: 'qwen',
        );
        await engine.initialize(modelPath: 'remote');
        await expectLater(
          engine.complete([LlmChatMessage.user('hello')]),
          throwsA(
            isA<OpenAiCompatibleException>().having(
              (error) => error.message,
              'message',
              contains('HTTP 503'),
            ),
          ),
        );
        endpoint.close();
      },
    );

    await _withServer(
      (request) async {
        await _readJsonRequest(request);
        await _respond(request, {
          'data': [
            {
              'embedding': [1],
            },
          ],
        });
      },
      (baseUri) async {
        final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
          baseUri.toString(),
        );
        final embedding = OpenAiCompatibleEmbeddingModel(
          endpoint: endpoint,
          endpointModelId: 'embedding',
          id: 'embedding-id',
          dims: 768,
        );
        await expectLater(
          embedding.embed('query'),
          throwsA(isA<OpenAiCompatibleException>()),
        );
        endpoint.close();
      },
    );
  });

  test('times out a slow endpoint request', () {
    return _withServer(
      (request) async {
        await _readJsonRequest(request);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await _respond(request, {
          'choices': [
            {
              'message': {'content': 'late'},
            },
          ],
        });
      },
      (baseUri) async {
        final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
          baseUri.toString(),
          requestTimeout: const Duration(milliseconds: 10),
        );
        final engine = OpenAiCompatibleLlmEngine(
          endpoint: endpoint,
          modelId: 'qwen',
        );
        await engine.initialize(modelPath: 'remote');
        await expectLater(
          engine.complete([LlmChatMessage.user('hello')]),
          throwsA(isA<TimeoutException>()),
        );
        endpoint.close();
      },
    );
  });
}

Future<void> _withServer(
  Future<void> Function(HttpRequest request) handle,
  Future<void> Function(Uri baseUri) run,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final subscription = server.listen((request) async {
    try {
      await handle(request);
    } catch (error) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.write('$error');
      await request.response.close();
    }
  });
  try {
    await run(Uri.parse('http://127.0.0.1:${server.port}/v1/'));
  } finally {
    await subscription.cancel();
    await server.close(force: true);
  }
}

Future<Map<String, dynamic>> _readJsonRequest(HttpRequest request) async =>
    jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;

Future<void> _respond(
  HttpRequest request,
  Map<String, Object?> response, {
  int statusCode = HttpStatus.ok,
}) async {
  request.response.statusCode = statusCode;
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(response));
  await request.response.close();
}
