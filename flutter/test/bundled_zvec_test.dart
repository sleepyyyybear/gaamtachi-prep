import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/model_catalog.dart';
import 'package:gaamtachi/services/bundled_zvec.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bundled_zvec_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test(
    'installs the bundled collection under the app models directory',
    () async {
      final modelsDir = Directory(p.join(tempDir.path, 'models'));
      expect(await isBundledZvecInstalled(modelsDir: modelsDir), isFalse);
      final collection = await installBundledZvec(modelsDir: modelsDir);

      expect(collection.path, p.join(modelsDir.path, 'knowledge_corpus.zvec'));
      expect(
        await File(p.join(collection.path, 'manifest.3')).exists(),
        isTrue,
      );
      expect(await Directory(p.join(collection.path, '0')).exists(), isTrue);
      final metadataFile = File(
        p.join(modelsDir.path, 'knowledge_corpus.bundle.json'),
      );
      var metadataMatchesManifest = false;
      if (await metadataFile.exists()) {
        final metadata = jsonDecode(
          await metadataFile.readAsString(),
        ) as Map<String, dynamic>;
        final manifest = jsonDecode(
          await rootBundle.loadString(kModelManifestAsset),
        ) as Map<String, dynamic>;
        final embedding = manifest['embedding'] as Map<String, dynamic>;
        final config = embedding['config'] as Map<String, dynamic>;
        metadataMatchesManifest =
            metadata['embedding_model_id'] == config['model_id'] &&
            metadata['embedding_dims'] == config['dims'];
      }
      expect(
        await isBundledZvecInstalled(modelsDir: modelsDir),
        metadataMatchesManifest,
      );
    },
  );
}
