import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/zvec_index_alignment.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('zvec_alignment_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('accepts vector index files aligned to 16 KiB', () async {
    final index = File(p.join(tempDir.path, '0', 'embedding.index.4.proxima'));
    await index.parent.create(recursive: true);
    await index.writeAsBytes(List<int>.filled(zvecPortableIndexAlignment, 0));

    await expectLater(verifyZvecIndexAlignment(tempDir), completes);
  });

  test('rejects vector index files aligned only to 4 KiB', () async {
    final index = File(p.join(tempDir.path, '0', 'embedding.index.4.proxima'));
    await index.parent.create(recursive: true);
    await index.writeAsBytes(List<int>.filled(4 * 1024, 0));

    await expectLater(
      verifyZvecIndexAlignment(tempDir),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('portable 16 KiB page alignment'),
        ),
      ),
    );
  });
}
