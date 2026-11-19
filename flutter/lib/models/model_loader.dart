import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/semantic_safety_net.dart';
import 'bpe_tokenizer.dart';
import 'laya_classifier.dart';
import 'laya_safety_net.dart';
import 'onnx_runner.dart';
import 'ort_model_runner.dart';
import 'qwen3_model2vec_embedding.dart';
import 'qwen3_model2vec_tokenizer.dart';
import 'tflite_model_runner.dart';

/// Which models the app uses is decided by ONE file, `<app support>/models/manifest.json`:
///
/// ```json
/// {
///   "safety_net": {"kind": "laya", "runtime": "tflite",
///                  "files": {"model": "laya_ml_s256_wfp16.tflite", "tokenizer": "laya_tokenizer.json",
///                            "config": "laya_safety.json"},
///                  "output_shapes": {"token_logits": [1, 256], "pooled_cls": [1, 768]}},
///   "sha256": {"laya_ml_s256_wfp16.tflite": "...", "...": "..."}
/// }
/// ```
/// To try another model: put its files next to the manifest and change `kind` (or the files).
/// Kinds today: safety net `laya` and `cosine` (Qwen3 Model2Vec embeddings).
/// Either part can be left out: it simply stays off.
///
/// Trust: the app has ONE hash written in it, [kManifestSha256], for the manifest. The manifest
/// lists the hash of every other file, and each is checked before it is loaded, so a swapped
/// model file cannot quietly switch the safety check off. Changing a model therefore means
/// shipping a new manifest hash with the app (or, for a download, a signed manifest: not built).
const String kManifestFile = 'manifest.json';

/// SHA-256 of the released manifest. Null: nothing is loaded. Fill in with the hash that
/// `tool/export_models.py` prints.
const String? kManifestSha256 = null;

class ModelSpec {
  const ModelSpec({required this.kind, required this.runtime, required this.files, this.outputShapes = const {}});
  final String kind;
  final String runtime; // onnx | tflite
  final Map<String, String> files; // role -> file name
  final Map<String, List<int>> outputShapes;

