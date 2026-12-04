import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const _bundleName = 'knowledge_corpus.zvec.bundle';
const _collectionName = 'knowledge_corpus.zvec';
const _metadataName = 'knowledge_corpus.bundle.json';

String evaluationProjectRoot() =>
    p.dirname(p.dirname(p.dirname(Platform.script.toFilePath())));

Future<String> resolveZvecCollectionPath(
  String projectRoot,
  Directory scratch,
  String? inputPath, {
  required String embeddingModelId,
  required int embeddingDims,
}) async {
  final defaultPath = p.join(projectRoot, 'assets', 'models', _bundleName);
  final absolutePath = p.absolute(inputPath ?? defaultPath);
  if (await FileSystemEntity.type(absolutePath) ==
      FileSystemEntityType.directory) {
    return absolutePath;
  }
  if (await FileSystemEntity.type(absolutePath) != FileSystemEntityType.file) {
    throw FileSystemException('Collection path does not exist', absolutePath);
  }

  final bundleBytes = await File(absolutePath).readAsBytes();
  final expectedHash = (await File(
    '$absolutePath.sha256',
  ).readAsString()).trim();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
    throw FormatException(
      'Invalid bundle SHA-256 sidecar: $absolutePath.sha256',
    );
  }
  final actualHash = sha256.convert(bundleBytes).toString();
  if (actualHash != expectedHash) {
    throw FormatException(
      'Bundle SHA-256 mismatch: expected $expectedHash, got $actualHash',
    );
  }

  final tarBytes = GZipDecoder().decodeBytes(
    bundleBytes,
    maxOutputSize: 64 * 1024 * 1024,
    verify: true,
    throwOnError: true,
  );
  final archive = TarDecoder().decodeBytes(
    tarBytes,
    verify: true,
    throwOnError: true,
  );
  final destination = Directory(p.join(scratch.path, _collectionName));
  await destination.create(recursive: true);
  Map<String, dynamic>? bundleMetadata;

  for (final entry in archive.files) {
    if (entry.isSymbolicLink || entry.isHardLink) {
      throw FormatException('Zvec bundle contains a link entry: ${entry.name}');
    }
    final name = p.posix.normalize(entry.name);
    if (p.posix.basename(name).startsWith('._')) continue;
    if (name == _metadataName) {
      if (!entry.isFile) {
        throw const FormatException(
          'Zvec bundle metadata is not a regular file',
        );
      }
      final decoded = jsonDecode(utf8.decode(entry.content));
      if (decoded is! Map<String, dynamic> ||
          decoded['format_version'] != 1 ||
          decoded['embedding_model_id'] is! String ||
          decoded['embedding_dims'] is! num) {
        throw const FormatException('Zvec bundle metadata is invalid');
      }
      bundleMetadata = decoded;
      continue;
    }
    if (name == _collectionName) continue;

    final prefix = '$_collectionName/';
    if (p.posix.isAbsolute(name) || !name.startsWith(prefix)) {
      throw FormatException('Unexpected Zvec bundle path: ${entry.name}');
    }
    final relative = name.substring(prefix.length);
    if (relative.isEmpty || relative == '..' || relative.startsWith('../')) {
      throw FormatException('Invalid Zvec bundle path: ${entry.name}');
    }
    final outputPath = p.normalize(
      p.joinAll([destination.path, ...p.posix.split(relative)]),
    );
    if (!p.isWithin(destination.path, outputPath)) {
      throw const FormatException(
        'Zvec bundle path escapes the temporary directory',
      );
    }
    if (entry.isDirectory) {
      await Directory(outputPath).create(recursive: true);
    } else if (entry.isFile) {
      final outputFile = File(outputPath);
      await outputFile.parent.create(recursive: true);
      await outputFile.writeAsBytes(entry.content, flush: true);
    }
  }

  if (!await File(p.join(destination.path, 'manifest.3')).exists()) {
    throw const FormatException('Bundled Zvec collection is incomplete');
  }
  if (bundleMetadata == null ||
      bundleMetadata['embedding_model_id'] != embeddingModelId ||
      (bundleMetadata['embedding_dims'] as num).toInt() != embeddingDims) {
    throw StateError(
      'Zvec bundle embedding metadata does not match $embeddingModelId ($embeddingDims dimensions)',
    );
  }
  return destination.path;
}

