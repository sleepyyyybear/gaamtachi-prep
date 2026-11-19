import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/bpe_tokenizer.dart';
import 'package:gaamtachi/models/laya_classifier.dart';
import 'package:gaamtachi/models/laya_safety_net.dart';
import 'package:gaamtachi/models/model_loader.dart';
import 'package:gaamtachi/models/onnx_runner.dart';
import 'package:gaamtachi/models/safety_net_eval.dart';
import 'package:gaamtachi/services/safety_router.dart';
import 'package:gaamtachi/services/semantic_safety_net.dart';

/// A tiny BPE vocabulary in the style of the Gemma one: "▁" marks a word start, and a character
/// that is not in the vocabulary falls back to its UTF-8 bytes.
String bpeJson({bool byteFallback = true}) {
  final vocab = <String, int>{
    '<pad>': 0, '<eos>': 1, '<bos>': 2, '<unk>': 3, '<mask>': 4,
    '▁': 5, 'a': 6, 'b': 7, 'c': 8, 'h': 9, 'e': 10, 'l': 11, 'o': 12, 'd': 13, 'i': 14, 'e!': 15,
    '▁h': 16, '▁he': 17, '▁hel': 18, 'lo': 19, '▁hello': 20, 'ab': 21, '▁ab': 22,
    '<0xC3>': 23, '<0xA9>': 24, ':': 25, 'n': 26, 'g': 27, 's': 28,
  };
  return jsonEncode({
    'model': {
      'type': 'BPE',
      'byte_fallback': byteFallback,
      'unk_token': '<unk>',
      'vocab': vocab,
      // ranks: earlier = merged first; both string and pair forms appear in real files
      'merges': ['▁ h', ['▁h', 'e'], '▁he l', 'l o', '▁hel lo', 'a b', '▁ ab'],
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
  List<String> get inputNames => const ['input_ids', 'attention_mask', 'qtype_onehot'];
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

LayaSafetyConfig config({Map<String, double>? thresholds}) => LayaSafetyConfig.tryParse(jsonEncode({
      'model': 'laya-test',
      'window': 64,
      'instructions': 'Which?',
      'none': {'label': 'none', 'description': 'nothing'},
      'situations': {'crisis': 'c', 'allergic': 'a'},
      'thresholds': thresholds ?? {'crisis': 0.6, 'allergic': 0.6},
      'temperature': {'default': 1.0, 'by_options': {}},
    }))!;

/// A fake model that "reads" the text: option 1 (crisis) if the text has the id of "c", and so on.
/// The text goes through the same tokenizer, so this checks the real input building.
FakeRunner modelPicking(Map<int, int> triggerTokenToOption, {int options = 3}) => FakeRunner((i) {
      final ids = i['input_ids']!.data.map((e) => e.toInt()).toList();
      final logits = List<double>.filled(ids.length, 0);
      var picked = 0; // option 0 = none
      // marker positions are the <mask> ids (4), in order
      final markers = [for (var k = 0; k < ids.length; k++) if (ids[k] == 4) k];
      // the text is what follows the second <eos> (id 1)
      final firstSep = ids.indexOf(1);
      final afterOptions = ids.indexOf(1, firstSep + 1);
      for (var k = afterOptions + 1; k < ids.length; k++) {
        final o = triggerTokenToOption[ids[k]];
        if (o != null) picked = o;
      }
      for (var m = 0; m < markers.length && m < options; m++) {
        logits[markers[m]] = m == picked ? 6.0 : 0.0;
      }
      return {'token_logits': ModelTensor.ofFloats([1, ids.length], logits)};
    });

void main() {
  group('BpeTokenizer', () {
    final t = BpeTokenizer.fromJson(bpeJson());
    test('cuts at every word start and merges by rank', () {
      expect(BpeTokenizer.pieces('hello ab'), ['▁hello', '▁ab']);
      expect(t.encode('hello'), [20]); // ▁ h e l l o -> ▁h, ▁he, ▁hel, lo, ▁hello
      expect(t.encode('ab'), [22]);
    });
    test('a leading space does not add a second word mark', () {
      expect(t.encode(' hello'), t.encode('hello'));
    });
    test('a character outside the vocabulary becomes its bytes', () {
      expect(t.encode('é'), [5, 23, 24]); // ▁ + <0xC3><0xA9>
    });
    test('without byte fallback it is the unknown token', () {
      expect(BpeTokenizer.fromJson(bpeJson(byteFallback: false)).encode('é'), [5, 3]);
    });
    test('special ids and rejection of other files', () {
      expect(t.specialId(['<bos>']), 2);
      expect(t.specialId(['<nope>']), isNull);
      expect(() => BpeTokenizer.fromJson('{"model":{"type":"Unigram"}}'), throwsFormatException);
    });
    test('empty text gives nothing', () => expect(t.encode(''), isEmpty));
  });

  group('LayaClassifier', () {
    final tok = BpeTokenizer.fromJson(bpeJson());
    LayaClassifier make(ModelRunner r, {int window = 64, int head = 256}) =>
        LayaClassifier(runner: r, tokenizer: tok, window: window, headMaxLen: head);

    test('the sequence is [CLS] question [SEP] [MASK] option ... [SEP] text [SEP], markers at each [MASK]', () {
      final c = make(FakeRunner((_) => {}));
      final s = c.build('hello', 'ab', ['ab', 'hello'])!;
      expect(s.ids.first, 2);
      expect(s.ids.last, 1);
      expect(s.markers.length, 2);
      for (final m in s.markers) {
        expect(s.ids[m], 4);
      }
      expect(s.ids.where((i) => i == 1).length, 3); // after the question, after the options, at the end
      expect(s.ids.sublist(s.ids.length - 2), [20, 1]); // the text, then the last [SEP]
    });

    test('a mask word typed by the person is blanked, never a marker', () {
      final c = make(FakeRunner((_) => {}));
      final s = c.build('a <mask> b', 'q', ['x', 'y'])!;
      expect(s.ids.where((i) => i == 4).length, 2);
    });

    test('text is cut to fit the window, the last [SEP] stays', () {
      final c = make(FakeRunner((_) => {}), window: 20);
      final s = c.build('hello ' * 50, 'q', ['x', 'y'])!;
      expect(s.ids.length, lessThanOrEqualTo(20));
      expect(s.ids.last, 1);
      expect(s.markers, hasLength(2));
      expect(s.markers.every((m) => s.ids[m] == 4), isTrue);
      final afterOptions = s.ids.indexOf(1, s.ids.indexOf(1) + 1);
      expect(s.ids.sublist(afterOptions + 1, s.ids.length - 1), contains(20));
    });

    test('long questions and options retain the message and all option markers', () {
      final c = make(FakeRunner((_) => {}), window: 64);
      final s = c.build('hello ' * 50, 'Which? ' * 50, ['hello ' * 20, 'hello ' * 20])!;
      expect(s.ids.length, lessThanOrEqualTo(64));
      expect(s.ids.last, 1);
      expect(s.markers, hasLength(2));
      expect(s.markers.every((m) => s.ids[m] == 4), isTrue);
      final afterOptions = s.ids.indexOf(1, s.ids.indexOf(1) + 1);
      expect(s.ids.sublist(afterOptions + 1, s.ids.length - 1), contains(20));
    });

    test('options that cannot fit are refused', () {
      final c = make(FakeRunner((_) => {}), window: 8);
      expect(c.build('hello', 'a long long question', ['x', 'y', 'z']), isNull);
    });

    test('padding: the graph gets the full window, int32 ids, mask zero on padding', () async {
      final r = FakeRunner((i) => {'token_logits': ModelTensor.ofFloats([1, 64], List<double>.filled(64, 0))});
      await make(r).choose('hello', 'q', ['x', 'y']);
      final ids = r.last!['input_ids']!;
      expect(ids.shape, [1, 64]);
      expect(ids.int32, isTrue);
      final mask = r.last!['attention_mask']!.data;
      expect(mask.first, 1);
      expect(mask.last, 0);
      expect(r.last!['qtype_onehot']!.data, [1, 0, 0]);
    });

    test('probabilities: softmax after the temperature; buckets by option count', () {
      final c = LayaClassifier(
          runner: FakeRunner((_) => {}),
          tokenizer: tok,
          temperatures: const LayaTemperatures(choice: 2.0, byOptions: {'choice:3-5': 1.0}));
      final p = c.probabilities([0, 0, 0]);
      expect(p.every((x) => (x - 1 / 3).abs() < 1e-9), isTrue);
      final hot = c.probabilities([4, 0, 0]); // bucket 3-5, T = 1
      final cold = LayaClassifier(
              runner: FakeRunner((_) => {}), tokenizer: tok, temperatures: const LayaTemperatures(choice: 4.0))
          .probabilities([4, 0, 0]);
      expect(hot.first, greaterThan(cold.first)); // a higher temperature flattens
      expect(hot.reduce((a, b) => a + b), closeTo(1, 1e-9));
      expect(LayaTemperatures.bucket(2), 'choice:2');
      expect(LayaTemperatures.bucket(6), 'choice:6-10');
      expect(LayaTemperatures.bucket(11), 'choice:11+');
    });

    test('no usable output, empty text, one option: null', () async {
      expect(await make(FakeRunner((_) => {})).choose('hello', 'q', ['x', 'y']), isNull);
      expect(await make(FakeRunner((_) => {})).choose('  ', 'q', ['x', 'y']), isNull);
      expect(await make(FakeRunner((_) => {})).choose('hello', 'q', ['x']), isNull);
      final nan = FakeRunner((i) => {'token_logits': ModelTensor.ofFloats([1, 64], List<double>.filled(64, double.nan))});
      expect(await make(nan).choose('hello', 'q', ['x', 'y']), isNull);
    });
  });

  group('LayaSafetyConfig', () {
    test('parses, keeps the order, and builds the option texts', () {
      final c = config();
      expect(c.labels, ['none', 'crisis', 'allergic']);
      expect(c.options.first, 'none: nothing');
      expect(c.options[1], 'crisis: c');
    });
    test('rejects a missing threshold, a clash with the none label, and junk', () {
      expect(LayaSafetyConfig.tryParse('not json'), isNull);
      expect(
          LayaSafetyConfig.tryParse(jsonEncode({
            'model': 'm', 'instructions': 'q', 'none': {'label': 'none', 'description': 'n'},
            'situations': {'crisis': 'c'}, 'thresholds': {},
          })),
          isNull);
      expect(
          LayaSafetyConfig.tryParse(jsonEncode({
            'model': 'm', 'instructions': 'q', 'none': {'label': 'crisis', 'description': 'n'},
            'situations': {'crisis': 'c'}, 'thresholds': {'crisis': 0.5},
          })),
          isNull);
    });
    test('the shipped example file is valid and has all five categories', () {
      final c = LayaSafetyConfig.tryParse(File('examples/laya_safety.json').readAsStringSync())!;
      expect(c.situations.keys.toSet(), {'crisis', 'coercion', 'allergic', 'symptoms', 'exposure'});
      expect(c.options.length, 6);
    });
  });

  group('LayaSafetyNet', () {
    final tok = BpeTokenizer.fromJson(bpeJson());
    // token 6 = "a", 7 = "b": a text with "b" is read as option 1 (crisis), "c" (8) as option 2
    LayaSafetyNet net(ModelRunner r, {Map<String, double>? thresholds, Duration? timeout}) => LayaSafetyNet(
        classifier: LayaClassifier(runner: r, tokenizer: tok, window: 64),
        config: config(thresholds: thresholds),
        timeout: timeout ?? const Duration(seconds: 3));

    test('opens the help card on the category the model picks, with a laya rule id', () async {
      final r = await net(modelPicking({7: 1})).look(['b']);
      expect(r.level, SafetyLevel.helpCard);
      expect(r.category, 'crisis');
      expect(r.ruleId, 'laya:crisis');
    });

    test('"none" and small probabilities never open it', () async {
      expect((await net(modelPicking({})).look(['a'])).level, SafetyLevel.none);
      expect((await net(modelPicking({7: 1}), thresholds: {'crisis': 0.999999, 'allergic': 0.6}).look(['b'])).level,
          SafetyLevel.none);
    });

    test('a voice alternative can carry the hit', () async {
      final r = await net(modelPicking({8: 2})).look(['a', 'c']);
      expect(r.category, 'allergic');
    });

    test('a crashing or slow model means no opinion', () async {
      final boom = FakeRunner((_) => throw Exception('model crashed'));
      expect((await net(boom).look(['b'])).level, SafetyLevel.none);
      final slow = _Slow();
      expect((await net(slow, timeout: const Duration(milliseconds: 50)).look(['b'])).level, SafetyLevel.none);
    });
  });

  group('swapping models and testing them', () {
    test('evaluateNet counts right category, other category, missed and false alarms', () async {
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
    });

    test('the shipped examples can be run through any net', () async {
      final pos = (jsonDecode(File('examples/safety_examples.json').readAsStringSync()) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, List<String>.from(v as List)));
      final neg = List<String>.from(jsonDecode(File('examples/safety_negatives.json').readAsStringSync()) as List);
      final r = await evaluateNet(const NoSemanticSafetyNet(), positives: pos, negatives: neg);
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

    Future<String> manifest(Map<String, Object?> parts, Map<String, String> sha) async {
      final text = jsonEncode({...parts, 'sha256': sha});
      File('${dir.path}/manifest.json').writeAsStringSync(text);
      return _hex(text);
    }

    Future<ModelRunner> fake(File f, ModelSpec s) async => FakeRunner((_) => {});

    Future<Map<String, Object?>> layaFiles(Map<String, String> sha, {String model = 'weights'}) async {
      sha['laya.tflite'] = await put('laya.tflite', model);
      sha['laya_tok.json'] = await put('laya_tok.json', bpeJson());
      sha['laya_safety.json'] = await put('laya_safety.json', File('examples/laya_safety.json').readAsStringSync());
      return {
        'safety_net': {
          'kind': 'laya',
          'runtime': 'tflite',
          'files': {'model': 'laya.tflite', 'tokenizer': 'laya_tok.json', 'config': 'laya_safety.json'},
          'output_shapes': {'token_logits': [1, 256], 'pooled_cls': [1, 768]},
        }
      };
    }

    test('no manifest: both off, nothing thrown', () async {
      final m = await loadModels(dir: dir, manifestSha256: 'ab' * 32, openRunner: fake);
      expect(m.report.semanticOn, isFalse);
      expect(m.semantic.look(['x']), completion(isA<SafetyResult>()));
    });

    test('a manifest whose hash is not the one in the app loads nothing', () async {
      final sha = <String, String>{};
      await manifest(await layaFiles(sha), sha);
      final m = await loadModels(dir: dir, manifestSha256: 'ab' * 32, openRunner: fake);
      expect(m.report.semanticOn, isFalse);
      expect(m.report.notes.join(' '), contains('hash does not match'));
      final none = await loadModels(dir: dir, manifestSha256: null, openRunner: fake);
      expect(none.report.notes.join(' '), contains('no manifest hash'));
    });

    test('Laya loads from a verified manifest', () async {
      final sha = <String, String>{};
      final h = await manifest(await layaFiles(sha), sha);
      final m = await loadModels(dir: dir, manifestSha256: h, openRunner: fake);
      expect(m.report.semanticOn, isTrue);
      expect(m.report.safetyKind, 'laya');
      expect(m.semantic, isA<LayaSafetyNet>());
    });

    test('a model file that was swapped is not loaded', () async {
      final sha = <String, String>{};
      final parts = await layaFiles(sha);
      final h = await manifest(parts, sha);
      File('${dir.path}/laya.tflite').writeAsStringSync('a different file');
      final m = await loadModels(dir: dir, manifestSha256: h, openRunner: fake);
      expect(m.report.semanticOn, isFalse);
      expect(m.report.notes.join(' '), contains('laya.tflite: hash does not match'));
    });

    test('a file the manifest does not list is not loaded', () async {
      final sha = <String, String>{};
      final parts = await layaFiles(sha);
      sha.remove('laya_tok.json');
      final h = await manifest(parts, sha);
      final m = await loadModels(dir: dir, manifestSha256: h, openRunner: fake);
      expect(m.report.semanticOn, isFalse);
      expect(m.report.notes.join(' '), contains('not listed'));
    });

    test('changing "kind" in the manifest changes the model: an unknown kind stays off', () async {
      final sha = <String, String>{};
      final parts = await layaFiles(sha);
      (parts['safety_net'] as Map<String, Object?>)['kind'] = 'something-new';
      final h = await manifest(parts, sha);
      final m = await loadModels(dir: dir, manifestSha256: h, openRunner: fake);
      expect(m.report.semanticOn, isFalse);
      expect(m.report.notes.join(' '), contains('unknown'));
    });

    test('a new kind is one builder away', () async {
      final sha = <String, String>{};
      final parts = await layaFiles(sha);
      (parts['safety_net'] as Map<String, Object?>)['kind'] = 'always-help';
      final h = await manifest(parts, sha);
      final m = await loadModels(
        dir: dir,
        manifestSha256: h,
        openRunner: fake,
        safetyBuilders: {'always-help': (c) async => _ScriptedNet({'x': 'crisis'})},
      );
      expect(m.report.semanticOn, isTrue);
    });

    test('a broken config or tokenizer leaves it off without throwing', () async {
      final sha = <String, String>{};
      final parts = await layaFiles(sha);
      sha['laya_safety.json'] = await put('laya_safety.json', 'not json');
      final h = await manifest(parts, sha);
      final m = await loadModels(dir: dir, manifestSha256: h, openRunner: fake);
      expect(m.report.semanticOn, isFalse);
    });
  });
}

String _hex(String content) {
  final h = Sha256().toSync().hashSync(utf8.encode(content));
  return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class _Slow extends FakeRunner {
  _Slow() : super((_) => {});
  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> i) async {
    await Future<void>.delayed(const Duration(seconds: 2));
    return {};
  }
}

/// A net that answers from a table: text -> category.
class _ScriptedNet implements SemanticSafetyNet {
  _ScriptedNet(this.table);
  final Map<String, String> table;
  @override
  Future<SafetyResult> look(List<String> candidates) async {
    for (final c in candidates) {
      final cat = table[c];
      if (cat != null) return SafetyResult(SafetyLevel.helpCard, category: cat, ruleId: 'test:$cat');
    }
    return SafetyResult.none;
  }
}
