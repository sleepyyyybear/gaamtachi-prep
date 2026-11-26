import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/model_loader.dart';

/// Progress information emitted during model downloads.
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

/// Thrown when downloaded model content does not match its expected checksum.
class ModelVerificationException implements Exception {
  const ModelVerificationException(this.fileName, this.expected, this.actual);
  final String fileName;
  final String expected;
  final String actual;

  @override
  String toString() =>
      'ModelVerificationException($fileName: expected SHA-256 $expected, got $actual)';
}

/// Service that provisions on-device models by downloading from Hugging Face
/// or a compatible CDN, verifying SHA-256 checksums, and preparing them for
/// [loadModels].
class ModelDownloadService {
  ModelDownloadService({
    http.Client? client,
    this.defaultRepo = 'gaamtachi/models',
    this.defaultBranch = 'main',
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String defaultRepo;
  final String defaultBranch;

  /// Builds a standard direct-download URL for Hugging Face.
  static Uri huggingFaceUrl({
    required String repo,
    required String fileName,
    String branch = 'main',
  }) {
    return Uri.parse('https://huggingface.co/$repo/resolve/$branch/$fileName');
  }

  /// Downloads a single file from [uri] into [destination], verifying [expectedSha256]
  /// if provided.
  Future<File> downloadFile({
    required Uri uri,
    required File destination,
    String? expectedSha256,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final parentDir = destination.parent;
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }

    final request = http.Request('GET', uri)
      ..followRedirects = true
      ..maxRedirects = 5;

    final response = await _client.send(request);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Failed to download ${destination.path}: HTTP ${response.statusCode}',
        uri: uri,
      );
    }

    final totalBytes = response.contentLength ?? 0;
    var receivedBytes = 0;

    // Stream into temporary file first so partial downloads never overwrite good files
    final tempFile = File('${destination.path}.tmp');
    if (await tempFile.exists()) {
      await tempFile.delete();
    }

    final sink = tempFile.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (onProgress != null) {
          onProgress(receivedBytes, totalBytes);
        }
      }
    } finally {
      await sink.close();
    }

    // Check integrity if SHA-256 is expected
    if (expectedSha256 != null) {
      final actualHash = (await fileSha256(tempFile)).toLowerCase();
      final expected = expectedSha256.toLowerCase();
      if (actualHash != expected) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        throw ModelVerificationException(
          p.basename(destination.path),
          expected,
          actualHash,
        );
      }
    }

    if (await destination.exists()) {
      await destination.delete();
    }
    await tempFile.rename(destination.path);
    return destination;
  }

  /// Checks whether all files in [manifestFile] are present in [modelsDir]
  /// and pass their SHA-256 checksums.
  Future<bool> isProvisioned({
    Directory? modelsDir,
    String manifestName = kManifestFile,
  }) async {
    final dir = modelsDir ?? await modelDirectory();
    final mf = File(p.join(dir.path, manifestName));
    if (!await mf.exists()) return false;

    try {
      final m = jsonDecode(await mf.readAsString()) as Map<String, dynamic>;
      final pins = ((m['sha256'] as Map<String, dynamic>?) ?? const {}).map(
        (k, v) => MapEntry(k, '$v'.toLowerCase()),
      );

      if (pins.isEmpty) return false;

      for (final entry in pins.entries) {
        final f = File(p.join(dir.path, entry.key));
        if (!await f.exists()) return false;
        final hash = (await fileSha256(f)).toLowerCase();
        if (hash != entry.value) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Downloads [manifestName] and all referenced model files into [modelsDir].
  ///
  /// Skips downloading files that are already present on disk with matching SHA-256.
  Future<void> provisionModels({
    Directory? modelsDir,
    String? repo,
    String? branch,
    String manifestName = kManifestFile,
    String? manifestJson,
    Map<String, String>? customFileUrls,
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    final dir = modelsDir ?? await modelDirectory();
    final targetRepo = repo ?? defaultRepo;
    final targetBranch = branch ?? defaultBranch;

    // 1. Download or load manifest.json
    final manifestFile = File(p.join(dir.path, manifestName));
    if (manifestJson != null) {
      await manifestFile.writeAsString(manifestJson, flush: true);
    } else {
      final manifestUrlStr = customFileUrls?[manifestName];
      final manifestUri = manifestUrlStr != null
          ? Uri.parse(manifestUrlStr)
          : huggingFaceUrl(
              repo: targetRepo,
              branch: targetBranch,
              fileName: manifestName,
            );

      await downloadFile(uri: manifestUri, destination: manifestFile);
    }

    final m =
        jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
    final pins = ((m['sha256'] as Map<String, dynamic>?) ?? const {}).map(
      (k, v) => MapEntry(k, '$v'.toLowerCase()),
    );

    final fileNames = pins.keys.toList();
    final totalFiles = fileNames.length;

    // 2. Download each pinned file if not already present and verified
    for (var i = 0; i < totalFiles; i++) {
      final fileName = fileNames[i];
      final expectedSha = pins[fileName];
      final targetFile = File(p.join(dir.path, fileName));

      // Skip download if existing file passes checksum
      if (await targetFile.exists() && expectedSha != null) {
        final existingHash = (await fileSha256(targetFile)).toLowerCase();
        if (existingHash == expectedSha) {
          if (onProgress != null) {
            final stat = await targetFile.stat();
            onProgress(
              ModelDownloadProgress(
                fileName: fileName,
                fileIndex: i + 1,
                totalFiles: totalFiles,
                bytesReceived: stat.size,
                totalBytes: stat.size,
                fraction: (i + 1) / totalFiles,
              ),
            );
          }
          continue;
        }
      }

      final fileUrlStr = customFileUrls?[fileName];
      final fileUri = fileUrlStr != null
          ? Uri.parse(fileUrlStr)
          : huggingFaceUrl(
              repo: targetRepo,
              branch: targetBranch,
              fileName: fileName,
            );

      await downloadFile(
        uri: fileUri,
        destination: targetFile,
        expectedSha256: expectedSha,
        onProgress: (received, total) {
          if (onProgress != null) {
            final fileFraction = total > 0 ? (received / total) : 0.0;
            final overallFraction = (i + fileFraction) / totalFiles;
            onProgress(
              ModelDownloadProgress(
                fileName: fileName,
                fileIndex: i + 1,
                totalFiles: totalFiles,
                bytesReceived: received,
                totalBytes: total,
                fraction: overallFraction.clamp(0.0, 1.0),
              ),
            );
          }
        },
      );
    }
  }

  void close() {
    _client.close();
  }
}
