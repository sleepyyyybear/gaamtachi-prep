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

    // Generate dummy 384-dimensional vector normalized to unit length
    final raw = List<double>.generate(384, (i) => (i + 1).toDouble());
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
    test('formatText handles query: and passage: prefixing', () {
      expect(
        LlamaEmbeddingModel.formatText('quen uong thuoc phai lam sao', isQuery: true),
        'query: quen uong thuoc phai lam sao',
      );

      expect(
        LlamaEmbeddingModel.formatText('FAQ ve tac dung phu', isQuery: false),
        'passage: FAQ ve tac dung phu',
      );

      // Does not double prefix
      expect(
        LlamaEmbeddingModel.formatText('query: already has prefix', isQuery: true),
        'query: already has prefix',
      );
    });

    test('embed calls engine with formatted text and normalize=true', () async {
      final fakeEngine = FakeEmbeddingEngine();
      final model = LlamaEmbeddingModel(
        engine: fakeEngine,
        modelId: 'intfloat/multilingual-e5-small',
        dims: 384,
      );

      final vector = await model.embed('How to take PrEP daily?');
      expect(vector, isNotNull);
      expect(vector!.length, 384);
      expect(fakeEngine.lastText, 'query: How to take PrEP daily?');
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
