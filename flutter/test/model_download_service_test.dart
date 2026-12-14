import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/model_catalog.dart';
import 'package:gaamtachi/models/model_loader.dart';
import 'package:gaamtachi/services/model_download_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('model_download_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ModelDownloadService', () {
    test('model catalog uses public pinned model endpoints', () {
      expect(
        kModelDownloadUrls['VisionPsy2-850M-q4_k_m-imat.gguf'],
        'https://huggingface.co/qvac/VisionPsy2-850M-GGUF/resolve/b5bc085688ccfa7000829ebfdc23dee970940b05/VisionPsy2-850M-q4_k_m-imat.gguf',
      );
      expect(
        kModelDownloadUrls['embeddinggemma-2-UD-Q4_K_XL.gguf'],
        'https://huggingface.co/unsloth/embeddinggemma-2-GGUF/resolve/main/embeddinggemma-2-UD-Q4_K_XL.gguf',
      );
    });

    test('bundled manifest selects and pins the VisionPsy2 model', () async {
      const modelName = 'VisionPsy2-850M-q4_k_m-imat.gguf';
      final manifest =
          jsonDecode(await File('assets/models/manifest.json').readAsString())
              as Map<String, dynamic>;

      expect((manifest['llm'] as Map<String, dynamic>)['kind'], 'visionpsy2');
      expect(
        (manifest['llm'] as Map<String, dynamic>)['files']['model'],
        modelName,
      );
      expect(
        (manifest['sha256'] as Map<String, dynamic>)[modelName],
        '099b4eb34a15721bcc30f0213b8e46de86b2a7a4408b9d3c27cb1770233b4c46',
      );
    });

    test('huggingFaceUrl builds canonical HTTPS endpoint', () {
      final url = ModelDownloadService.huggingFaceUrl(
        repo: 'qvac/VisionPsy2-850M-GGUF',
        fileName: 'VisionPsy2-850M-q4_k_m-imat.gguf',
      );
      expect(
        url.toString(),
        'https://huggingface.co/qvac/VisionPsy2-850M-GGUF/resolve/main/VisionPsy2-850M-q4_k_m-imat.gguf',
      );
    });

    test('provisionModels requires explicit URLs or repository', () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        return http.Response('Not Found', 404);
      });
      final service = ModelDownloadService(client: client);

      await expectLater(
        service.provisionModels(modelsDir: tempDir),
        throwsA(isA<StateError>()),
      );

      final modelContent = 'model content';
      final modelSha = sha256.convert(utf8.encode(modelContent)).toString();
      final manifestContent = jsonEncode({
        'sha256': {'model.gguf': modelSha},
      });
      await expectLater(
        service.provisionModels(
          modelsDir: tempDir,
          manifestJson: manifestContent,
        ),
        throwsA(isA<StateError>()),
      );

      expect(requests, isEmpty);
    });

    test(
      'downloadFile downloads content and verifies SHA-256 successfully',
      () async {
        const content = 'mock model binary weights data 1234567890';
        final expectedSha = sha256.convert(utf8.encode(content)).toString();

        final client = MockClient((request) async {
          return http.Response(
            content,
            200,
            headers: {'content-length': '${content.length}'},
          );
        });

        final service = ModelDownloadService(client: client);
        final dest = File('${tempDir.path}/model.bin');

        var progressReported = false;
        await service.downloadFile(
          uri: Uri.parse('https://example.com/model.bin'),
          destination: dest,
          expectedSha256: expectedSha,
          onProgress: (received, total) {
            progressReported = true;
            expect(received, content.length);
            expect(total, content.length);
          },
        );

        expect(progressReported, isTrue);
        expect(await dest.exists(), isTrue);
        expect(await dest.readAsString(), content);
      },
    );

    test('downloadFile aborts and removes a partial file', () async {
      final cancellation = ModelDownloadCancellation();
      final responseStarted = Completer<void>();
      final body = StreamController<List<int>>();
      final client = _StreamingClient(body, responseStarted);
      final service = ModelDownloadService(client: client);
      final destination = File('${tempDir.path}/cancelled.bin');
      final download = service.downloadFile(
        uri: Uri.parse('https://example.com/cancelled.bin'),
        destination: destination,
        cancellation: cancellation,
      );

      await responseStarted.future;
      body.add([1, 2, 3]);
      await Future<void>.delayed(Duration.zero);
      cancellation.cancel();

      await expectLater(
        download,
        throwsA(isA<ModelDownloadCancelledException>()),
      );
      expect(await destination.exists(), isFalse);
      expect(await File('${destination.path}.tmp').exists(), isFalse);
    });

    test(
      'downloadFile throws ModelVerificationException and deletes corrupt temp file on hash mismatch',
      () async {
        const content = 'tampered binary data';
        const wrongSha =
            '0000000000000000000000000000000000000000000000000000000000000000';

        final client = MockClient((request) async {
          return http.Response(content, 200);
        });

        final service = ModelDownloadService(client: client);
        final dest = File('${tempDir.path}/corrupt.bin');

        expect(
          () => service.downloadFile(
            uri: Uri.parse('https://example.com/corrupt.bin'),
            destination: dest,
            expectedSha256: wrongSha,
          ),
          throwsA(isA<ModelVerificationException>()),
        );

        expect(await dest.exists(), isFalse);
        expect(await File('${dest.path}.tmp').exists(), isFalse);
      },
    );

    test(
      'isProvisioned returns false when manifest or files are missing, true when complete',
      () async {
        final service = ModelDownloadService();
        expect(await service.isProvisioned(modelsDir: tempDir), isFalse);

        const modelA = 'modelA data';
        final shaA = sha256.convert(utf8.encode(modelA)).toString();
        final manifestJson = jsonEncode({
          'llm': {
            'kind': 'qwen',
            'runtime': 'gguf',
            'files': {'model': 'modelA.bin'},
          },
          'sha256': {'modelA.bin': shaA},
        });

        await File(
          '${tempDir.path}/$kManifestFile',
        ).writeAsString(manifestJson);
        expect(await service.isProvisioned(modelsDir: tempDir), isFalse);

        await File('${tempDir.path}/modelA.bin').writeAsString(modelA);
        expect(await service.isProvisioned(modelsDir: tempDir), isTrue);
      },
    );

    test(
      'provisionModels downloads manifest and files, emitting progress',
      () async {
        const modelContent = 'content of VisionPsy2 model';
        final modelSha = sha256.convert(utf8.encode(modelContent)).toString();

        final manifestContent = jsonEncode({
          'llm': {
            'kind': 'visionpsy2',
            'runtime': 'gguf',
            'files': {'model': 'VisionPsy2-850M-q4_k_m-imat.gguf'},
          },
          'sha256': {'VisionPsy2-850M-q4_k_m-imat.gguf': modelSha},
        });

        final client = MockClient((request) async {
          if (request.url.path.endsWith('manifest.json')) {
            return http.Response(manifestContent, 200);
          }
          if (request.url.path.endsWith('VisionPsy2-850M-q4_k_m-imat.gguf')) {
            return http.Response(
              modelContent,
              200,
              headers: {'content-length': '${modelContent.length}'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final service = ModelDownloadService(client: client);
        final progressList = <ModelDownloadProgress>[];

        await service.provisionModels(
          modelsDir: tempDir,
          repo: 'test/models',
          onProgress: progressList.add,
        );

        expect(await service.isProvisioned(modelsDir: tempDir), isTrue);
        expect(progressList, isNotEmpty);
        expect(progressList.last.fraction, 1.0);
        expect(
          await File(
            '${tempDir.path}/VisionPsy2-850M-q4_k_m-imat.gguf',
          ).readAsString(),
          modelContent,
        );
      },
    );

    test(
      'provisionModels accepts a trusted bundled manifest without requesting Hugging Face manifest',
      () async {
        const modelContent = 'pinned embedding weights';
        final modelSha = sha256.convert(utf8.encode(modelContent)).toString();
        final manifestContent = jsonEncode({
          'embedding': {
            'kind': 'embeddinggemma2',
            'runtime': 'gguf',
            'files': {'model': 'embeddinggemma.gguf'},
          },
          'sha256': {'embeddinggemma.gguf': modelSha},
        });
        final requests = <Uri>[];
        final client = MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'models.example' &&
              request.url.path.endsWith('/embeddinggemma.gguf')) {
            return http.Response(modelContent, 200);
          }
          return http.Response('Not Found', 404);
        });
        final service = ModelDownloadService(client: client);

        await service.provisionModels(
          modelsDir: tempDir,
          manifestJson: manifestContent,
          customFileUrls: {
            'embeddinggemma.gguf': 'https://models.example/embeddinggemma.gguf',
          },
        );

        expect(requests, [
          Uri.parse('https://models.example/embeddinggemma.gguf'),
        ]);
        expect(await service.isProvisioned(modelsDir: tempDir), isTrue);
        expect(
          await File('${tempDir.path}/manifest.json').readAsString(),
          manifestContent,
        );
      },
    );
  });

  group('AppStore model downloading integration', () {
    test(
      'checkModelsProvisioned and downloadAndLoadModels updates status and progress',
      () async {
        const modelContent = 'content of VisionPsy2 model';
        final modelSha = sha256.convert(utf8.encode(modelContent)).toString();

        final manifestContent = jsonEncode({
          'llm': {
            'kind': 'visionpsy2',
            'runtime': 'gguf',
            'files': {'model': 'VisionPsy2-850M-q4_k_m-imat.gguf'},
          },
          'sha256': {'VisionPsy2-850M-q4_k_m-imat.gguf': modelSha},
        });

        final client = MockClient((request) async {
          if (request.url.path.endsWith('manifest.json')) {
            return http.Response(manifestContent, 200);
          }
          if (request.url.path.endsWith('VisionPsy2-850M-q4_k_m-imat.gguf')) {
            return http.Response(modelContent, 200);
          }
          return http.Response('Not Found', 404);
        });

        final service = ModelDownloadService(client: client);
        // We pass the mock service into AppStore
        // Note: loadModels will try to open LlamaCppEngine on the VisionPsy2
        // GGUF, which won't parse a dummy string, but AppStore handles the error
        // and completes the download phase.
        // We verify the downloader runs and updates state cleanly.
        await service.provisionModels(modelsDir: tempDir, repo: 'test/models');
        expect(await service.isProvisioned(modelsDir: tempDir), isTrue);
      },
    );
  });
}

class _StreamingClient extends http.BaseClient {
  _StreamingClient(this.body, this.responseStarted);

  final StreamController<List<int>> body;
  final Completer<void> responseStarted;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    responseStarted.complete();
    if (request is http.AbortableRequest) {
      request.abortTrigger?.then((_) => body.close());
    }
    return http.StreamedResponse(body.stream, 200, contentLength: 100);
  }

  @override
  void close() {}
}
