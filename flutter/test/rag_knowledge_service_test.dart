import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';

void main() {
  group('RagKnowledgeService formatting & utility tests', () {
    test('formatContext formats chunks with excerpts and titles', () {
      const chunks = [
        RagChunk(
          id: 1,
          title: 'PrEP Guidelines',
          source: 'https://who.int/prep',
          heading: 'Dosage and Timing',
          content: 'Take one tablet daily at the same time.',
          score: 0.92,
        ),
        RagChunk(
          id: 2,
          title: 'Side Effects',
          source: 'https://who.int/side-effects',
          heading: '',
          content: 'Mild nausea can occur during the first few days.',
          score: 0.85,
        ),
      ];

      final formatted = RagKnowledgeService.formatContext(chunks);
      expect(formatted, contains('Relevant medical guideline excerpts:'));
      expect(formatted, contains('--- Excerpt [1] (PrEP Guidelines > Dosage and Timing) ---'));
      expect(formatted, contains('Take one tablet daily at the same time.'));
      expect(formatted, contains('--- Excerpt [2] (Side Effects) ---'));
      expect(formatted, contains('Mild nausea can occur during the first few days.'));
    });

    test('formatContext handles empty list gracefully', () {
      expect(RagKnowledgeService.formatContext([]), isEmpty);
    });

    test('RagChunk toString includes id and formatted score', () {
      const chunk = RagChunk(
        id: 42,
        title: 'Title',
        source: 'Source',
        heading: 'Heading',
        content: 'Content',
        score: 0.8876,
      );

      expect(chunk.toString(), 'RagChunk(id: 42, score: 0.888, title: Title)');
    });
  });
}
