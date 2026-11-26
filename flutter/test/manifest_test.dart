import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/bpe_tokenizer.dart';
import 'package:gaamtachi/models/model_loader.dart';
import 'package:gaamtachi/models/model_catalog.dart';
import 'package:gaamtachi/models/model_runner.dart';
import 'package:gaamtachi/models/safety_net_eval.dart';
import 'package:gaamtachi/services/embedding_model.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';
import 'package:gaamtachi/services/safety_router.dart';
import 'package:gaamtachi/services/semantic_safety_net.dart';

// Manifest infrastructure tests (loadModels group) and BPE tokenizer unit tests.
// Uses the 'always-help' mock kind so they don't depend on any real model files.

/// A tiny BPE vocabulary in the style of the Gemma one: "▁" marks a word start, and a character
/// that is not in the vocabulary falls back to its UTF-8 bytes.
String bpeJson({bool byteFallback = true}) {
  final vocab = <String, int>{
    '<pad>': 0,
    '<eos>': 1,
    '<bos>': 2,
    '<unk>': 3,
    '<mask>': 4,
    '▁': 5,
    'a': 6,
    'b': 7,
    'c': 8,
    'h': 9,
    'e': 10,
    'l': 11,
    'o': 12,
    'd': 13,
    'i': 14,
    'e!': 15,
    '▁h': 16,
    '▁he': 17,
    '▁hel': 18,
    'lo': 19,
    '▁hello': 20,
    'ab': 21,
    '▁ab': 22,
    '<0xC3>': 23,
    '<0xA9>': 24,
    ':': 25,
    'n': 26,
    'g': 27,
    's': 28,
  };
  return jsonEncode({
    'model': {
      'type': 'BPE',
      'byte_fallback': byteFallback,
      'unk_token': '<unk>',
      'vocab': vocab,
      // ranks: earlier = merged first; both string and pair forms appear in real files
      'merges': [
        '▁ h',
        ['▁h', 'e'],
        '▁he l',
        'l o',
        '▁hel lo',
        'a b',
        '▁ ab',
      ],
    },
    'added_tokens': [
      {'id': 0, 'content': '<pad>'},
      {'id': 1, 'content': '<eos>'},
      {'id': 2, 'content': '<bos>'},
      {'id': 3, 'content': '<unk>'},
      {'id': 4, 'content': '<mask>'},
    ],
  });
}

