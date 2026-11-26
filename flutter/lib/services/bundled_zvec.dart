import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/model_loader.dart' show modelDirectory;
import '../models/model_catalog.dart';

const String kBundledZvecAsset = 'assets/models/knowledge_corpus.zvec.bundle';
const String kBundledZvecHashAsset = '$kBundledZvecAsset.sha256';
const String kBundledZvecDirectoryName = 'knowledge_corpus.zvec';

Future<Directory> installBundledZvec({
  Directory? modelsDir,
  AssetBundle? assetBundle,
}) async {
  final dir = modelsDir ?? await modelDirectory();
  await dir.create(recursive: true);
  final destination = Directory(p.join(dir.path, kBundledZvecDirectoryName));
  final marker = File('${destination.path}.bundle.sha256');

  final bundle = assetBundle ?? rootBundle;
  final expectedHash = (await bundle.loadString(kBundledZvecHashAsset)).trim();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash)) {
    throw FormatException('Bundled Zvec archive checksum is invalid');
  }
  final data = await bundle.load(kBundledZvecAsset);
  final compressed = data.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  final actualHash = await _sha256(compressed);
  if (actualHash != expectedHash) {
    throw FormatException('Bundled Zvec archive SHA-256 does not match');
  }
  if (await destination.exists() && await marker.exists()) {
    if ((await marker.readAsString()).trim() == actualHash) {
      return destination;
    }
  }

  final tarBytes = GZipDecoder().decodeBytes(
    compressed,
    maxOutputSize: 64 * 1024 * 1024,
    verify: true,
    throwOnError: true,
  );
  final archive = TarDecoder().decodeBytes(
    tarBytes,
    verify: true,
    throwOnError: true,
  );
  final staging = Directory(
    p.join(dir.path, '.$kBundledZvecDirectoryName.installing'),
  );
  if (await staging.exists()) await staging.delete(recursive: true);
  await staging.create(recursive: true);

  try {
    List<int>? metadataBytes;
    for (final entry in archive.files) {
      if (entry.isSymbolicLink || entry.isHardLink) {
        throw FormatException('Zvec archive contains a link entry');
      }
      final name = p.posix.normalize(entry.name);
      if (p.posix.basename(name).startsWith('._')) continue;
      if (name == kBundledZvecMetadataFile) {
        if (!entry.isFile) {
          throw FormatException('Zvec bundle metadata is not a file');
        }
        metadataBytes = entry.content;
        final metadata = jsonDecode(utf8.decode(metadataBytes));
        if (metadata is! Map<String, dynamic> ||
            metadata['embedding_model_id'] is! String ||
            metadata['embedding_dims'] is! num ||
            metadata['format_version'] != 1) {
          throw FormatException('Zvec bundle metadata is invalid');
        }
        continue;
      }
      if (name == kBundledZvecDirectoryName) continue;
      final prefix = '$kBundledZvecDirectoryName/';
      if (p.posix.isAbsolute(name) || !name.startsWith(prefix)) {
        throw FormatException('Unexpected Zvec archive path: ${entry.name}');
      }
      final relative = name.substring(prefix.length);
      if (relative.isEmpty ||
          relative == '.' ||
          relative == '..' ||
          relative.startsWith('../')) {
        throw FormatException('Invalid Zvec archive path: ${entry.name}');
      }
      final output = p.normalize(
        p.joinAll([staging.path, ...p.posix.split(relative)]),
      );
      if (!p.isWithin(staging.path, output)) {
        throw FormatException('Zvec archive path escapes destination');
      }
      if (entry.isDirectory) {
        await Directory(output).create(recursive: true);
      } else if (entry.isFile) {
        final file = File(output);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.content, flush: true);
      }
    }

    if (!await File(p.join(staging.path, 'manifest.3')).exists()) {
      throw FormatException('Bundled Zvec collection is incomplete');
    }
    if (await destination.exists()) await destination.delete(recursive: true);
    await staging.rename(destination.path);
    await marker.writeAsString(actualHash, flush: true);
    final metadataFile = File(p.join(dir.path, kBundledZvecMetadataFile));
    if (metadataBytes == null) {
      if (await metadataFile.exists()) await metadataFile.delete();
    } else {
      await metadataFile.writeAsBytes(metadataBytes, flush: true);
    }
    return destination;
  } catch (_) {
    if (await staging.exists()) await staging.delete(recursive: true);
    rethrow;
  }
}

Future<bool> isBundledZvecInstalled({
  Directory? modelsDir,
  AssetBundle? assetBundle,
}) async {
  final dir = modelsDir ?? await modelDirectory();
  final bundle = assetBundle ?? rootBundle;
  try {
    final expectedHash = (await bundle.loadString(
      kBundledZvecHashAsset,
    )).trim();
    final destination = Directory(p.join(dir.path, kBundledZvecDirectoryName));
    final marker = File('${destination.path}.bundle.sha256');
    final metadataFile = File(p.join(dir.path, kBundledZvecMetadataFile));
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedHash) ||
        !await File(p.join(destination.path, 'manifest.3')).exists() ||
        !await marker.exists() ||
        (await marker.readAsString()).trim() != expectedHash ||
        !await metadataFile.exists()) {
      return false;
    }
    final metadata = jsonDecode(await metadataFile.readAsString());
    final modelManifest = jsonDecode(
      await bundle.loadString(kModelManifestAsset),
    );
    if (metadata is! Map<String, dynamic> ||
        modelManifest is! Map<String, dynamic> ||
        metadata['format_version'] != 1) {
      return false;
    }
    final embedding = modelManifest['embedding'];
    final config = embedding is Map<String, dynamic>
        ? embedding['config']
        : null;
    if (config is! Map<String, dynamic>) return false;
    return metadata['embedding_model_id'] == config['model_id'] &&
        metadata['embedding_dims'] == config['dims'];
  } catch (_) {
    return false;
  }
}

Future<String> _sha256(List<int> bytes) async {
  final digest = await crypto.Sha256().hash(bytes);
  return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
