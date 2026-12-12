import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:llamadart/llamadart.dart' show LlamaLogLevel, LlamaLogging;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/embedding_model.dart';
import '../services/model_download_service_contract.dart';
import '../services/rag_knowledge_service.dart';
import '../services/semantic_safety_net.dart';
import '../services/zvec_rag_knowledge_service.dart';
import 'device_profile.dart';
import 'llama_embedding_model.dart';
import 'llm_engine_factory.dart';
import 'local_llm_engine.dart';
import 'model_catalog.dart';
import 'model_runner.dart';
import 'tflite_model_runner.dart';

/// Which models the app uses is decided by ONE file, `<app support>/models/manifest.json`:
///
/// ```json
/// {
///   "safety_net": {"kind": "cosine", "runtime": "gguf",
///                  "files": {"model": "embeddinggemma-2-UD-Q4_K_XL.gguf", "vectors": "reference_vectors.json"}},
///   "embedding": {"kind": "embeddinggemma2", "runtime": "gguf", "files": {"model": "embeddinggemma-2-UD-Q4_K_XL.gguf"}},
///   "rag": {"kind": "zvec", "runtime": "zvec", "files": {"collection": "knowledge_corpus.zvec"}},
///   "sha256": {"embeddinggemma-2-UD-Q4_K_XL.gguf": "...", "...": "..."}
/// }
/// ```
/// To try another model: put its files next to the manifest and change `kind` (or the files).
/// Kinds today: safety net `cosine`, embeddings `embeddinggemma2`, and RAG `zvec`.
/// Either part can be left out: it simply stays off.
///
/// Trust: the app has ONE hash written in it, [kManifestSha256], for the manifest. The manifest
/// lists the hash of every other file, and each is checked before it is loaded, so a swapped
/// model file cannot quietly switch the safety check off. Changing a model therefore means
/// shipping a new manifest hash with the app (or, for a download, a signed manifest: not built).
const String kManifestFile = 'manifest.json';

/// SHA-256 of the manifest bundled with the app.
const String kManifestSha256 =
    '67241ae4f45f80cb96041b8ec6396d556fefd58a8e7657d31b5f9b4e7e00233e';

class ModelSpec {
  const ModelSpec({
    required this.kind,
    required this.runtime,
    required this.files,
    this.outputShapes = const {},
    this.config = const {},
  });
  final String kind;
  final String runtime; // tflite | gguf
  final Map<String, String> files; // role -> file name
  final Map<String, List<int>> outputShapes;
  final Map<String, dynamic> config;

  static ModelSpec? tryParse(Object? j) {
    try {
      final m = j as Map<String, dynamic>;
      return ModelSpec(
        kind: m['kind'] as String,
        runtime: m['runtime'] as String,
        files: (m['files'] as Map<String, dynamic>).map(
          (k, v) => MapEntry(k, v as String),
        ),
        outputShapes:
            ((m['output_shapes'] as Map<String, dynamic>?) ?? const {}).map(
              (k, v) =>
                  MapEntry(k, [for (final x in v as List) (x as num).toInt()]),
            ),
        config: (m['config'] as Map<String, dynamic>?) ?? const {},
      );
    } catch (_) {
      return null;
    }
  }
}

/// What loading found, in words for logs and tests. Never shown to the person.
class ModelReport {
  ModelReport();
  final List<String> notes = [];
  bool semanticOn = false;
  String? safetyKind;
  bool llmOn = false;
  String? llmBackend;
  bool ragOn = false;
  String? ragRuntime;
}

class LoadedModels {
  const LoadedModels({
    required this.semantic,
    required this.report,
    this.llm,
    this.rag,
  });
  final SemanticSafetyNet semantic;
  final ModelReport report;
  final LocalLlmEngine? llm;
  final RagKnowledgeService? rag;
}

typedef RunnerFactory = Future<ModelRunner> Function(File file, ModelSpec spec);
typedef EmbeddingLoader =
    Future<EmbeddingModel> Function(
      File modelFile, {
      required String modelId,
      required int dims,
    });
typedef RagLoader =
    Future<RagKnowledgeService> Function(
      String collectionPath,
      EmbeddingModel embeddingModel,
    );

