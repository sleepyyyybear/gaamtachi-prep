// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:gaamtachi/services/zvec_index_alignment.dart';
import 'package:zvec/zvec.dart';

const _bundleName = 'knowledge_corpus.zvec.bundle';
const _collectionName = 'knowledge_corpus.zvec';
const _metadataName = 'knowledge_corpus.bundle.json';
const _metadataVersion = 1;
const _scalarFieldNames = [
  'content',
  'title',
  'source',
  'heading',
  'category',
  'doc_id',
];

/// Checks the bundled Zvec index before it is deployed to a device.
///
/// Run `dart run tool/check_zvec_index.dart` from the project root. Pass a
/// bundle file or extracted collection directory to check that copy instead.
/// The matching macOS Zvec SDK archive must be in its package cache, or
/// `ZVEC_LIBRARY_PATH` can point at a compatible native library.
Future<void> main(List<String> arguments) async {
  if (arguments.length == 2 && arguments.first == '--_native-check') {
    await _runNativeCheck(arguments[1]);
    return;
  }
  if (arguments.length == 1 && arguments.single == '--help') {
    print(
      'Usage: dart run tool/check_zvec_index.dart [bundle-file-or-collection-directory]',
    );
    return;
  }
  if (arguments.length > 1 ||
      (arguments.isNotEmpty && arguments.first == '--_native-check')) {
    stderr.writeln(
      'Usage: dart run tool/check_zvec_index.dart [bundle-file-or-collection-directory]',
    );
    exitCode = 64;
    return;
  }

  final projectRoot = _projectRoot();
  final scratch = await Directory.systemTemp.createTemp('zvec-index-check-');
  try {
    final collectionPath = arguments.isEmpty
        ? await _extractBundle(projectRoot, scratch)
        : await _resolveCollectionPath(projectRoot, scratch, arguments.single);
    await _checkCollectionFiles(collectionPath);

    final libraryPath = await _resolveNativeLibrary(projectRoot, scratch);
    print('Zvec native library: $libraryPath');
    final child = await Process.run(
      Platform.resolvedExecutable,
      [Platform.script.toFilePath(), '--_native-check', collectionPath],
      workingDirectory: projectRoot,
      environment: {...Platform.environment, 'ZVEC_LIBRARY_PATH': libraryPath},
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    stdout.write(child.stdout);
    stderr.write(child.stderr);
    exitCode = child.exitCode;
    if (exitCode == 0) {
      print(
        'PASS: collection opened and all index component checks succeeded.',
      );
    }
  } catch (error, stackTrace) {
    stderr.writeln('FAIL: $error');
    stderr.writeln(stackTrace);
    exitCode = 1;
  } finally {
    if (await scratch.exists()) await scratch.delete(recursive: true);
  }
}

Future<void> _runNativeCheck(String collectionPath) async {
  var initialized = false;
  try {
    Zvec.initialize(
      ConfigData()..setLogConfig(LogConfig.console(level: LogLevel.debug)),
    );
    initialized = true;
    final runtimeVersion = Zvec.version;
    print('Zvec runtime version: $runtimeVersion');
    final lockedVersion = _lockedZvecVersion(_projectRoot());
    final normalizedRuntimeVersion = runtimeVersion.startsWith('v')
        ? runtimeVersion.substring(1)
        : runtimeVersion;
    if (normalizedRuntimeVersion != lockedVersion) {
      throw StateError(
        'Zvec runtime version $runtimeVersion does not match pubspec.lock $lockedVersion',
      );
    }
    _openAndQuery(collectionPath);
  } catch (error, stackTrace) {
    stderr.writeln('FAIL: $error');
    stderr.writeln(stackTrace);
    exitCode = 1;
  } finally {
    if (initialized) Zvec.shutdown();
  }
}

String _projectRoot() => p.dirname(p.dirname(Platform.script.toFilePath()));

String _lockedZvecVersion(String projectRoot) {
  final lockFile = File(p.join(projectRoot, 'pubspec.lock'));
  final lines = lockFile.readAsLinesSync();
  final packageStart = lines.indexOf('  zvec:');
  if (packageStart < 0) {
    throw FormatException(
      'pubspec.lock does not contain a locked zvec version',
    );
  }
  for (var index = packageStart + 1; index < lines.length; index++) {
    final line = lines[index];
    if (line.startsWith('  ') && !line.startsWith('    ')) break;
    final versionMatch = RegExp(
      r'''^    version:\s*["']?([^"'\s]+)''',
    ).firstMatch(line);
    if (versionMatch != null) return versionMatch.group(1)!;
  }
  throw FormatException('pubspec.lock does not contain a locked zvec version');
}

Future<String> _resolveCollectionPath(
  String projectRoot,
  Directory scratch,
  String inputPath,
) async {
  final absolutePath = p.absolute(inputPath);
  if (await FileSystemEntity.type(absolutePath) == FileSystemEntityType.file) {
    return _extractBundle(projectRoot, scratch, bundlePath: absolutePath);
  }
  return absolutePath;
}

Future<String> _extractBundle(
  String projectRoot,
  Directory scratch, {
  String? bundlePath,
}) async {
  final assetDirectory = p.join(projectRoot, 'assets', 'models');
  final inputBundlePath = bundlePath ?? p.join(assetDirectory, _bundleName);
  final bundle = await File(inputBundlePath).readAsBytes();
  final expectedHash = (await File(
    '$inputBundlePath.sha256',
  ).readAsString()).trim();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
    throw FormatException(
      'Invalid bundle SHA-256 sidecar: $inputBundlePath.sha256',
    );
  }
  final actualHash = sha256.convert(bundle).toString();
  if (actualHash != expectedHash) {
    throw FormatException(
      'Bundle SHA-256 mismatch: expected $expectedHash, got $actualHash',
    );
  }
  print('Bundle SHA-256 verified: $actualHash');

  final tarBytes = GZipDecoder().decodeBytes(
    bundle,
    maxOutputSize: 64 * 1024 * 1024,
    verify: true,
    throwOnError: true,
  );
  final archive = TarDecoder().decodeBytes(
    tarBytes,
    verify: true,
    throwOnError: true,
  );
  final collectionDirectory = Directory(p.join(scratch.path, _collectionName));
  await collectionDirectory.create(recursive: true);

  List<int>? metadataBytes;
  for (final entry in archive.files) {
    if (entry.isSymbolicLink || entry.isHardLink) {
      throw FormatException('Zvec bundle contains a link entry: ${entry.name}');
    }
    final name = p.posix.normalize(entry.name);
    if (p.posix.basename(name).startsWith('._')) continue;
    if (name == _metadataName) {
      if (!entry.isFile) {
        throw FormatException('Zvec bundle metadata is not a file');
      }
      metadataBytes = entry.content;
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
      p.joinAll([collectionDirectory.path, ...p.posix.split(relative)]),
    );
    if (!p.isWithin(collectionDirectory.path, outputPath)) {
      throw FormatException('Zvec bundle path escapes the temporary directory');
    }
    if (entry.isDirectory) {
      await Directory(outputPath).create(recursive: true);
    } else if (entry.isFile) {
      final output = File(outputPath);
      await output.parent.create(recursive: true);
      await output.writeAsBytes(entry.content, flush: true);
    } else {
      throw FormatException('Unsupported Zvec bundle entry: ${entry.name}');
    }
  }

  if (metadataBytes == null) {
    throw FormatException('Zvec bundle is missing $_metadataName');
  }
  _verifyBundleMetadata(metadataBytes, assetDirectory);
  print(
    'Bundle extracted to a temporary directory: ${collectionDirectory.path}',
  );
  return collectionDirectory.path;
}

