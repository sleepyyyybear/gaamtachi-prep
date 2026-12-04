
/// One retrieved knowledge passage grounded in the precomputed corpus.
class RagChunk {
  const RagChunk({
    required this.id,
    required this.title,
    required this.source,
    required this.heading,
    required this.content,
    required this.score,
  });

  final int id;
  final String title;
  final String source;
  final String heading;
  final String content;
  final double score;

  @override
  String toString() => 'RagChunk(id: $id, score: ${score.toStringAsFixed(3)}, title: $title)';
}

/// Abstract contract for on-device RAG Knowledge Retrievers.
///
/// Implementations operate on a precomputed read-only Zvec database
/// containing passages, dense embeddings, and lexical search indices.
///
/// **Zero on-device indexing is required.**
abstract class RagKnowledgeService {
  /// Searches the precomputed knowledge base for the most relevant passages.
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  });

  /// Closes database connection or native handles.
  Future<void> close();

  /// Formats retrieved chunks into a standard RAG context block for LLM prompts.
  static String formatContext(List<RagChunk> chunks) {
    if (chunks.isEmpty) return '';
    final buffer = StringBuffer('Relevant medical guideline excerpts:\n');
    for (var i = 0; i < chunks.length; i++) {
      final c = chunks[i];
      final headingPart = c.heading.isNotEmpty ? ' > ${c.heading}' : '';
      buffer.writeln('--- Excerpt [${i + 1}] (${c.title}$headingPart) ---');
      buffer.writeln(c.content.trim());
      buffer.writeln();
    }
    return buffer.toString().trim();
  }
}
