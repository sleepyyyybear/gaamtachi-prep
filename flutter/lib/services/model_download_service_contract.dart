import 'dart:async';

class ModelDownloadCancellation {
  final Completer<void> _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get abortTrigger => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  void throwIfCancelled() {
    if (isCancelled) throw const ModelDownloadCancelledException();
  }
}

class ModelDownloadCancelledException implements Exception {
  const ModelDownloadCancelledException();

  @override
  String toString() => 'Model download cancelled';
}

class ModelDownloadProgress {
  const ModelDownloadProgress({
    required this.fileName,
    required this.fileIndex,
    required this.totalFiles,
    required this.bytesReceived,
    required this.totalBytes,
    required this.fraction,
  });

  final String fileName;
  final int fileIndex;
  final int totalFiles;
  final int bytesReceived;
  final int totalBytes;

  /// Normalized progress from 0.0 to 1.0 across the entire download set.
  final double fraction;

  @override
  String toString() =>
      'ModelDownloadProgress($fileName: ${(fraction * 100).toStringAsFixed(1)}%, '
      'file $fileIndex of $totalFiles)';
}

abstract interface class ModelDownloadServicePort {
  Future<bool> isProvisioned();

  Future<void> provisionModels({
    String? repo,
    String? branch,
    String? manifestJson,
    Map<String, String>? customFileUrls,
    void Function(ModelDownloadProgress progress)? onProgress,
    ModelDownloadCancellation? cancellation,
  });
}
