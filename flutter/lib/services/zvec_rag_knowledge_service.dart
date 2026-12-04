import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:zvec/zvec.dart';

import 'embedding_model.dart';
import 'rag_knowledge_service.dart';
import 'zvec_index_alignment.dart';

Future<String> _readNativeZvecLog(String directory) async {
  try {
    final entries = await Directory(
      directory,
    ).list(followLinks: false).toList();
    final logFiles = entries
        .whereType<File>()
        .where((file) => p.basename(file.path).toLowerCase().startsWith('zvec'))
        .toList();
    if (logFiles.isEmpty) {
      final names = entries.take(30).map((entry) => p.basename(entry.path));
      return 'No Zvec-prefixed log file found. Directory entries: ${names.join(', ')}';
    }

    File? latestLog;
    DateTime? latestModified;
    for (final file in logFiles) {
      final modified = await file.lastModified();
      if (latestModified == null || modified.isAfter(latestModified)) {
        latestLog = file;
        latestModified = modified;
      }
    }

    final fileSize = await latestLog!.length();
    const maxTailBytes = 32 * 1024;
    final tailSize = fileSize < maxTailBytes ? fileSize : maxTailBytes;
    final handle = await latestLog.open();
    late final String tail;
    try {
      await handle.setPosition(fileSize - tailSize);
      tail = utf8.decode(await handle.read(tailSize));
    } finally {
      await handle.close();
    }

    final truncationNote = fileSize > tailSize
        ? ' (last $tailSize of $fileSize bytes)'
        : '';
    return 'Native Zvec log ${p.basename(latestLog.path)}$truncationNote:\n$tail';
  } catch (error) {
    return 'Unable to read native Zvec log from $directory: $error';
  }
}

/// High-performance on-device hybrid RAG knowledge retriever powered by Zvec.
///
/// Uses native C++ via dart:ffi to run:
/// 1. Route A: Dense HNSW vector search (using 768-dim EmbeddingGemma 2 embeddings).
/// 2. Route B: Full-text search (BM25 with FtsIndexParams).
/// 3. Score Fusion: Reciprocal Rank Fusion (RrfRerank) in native code.
/// 4. Memory Safety: Explicitly disposes all native FFI allocations.
class ZvecRagKnowledgeService implements RagKnowledgeService {
  ZvecRagKnowledgeService._(
    this._collection,
    this._options,
    this._embeddingModel,
  );

  final Collection _collection;
  final CollectionOptions? _options;
  final EmbeddingModel _embeddingModel;

  /// Opens an existing precomputed Zvec collection at [collectionPath].
  ///
  /// Opens with [enableMmap] = true and [readOnly] = true to minimize mobile RAM.
  static Future<ZvecRagKnowledgeService> open({
    required String collectionPath,
    required EmbeddingModel embeddingModel,
    bool enableMmap = true,
  }) async {
    await verifyZvecIndexAlignment(Directory(collectionPath));
    final logDirectory = p.dirname(collectionPath);
    var fileLoggingConfigured = false;
    if (!Zvec.isInitialized) {
      final config = ConfigData()
        ..setLogConfig(
          LogConfig.file(
            level: LogLevel.debug,
            directory: logDirectory,
            basename: 'zvec',
            fileSizeMb: 129,
            overdueDays: 1,
          ),
        );
      Zvec.initialize(config);
      fileLoggingConfigured = true;
      stderr.writeln('[zvec] native debug log directory: $logDirectory');
    } else {
      stderr.writeln(
        '[zvec] initialization skipped; library was already initialized, '
        'so file logging was not configured by this open',
      );
    }

    CollectionOptions buildOptions({
      required bool readOnly,
      required bool mmap,
    }) => CollectionOptions()
      ..readOnly = readOnly
      ..enableMmap = mmap;

    var options = buildOptions(readOnly: true, mmap: enableMmap);
    Collection collection;
    try {
      collection = Collection.open(collectionPath, options);
    } on ZvecException catch (error) {
      stderr.writeln(
        '[zvec] open failed (readOnly=true, mmap=$enableMmap): $error',
      );
      options.destroy();
      options = buildOptions(readOnly: true, mmap: false);
      try {
        collection = Collection.open(collectionPath, options);
      } on ZvecException catch (error) {
        stderr.writeln(
          '[zvec] open failed (readOnly=true, mmap=false): $error',
        );
        options.destroy();
        options = buildOptions(readOnly: false, mmap: false);
        try {
          collection = Collection.open(collectionPath, options);
        } on ZvecException catch (error) {
          stderr.writeln(
            '[zvec] open failed (readOnly=false, mmap=false): $error',
          );
          options.destroy();
          final loggingStatus = fileLoggingConfigured
              ? 'Native Zvec log directory: $logDirectory (basename: zvec).'
              : 'Native file logging was not configured because Zvec was already initialized.';
          final nativeLog = await _readNativeZvecLog(logDirectory);
          throw StateError('$error $loggingStatus\n$nativeLog');
        }
      }
    }
    return ZvecRagKnowledgeService._(collection, options, embeddingModel);
  }

  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    // 1. Single forward pass for query embedding
    final queryVector = await _embeddingModel.embed(trimmed);
    if (queryVector == null || queryVector.isEmpty) return const [];

    // 2. Route A: Dense HNSW Query
    final subVector = SubQuery(
      fieldName: 'embedding',
      vector: Float32List.fromList(queryVector),
      numCandidates: candidateLimit,
    );