void _verifyBundleMetadata(List<int> bytes, String assetDirectory) {
  final metadata = jsonDecode(utf8.decode(bytes));
  final manifest = jsonDecode(
    File(p.join(assetDirectory, 'manifest.json')).readAsStringSync(),
  );
  if (metadata is! Map<String, dynamic> ||
      manifest is! Map<String, dynamic> ||
      metadata['format_version'] != _metadataVersion) {
    throw FormatException('Zvec bundle metadata is invalid');
  }
  final embedding = manifest['embedding'];
  final config = embedding is Map<String, dynamic> ? embedding['config'] : null;
  if (config is! Map<String, dynamic> ||
      metadata['embedding_model_id'] != config['model_id'] ||
      metadata['embedding_dims'] != config['dims']) {
    throw FormatException(
      'Zvec bundle embedding metadata does not match assets/models/manifest.json',
    );
  }
  print(
    'Bundle metadata verified: ${metadata['embedding_model_id']} '
    '(${metadata['embedding_dims']} dimensions)',
  );
}

Future<void> _checkCollectionFiles(String collectionPath) async {
  final collection = Directory(collectionPath);
  if (!await collection.exists()) {
    throw FileSystemException(
      'Collection directory does not exist',
      collectionPath,
    );
  }
  final fileSizes = <String, int>{};
  final directories = <String>{};
  await for (final entity in collection.list(
    recursive: true,
    followLinks: false,
  )) {
    final relativePath = p.posix.normalize(
      p.relative(entity.path, from: collectionPath),
    );
    switch (await FileSystemEntity.type(entity.path, followLinks: false)) {
      case FileSystemEntityType.file:
        final size = await File(entity.path).length();
        fileSizes[relativePath] = size;
        final fileName = p.posix.basename(relativePath);
        if (size == 0 &&
            fileName != 'LOCK' &&
            fileName != 'LOG' &&
            !fileName.endsWith('.log')) {
          throw FileSystemException(
            'Collection data file is empty',
            entity.path,
          );
        }
      case FileSystemEntityType.directory:
        directories.add(relativePath);
      case FileSystemEntityType.link:
        throw FileSystemException(
          'Collection contains a symbolic link; validate a regular copy',
          entity.path,
        );
      default:
        throw FileSystemException(
          'Unsupported collection filesystem entry',
          entity.path,
        );
    }
  }

  void requireComponent(bool condition, String component) {
    if (!condition) {
      throw StateError('Collection is missing a valid $component component');
    }
  }

  final vectorFiles = fileSizes.keys
      .where(
        (path) =>
            RegExp(r'(^|/)embedding\.index\.\d+\.proxima$').hasMatch(path),
      )
      .toList();
  final scalarFiles = fileSizes.keys
      .where((path) => RegExp(r'(^|/)scalar\.\d+\.ipc$').hasMatch(path))
      .toList();
  final deletionFiles = fileSizes.keys
      .where((path) => RegExp(r'^del\.\d+$').hasMatch(path))
      .toList();
  final ftsDirectories = directories
      .where((path) => RegExp(r'(^|/)fts\.\d+\.rocksdb$').hasMatch(path))
      .toList();
  final idMapDirectories = directories
      .where((path) => RegExp(r'(^|/)idmap\.\d+$').hasMatch(path))
      .toList();

  requireComponent(fileSizes['manifest.3'] != null, 'collection manifest');
  requireComponent(vectorFiles.isNotEmpty, 'vector index');
  await verifyZvecIndexAlignment(collection);
  requireComponent(scalarFiles.isNotEmpty, 'scalar data');
  requireComponent(deletionFiles.isNotEmpty, 'deletion bitmap');
  requireComponent(ftsDirectories.isNotEmpty, 'full-text index');
  requireComponent(idMapDirectories.isNotEmpty, 'ID-map database');

  for (final databaseDirectory in [...ftsDirectories, ...idMapDirectories]) {
    final currentPath = p.posix.join(databaseDirectory, 'CURRENT');
    requireComponent(
      fileSizes[currentPath] != null,
      '$databaseDirectory CURRENT',
    );
    final manifestName = (await File(
      p.joinAll([collectionPath, ...p.posix.split(currentPath)]),
    ).readAsString()).trim();
    if (!RegExp(r'^MANIFEST-\d+$').hasMatch(manifestName)) {
      throw FormatException(
        'Invalid RocksDB CURRENT file: $currentPath points to $manifestName',
      );
    }
    final manifestPath = p.posix.join(databaseDirectory, manifestName);
    requireComponent(
      fileSizes[manifestPath] != null && fileSizes[manifestPath]! > 0,
      '$databaseDirectory RocksDB manifest',
    );
  }

  print(
    'Collection files verified: ${fileSizes.length} files; '
    'vector=${vectorFiles.length}, scalar=${scalarFiles.length}, '
    'FTS databases=${ftsDirectories.length}, '
    'ID-map databases=${idMapDirectories.length}, '
    'deletion bitmaps=${deletionFiles.length}, manifest.3 present.',
  );
}

