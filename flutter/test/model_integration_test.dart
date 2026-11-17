import 'dart:convert';


import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/bge_m3_embedding.dart';
import 'package:gaamtachi/models/onnx_runner.dart';
import 'package:gaamtachi/models/unigram_tokenizer.dart';

/// A tiny Unigram vocabulary: ids are positions. 0 <s>, 1 <pad>, 2 </s>, 3 <unk>.
String tokenizerJson() {
  final vocab = <List<Object>>[
    ['<s>', 0.0],
    ['<pad>', 0.0],
    ['</s>', 0.0],
    ['<unk>', 0.0],
    ['▁', -2.0], // 4
    ['▁hello', -3.0], // 5
    ['▁he', -4.0], // 6
    ['llo', -4.0], // 7
    ['▁my', -3.0], // 8
    ['▁friend', -3.5], // 9
    ['▁Lan', -5.0], // 10
    ['▁lives', -3.0], // 11
    ['▁in', -2.5], // 12
    ['▁Huế', -6.0], // 13
    ['▁person', -4.0], // 14
    ['▁name', -4.0], // 15
    ['▁place', -4.0], // 16
  ];
  return jsonEncode({
    'model': {'type': 'Unigram', 'unk_id': 3, 'vocab': vocab},
    'added_tokens': [
      {'id': 0, 'content': '<s>'},
      {'id': 2, 'content': '</s>'},
    ],
  });
}

class FakeRunner implements ModelRunner {
  FakeRunner(this.respond, {this.inputs = const ['input_ids', 'attention_mask']});
  final Map<String, ModelTensor> Function(Map<String, ModelTensor>) respond;
  final List<String> inputs;
  Map<String, ModelTensor>? last;
  bool closed = false;
  @override
  List<String> get inputNames => inputs;
  @override
  List<String> get outputNames => const ['out'];
  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> i) async {
    last = i;
    return respond(i);
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  group('UnigramTokenizer', () {
    final t = UnigramTokenizer.fromJson(tokenizerJson());
    test('takes the best-scoring cut', () {
      expect(t.encodeWord('hello'), [5]); // ▁hello beats ▁he + llo
      expect(t.encodeWord('friend'), [9]);
    });
    test('a sentence is its words, in order', () {
      expect(t.encode('my friend Lan lives in Huế'), [8, 9, 10, 11, 12, 13]);
    });
    test('an unknown character becomes one unknown token and the rest still cuts', () {
      expect(t.encodeWord('hello✓'), [5, 3]);
    });
    test('empty text gives nothing', () => expect(t.encode('   '), isEmpty));
    test('rejects a file that is not a Unigram tokenizer', () {
      expect(() => UnigramTokenizer.fromJson('{"model":{"type":"BPE"}}'), throwsFormatException);
    });
    test('finds special tokens by name', () {
      expect(t.specialId(['[CLS]', '<s>']), 0);
      expect(t.specialId(['nope']), isNull);
    });
  });

  group('Bge3Embedding', () {
    final tok = UnigramTokenizer.fromJson(tokenizerJson());

    test('puts <s> and </s> around the words and masks them all', () {
      final e = Bge3Embedding(runner: FakeRunner((_) => {}), tokenizer: tok, dims: 4);
      final p = e.prepare('hello my friend');
      expect(p.ids, [0, 5, 8, 9, 2]);
      expect(p.mask, [1, 1, 1, 1, 1]);
    });

    test('cuts long text to the limit, keeping both end tokens', () {
      final e = Bge3Embedding(runner: FakeRunner((_) => {}), tokenizer: tok, dims: 4, maxTokens: 5);
      final p = e.prepare('hello hello hello hello hello hello');
      expect(p.ids.length, 5);
      expect(p.ids.first, 0);
      expect(p.ids.last, 2);
    });

    test('uses the first token and scales it to length 1', () async {
      final r = FakeRunner((_) => {
            'last_hidden_state': ModelTensor.ofFloats([1, 2, 4], [3, 4, 0, 0, 9, 9, 9, 9])
          });
      final e = Bge3Embedding(runner: r, tokenizer: tok, dims: 4);
      final v = (await e.embed('hello'))!;
      expect(v, [0.6, 0.8, 0.0, 0.0]);
      expect(r.last!['input_ids']!.ints, isTrue);
    });

    test('prefers the exported sentence vector', () async {
      final r = FakeRunner((_) => {
            'sentence_embedding': ModelTensor.ofFloats([1, 2], [0, 5]),
            'last_hidden_state': ModelTensor.ofFloats([1, 1, 2], [1, 0]),
          });
      final e = Bge3Embedding(runner: r, tokenizer: tok, dims: 2);
      expect(await e.embed('hello'), [0.0, 1.0]);
    });

    test('no output, wrong size, or empty text: no vector', () async {
      expect(await Bge3Embedding(runner: FakeRunner((_) => {}), tokenizer: tok, dims: 4).embed('hello'), isNull);
      final small = FakeRunner((_) => {'last_hidden_state': ModelTensor.ofFloats([1, 1, 2], [1, 0])});
      expect(await Bge3Embedding(runner: small, tokenizer: tok, dims: 4).embed('hello'), isNull);
      expect(await Bge3Embedding(runner: FakeRunner((_) => {}), tokenizer: tok, dims: 4).embed('  '), isNull);
    });
  });
}
