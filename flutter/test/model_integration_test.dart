import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/model_loader.dart';
import 'package:gaamtachi/models/model_runner.dart';
import 'package:gaamtachi/services/embedding_model.dart';

class FakeRunner implements ModelRunner {
  FakeRunner(this.respond);
  final Map<String, ModelTensor> Function(Map<String, ModelTensor>) respond;
  Map<String, ModelTensor>? last;

  @override
  List<String> get inputNames => const ['input_ids'];

  @override
  List<String> get outputNames => const ['embeddings'];

  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> inputs) async {
    last = inputs;
    return respond(inputs);
  }

  @override
  Future<void> close() async {}
}

class FakeEmbeddingModel implements EmbeddingModel {
  FakeEmbeddingModel({
    this.id = 'intfloat/multilingual-e5-small',
    this.dims = 384,
  });

  @override
  final String id;
  @override
  final int dims;

  @override
  Future<List<double>?> embed(String text) async => List<double>.filled(dims, 0.1);
}

void main() {
  group('ModelLoader safety net builders', () {
    test('cosine loader refuses reference vectors from another model or dimension', () async {
      final dir = await Directory.systemTemp.createTemp('model_test_');
      addTearDown(() => dir.delete(recursive: true));
      final files = {
        for (final name in ['model.gguf', 'vectors.json'])
          name: File('${dir.path}/$name'),
      };
      await files['vectors.json']!.writeAsString(jsonEncode({
        'model': 'different-model@revision',
        'dims': 256,
        'thresholds': {'crisis': 0.6},
        'vectors': {
          'crisis': [List<double>.filled(256, 0)]
        },
      }));

      final spec = ModelSpec(
        kind: 'cosine',
        runtime: 'gguf',
        files: const {
          'model': 'model.gguf',
          'vectors': 'vectors.json',
        },
      );
      var runnerOpened = false;
      final report = ModelReport();
      final build = ModelBuild(
        spec,
        (role) async => files[spec.files[role]],
        (file, spec) async {
          runnerOpened = true;
          return FakeRunner((_) => {});
        },
        report,
      );

      final net = await kSafetyNetBuilders['cosine']!(build);
      expect(net, isNull);
      expect(runnerOpened, isFalse);
      expect(report.notes,
          contains('reference vectors were made with a different model: off'));
    });

    test('cosine loader loads successfully when model and dims match', () async {
      final dir = await Directory.systemTemp.createTemp('model_test_');
      addTearDown(() => dir.delete(recursive: true));
      final files = {
        for (final name in ['model.gguf', 'vectors.json'])
          name: File('${dir.path}/$name'),
      };
      await files['vectors.json']!.writeAsString(jsonEncode({
        'model': 'intfloat/multilingual-e5-small',
        'dims': 384,
        'thresholds': {'crisis': 0.6},
        'vectors': {
          'crisis': [List<double>.filled(384, 0.1)]
        },
      }));
      await files['model.gguf']!.writeAsString('fake-gguf-content');

      final spec = ModelSpec(
        kind: 'cosine',
        runtime: 'gguf',
        files: const {
          'model': 'model.gguf',
          'vectors': 'vectors.json',
        },
      );
      final report = ModelReport();
      final build = ModelBuild(
        spec,
        (role) async => files[spec.files[role]],
        (file, spec) async => FakeRunner((_) => {}),
        report,
        openEmbedding: (f, {required modelId, required dims}) async =>
            FakeEmbeddingModel(id: modelId, dims: dims),
      );

      final net = await kSafetyNetBuilders['cosine']!(build);
      expect(net, isNotNull);
      expect(report.notes, isEmpty);
    });

    test('reportJson serializes semantic and llm fields correctly', () {
      final report = ModelReport()
        ..semanticOn = true
        ..safetyKind = 'cosine'
        ..llmOn = true
        ..llmBackend = 'llamaCpp'
        ..notes.add('model loaded successfully');

      final json = jsonDecode(reportJson(report)) as Map<String, dynamic>;
      expect(json['semantic'], isTrue);
      expect(json['safety'], 'cosine');
      expect(json['llm'], isTrue);
      expect(json['backend'], 'llamaCpp');
      expect(json['notes'], contains('model loaded successfully'));
    });
  });
}