class FakeRunner implements ModelRunner {
  FakeRunner(this.respond);
  final Map<String, ModelTensor> Function(Map<String, ModelTensor>) respond;
  Map<String, ModelTensor>? last;
  int calls = 0;
  @override
  List<String> get inputNames => const [
    'input_ids',
    'attention_mask',
    'qtype_onehot',
  ];
  @override
  List<String> get outputNames => const ['token_logits', 'pooled_cls'];
  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> i) async {
    last = i;
    calls++;
    return respond(i);
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled manifest hash matches the loader pin', () async {
    final manifest = await rootBundle.loadString(kModelManifestAsset);
    expect(_hex(manifest), kManifestSha256);
  });

  group('BpeTokenizer', () {
    final t = BpeTokenizer.fromJson(bpeJson());
    test('cuts at every word start and merges by rank', () {
      expect(BpeTokenizer.pieces('hello ab'), ['▁hello', '▁ab']);
      expect(t.encode('hello'), [
        20,
      ]); // ▁ h e l l o -> ▁h, ▁he, ▁hel, lo, ▁hello
      expect(t.encode('ab'), [22]);
    });
    test('a leading space does not add a second word mark', () {
      expect(t.encode(' hello'), t.encode('hello'));
    });
    test('a character outside the vocabulary becomes its bytes', () {
      expect(t.encode('é'), [5, 23, 24]); // ▁ + <0xC3><0xA9>
    });
    test('without byte fallback it is the unknown token', () {
      expect(BpeTokenizer.fromJson(bpeJson(byteFallback: false)).encode('é'), [
        5,
        3,
      ]);
    });
    test('special ids and rejection of other files', () {
      expect(t.specialId(['<bos>']), 2);
      expect(t.specialId(['<nope>']), isNull);
      expect(
        () => BpeTokenizer.fromJson('{"model":{"type":"Unigram"}}'),
        throwsFormatException,
      );
    });
    test('empty text gives nothing', () => expect(t.encode(''), isEmpty));
  });

  group('swapping models and testing them', () {
    test(
      'evaluateNet counts right category, other category, missed and false alarms',
      () async {
        final r = await evaluateNet(
          _ScriptedNet({
            'x1': 'crisis', // right
            'x2': 'allergic', // help card, other category
            'n2': 'crisis', // false alarm
          }),
          positives: {
            'crisis': ['x1', 'x2', 'x3'],
          },
          negatives: ['n1', 'n2'],
        );
        final c = r.categories['crisis']!;
        expect((c.total, c.right, c.otherCategory, c.missed), (3, 1, 1, 1));
        expect(c.recall, closeTo(2 / 3, 1e-9));
        expect(r.falseAlarms, 1);
        expect(r.falseAlarmRate, 0.5);
        expect(r.toText(), contains('missed: x3'));
        expect(r.toText(), contains('alarm: n2'));
      },
    );

    test('the shipped examples can be run through any net', () async {
      final pos =
          (jsonDecode(File('examples/safety_examples.json').readAsStringSync())
                  as Map<String, dynamic>)
              .map((k, v) => MapEntry(k, List<String>.from(v as List)));
      final neg = List<String>.from(
        jsonDecode(File('examples/safety_negatives.json').readAsStringSync())
            as List,
      );
      final r = await evaluateNet(
        const NoSemanticSafetyNet(),
        positives: pos,
        negatives: neg,
      );
      expect(r.falseAlarms, 0);
      expect(r.categories['crisis']!.missed, pos['crisis']!.length);
    });
  });

  group('loadModels with a manifest', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('manifest_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<String> put(String name, String content) async {
      File('${dir.path}/$name').writeAsStringSync(content);
      return _hex(content);
    }

    Future<String> manifest(
      Map<String, Object?> parts,
      Map<String, String> sha,
    ) async {
      final text = jsonEncode({...parts, 'sha256': sha});
      File('${dir.path}/manifest.json').writeAsStringSync(text);
      return _hex(text);
    }

    Future<ModelRunner> fake(File f, ModelSpec s) async =>
        FakeRunner((_) => {});

    /// Sets up a simple 'always-help' safety_net spec with a dummy model file.
    Future<Map<String, Object?>> alwaysHelpFiles(
      Map<String, String> sha, {
      String model = 'weights',
    }) async {
      sha['model.bin'] = await put('model.bin', model);
      return {
        'safety_net': {
          'kind': 'always-help',
          'runtime': 'gguf',
          'files': {'model': 'model.bin'},
        },
      };
    }

    final alwaysHelpBuilders = <String, SafetyNetBuilder>{
      'always-help': (c) async {
        final f = await c.file('model');
        if (f == null) return null;
        return _ScriptedNet({'x': 'crisis'});
      },
    };

    test('no manifest: both off, nothing thrown', () async {
      final m = await loadModels(
        dir: dir,
        manifestSha256: 'ab' * 32,
        openRunner: fake,
      );
      expect(m.report.semanticOn, isFalse);
      expect(m.semantic.look(['x']), completion(isA<SafetyResult>()));
    });

    test(
      'a manifest whose hash is not the one in the app loads nothing',
      () async {
        final sha = <String, String>{};
        await manifest(await alwaysHelpFiles(sha), sha);
        final m = await loadModels(
          dir: dir,
          manifestSha256: 'ab' * 32,
          openRunner: fake,
          safetyBuilders: alwaysHelpBuilders,
        );
        expect(m.report.semanticOn, isFalse);
        expect(m.report.notes.join(' '), contains('hash does not match'));
        final none = await loadModels(
          dir: dir,
          manifestSha256: null,
          openRunner: fake,
        );
        expect(none.report.notes.join(' '), contains('no manifest hash'));
      },
    );

    test('a known kind loads from a verified manifest', () async {
      final sha = <String, String>{};
      final h = await manifest(await alwaysHelpFiles(sha), sha);
      final m = await loadModels(
        dir: dir,
        manifestSha256: h,
        openRunner: fake,
        safetyBuilders: alwaysHelpBuilders,
      );
      expect(m.report.semanticOn, isTrue);
      expect(m.report.safetyKind, 'always-help');
    });

    test('a model file that was swapped is not loaded', () async {
      final sha = <String, String>{};
      final parts = await alwaysHelpFiles(sha);
      final h = await manifest(parts, sha);
      File('${dir.path}/model.bin').writeAsStringSync('a different file');
      final m = await loadModels(
        dir: dir,
        manifestSha256: h,
        openRunner: fake,
        safetyBuilders: alwaysHelpBuilders,
      );
      expect(m.report.semanticOn, isFalse);
      expect(
        m.report.notes.join(' '),
        contains('model.bin: hash does not match'),
      );
    });

    test('a file the manifest does not list is not loaded', () async {
      final sha = <String, String>{};
      final parts = await alwaysHelpFiles(sha);
      sha.remove('model.bin');
      final h = await manifest(parts, sha);
      final m = await loadModels(
        dir: dir,
        manifestSha256: h,
        openRunner: fake,
        safetyBuilders: alwaysHelpBuilders,
      );
      expect(m.report.semanticOn, isFalse);
      expect(m.report.notes.join(' '), contains('not listed'));
    });

    test(
      'changing "kind" in the manifest changes the model: an unknown kind stays off',
      () async {
        final sha = <String, String>{};
        final parts = await alwaysHelpFiles(sha);
        (parts['safety_net'] as Map<String, Object?>)['kind'] = 'something-new';
        final h = await manifest(parts, sha);
        final m = await loadModels(
          dir: dir,
          manifestSha256: h,
          openRunner: fake,
          safetyBuilders: alwaysHelpBuilders,
        );
        expect(m.report.semanticOn, isFalse);
        expect(m.report.notes.join(' '), contains('unknown'));
      },
    );

    test('a new kind is one builder away', () async {
      final sha = <String, String>{};
      final parts = await alwaysHelpFiles(sha);
      (parts['safety_net'] as Map<String, Object?>)['kind'] = 'always-help';
      final h = await manifest(parts, sha);
      final m = await loadModels(
        dir: dir,
        manifestSha256: h,
        openRunner: fake,
        safetyBuilders: {
          'always-help': (c) async => _ScriptedNet({'x': 'crisis'}),
        },
      );
      expect(m.report.semanticOn, isTrue);
    });

    test(
      'a verified embedding model opens the bundled Zvec directory',
      () async {
        const modelContent = 'embeddinggemma weights';
        const modelName = 'embeddinggemma-2-UD-Q4_K_XL.gguf';
        await put(modelName, modelContent);
        final collectionDir = Directory('${dir.path}/knowledge_corpus.zvec')
          ..createSync();
        File(
          '${collectionDir.path}/manifest.3',
        ).writeAsStringSync('zvec collection');
        final sha = {modelName: _hex(modelContent)};
        final h = await manifest({
          'embedding': {
            'kind': 'embeddinggemma2',
            'runtime': 'gguf',
            'files': {'model': modelName},
            'config': {
              'model_id': 'google/embeddinggemma-2',
              'dims': 768,
            },
          },
          'rag': {
            'kind': 'zvec',
            'runtime': 'zvec',
            'files': {'collection': 'knowledge_corpus.zvec'},
          },
        }, sha);
        String? openedModelId;
        String? openedCollection;
        var ragOpenCount = 0;
        Future<EmbeddingModel> openEmbedding(
          File file, {
          required String modelId,
          required int dims,
        }) async {
          openedModelId = modelId;
          expect(file.path, endsWith(modelName));
          expect(dims, 768);
          return const _TestEmbeddingModel();
        }

        Future<RagKnowledgeService> openRag(
          String collectionPath,
          EmbeddingModel embeddingModel,
        ) async {
          ragOpenCount++;
          openedCollection = collectionPath;
          expect(embeddingModel.id, 'google/embeddinggemma-2');
          return _TestRagKnowledgeService();
        }

        final unmarked = await loadModels(
          dir: dir,
          manifestSha256: h,
          openEmbedding: openEmbedding,
          openRag: openRag,
        );
        expect(unmarked.report.ragOn, isFalse);
        expect(
          unmarked.report.notes.join(' '),
          contains('bundle metadata missing'),
        );

        final metadataFile = File('${dir.path}/$kBundledZvecMetadataFile');
        await metadataFile.writeAsString(
          jsonEncode({
            'format_version': 1,
            'embedding_model_id': 'other/model',
            'embedding_dims': 768,
          }),
        );
        final mismatched = await loadModels(
          dir: dir,
          manifestSha256: h,
          openEmbedding: openEmbedding,
          openRag: openRag,
        );
        expect(mismatched.report.ragOn, isFalse);
        expect(
          mismatched.report.notes.join(' '),
          contains('does not match bundle'),
        );

        await metadataFile.writeAsString(
          jsonEncode({
            'format_version': 1,
            'embedding_model_id': 'google/embeddinggemma-2',
            'embedding_dims': 768,
          }),
        );
        final m = await loadModels(
          dir: dir,
          manifestSha256: h,
          openEmbedding: openEmbedding,
          openRag: openRag,
        );

        expect(openedModelId, 'google/embeddinggemma-2');
        expect(openedCollection, collectionDir.path);
        expect(ragOpenCount, 1);
        expect(m.report.ragOn, isTrue);
        expect(m.rag, isA<_TestRagKnowledgeService>());
      },
    );
  });
}

String _hex(String content) {
  final h = Sha256().toSync().hashSync(utf8.encode(content));
  return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// A net that answers from a table: text -> category.
class _ScriptedNet implements SemanticSafetyNet {
  _ScriptedNet(this.table);
  final Map<String, String> table;
  @override
  Future<SafetyResult> look(List<String> candidates) async {
    for (final c in candidates) {
      final cat = table[c];
      if (cat != null) {
        return SafetyResult(
          SafetyLevel.helpCard,
          category: cat,
          ruleId: 'test:$cat',
        );
      }
    }
    return SafetyResult.none;
  }
}

class _TestEmbeddingModel implements EmbeddingModel {
  const _TestEmbeddingModel();
  @override
  String get id => 'google/embeddinggemma-2';
  @override
  int get dims => 768;
  @override
  Future<List<double>?> embed(String text) async => List<double>.filled(768, 0);
}

class _TestRagKnowledgeService implements RagKnowledgeService {
  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async => const [];

  @override
  Future<void> close() async {}
}
