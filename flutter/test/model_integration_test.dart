import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/model_catalog.dart';
import 'package:gaamtachi/models/model_loader.dart';
import 'package:gaamtachi/models/model_runner.dart';
import 'package:gaamtachi/services/embedding_model.dart';
import 'package:gaamtachi/services/model_download_service_contract.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';
import 'package:gaamtachi/services/semantic_safety_net.dart';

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
  FakeEmbeddingModel({this.id = 'google/embeddinggemma-2', this.dims = 768});

  @override
  final String id;
  @override
  final int dims;

  @override
  Future<List<double>?> embed(String text) async =>
      List<double>.filled(dims, 0.1);
}

class _FakeRagService implements RagKnowledgeService {
  int closeCalls = 0;

  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async => [];

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

void main() {
  group('ModelLoader safety net builders', () {
    test('reports the underlying embedding load error', () async {
      final dir = await Directory.systemTemp.createTemp('model_test_');
      addTearDown(() => dir.delete(recursive: true));
      final modelFile = File('${dir.path}/embeddinggemma.gguf');
      await modelFile.writeAsBytes([1, 2, 3]);
      final manifest = {
        'embedding': {
          'kind': 'embeddinggemma2',
          'runtime': 'gguf',
          'files': {'model': 'embeddinggemma.gguf'},
        },
        'sha256': {'embeddinggemma.gguf': await fileSha256(modelFile)},
      };
      await File(
        '${dir.path}/manifest.json',
      ).writeAsString(jsonEncode(manifest));

      final models = await loadModels(
        dir: dir,
        manifestSha256: null,
        allowUnpinnedManifest: true,
        deviceProfile: const DeviceProfile(
          platform: DevicePlatformKind.linux,
          totalMemoryMb: 8192,
        ),
        openEmbedding: (file, {required modelId, required dims}) async {
          throw StateError('GGUF backend unavailable');
        },
      );

      expect(
        models.report.notes.contains(
          'embedding (embeddinggemma2) failed to load: Bad state: GGUF backend unavailable',
        ),
        isTrue,
      );
    });

    test(
      'cosine loader refuses reference vectors from another model or dimension',
      () async {
        final dir = await Directory.systemTemp.createTemp('model_test_');
        addTearDown(() => dir.delete(recursive: true));
        final files = {
          for (final name in ['model.gguf', 'vectors.json'])
            name: File('${dir.path}/$name'),
        };
        await files['vectors.json']!.writeAsString(
          jsonEncode({
            'model': 'different-model@revision',
            'dims': 256,
            'thresholds': {'crisis': 0.6},
            'vectors': {
              'crisis': [List<double>.filled(256, 0)],
            },
          }),
        );

        final spec = ModelSpec(
          kind: 'cosine',
          runtime: 'gguf',
          files: const {'model': 'model.gguf', 'vectors': 'vectors.json'},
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
        expect(
          report.notes,
          contains('reference vectors were made with a different model: off'),
        );
      },
    );

    test(
      'cosine loader loads successfully when model and dims match',
      () async {
        final dir = await Directory.systemTemp.createTemp('model_test_');
        addTearDown(() => dir.delete(recursive: true));
        final files = {
          for (final name in ['model.gguf', 'vectors.json'])
            name: File('${dir.path}/$name'),
        };
        await files['vectors.json']!.writeAsString(
          jsonEncode({
            'model': 'google/embeddinggemma-2',
            'dims': 768,
            'thresholds': {'crisis': 0.6},
            'vectors': {
              'crisis': [List<double>.filled(768, 0.1)],
            },
          }),
        );
        await files['model.gguf']!.writeAsString('fake-gguf-content');

        final spec = ModelSpec(
          kind: 'cosine',
          runtime: 'gguf',
          files: const {'model': 'model.gguf', 'vectors': 'vectors.json'},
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
      },
    );

    test(
      'local chat models load independently of the optional safety net',
      () async {
        final dir = await Directory.systemTemp.createTemp('model_test_');
        addTearDown(() => dir.delete(recursive: true));
        final embeddingFile = File('${dir.path}/embedding.gguf');
        await embeddingFile.writeAsBytes([1, 2, 3]);
        await File('${dir.path}/manifest.json').writeAsString(
          jsonEncode({
            'safety_net': {
              'kind': 'test-safety',
              'runtime': 'tflite',
              'files': <String, String>{},
            },
            'embedding': {
              'kind': 'embeddinggemma2',
              'runtime': 'gguf',
              'files': {'model': 'embedding.gguf'},
            },
            'llm': {
              'kind': 'test-llm',
              'runtime': 'gguf',
              'files': {'model': 'llm.gguf'},
            },
            'rag': {
              'kind': 'zvec',
              'runtime': 'zvec',
              'files': {'collection': 'knowledge.zvec'},
            },
            'sha256': {'embedding.gguf': await fileSha256(embeddingFile)},
          }),
        );

        var safetyNetBuilt = false;
        var embeddingOpened = false;
        final models = await loadModels(
          dir: dir,
          manifestSha256: null,
          allowUnpinnedManifest: true,
          deviceProfile: const DeviceProfile(
            platform: DevicePlatformKind.linux,
            totalMemoryMb: 8192,
          ),
          safetyBuilders: {
            'test-safety': (_) async {
              safetyNetBuilt = true;
              return const NoSemanticSafetyNet();
            },
          },
          openEmbedding: (file, {required modelId, required dims}) async {
            embeddingOpened = true;
            return FakeEmbeddingModel(id: modelId, dims: dims);
          },
        );

        expect(safetyNetBuilt, isTrue);
        expect(models.report.semanticOn, isTrue);
        expect(embeddingOpened, isTrue);
        expect(models.report.notes.contains('llm.gguf: missing'), isTrue);
        expect(
          models.report.notes.contains(
            'rag (zvec): collection directory missing',
          ),
          isTrue,
        );
        expect(models.llm, isNull);
        expect(models.rag, isNull);
      },
    );

    test(
      'closes a RAG service if cancellation arrives after it opens',
      () async {
        final dir = await Directory.systemTemp.createTemp('model_test_');
        addTearDown(() => dir.delete(recursive: true));
        final embeddingFile = File('${dir.path}/embedding.gguf');
        await embeddingFile.writeAsBytes([1, 2, 3]);
        await Directory('${dir.path}/knowledge.zvec').create();
        await File('${dir.path}/$kBundledZvecMetadataFile').writeAsString(
          jsonEncode({
            'format_version': 1,
            'embedding_model_id': 'google/embeddinggemma-2',
            'embedding_dims': 768,
          }),
        );
        await File('${dir.path}/manifest.json').writeAsString(
          jsonEncode({
            'embedding': {
              'kind': 'embeddinggemma2',
              'runtime': 'gguf',
              'files': {'model': 'embedding.gguf'},
            },
            'rag': {
              'kind': 'zvec',
              'runtime': 'zvec',
              'files': {'collection': 'knowledge.zvec'},
            },
            'sha256': {'embedding.gguf': await fileSha256(embeddingFile)},
          }),
        );

        final cancellation = ModelDownloadCancellation();
        final ragService = _FakeRagService();
        await expectLater(
          loadModels(
            dir: dir,
            manifestSha256: null,
            allowUnpinnedManifest: true,
            cancellation: cancellation,
            deviceProfile: const DeviceProfile(
              platform: DevicePlatformKind.linux,
              totalMemoryMb: 8192,
            ),
            openEmbedding: (file, {required modelId, required dims}) async =>
                FakeEmbeddingModel(id: modelId, dims: dims),
            openRag: (collectionPath, embeddingModel) async {
              cancellation.cancel();
              return ragService;
            },
          ),
          throwsA(isA<ModelDownloadCancelledException>()),
        );

        expect(ragService.closeCalls, 1);
      },
    );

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