Future<void> runWithZvecLibrary(List<String> arguments) async {
  if (!Platform.isMacOS) {
    throw UnsupportedError(
      'Automatic Zvec SDK lookup is currently macOS-only; set '
      'ZVEC_LIBRARY_PATH to a compatible native library.',
    );
  }
  final scratch = await Directory.systemTemp.createTemp('gaamtachi-zvec-sdk-');
  try {
    final libraryPath = await resolveNativeZvecLibrary(
      evaluationProjectRoot(),
      scratch,
    );
    final child = await Process.start(
      Platform.resolvedExecutable,
      [Platform.script.toFilePath(), '--_zvec-library-ready', ...arguments],
      workingDirectory: Directory.current.path,
      environment: {...Platform.environment, 'ZVEC_LIBRARY_PATH': libraryPath},
      mode: ProcessStartMode.inheritStdio,
    );
    exitCode = await child.exitCode;
  } finally {
    if (await scratch.exists()) await scratch.delete(recursive: true);
  }
}

Future<String> resolveNativeZvecLibrary(
  String projectRoot,
  Directory scratch,
) async {
  final architecture = await Process.run('uname', ['-m']);
  if (architecture.exitCode != 0) {
    throw StateError('Unable to determine the macOS CPU architecture');
  }
  final target = switch ((architecture.stdout as String).trim()) {
    'arm64' => 'osx-arm64',
    'x86_64' => 'osx-amd64',
    final value => throw UnsupportedError(
      'Unsupported macOS architecture: $value',
    ),
  };

  final packageConfigFile = File(
    p.join(projectRoot, '.dart_tool', 'package_config.json'),
  );
  final packageConfig = jsonDecode(await packageConfigFile.readAsString());
  final packages = (packageConfig as Map<String, dynamic>)['packages'] as List;
  final zvecPackage = packages.cast<Map<String, dynamic>>().firstWhere(
    (package) => package['name'] == 'zvec',
    orElse: () => throw StateError('zvec is missing from package_config.json'),
  );
  final zvecRoot = packageConfigFile.uri
      .resolve(zvecPackage['rootUri'] as String)
      .toFilePath();
  final sdkManifest =
      jsonDecode(
            await File(
              p.join(zvecRoot, 'tool', 'zvec_sdk.json'),
            ).readAsString(),
          )
          as Map<String, dynamic>;
  final asset =
      (sdkManifest['assets'] as Map<String, dynamic>)[target]
          as Map<String, dynamic>;
  final home = Platform.environment['HOME'];
  if (home == null || home.isEmpty) {
    throw StateError('HOME is unavailable; set ZVEC_LIBRARY_PATH explicitly');
  }
  final cacheRoot =
      Platform.environment['ZVEC_SDK_CACHE'] ??
      p.join(home, '.cache', 'zvec-dart');
  final digest = asset['sha256'] as String;
  final archivePath = p.join(cacheRoot, digest, asset['file'] as String);
  final archiveFile = File(archivePath);
  if (!await archiveFile.exists()) {
    throw FileSystemException(
      'Cached Zvec SDK archive not found; set ZVEC_LIBRARY_PATH to a compatible native library',
      archivePath,
    );
  }
  final archiveBytes = await archiveFile.readAsBytes();
  if (sha256.convert(archiveBytes).toString() != digest) {
    throw FormatException(
      'Cached Zvec SDK archive checksum mismatch: $archivePath',
    );
  }
  final sdkTar = TarDecoder().decodeBytes(
    GZipDecoder().decodeBytes(archiveBytes, verify: true, throwOnError: true),
    verify: true,
    throwOnError: true,
  );
  final nativeEntry = sdkTar.files.firstWhere(
    (entry) => p.posix.normalize(entry.name) == 'lib/libzvec_c_api.dylib',
    orElse: () => throw const FormatException(
      'Zvec SDK archive does not contain lib/libzvec_c_api.dylib',
    ),
  );
  if (!nativeEntry.isFile) {
    throw const FormatException(
      'Zvec native library entry is not a regular file',
    );
  }
  final library = File(p.join(scratch.path, 'libzvec_c_api.dylib'));
  await library.writeAsBytes(nativeEntry.content, flush: true);
  return library.path;
}