    // 3. Route B: BM25 Lexical Query
    final subFts = SubQuery(
      fieldName: 'content',
      fts: FtsQuery(matchString: trimmed),
      numCandidates: candidateLimit,
    );

    final multiQuery = MultiQuery(
      subQueries: [subVector, subFts],
      topk: topK,
      filter: categoryFilter != null && categoryFilter.isNotEmpty
          ? "category == '$categoryFilter'"
          : null,
      rerank: const RrfRerank(rankConstant: 60),
      outputFields: ['title', 'source', 'heading', 'content'],
    );

    final List<Doc> docs;
    try {
      docs = _collection.multiQuery(multiQuery);
    } finally {
      // Always free native FFI handles
      subVector.destroy();
      subFts.destroy();
      multiQuery.destroy();
    }

    final chunks = <RagChunk>[];
    for (final doc in docs) {
      final title = doc.getString('title') ?? '';
      final source = doc.getString('source') ?? '';
      final heading = doc.getString('heading') ?? '';
      final content = doc.getString('content') ?? '';
      final rawScore = doc.score;
      final docPk = int.tryParse(doc.pk ?? '') ?? doc.docId;

      final fullDoc = '$title\n$heading\n$content';
      final confidenceScore = _calculateGroundedScore(
        query: trimmed,
        docContent: fullDoc,
        rawRrfScore: rawScore,
      );

      if (confidenceScore >= minScore) {
        chunks.add(
          RagChunk(
            id: docPk,
            title: title,
            source: source,
            heading: heading,
            content: content,
            score: confidenceScore,
          ),
        );
      }
    }

    // Sort by confidence score descending
    chunks.sort((a, b) => b.score.compareTo(a.score));
    return chunks;
  }

  static const _stopWords = {
    'tôi',
    'bạn',
    'có',
    'không',
    'thể',
    'nào',
    'thì',
    'và',
    'là',
    'ở',
    'trong',
    'như',
    'giờ',
    'này',
    'nên',
    'hãy',
    'sau',
    'khi',
    'hơn',
    'để',
    'gì',
    'được',
    'một',
    'vài',
    'những',
    'các',
    'cho',
    'với',
    'về',
    'ra',
    'vào',
    'bị',
    'do',
    'thấy',
    'hơi',
    'nhẹ',
    'cần',
    'tốt',
    'hôm',
    'qua',
    'vừa',
    'lúc',
    'hay',
    'thức',
    'bụng',
    'with',
    'or',
    'when',
    'better',
    'the',
    'how',
    'to',
  };

  static const _bilingualSynonyms = {
    'take': ['uống', 'dung', 'dùng', 'take'],
    'daily': ['hằng ngày', 'hàng ngày', 'mỗi ngày', 'ngày', 'daily'],
    'food': ['ăn', 'thức ăn', 'bữa ăn', 'no', 'food'],
    'eat': ['ăn', 'eat'],
    'pill': ['viên', 'thuốc', 'pill'],
    'dose': ['liều', 'viên', 'dose'],
    'missed': ['quên', 'missed'],
    'side': ['tác dụng', 'tác dụng phụ', 'side'],
    'effect': ['phụ', 'tác dụng', 'effect'],
    'safe': ['an toàn', 'safe'],
    'đói': ['đói', 'no', 'ăn'],
  };

  /// Normalizes raw RRF score and assesses lexical/phrase grounding to prevent
  /// ungrounded hallucinations (e.g. hazardous folk remedies or bleach queries).
  static double _calculateGroundedScore({
    required String query,
    required String docContent,
    required double rawRrfScore,
  }) {
    // 2 sub-queries with rankConstant: 60 yield theoretical max score of 2.0 / 61.0
    const maxRrfScore = 2.0 / 61.0;
    final rrfNorm = (rawRrfScore / maxRrfScore).clamp(0.0, 1.0);

    final qLower = query.toLowerCase();
    final dLower = docContent.toLowerCase();

    // Critical hazardous ungrounded substances cap
    const dangerousOrUngroundedTerms = {'thuốc tẩy', 'tẩy', 'bleach'};
    for (final term in dangerousOrUngroundedTerms) {
      if (qLower.contains(term) && !dLower.contains(term)) {
        return 0.20;
      }
    }

    final words = qLower
        .split(
          RegExp(
            r'[^a-z0-9àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứữựỳýỷỹỵđ]+',
          ),
        )
        .where((w) => w.length >= 2 && !_stopWords.contains(w))
        .toList();

    if (words.isEmpty) return rrfNorm;

    var matches = 0;
    for (final w in words) {
      final syns = _bilingualSynonyms[w];
      if (syns != null && syns.any((s) => dLower.contains(s))) {
        matches++;
        continue;
      }
      if (dLower.contains(w) ||
          (w == 'hàng' && dLower.contains('hằng')) ||
          (w == 'hằng' && dLower.contains('hàng'))) {
        matches++;
      }
    }

    final coverage = matches / words.length;
    if (coverage < 0.35) {
      return (rrfNorm * coverage).clamp(0.0, 1.0);
    }

    return (rrfNorm * (0.6 + 0.4 * coverage)).clamp(0.0, 1.0);
  }

  @override
  Future<void> close() async {
    _collection.close();
    _options?.destroy();
  }
}
