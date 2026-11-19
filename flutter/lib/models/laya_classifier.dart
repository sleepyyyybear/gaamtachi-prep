import 'dart:math';

import 'onnx_runner.dart';
import 'text_tokenizer.dart';

/// Laya (Convai Innovations, Apache-2.0): a model that reads a text and answers a question you
/// write, picking one of the options you list, in one pass and without generating text. This is
/// the part that builds its input and reads its answer, following the published host contract
/// (`HOST_CONTRACT.md` in `litert-community/laya-LiteRT`). Only `choice` questions are used.
///
/// Sequence: `[CLS] choice question: <instructions> [SEP] [MASK] opt0 [MASK] opt1 ... [SEP] <text> [SEP]`,
/// right-padded to the graph's fixed window. The answer is read from the model's score at each
/// `[MASK]`, divided by a temperature (it ships over-confident), then softmax.
class LayaTokens {
  const LayaTokens({this.cls = 2, this.sep = 1, this.pad = 0, this.mask = 4});

  /// The multilingual checkpoint: `<bos>` 2, `<eos>` 1, `<pad>` 0, `<mask>` 4.
  final int cls;
  final int sep;
  final int pad;
  final int mask;
}

class LayaSequence {
  const LayaSequence(this.ids, this.markers);
  final List<int> ids;
  final List<int> markers;
}

/// Temperatures by question kind and number of options, as in the checkpoint's own config.
class LayaTemperatures {
  const LayaTemperatures({this.choice = 1.0, this.byOptions = const {}});
  final double choice;

  /// Keys like `choice:2`, `choice:3-5`, `choice:6-10`, `choice:11+`.
  final Map<String, double> byOptions;

  static String bucket(int k) => 'choice:${k <= 2 ? '2' : k <= 5 ? '3-5' : k <= 10 ? '6-10' : '11+'}';

  double forOptions(int k) => max(1e-3, byOptions[bucket(k)] ?? choice);
}

class LayaClassifier {
  LayaClassifier({
    required this.runner,
    required this.tokenizer,
    this.window = 256,
    this.headMaxLen = 256,
    this.tokens = const LayaTokens(),
    this.temperatures = const LayaTemperatures(),
  });

  final ModelRunner runner;
  final TextTokenizer tokenizer;

  /// The graph's fixed length (the file name says which: `s256`, `s512`).
  final int window;
  final int headMaxLen;
  final LayaTokens tokens;
  final LayaTemperatures temperatures;

  /// Builds the input. [options] are the rendered option texts in order (`label: description`).
  /// Exposed for tests. Returns null when the options do not all fit (the contract's rejection).
  LayaSequence? build(String text, String instructions, List<String> options) {
    if (options.length < 2) return null;
    String clean(String s) => s.replaceAll('<mask>', ' ');
    var head = tokenizer.encode('choice question: ${clean(instructions)}');
    final optionTexts = <List<int>>[
      for (final o in options) tokenizer.encode(' ${clean(o)}').take(48).toList()
    ];
    final textReserve = min(8, max(1, window - options.length - 5));
    final promptBudget = min(headMaxLen, window - 4 - textReserve);
    if (promptBudget < options.length + 1) return null;

    final headBudget = min(head.length, min(8, promptBudget - options.length));
    final optionTextBudget = promptBudget - headBudget - options.length;
    final perOptionBudget = optionTextBudget ~/ options.length;
    final opts = <List<int>>[
      for (final text in optionTexts) [tokens.mask, ...text.take(perOptionBudget)]
    ];
    final usedOptionTokens = opts.fold<int>(0, (sum, option) => sum + option.length);
    head = head.take(min(head.length, promptBudget - usedOptionTokens)).toList();

    final ids = <int>[tokens.cls, ...head, tokens.sep];
    final markers = <int>[];
    for (final o in opts) {
      markers.add(ids.length);
      ids.addAll(o);
    }
    ids.add(tokens.sep);
    final room = max(0, window - ids.length - 1);
    ids
      ..addAll(tokenizer.encode(clean(text)).take(room))
      ..add(tokens.sep);
    final cut = ids.length > window ? ids.sublist(0, window) : ids;
    final kept = [for (final m in markers) if (m < window) m];
    if (kept.length != options.length) return null;
    return LayaSequence(cut, kept);
  }

  /// Turns the model's marker scores into probabilities (stable softmax after the temperature).
  List<double> probabilities(List<double> markerLogits) {
    final t = temperatures.forOptions(markerLogits.length);
    final z = [for (final x in markerLogits) x / t];
    final top = z.reduce(max);
    final e = [for (final x in z) exp(x - top)];
    final sum = e.fold<double>(0, (a, b) => a + b);
    return [for (final x in e) x / sum];
  }

  /// Probability of each option for [text], or null when the question does not fit or the model
  /// gives no usable answer.
  Future<List<double>?> choose(String text, String instructions, List<String> options) async {
    if (options.length < 2 || text.trim().isEmpty) return null;
    final seq = build(text, instructions, options);
    if (seq == null) return null;
    final ids = [...seq.ids, ...List<int>.filled(window - seq.ids.length, tokens.pad)];
    final mask = [...List<double>.filled(seq.ids.length, 1), ...List<double>.filled(window - seq.ids.length, 0)];
    final out = await runner.run({
      'input_ids': ModelTensor.ofInts([1, window], ids, int32: true),
      'attention_mask': ModelTensor.ofFloats([1, window], mask),
      'qtype_onehot': ModelTensor.ofFloats([1, 3], const [1, 0, 0]), // choice
    });
    final logits = out['token_logits'];
    if (logits == null || logits.data.length < window) return null;
    final z = [for (final m in seq.markers) logits.data[m].toDouble()];
    if (z.any((x) => x.isNaN || x.isInfinite)) return null;
    return probabilities(z);
  }
}
