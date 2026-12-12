import 'model_download_service_contract.dart';

class ModelDownloadService implements ModelDownloadServicePort {
  ModelDownloadService({this.defaultBranch = 'main'});

  final String defaultBranch;

  @override
  Future<bool> isProvisioned() async => false;

  @override
  Future<void> provisionModels({
    String? repo,
    String? branch,
    String manifestName = 'manifest.json',
    String? manifestJson,
    Map<String, String>? customFileUrls,
    void Function(ModelDownloadProgress progress)? onProgress,
    ModelDownloadCancellation? cancellation,
  }) async {
    throw UnsupportedError('On-device model downloads are unavailable on web');
  }
}
