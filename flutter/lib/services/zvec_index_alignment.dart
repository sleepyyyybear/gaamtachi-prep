import 'dart:io';

import 'package:path/path.dart' as p;

const zvecPortableIndexAlignment = 16 * 1024;

Future<void> verifyZvecIndexAlignment(Directory collectionDirectory) async {
  if (!await collectionDirectory.exists()) {
    throw FileSystemException(
      'Zvec collection directory does not exist',
      collectionDirectory.path,
    );
  }

  final indexFiles = <File>[];
  await for (final entity in collectionDirectory.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File &&
        RegExp(
          r'^embedding\.index\.\d+\.proxima$',
        ).hasMatch(p.basename(entity.path))) {
      indexFiles.add(entity);
    }
  }

  if (indexFiles.isEmpty) {
    throw StateError('Zvec collection has no HNSW vector index files');
  }

  for (final file in indexFiles) {
    final size = await file.length();
    if (size == 0 || size % zvecPortableIndexAlignment != 0) {
      throw StateError(
        'Zvec vector index ${p.relative(file.path, from: collectionDirectory.path)} '
        'is $size bytes; expected a nonzero size divisible by '
        '$zvecPortableIndexAlignment bytes for portable 16 KiB page alignment',
      );
    }
  }
}
