import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:onnxruntime/onnxruntime.dart';
// ignore: implementation_imports
import 'package:onnxruntime/src/bindings/onnxruntime_bindings_generated.dart'
    as bg;

import 'onnx_runner.dart';

/// [ModelRunner] on the `onnxruntime` Flutter package (CPU).
///
/// The only file that touches that package. It also decodes FP16 output tensors, which the
/// package's `OrtValueTensor.value` getter does not support.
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
    return OrtModelRunner._(session, List<String>.of(session.inputNames),
        List<String>.of(session.outputNames));
  }

  @override
  Future<Map<String, ModelTensor>> run(Map<String, ModelTensor> inputs) async {
    final values = <String, OrtValueTensor>{};
    final runOptions = OrtRunOptions();
    try {
      for (final e in inputs.entries) {
        if (!inputNames.contains(e.key)) {
          continue; // an export may leave an input out
        }
        final t = e.value;
        values[e.key] = t.ints
            ? OrtValueTensor.createTensorWithDataList(t.toInt64(), t.shape)
            : OrtValueTensor.createTensorWithDataList(t.toFloat32(), t.shape);
      }
      final outs = await _session.runAsync(runOptions, values);
      final result = <String, ModelTensor>{};
      try {
        for (var i = 0;
            i < outputNames.length && outs != null && i < outs.length;
            i++) {
          final output = outs[i];
          final float16 =
              output is OrtValueTensor ? _readFloat16(output) : null;
          if (float16 != null) {
            result[outputNames[i]] = float16;
            continue;
          }
          final v = output?.value;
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

  ModelTensor? _readFloat16(OrtValueTensor tensor) {
    final api = OrtEnv.instance.ortApiPtr.ref;
    final infoPtrPtr = calloc<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>();
    ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>? info;
    final typePtr = calloc<ffi.Int32>();
    final dimensionsCountPtr = calloc<ffi.Size>();
    ffi.Pointer<ffi.Int64>? dimensionsPtr;
    final elementCountPtr = calloc<ffi.Size>();
    final dataPtrPtr = calloc<ffi.Pointer<ffi.Void>>();
    try {
      var status = api.GetTensorTypeAndShape.asFunction<
          bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtValue>,
              ffi.Pointer<ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>>)>()(
        tensor.ptr,
        infoPtrPtr,
      );
      OrtStatus.checkOrtStatus(status);
      info = infoPtrPtr.value;

      status = api.GetTensorElementType.asFunction<
          bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
              ffi.Pointer<ffi.Int32>)>()(info, typePtr);
      OrtStatus.checkOrtStatus(status);
      if (typePtr.value !=
          bg.ONNXTensorElementDataType.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT16) {
        return null;
      }

      status = api.GetDimensionsCount.asFunction<
          bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
              ffi.Pointer<ffi.Size>)>()(info, dimensionsCountPtr);
      OrtStatus.checkOrtStatus(status);
      dimensionsPtr = calloc<ffi.Int64>(dimensionsCountPtr.value);
      status = api.GetDimensions.asFunction<
          bg.OrtStatusPtr Function(
              ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
              ffi.Pointer<ffi.Int64>,
              int)>()(info, dimensionsPtr, dimensionsCountPtr.value);
      OrtStatus.checkOrtStatus(status);
      status = api.GetTensorShapeElementCount.asFunction<
          bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>,
              ffi.Pointer<ffi.Size>)>()(info, elementCountPtr);
      OrtStatus.checkOrtStatus(status);
      status = api.GetTensorMutableData.asFunction<
          bg.OrtStatusPtr Function(
              ffi.Pointer<bg.OrtValue>, ffi.Pointer<ffi.Pointer<ffi.Void>>)>()(
        tensor.ptr,
        dataPtrPtr,
      );
      OrtStatus.checkOrtStatus(status);
      if (dataPtrPtr.value == ffi.nullptr) {
        throw StateError('ONNX Runtime returned a null FP16 tensor buffer');
      }

      final values = dataPtrPtr.value
          .cast<ffi.Uint16>()
          .asTypedList(elementCountPtr.value)
          .map(_halfToDouble)
          .toList(growable: false);
      return ModelTensor.ofFloats(
        [for (var i = 0; i < dimensionsCountPtr.value; i++) dimensionsPtr[i]],
        values,
      );
    } finally {
      if (info != null) {
        api.ReleaseTensorTypeAndShapeInfo.asFunction<
            void Function(ffi.Pointer<bg.OrtTensorTypeAndShapeInfo>)>()(
          info,
        );
      }
      if (dimensionsPtr != null) calloc.free(dimensionsPtr);
      calloc.free(dataPtrPtr);
      calloc.free(elementCountPtr);
      calloc.free(dimensionsCountPtr);
      calloc.free(typePtr);
      calloc.free(infoPtrPtr);
    }
  }

  static double _halfToDouble(int bits) {
    final sign = (bits & 0x8000) == 0 ? 1.0 : -1.0;
    final exponent = (bits >> 10) & 0x1f;
    final fraction = bits & 0x03ff;
    if (exponent == 0) {
      return sign * fraction / 1024 * math.pow(2, -14);
    }
    if (exponent == 0x1f) {
      return fraction == 0 ? sign * double.infinity : double.nan;
    }
    return sign * (1 + fraction / 1024) * math.pow(2, exponent - 15);
  }

  /// The package returns nested lists; this flattens them and records the shape.
  static void _flatten(
      Object? v, List<double> out, List<int> shape, int depth) {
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