  static ModelSpec? tryParse(Object? j) {
    try {
      final m = j as Map<String, dynamic>;
      return ModelSpec(
        kind: m['kind'] as String,
        runtime: m['runtime'] as String,
        files: (m['files'] as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String)),
        outputShapes: ((m['output_shapes'] as Map<String, dynamic>?) ?? const {})
            .map((k, v) => MapEntry(k, [for (final x in v as List) (x as num).toInt()])),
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
}

class LoadedModels {
  const LoadedModels({required this.semantic, required this.report});
  final SemanticSafetyNet semantic;
  final ModelReport report;
}

typedef RunnerFactory = Future<ModelRunner> Function(File file, ModelSpec spec);

/// Everything a builder needs: verified files by role, and a way to open a runner.
class ModelBuild {
  ModelBuild(this.spec, this._verified, this._open, this.report);
  final ModelSpec spec;
  final Future<File?> Function(String role) _verified;
  final RunnerFactory _open;
  final ModelReport report;

  Future<File?> file(String role) => _verified(role);
  Future<ModelRunner> runner(File f) => _open(f, spec);
}

typedef SafetyNetBuilder = Future<SemanticSafetyNet?> Function(ModelBuild c);

/// The model kinds the app knows. To support another model, add a builder here: that is the
/// whole change (plus its files and a manifest entry).
final Map<String, SafetyNetBuilder> kSafetyNetBuilders = {
  'laya': _buildLaya,
  'cosine': _buildCosine,
};

Future<SemanticSafetyNet?> _buildLaya(ModelBuild c) async {
  final model = await c.file('model');
  final tok = await c.file('tokenizer');
  final cfgFile = await c.file('config');
  if (model == null || tok == null || cfgFile == null) return null;
  final cfg = LayaSafetyConfig.tryParse(await cfgFile.readAsString());
  if (cfg == null) {
    c.report.notes.add('laya config: not usable');
    return null;
  }
  final tokenizer = BpeTokenizer.fromJson(await tok.readAsString());
  final classifier = LayaClassifier(
    runner: await c.runner(model),
    tokenizer: tokenizer,
    window: cfg.window,
    tokens: LayaTokens(
      cls: tokenizer.specialId(['<bos>', '[CLS]']) ?? 2,
      sep: tokenizer.specialId(['<eos>', '[SEP]']) ?? 1,
      pad: tokenizer.specialId(['<pad>', '[PAD]']) ?? 0,
      mask: tokenizer.specialId(['<mask>', '[MASK]']) ?? 4,
    ),
    temperatures: cfg.temperatures,
  );
  return LayaSafetyNet(classifier: classifier, config: cfg);
}

Future<SemanticSafetyNet?> _buildCosine(ModelBuild c) async {
  final model = await c.file('model');
  final tok = await c.file('tokenizer');
  final vec = await c.file('vectors');
  if (model == null || tok == null || vec == null) return null;
  final refs = ReferenceVectors.tryParse(await vec.readAsString());
  if (refs == null) {
    c.report.notes.add('reference vectors: not usable');
    return null;
  }
  if (refs.model != Qwen3Model2VecEmbedding.modelId ||
      refs.dims != Qwen3Model2VecEmbedding.embeddingDimensions) {
    c.report.notes.add('reference vectors were made with a different model: off');
    return null;
  }
  final embedding = Qwen3Model2VecEmbedding(
    runner: await c.runner(model),
    tokenizer: Qwen3Model2VecTokenizer.fromJson(await tok.readAsString()),
  );
  final net = CosineSafetyNet(model: embedding, reference: refs);
  if (!net.compatible) {
    c.report.notes.add('reference vectors were made with a different model: off');
    return null;
  }
  return net;
}

Future<Directory> modelDirectory() async => Directory(p.join((await getApplicationSupportDirectory()).path, 'models'));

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
  final hex = (await sink.hash()).bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  try {
    await marker.writeAsString('$hex\n$key');
  } catch (_) {}
  return hex;
}

Future<ModelRunner> _defaultRunner(File f, ModelSpec spec) {
  switch (spec.runtime) {
    case 'onnx':
      return OrtModelRunner.open(f);
    case 'tflite':
      return TfliteModelRunner.open(f, outputShapes: spec.outputShapes);
  }
  throw UnsupportedError('unknown runtime ${spec.runtime}');
}

/// Loads whatever the manifest names and is valid; everything else stays off. Never throws.
/// Safe to call after the app has started: the checks simply start working once it returns.
Future<LoadedModels> loadModels({
  Directory? dir,
  String? manifestSha256 = kManifestSha256,
  RunnerFactory openRunner = _defaultRunner,
  Map<String, SafetyNetBuilder>? safetyBuilders,
}) async {
  final report = ModelReport();
  SemanticSafetyNet semantic = const NoSemanticSafetyNet();
  try {
    final d = dir ?? await modelDirectory();
    final mf = File(p.join(d.path, kManifestFile));
    if (!await mf.exists()) {
      report.notes.add('$kManifestFile: missing');
      return LoadedModels(semantic: semantic, report: report);
    }
    if (manifestSha256 == null) {
      report.notes.add('no manifest hash on record, nothing loaded');
      return LoadedModels(semantic: semantic, report: report);
    }
    if (await fileSha256(mf) != manifestSha256.toLowerCase()) {
      report.notes.add('$kManifestFile: hash does not match, nothing loaded');
      return LoadedModels(semantic: semantic, report: report);
    }
    final m = jsonDecode(await mf.readAsString()) as Map<String, dynamic>;
    final pins = ((m['sha256'] as Map<String, dynamic>?) ?? const {}).map((k, v) => MapEntry(k, '$v'.toLowerCase()));

    Future<File?> verify(String name) async {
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
        );

    final sb = ModelSpec.tryParse(m['safety_net']);
    if (sb != null) {
      report.safetyKind = sb.kind;
      final build = (safetyBuilders ?? kSafetyNetBuilders)[sb.kind];
      if (build == null) {
        report.notes.add('safety net kind "${sb.kind}": unknown');
      } else {
        try {
          final net = await build(ctx(sb));
          if (net != null) {
            semantic = net;
            report.semanticOn = true;
          }
        } catch (e) {
          report.notes.add('safety net (${sb.kind}) failed to load: ${e.runtimeType}');
        }
      }
    }
  } catch (e) {
    report.notes.add('models: ${e.runtimeType}');
  }
  return LoadedModels(semantic: semantic, report: report);
}

/// For tests and logs: JSON of a report.
String reportJson(ModelReport r) =>
    jsonEncode({'semantic': r.semanticOn, 'safety': r.safetyKind, 'notes': r.notes});