Future<String> _resolveNativeLibrary(
  String projectRoot,
  Directory scratch,
) async {
  final overridePath = Platform.environment['ZVEC_LIBRARY_PATH'];
  if (overridePath != null && overridePath.isNotEmpty) {
    final library = File(overridePath);
    if (!await library.exists()) {
      throw FileSystemException(
        'ZVEC_LIBRARY_PATH does not exist',
        overridePath,
      );
    }
    return library.absolute.path;
  }
  if (!Platform.isMacOS) {
    throw UnsupportedError(
      'Host-side bundle checking currently requires macOS; set '
      'ZVEC_LIBRARY_PATH to a compatible Zvec native library.',
    );
  }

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
  final sdkArchiveFile = File(archivePath);
  if (!await sdkArchiveFile.exists()) {
    throw FileSystemException(
      'Cached Zvec SDK archive not found; set ZVEC_LIBRARY_PATH to a '
      'compatible native library',
      archivePath,
    );
  }
  final sdkArchiveBytes = await sdkArchiveFile.readAsBytes();
  if (sha256.convert(sdkArchiveBytes).toString() != digest) {
    throw FormatException(
      'Cached Zvec SDK archive checksum mismatch: $archivePath',
    );
  }

  final sdkTar = TarDecoder().decodeBytes(
    GZipDecoder().decodeBytes(
      sdkArchiveBytes,
      verify: true,
      throwOnError: true,
    ),
    verify: true,
    throwOnError: true,
  );
  final nativeEntry = sdkTar.files.firstWhere(
    (entry) => p.posix.normalize(entry.name) == 'lib/libzvec_c_api.dylib',
    orElse: () => throw FormatException(
      'Zvec SDK archive does not contain lib/libzvec_c_api.dylib',
    ),
  );
  if (!nativeEntry.isFile) {
    throw FormatException('Zvec native library entry is not a regular file');
  }
  final library = File(p.join(scratch.path, 'libzvec_c_api.dylib'));
  await library.writeAsBytes(nativeEntry.content, flush: true);
  return library.path;
}