/// Everything a builder needs: verified files by role, and a way to open a runner or embedding.
class ModelBuild {
  ModelBuild(
    this.spec,
    this._verified,
    this._open,
    this.report, {
    EmbeddingLoader? openEmbedding,
  }) : _openEmbedding =
           openEmbedding ??
           ((f, {required modelId, required dims}) => LlamaEmbeddingModel.load(
             modelPath: f.path,
             modelId: modelId,
             dims: dims,
           ));

  final ModelSpec spec;
  final Future<File?> Function(String role) _verified;
  final RunnerFactory _open;
  final EmbeddingLoader _openEmbedding;
  final ModelReport report;

  Future<File?> file(String role) => _verified(role);
  Future<ModelRunner> runner(File f) => _open(f, spec);
  Future<EmbeddingModel> embedding(
    File f, {
    required String modelId,
    required int dims,
  }) async {
    try {
      final stat = await f.stat();
      final sha256 = await fileSha256(f);
      developer.log(
        'Opening embedding model: path=${f.path}, bytes=${stat.size}, '
        'sha256=$sha256, modelId=$modelId, dims=$dims, '
        'contextSize=512, gpuLayers=0, threads=2, '
        'platform=${Platform.operatingSystem} '
        '(${Platform.operatingSystemVersion})',
        name: 'model-loader',
      );
    } catch (error, stackTrace) {
      developer.log(
        'Could not collect embedding model file diagnostics: ${f.path}',
        name: 'model-loader',
        error: error,
        stackTrace: stackTrace,
      );
    }
    try {
      return await _openEmbedding(f, modelId: modelId, dims: dims);
    } catch (error, stackTrace) {
      developer.log(
        'Embedding model load failed: ${f.path}',
        name: 'model-loader',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }
}

typedef SafetyNetBuilder = Future<SemanticSafetyNet?> Function(ModelBuild c);

/// The model kinds the app knows. To support another model, add a builder here: that is the
/// whole change (plus its files and a manifest entry).
final Map<String, SafetyNetBuilder> kSafetyNetBuilders = {
  'cosine': _buildCosine,
};

Future<SemanticSafetyNet?> _buildCosine(ModelBuild c) async {
  final model = await c.file('model');
  final vec = await c.file('vectors');
  if (model == null || vec == null) return null;
  final refs = ReferenceVectors.tryParse(await vec.readAsString());
  if (refs == null) {
    c.report.notes.add('reference vectors: not usable');
    return null;
  }
  const expectedModel = 'google/embeddinggemma-2';
  const expectedDims = 768;
  if (refs.model != expectedModel || refs.dims != expectedDims) {
    c.report.notes.add(
      'reference vectors were made with a different model: off',
    );
    return null;
  }
  final embedding = await c.embedding(
    model,
    modelId: refs.model,
    dims: refs.dims,
  );
  final net = CosineSafetyNet(model: embedding, reference: refs);
  if (!net.compatible) {
    c.report.notes.add(
      'reference vectors were made with a different model: off',
    );
    return null;
  }
  return net;
}

Future<Directory> modelDirectory() async =>
    Directory(p.join((await getApplicationSupportDirectory()).path, 'models'));

/// SHA-256 of a file, read in pieces. Remembered in `<name>.ok` (hash, size, modified time) so
/// a big model is only hashed again when the file changes.
Future<String> fileSha256(File f) async {
  final stat = await f.stat();
  final marker = File('${f.path}.ok');
  final key = '${stat.size}|${stat.modified.millisecondsSinceEpoch}';
  try {
    if (await marker.exists()) {
      final parts = (await marker.readAsString()).split('\n');
      if (parts.length >= 2 && parts[1] == key) return parts[0];
    }
  } catch (_) {}
  final sink = Sha256().newHashSink();
  await for (final chunk in f.openRead()) {
    sink.add(chunk);
  }
  sink.close();
  final hex = (await sink.hash()).bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  try {
    await marker.writeAsString('$hex\n$key');
  } catch (_) {}
  return hex;
}

Future<ModelRunner> _defaultRunner(File f, ModelSpec spec) {
  switch (spec.runtime) {
    case 'tflite':
      return TfliteModelRunner.open(f, outputShapes: spec.outputShapes);
  }
  throw UnsupportedError('unknown runtime ${spec.runtime}');
}

/// Loads valid models named by the manifest; cancellation is the only expected throw.
/// Safe to call after the app has started: the checks simply start working once it returns.
Future<LoadedModels> loadModels({
  Directory? dir,
  String? manifestSha256 = kManifestSha256,
  bool allowUnpinnedManifest = false,
  RunnerFactory openRunner = _defaultRunner,
  EmbeddingLoader? openEmbedding,
  RagLoader? openRag,
  DeviceProfile? deviceProfile,
  Map<String, SafetyNetBuilder>? safetyBuilders,
  ModelDownloadCancellation? cancellation,
}) async {
  cancellation?.throwIfCancelled();
  await LlamaLogging.configure(
    level: LlamaLogLevel.info,
    nativeLevel: LlamaLogLevel.info,
    handler: (record) => developer.log(record.toString(), name: 'llamadart'),
  );

  final report = ModelReport();
  SemanticSafetyNet semantic = const NoSemanticSafetyNet();
  LocalLlmEngine? llmEngine;
  RagKnowledgeService? ragService;
  EmbeddingModel? ragEmbedding;
  try {
    final d = dir ?? await modelDirectory();
    cancellation?.throwIfCancelled();
    final mf = File(p.join(d.path, kManifestFile));
    if (!await mf.exists()) {
      cancellation?.throwIfCancelled();
      report.notes.add('$kManifestFile: missing');
      return LoadedModels(semantic: semantic, report: report);
    }
    if (manifestSha256 != null) {
      final actualManifestSha = await fileSha256(mf);
      cancellation?.throwIfCancelled();
      if (actualManifestSha != manifestSha256.toLowerCase()) {
        report.notes.add('$kManifestFile: hash does not match, nothing loaded');
        return LoadedModels(semantic: semantic, report: report);
      }
    } else if (!allowUnpinnedManifest) {
      cancellation?.throwIfCancelled();
      report.notes.add('no manifest hash on record, nothing loaded');
      return LoadedModels(semantic: semantic, report: report);
    }
    final m = jsonDecode(await mf.readAsString()) as Map<String, dynamic>;
    final pins = ((m['sha256'] as Map<String, dynamic>?) ?? const {}).map(
      (k, v) => MapEntry(k, '$v'.toLowerCase()),
    );

    Future<File?> verify(String name) async {
      cancellation?.throwIfCancelled();
      final f = File(p.join(d.path, name));
      if (!await f.exists()) {
        report.notes.add('$name: missing');
        return null;
      }
      final want = pins[name];
      if (want == null) {
        report.notes.add('$name: not listed in the manifest, not loaded');
        return null;
      }
      if (await fileSha256(f) != want) {
        report.notes.add('$name: hash does not match, not loaded');
        return null;
      }
      cancellation?.throwIfCancelled();
      return f;
    }

    ModelBuild ctx(ModelSpec spec) => ModelBuild(
      spec,
      (role) async {
        final name = spec.files[role];
        if (name == null) {
          report.notes.add('${spec.kind}: no "$role" file named');
          return null;
        }
        return verify(name);
      },
      openRunner,
      report,
      openEmbedding: openEmbedding,
    );

    final sb = ModelSpec.tryParse(m['safety_net']);
    if (sb != null) {
      report.safetyKind = sb.kind;
      final build = (safetyBuilders ?? kSafetyNetBuilders)[sb.kind];
      if (build == null) {
        report.notes.add('safety net kind "${sb.kind}": unknown');
      } else {
        try {
          cancellation?.throwIfCancelled();
          final net = await build(ctx(sb));
          cancellation?.throwIfCancelled();
          if (net != null) {
            semantic = net;
            report.semanticOn = true;
          }
        } catch (e) {
          report.notes.add(
            'safety net (${sb.kind}) failed to load: ${e.runtimeType}',
          );
        }
      }
    }

    final profile = deviceProfile ?? DeviceProfiler.current();
    if (profile.isSupportedForLlm) {
      final eb = ModelSpec.tryParse(m['embedding']);
      if (eb != null) {
        final modelFile = await ctx(eb).file('model');
        if (modelFile != null) {
          try {
            cancellation?.throwIfCancelled();
            final modelId =
                eb.config['model_id']?.toString() ?? 'google/embeddinggemma-2';
            final dims = (eb.config['dims'] as num?)?.toInt() ?? 768;
            ragEmbedding = await ctx(
              eb,
            ).embedding(modelFile, modelId: modelId, dims: dims);
            cancellation?.throwIfCancelled();
          } catch (e) {
            if (cancellation?.isCancelled == true) rethrow;
            report.notes.add('embedding (${eb.kind}) failed to load: $e');
          }
        }
      }

      final lb = ModelSpec.tryParse(m['llm']);
      if (lb != null) {
        final modelFile = await verify(lb.files['model'] ?? '');
        if (modelFile != null) {
          try {
            cancellation?.throwIfCancelled();
            llmEngine = await LlmEngineFactory.loadWithFallback(
              profile: profile,
              modelPath: modelFile.path,
              ggufFallbackModelPath: lb.runtime == 'gguf'
                  ? modelFile.path
                  : null,
              forceLlamaCpp: lb.runtime == 'gguf',
              config: lb.config,
              cancellation: cancellation,
            );
            cancellation?.throwIfCancelled();
            if (llmEngine != null && llmEngine.isLoaded) {
              report.llmOn = true;
              report.llmBackend = llmEngine.backendType.name;
            }
          } catch (e) {
            if (cancellation?.isCancelled == true) rethrow;
            report.notes.add('llm (${lb.kind}) failed to load: $e');
          }
        }
      }

      final rb = ModelSpec.tryParse(m['rag']);
      if (rb != null) {
        final collectionName = rb.files['collection'] ?? rb.files['db'] ?? '';
        final collectionPath = p.normalize(p.join(d.path, collectionName));
        final collectionDir = Directory(collectionPath);
        if (collectionName.isEmpty || !p.isWithin(d.path, collectionPath)) {
          report.notes.add('rag (zvec): invalid collection path');
        } else if (!await collectionDir.exists()) {
          report.notes.add('rag (zvec): collection directory missing');
        } else {
          try {
            final embedModel =
                ragEmbedding ??
                (semantic is CosineSafetyNet ? semantic.model : null);
            if (embedModel == null) {
              report.notes.add('rag (zvec): embedding model unavailable');
            } else {
              final metadataFile = File(
                p.join(d.path, kBundledZvecMetadataFile),
              );
              if (!await metadataFile.exists()) {
                report.notes.add('rag (zvec): bundle metadata missing');
              } else {
                final metadata = jsonDecode(await metadataFile.readAsString());
                if (metadata is! Map<String, dynamic> ||
                    metadata['format_version'] != 1 ||
                    metadata['embedding_model_id'] != embedModel.id ||
                    metadata['embedding_dims'] != embedModel.dims) {
                  report.notes.add(
                    'rag (zvec): embedding model does not match bundle',
                  );
                } else {
                  cancellation?.throwIfCancelled();
                  ragService =
                      await (openRag ??
                          (path, embedding) => ZvecRagKnowledgeService.open(
                            collectionPath: path,
                            embeddingModel: embedding,
                          ))(collectionPath, embedModel);
                  cancellation?.throwIfCancelled();
                  report.ragOn = true;
                  report.ragRuntime = 'zvec';
                }
              }
            }
          } catch (e) {
            if (cancellation?.isCancelled == true) rethrow;
            report.notes.add('rag (zvec) failed to load: $e');
          }
        }
      }
    }
    cancellation?.throwIfCancelled();
  } catch (e) {
    if (cancellation?.isCancelled == true) {
      try {
        await llmEngine?.dispose();
      } catch (_) {}
      try {
        await ragService?.close();
      } catch (_) {}
      rethrow;
    }
    report.notes.add('models: ${e.runtimeType}');
  }
  return LoadedModels(
    semantic: semantic,
    report: report,
    llm: llmEngine,
    rag: ragService,
  );
}

/// For tests and logs: JSON of a report.
String reportJson(ModelReport r) => jsonEncode({
  'semantic': r.semanticOn,
  'safety': r.safetyKind,
  'llm': r.llmOn,
  'backend': r.llmBackend,
  'rag': r.ragOn,
  'rag_runtime': r.ragRuntime,
  'notes': r.notes,
});
