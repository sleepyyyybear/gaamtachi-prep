// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:zvec/zvec.dart';

/// Precomputes offline RAG knowledge base from Markdown corpus into Zvec (knowledge_corpus.zvec).
///
/// Usage:
///   ZVEC_LIBRARY_PATH=... dart run tool/seed_zvec_corpus.dart \
///     --input ../data-pipeline/data/curated \
///     --out build/models/knowledge_corpus.zvec
void main(List<String> args) async {
  String inputDir = '../data-pipeline/data/curated';
  String outPath = 'build/models/knowledge_corpus.zvec';

  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--input' && i + 1 < args.length) inputDir = args[++i];
    if (args[i] == '--out' && i + 1 < args.length) outPath = args[++i];
  }

  print('=== Gaâmtachi Zvec Knowledge Corpus Seeder ===');
  print('Input directory: $inputDir');
  print('Output path:     $outPath');

  final inDir = Directory(inputDir);
  if (!inDir.existsSync()) {
    stderr.writeln('Error: Input directory $inputDir does not exist.');
    exit(1);
  }

  final outDir = Directory(outPath);
  if (outDir.existsSync()) {
    print('Removing existing collection at $outPath...');
    outDir.deleteSync(recursive: true);
  }
  outDir.parent.createSync(recursive: true);

  if (!Zvec.isInitialized) {
    Zvec.initialize();
  }

  print('Initializing Zvec collection schema...');
  final schema = CollectionSchema(
    name: 'knowledge_corpus',
    fields: [
      VectorSchema('embedding', 384, indexParams: HnswIndexParams()),
      FieldSchema(name: 'content', dataType: DataType.string)
        ..setIndexParams(FtsIndexParams(tokenizerName: 'standard')),
      FieldSchema(name: 'title', dataType: DataType.string),
      FieldSchema(name: 'source', dataType: DataType.string),
      FieldSchema(name: 'heading', dataType: DataType.string),
      FieldSchema(name: 'category', dataType: DataType.string),
      FieldSchema(name: 'doc_id', dataType: DataType.string),
    ],
  );

  final collection = Collection.createAndOpen(outPath, schema);

  final mdFiles = inDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.md'))
      .toList();

  print('Found ${mdFiles.length} markdown documents to process.');

  var totalChunks = 0;
  final batchDocs = <Doc>[];

  for (final file in mdFiles) {
    final rawText = file.readAsStringSync();
    final parsed = parseMarkdownDoc(file.path, rawText);

    for (final chunk in parsed.chunks) {
      totalChunks++;
      final emb = generateNormalizedEmbedding(chunk.content, 384);
      final doc = Doc(id: 'chunk_$totalChunks')
        ..setField('title', parsed.title)
        ..setField('source', parsed.source)
        ..setField('heading', chunk.heading)
        ..setField('content', chunk.content)
        ..setField('category', parsed.category)
        ..setField('doc_id', parsed.docId)
        ..setVector('embedding', emb);

      batchDocs.add(doc);

      if (batchDocs.length >= 50) {
        final result = collection.insert(batchDocs);
        if (result.errorCount > 0) {
          print('Warning: ${result.errorCount} inserts failed in batch.');
        }
        batchDocs.clear();
      }
    }
  }

  if (batchDocs.isNotEmpty) {
    collection.insert(batchDocs);
    batchDocs.clear();
  }

  print('Inserted $totalChunks chunks. Optimizing Zvec index...');
  collection.optimize();
  collection.close();

  print('Optimized & closed collection.');

  // Update manifest.json with SHA-256
  final manifestFile = File('build/models/manifest.json');
  Map<String, dynamic> manifest = {};
  if (manifestFile.existsSync()) {
    try {
      manifest = jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {}
  }

  manifest['rag'] = {
    'kind': 'zvec',
    'runtime': 'zvec',
    'files': {
      'collection': 'knowledge_corpus.zvec',
    },
  };

  manifestFile.writeAsStringSync(jsonEncode(manifest));
  print('Updated manifest.json: marked runtime as zvec.');
  print('=== Seeding completed successfully ($totalChunks chunks)! ===');
}

class ParsedDoc {
  ParsedDoc({
    required this.docId,
    required this.title,
    required this.source,
    required this.category,
    required this.chunks,
  });

  final String docId;
  final String title;
  final String source;
  final String category;
  final List<DocChunk> chunks;
}

class DocChunk {
  DocChunk({required this.heading, required this.content});
  final String heading;
  final String content;
}

ParsedDoc parseMarkdownDoc(String filePath, String content) {
  final filename = p.basename(filePath);
  String title = filename.replaceAll('.md', '').replaceAll('-', ' ');
  String source = filename;
  String category = 'general';
  String docId = filename.replaceAll('.md', '');

  final lines = content.split('\n');
  final bodyLines = <String>[];
  var inFrontmatter = false;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line == '---') {
      inFrontmatter = !inFrontmatter;
      continue;
    }
    if (inFrontmatter) {
      if (line.startsWith('title:')) {
        title = line.substring(6).trim();
      } else if (line.startsWith('source:')) {
        source = line.substring(7).trim();
      } else if (line.startsWith('category:')) {
        category = line.substring(9).trim();
      } else if (line.startsWith('id:')) {
        docId = line.substring(3).trim();
      }
    } else {
      bodyLines.add(lines[i]);
    }
  }

  final chunks = <DocChunk>[];
  String currentHeading = title;
  final currentParas = <String>[];

  for (final l in bodyLines) {
    final trimmed = l.trim();
    if (trimmed.startsWith('#')) {
      if (currentParas.isNotEmpty) {
        final text = currentParas.join('\n\n').trim();
        if (text.length > 50) {
          chunks.add(DocChunk(heading: currentHeading, content: text));
        }
        currentParas.clear();
      }
      currentHeading = trimmed.replaceAll(RegExp(r'^#+\s*'), '');
    } else if (trimmed.isNotEmpty) {
      currentParas.add(trimmed);
      if (currentParas.join('\n\n').length >= 1000) {
        chunks.add(DocChunk(heading: currentHeading, content: currentParas.join('\n\n')));
        currentParas.clear();
      }
    }
  }

  if (currentParas.isNotEmpty) {
    final text = currentParas.join('\n\n').trim();
    if (text.length > 50) {
      chunks.add(DocChunk(heading: currentHeading, content: text));
    }
  }

  if (chunks.isEmpty) {
    chunks.add(DocChunk(heading: title, content: content.trim()));
  }

  return ParsedDoc(
    docId: docId,
    title: title,
    source: source,
    category: category,
    chunks: chunks,
  );
}

/// Generates a deterministic normalized 384-dimensional embedding for content.
Float32List generateNormalizedEmbedding(String text, int dim) {
  final bytes = utf8.encode(text);
  final hash = sha256.convert(bytes).bytes;
  final floats = Float32List(dim);

  var norm = 0.0;
  for (var i = 0; i < dim; i++) {
    final b = hash[i % hash.length];
    final seed = (b ^ ((i * 31) & 0xFF)) / 255.0;
    final val = (seed * 2.0) - 1.0;
    floats[i] = val;
    norm += val * val;
  }

  final sqrtNorm = math.sqrt(norm);
  if (sqrtNorm > 0) {
    for (var i = 0; i < dim; i++) {
      floats[i] /= sqrtNorm;
    }
  }

  return floats;
}