void _openAndQuery(String collectionPath) {
  const attempts = [
    (readOnly: true, mmap: true),
    (readOnly: true, mmap: false),
    (readOnly: false, mmap: false),
  ];
  final failures = <String>[];
  Collection? collection;
  CollectionOptions? openedOptions;

  for (final attempt in attempts) {
    final options = CollectionOptions()
      ..readOnly = attempt.readOnly
      ..enableMmap = attempt.mmap;
    final mode = 'readOnly=${attempt.readOnly}, mmap=${attempt.mmap}';
    try {
      collection = Collection.open(collectionPath, options);
      openedOptions = options;
      print('Collection opened ($mode).');
      break;
    } catch (error) {
      options.destroy();
      if (error is! ZvecException) rethrow;
      failures.add('$mode: $error');
      stderr.writeln('Open failed ($mode): $error');
    }
  }
  if (collection == null) {
    throw StateError(
      'All collection open attempts failed:\n${failures.join('\n')}',
    );
  }

  try {
    final stats = collection.stats;
    late final int docCount;
    late final Map<String, double> indexes;
    try {
      docCount = stats.docCount;
      indexes = stats.indexes;
      print('Documents: $docCount; indexes: $indexes');
    } finally {
      stats.destroy();
    }
    if (docCount == 0) throw StateError('Collection has no documents');
    if (indexes.isEmpty ||
        indexes.values.any(
          (completeness) => !completeness.isFinite || completeness < 1.0,
        )) {
      throw StateError(
        'One or more registered indexes are incomplete: $indexes',
      );
    }

    final schema = collection.schema;
    try {
      final embeddingField = schema.getField('embedding');
      if (embeddingField == null || !embeddingField.isDenseVector) {
        throw StateError('Collection has no dense "embedding" vector field');
      }
      final dimension = embeddingField.dimension;
      if (dimension <= 0) {
        throw StateError('Invalid embedding dimension: $dimension');
      }
      final component = 1 / math.sqrt(dimension);
      final query = VectorQuery(
        fieldName: 'embedding',
        vector: Float32List.fromList(List.filled(dimension, component)),
        topk: docCount,
        includeVector: true,
        outputFields: [..._scalarFieldNames, 'embedding'],
      );
      final hits = <Doc>[];
      try {
        hits.addAll(collection.query(query));
      } finally {
        query.destroy();
      }
      final hitCount = hits.length;
      final primaryKeys = <String>{};
      try {
        for (final hit in hits) {
          final primaryKey = hit.pk;
          if (primaryKey == null || !primaryKeys.add(primaryKey)) {
            throw StateError(
              'Vector search returned a missing or duplicate ID',
            );
          }
          final vector = hit.getVector('embedding');
          if (vector == null ||
              vector.length != dimension ||
              vector.any((value) => !value.isFinite)) {
            throw StateError(
              'Document $primaryKey has an invalid $dimension-dimensional vector',
            );
          }
          _verifyScalarFields(hit, primaryKey);
        }
      } finally {
        for (final hit in hits) {
          hit.destroy();
        }
      }
      if (hitCount != docCount) {
        throw StateError(
          'Vector index returned $hitCount of $docCount documents',
        );
      }
      print(
        'Vector index passed: $hitCount/$docCount documents; '
        'all vectors and scalar fields are readable.',
      );

      final fetchedDocs = collection.fetch(
        primaryKeys.toList(),
        outputFields: _scalarFieldNames,
        includeVector: false,
      );
      try {
        final fetchedIds = <String>{};
        for (final doc in fetchedDocs) {
          final primaryKey = doc.pk;
          if (primaryKey == null || !fetchedIds.add(primaryKey)) {
            throw StateError('ID-map fetch returned a missing or duplicate ID');
          }
          _verifyScalarFields(doc, primaryKey);
        }
        if (fetchedIds.length != docCount ||
            !fetchedIds.containsAll(primaryKeys)) {
          throw StateError(
            'ID-map/scalar fetch returned ${fetchedIds.length} of $docCount documents',
          );
        }
      } finally {
        for (final doc in fetchedDocs) {
          doc.destroy();
        }
      }
      print('ID-map and scalar data passed: fetched all $docCount documents.');

      final fts = FtsQuery(matchString: 'tránh thai');
      final ftsHits = <Doc>[];
      try {
        final ftsQuery = VectorQuery.fts(
          fieldName: 'content',
          fts: fts,
          topk: docCount,
          outputFields: _scalarFieldNames,
        );
        try {
          ftsHits.addAll(collection.query(ftsQuery));
        } finally {
          ftsQuery.destroy();
        }
      } finally {
        fts.destroy();
      }
      try {
        if (ftsHits.isEmpty) {
          throw StateError('Full-text search returned no hits for its probe');
        }
        for (final hit in ftsHits) {
          final primaryKey = hit.pk ?? '<unknown>';
          if (!hit.score.isFinite || hit.score <= 0) {
            throw StateError(
              'Full-text result $primaryKey has an invalid BM25 score: ${hit.score}',
            );
          }
          if ((hit.getString('content') ?? '').isEmpty) {
            throw StateError('FTS result $primaryKey has no readable content');
          }
        }
      } finally {
        for (final hit in ftsHits) {
          hit.destroy();
        }
      }
      print(
        'Full-text index passed: ${ftsHits.length} matching documents with '
        'valid BM25 scores.',
      );
    } finally {
      schema.destroy();
    }
  } finally {
    collection.close();
    openedOptions?.destroy();
  }
}

void _verifyScalarFields(Doc document, String primaryKey) {
  for (final fieldName in _scalarFieldNames) {
    final value = document.getString(fieldName);
    if (value == null || value.trim().isEmpty) {
      throw StateError(
        'Document $primaryKey has no readable "$fieldName" scalar value',
      );
    }
  }
}
