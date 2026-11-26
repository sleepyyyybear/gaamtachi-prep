import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/llama_embedding_model.dart';

class FakeEmbeddingEngine implements EmbeddingEngineContract {
  String? lastText;
  bool? lastNormalize;
  bool disposed = false;

  @override
  Future<List<double>> embed(String text, {bool normalize = true}) async {
    lastText = text;
    lastNormalize = normalize;

    // Generate dummy 768-dimensional vector normalized to unit length
    final raw = List<double>.generate(768, (i) => (i + 1).toDouble());
    var sumSq = raw.fold<double>(0.0, (sum, val) => sum + val * val);
    final norm = math.sqrt(sumSq);
    return raw.map((v) => v / norm).toList();
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  group('LlamaEmbeddingModel', () {
    test('formatText applies EmbeddingGemma retrieval prompts', () {
      expect(
        LlamaEmbeddingModel.formatText('quen uong thuoc phai lam sao', isQuery: true),
        'task: search result | query: quen uong thuoc phai lam sao',
      );

      expect(
        LlamaEmbeddingModel.formatText('FAQ ve tac dung phu', isQuery: false),
        'title: none | text: FAQ ve tac dung phu',
      );

      // Does not double prefix
      expect(
        LlamaEmbeddingModel.formatText(
          'task: search result | query: already has prompt',
          isQuery: true,
        ),
        'task: search result | query: already has prompt',
      );
    });

    test('embed calls engine with formatted text and normalize=true', () async {
      final fakeEngine = FakeEmbeddingEngine();
      final model = LlamaEmbeddingModel(
        engine: fakeEngine,
        modelId: 'google/embeddinggemma-2',
        dims: 768,
      );

      final vector = await model.embed('How to take PrEP daily?');
      expect(vector, isNotNull);
      expect(vector!.length, 768);
      expect(
        fakeEngine.lastText,
        'task: search result | query: How to take PrEP daily?',
      );
      expect(fakeEngine.lastNormalize, isTrue);

      // Verify length is unit norm
      final normSq = vector.fold<double>(0.0, (sum, val) => sum + val * val);
      expect(math.sqrt(normSq), closeTo(1.0, 1e-4));
    });

    test('embed returns null for empty or whitespace strings', () async {
      final fakeEngine = FakeEmbeddingEngine();
      final model = LlamaEmbeddingModel(engine: fakeEngine);

      expect(await model.embed(''), isNull);
      expect(await model.embed('    '), isNull);
      expect(fakeEngine.lastText, isNull);
    });

    test('dispose cleans up the engine', () async {
      final fakeEngine = FakeEmbeddingEngine();
      final model = LlamaEmbeddingModel(engine: fakeEngine);

      await model.dispose();
      expect(fakeEngine.disposed, isTrue);
    });
  });
}
