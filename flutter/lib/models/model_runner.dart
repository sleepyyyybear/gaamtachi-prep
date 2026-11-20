import 'dart:typed_data';

/// A tensor handed to or returned from a model. [ints] true: 64-bit integers (token ids,
/// masks); false: 32-bit floats. [data] is flat, row-major.
class ModelTensor {
  const ModelTensor(this.shape, this.data, {this.ints = false, this.int32 = false});
  final List<int> shape;
  final List<num> data;
  final bool ints;

  /// Integers that must be 32-bit (some TFLite graphs) rather than 64-bit.
  final bool int32;

  int get length => shape.fold(1, (a, b) => a * b);

  ModelTensor.ofInts(this.shape, List<int> values, {this.int32 = false})
      : data = values,
        ints = true;
  ModelTensor.ofFloats(this.shape, List<double> values)
      : data = values,
        ints = false,
        int32 = false;

  Int32List toInt32() => Int32List.fromList([for (final v in data) v.toInt()]);

  Int64List toInt64() => Int64List.fromList([for (final v in data) v.toInt()]);
  Float32List toFloat32() => Float32List.fromList([for (final v in data) v.toDouble()]);
}

/// Runs one model file (e.g. TFLite). Tests use a fake, so tokenizing, inputs, and output
/// parsing can be checked without native library dependencies.
abstract class ModelRunner {
  /// Names of the model's inputs and outputs, so the code can adapt to export differences.
  List<String> get inputNames;
  List<String> get outputNames;

  /// Runs the model. Returns the outputs by name. Throws on any failure.
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> inputs);

  Future<void> close();
}
