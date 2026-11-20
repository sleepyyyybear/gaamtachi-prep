import 'dart:io';

import 'package:tflite_flutter/tflite_flutter.dart';

import 'model_runner.dart';

/// [ModelRunner] on the `tflite_flutter` package (LiteRT / TensorFlow Lite, CPU), for the Laya
/// graphs. Written from the package's documentation and NOT compiled or run: the only file that
/// touches that package, so a changed call is a one-place fix.
///
/// The Laya graphs have one signature, `serving_default`, with named inputs (`input_ids`
/// int32, `attention_mask` float32, `qtype_onehot` float32) and outputs (`token_logits`,
/// `pooled_cls`). Inputs are given by NAME, because the order in the file is not the order a
/// plain interpreter call expects. Output shapes are given by the caller (they come from the
/// window and the model's width, both in the model's config).
///
/// NOTE: `SignatureRunner` / `getSignatureRunner` were removed in tflite_flutter 0.12.
/// We now drive the interpreter directly by tensor index via `getInputTensors()` /
/// `getOutputTensors()`, building a name→index map at open time.
class TfliteModelRunner implements ModelRunner {
  TfliteModelRunner._(
    this._interpreter,
    this._inputIndexByName,
    this._outputIndexByName,
    this.inputNames,
    this.outputShapes,
  );

  final Interpreter _interpreter;
  /// Maps input tensor name → tensor index (built once at open time).
  final Map<String, int> _inputIndexByName;
  /// Maps output tensor name → tensor index (built once at open time).
  final Map<String, int> _outputIndexByName;
  @override
  final List<String> inputNames;
  final Map<String, List<int>> outputShapes;

  @override
  List<String> get outputNames => outputShapes.keys.toList();

  static Future<TfliteModelRunner> open(
    File modelFile, {
    required Map<String, List<int>> outputShapes,
    List<String> inputNames = const ['input_ids', 'attention_mask', 'qtype_onehot'],
    int threads = 4,
  }) async {
    final options = InterpreterOptions()..threads = threads;
    final interpreter = Interpreter.fromFile(modelFile, options: options);
    interpreter.allocateTensors();

    // Build name→index maps so we can feed by name regardless of model order.
    final inputIndexByName = <String, int>{};
    for (final t in interpreter.getInputTensors()) {
      inputIndexByName[t.name] = interpreter.getInputIndex(t.name);
    }
    final outputIndexByName = <String, int>{};
    for (final t in interpreter.getOutputTensors()) {
      outputIndexByName[t.name] = interpreter.getOutputIndex(t.name);
    }

    return TfliteModelRunner._(interpreter, inputIndexByName, outputIndexByName, inputNames, outputShapes);
  }

  /// Nested lists in the shape the package expects, filled from the flat data.
  static Object _nest(List<num> flat, List<int> shape, {required bool ints}) {
    Object build(int dim, int offset, int stride) {
      if (dim == shape.length - 1) {
        final row = flat.sublist(offset, offset + shape[dim]);
        return ints ? [for (final v in row) v.toInt()] : [for (final v in row) v.toDouble()];
      }
      final inner = shape.sublist(dim + 1).fold<int>(1, (a, b) => a * b);
      return [for (var i = 0; i < shape[dim]; i++) build(dim + 1, offset + i * inner, inner)];
    }

    return build(0, 0, 1);
  }

  static Object _zeros(List<int> shape, int dim) => dim == shape.length - 1
      ? List<double>.filled(shape[dim], 0)
      : [for (var i = 0; i < shape[dim]; i++) _zeros(shape, dim + 1)];

  static void _flatten(Object? v, List<double> out) {
    if (v is List) {
      for (final x in v) {
        _flatten(x, out);
      }
    } else if (v is num) {
      out.add(v.toDouble());
    }
  }

  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> inputs) async {
    // Build ordered input list matching the model's tensor index order.
    final sortedInputIndices = _inputIndexByName.entries
        .where((e) => inputs.containsKey(e.key))
        .toList()
      ..sort((a, b) => a.value.compareTo(b.value));

    final inputList = [
      for (final e in sortedInputIndices)
        _nest(inputs[e.key]!.data, inputs[e.key]!.shape, ints: inputs[e.key]!.ints),
    ];

    final outputMap = <int, Object>{
      for (final e in outputShapes.entries)
        if (_outputIndexByName.containsKey(e.key))
          _outputIndexByName[e.key]!: _zeros(e.value, 0),
    };

    _interpreter.runForMultipleInputs(inputList, outputMap);

    final result = <String, ModelTensor>{};
    for (final e in outputShapes.entries) {
      final idx = _outputIndexByName[e.key];
      if (idx == null) continue;
      final flat = <double>[];
      _flatten(outputMap[idx], flat);
      result[e.key] = ModelTensor.ofFloats(e.value, flat);
    }
    return result;
  }

  @override
  Future<void> close() async {
    _interpreter.close();
  }
}
