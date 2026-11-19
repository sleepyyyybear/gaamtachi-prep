import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/model_loader.dart';
import 'package:gaamtachi/models/onnx_runner.dart';
import 'package:gaamtachi/models/qwen3_model2vec_embedding.dart';
import 'package:gaamtachi/models/qwen3_model2vec_tokenizer.dart';

String tokenizerJson() => jsonEncode({
      'model': {
        'type': 'Unigram',
        'unk_id': null,
        'vocab': [
          ['Ġhello', -1.0],
          ['Ġ', -2.0],
          ['h', -2.0],
          ['ello', -2.0],
          ['Ġhello!Ġworld', -1.0],
          ['ĠcafÃ©', -1.0],
          ['Ġa', -1.0],
          ['Ġb', -1.0],
          ['Ġc', -1.0],
          ['Ġleft', -1.0],
          ['Ġright', -1.0],
        ],
      },
      'added_tokens': [
        {'id': 42, 'content': '[PAD]', 'special': true},
        {'id': 151644, 'content': '<|im_end|>', 'special': true},
      ],
    });

class FakeRunner implements ModelRunner {
  FakeRunner(this.respond);
  final Map<String, ModelTensor> Function(Map<String, ModelTensor>) respond;
  Map<String, ModelTensor>? last;

  @override
  List<String> get inputNames => const ['input_ids', 'offsets'];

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

void main() {
  group('Qwen3Model2VecTokenizer', () {
    final tokenizer = Qwen3Model2VecTokenizer.fromJson(tokenizerJson());

    test('uses the best-scoring Unigram cut', () {
      expect(tokenizer.encode('hello'), [0]);
    });

    test('normalizes punctuation and byte-level spaces', () {
      expect(tokenizer.encode('hello!world'), [4]);
    });

    test('applies NFC before byte-level encoding', () {
      expect(tokenizer.encode('cafe\u0301'), [5]);
    });

    test('returns added-token ids without normalizing the token', () {
      expect(tokenizer.encode('left[PAD]right'), [9, 42, 10]);
      expect(tokenizer.specialId(['missing', '[PAD]']), 42);
      expect(tokenizer.specialId(['<|im_end|>']), isNull);
    });
  });

  group('Qwen3Model2VecEmbedding', () {
    final tokenizer = Qwen3Model2VecTokenizer.fromJson(tokenizerJson());

    test('adds no BOS/EOS tokens, uses bag offsets, and truncates to the limit',
        () {
      final runner = FakeRunner((_) => {});
      final embedding = Qwen3Model2VecEmbedding(
        runner: runner,
        tokenizer: tokenizer,
        maxTokens: 2,
      );
      final input = embedding.prepare('a b c');
      expect(input.ids, [6, 7]);
      expect(input.offsets, [0]);
    });

    test('returns the ONNX embeddings output', () async {
      final runner = FakeRunner((_) => {
            'embeddings': ModelTensor.ofFloats([1, 2], [0.25, 0.75]),
          });
      final embedding = Qwen3Model2VecEmbedding(
        runner: runner,
        tokenizer: tokenizer,
        dims: 2,
      );
      expect(embedding.id, Qwen3Model2VecEmbedding.modelId);
      expect(await embedding.embed('hello'), [0.25, 0.75]);
      expect(runner.last!['input_ids']!.ints, isTrue);
      expect(runner.last!['input_ids']!.data, [0]);
      expect(runner.last!['input_ids']!.shape, [1]);
      expect(runner.last!['offsets']!.data, [0]);
      expect(runner.last!.containsKey('attention_mask'), isFalse);
    });

    test('returns no vector for empty input or absent embedding output',
        () async {
      final embedding = Qwen3Model2VecEmbedding(
        runner: FakeRunner((_) => {
              'unknown': ModelTensor.ofFloats([1, 2], [0, 1])
            }),
        tokenizer: tokenizer,
        dims: 2,
      );
      expect(await embedding.embed('  '), isNull);
      expect(await embedding.embed('hello'), isNull);
    });
  });

  test(
      'cosine loader refuses reference vectors from another model before opening ONNX',
      () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final files = {
      for (final name in ['model.onnx', 'tokenizer.json', 'vectors.json'])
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
      runtime: 'onnx',
      files: const {
        'model': 'model.onnx',
        'tokenizer': 'tokenizer.json',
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
}
