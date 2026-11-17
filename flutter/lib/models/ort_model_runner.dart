import 'dart:io';
import 'dart:typed_data';

import 'package:onnxruntime/onnxruntime.dart';

import 'onnx_runner.dart';

/// [ModelRunner] on the `onnxruntime` Flutter package (CPU).
///
/// Written from the package's documentation and NOT compiled or run: the only file in the
/// app that touches that package, so a fix for a changed call is one place. Needs the model
/// file's bytes (read from disk by the caller).
class OrtModelRunner implements ModelRunner {
  OrtModelRunner._(this._session, this.inputNames, this.outputNames);

  final OrtSession _session;
  @override
  final List<String> inputNames;
  @override
  final List<String> outputNames;

  static bool _started = false;

  static Future<OrtModelRunner> open(File modelFile, {int threads = 2}) async {
    final modelBytes = await modelFile.readAsBytes();
    if (!_started) {
      OrtEnv.instance.init();
      _started = true;
    }
    final options = OrtSessionOptions()
      ..setInterOpNumThreads(1)
      ..setIntraOpNumThreads(threads);
    final session = OrtSession.fromBuffer(modelBytes, options);
    return OrtModelRunner._(session, List<String>.of(session.inputNames), List<String>.of(session.outputNames));
  }

  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> inputs) async {
    final values = <String, OrtValueTensor>{};
    final runOptions = OrtRunOptions();
    try {
      for (final e in inputs.entries) {
        if (!inputNames.contains(e.key)) continue; // an export may leave an input out
        final t = e.value;
        values[e.key] = t.ints
            ? OrtValueTensor.createTensorWithDataList(t.toInt64(), t.shape)
            : OrtValueTensor.createTensorWithDataList(t.toFloat32(), t.shape);
      }
      final outs = await _session.runAsync(runOptions, values);
      final result = <String, ModelTensor>{};
      try {
        for (var i = 0; i < outputNames.length && outs != null && i < outs.length; i++) {
          final v = outs[i]?.value;
          if (v == null) continue;
          final flat = <double>[];
          final shape = <int>[];
          _flatten(v, flat, shape, 0);
          result[outputNames[i]] = ModelTensor.ofFloats(shape, flat);
        }
      } finally {
        for (final o in outs ?? const <OrtValue?>[]) {
          o?.release();
        }
      }
      return result;
    } finally {
      for (final v in values.values) {
        v.release();
      }
      runOptions.release();
    }
  }

  /// The package returns nested lists; this flattens them and records the shape.
  static void _flatten(Object? v, List<double> out, List<int> shape, int depth) {
    if (v is List) {
      if (shape.length <= depth) shape.add(v.length);
      for (final x in v) {
        _flatten(x, out, shape, depth + 1);
      }
    } else if (v is num) {
      out.add(v.toDouble());
    }
  }

  @override
  Future<void> close() async {
    _session.release();
  }
}
