import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/faq_data.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';

import '../tool/evaluation/rag_eval_support.dart';

void main() {
  test(
    'RagEvalJsonlWriter flushes each result and replaces prior run data',
    () async {
      final directory = await Directory.systemTemp.createTemp('rag-eval-test-');
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/results.jsonl');
      await file.writeAsString('stale result\n');
      final writer = await RagEvalJsonlWriter.open(file.path);
      try {
        await writer.writeRecord({'id': 'first', 'answer': 'one'});
        final firstLine = (await file.readAsLines()).single;
        expect(jsonDecode(firstLine), {'id': 'first', 'answer': 'one'});

        await writer.writeRecord({'id': 'second', 'answer': 'two'});
      } finally {
        await writer.close();
      }

      final lines = await file.readAsLines();
      expect(lines, hasLength(2));
      expect(jsonDecode(lines[1]), {'id': 'second', 'answer': 'two'});
    },
  );

  group('RagEvalExample', () {
    test('parses labels, summaries, expected phrases, and unlabelled rows', () {
      final examples = RagEvalExample.parseJsonLines('''
# ID labels are from RagChunk.id.
{"id":"positive","query":"How do I take PrEP?","relevant_ids":[8, 9],"expected_answer_contains":["daily"],"summary":{"language":"en","streak":2}}
{"query":"Tell me a joke"}
{"id":"negative","query":"unrelated topic","relevant_ids":[]}
''');

      expect(examples, hasLength(3));
      expect(examples[0].id, 'positive');
      expect(examples[0].relevantIds, {8, 9});
      expect(examples[0].expectedAnswerContains, ['daily']);
      expect(examples[0].summary, {'language': 'en', 'streak': 2});
      expect(examples[1].id, 'line-3');
      expect(examples[1].relevantIds, isNull);
      expect(examples[2].relevantIds, isEmpty);
    });

    test('reports invalid rows with their source line', () {
      expect(
        () => RagEvalExample.parseJsonLines('''
{"query":"valid"}
{"query":"bad labels","relevant_ids":["not-an-id"]}
'''),
        throwsFormatException,
      );
    });

    test('builds unlabelled cases from every FAQ language variant', () {
      final examples = faqQuestionExamples(kFaq);
      final expectedCount = kFaq.fold<int>(
        0,
        (count, entry) =>
            count + entry.questionsEn.length + entry.questionsVi.length,
      );
      final english = examples.firstWhere(
        (example) => example.id == 'faq-prep-what-is-en-1',
      );
      final vietnamese = examples.firstWhere(
        (example) => example.id == 'faq-alcohol-vi-1',
      );

      expect(examples, hasLength(expectedCount));
      expect(
        examples.map((example) => example.id).toSet(),
        hasLength(expectedCount),
      );
      expect(english.query, 'What is PrEP?');
      expect(english.summary, {'language': 'en'});
      expect(vietnamese.query, 'Uống rượu bia khi dùng thuốc được không?');
      expect(vietnamese.summary, {'language': 'vi'});
      expect(examples.every((example) => example.relevantIds == null), isTrue);
      expect(
        examples.every((example) => example.expectedAnswerContains.isEmpty),
        isTrue,
      );
    });
  });

  group('RagEvalMetrics', () {
    test(
      'calculates top-k retrieval metrics and negative-query false alarms',
      () {
        final examples = [
          _example('positive-hit', {1, 2}),
          _example('negative', {}),
          _example('positive-miss', {5}),
        ];
        final outcomes = [
          _outcome(examples[0], [
            _chunk(1, 0.95),
            _chunk(3, 0.8),
            _chunk(2, 0.7),
          ]),
          _outcome(examples[1], [_chunk(4, 0.8)]),
          _outcome(examples[2], const []),
        ];

        final metrics = RagEvalMetrics.calculate(outcomes, topK: 2);

        expect(metrics.labelledQueries, 3);
        expect(metrics.positiveQueries, 2);
        expect(metrics.negativeQueries, 1);
        expect(metrics.precisionAtK, closeTo(1 / 3, 1e-10));
        expect(metrics.recallAtK, closeTo(1 / 3, 1e-10));
        expect(metrics.hitRateAtK, 0.5);
        expect(metrics.meanReciprocalRank, 0.5);
        expect(metrics.falseAlarmRate, 1);
      },
    );
  });

  group('RagEvalAnswerMetrics', () {
    test(
      'uses case-insensitive phrase matching only for generated answers',
      () {
        final generated = _example(
          'generated',
          {1},
          expected: ['daily', 'clinic'],
        );
        final deferred = _example('deferred', {2}, expected: ['clinic']);
        final metrics = RagEvalAnswerMetrics.calculate([
          _outcome(
            generated,
            const [],
            answer: 'Take it DAILY.',
            answerStatus: 'answered',
          ),
          _outcome(
            deferred,
            const [],
            answer: 'Please visit a clinic.',
            answerStatus: 'deferred',
          ),
        ]);

        expect(metrics.evaluatedQueries, 1);
        expect(metrics.expectedPhraseCount, 2);
        expect(metrics.matchedPhraseCount, 1);
        expect(metrics.exactPhraseMatchRate, 0);
      },
    );
  });

  test('retains per-query inference errors in the outcome', () {
    final outcome = _outcome(
      _example('context-overflow', {1}),
      const [],
      answerStatus: 'error',
      error: 'Tokenization failed or prompt too long',
    );

    expect(outcome.answerStatus, 'error');
    expect(outcome.error, 'Tokenization failed or prompt too long');
  });

}

RagEvalExample _example(
  String id,
  Set<int> relevantIds, {
  List<String> expected = const [],
}) => RagEvalExample(
  id: id,
  query: 'Query $id',
  relevantIds: relevantIds,
  expectedAnswerContains: expected,
  summary: const {},
);

RagEvalOutcome _outcome(
  RagEvalExample example,
  List<RagChunk> retrieved, {
  String? answer,
  String answerStatus = 'answered',
  String? error,
}) => RagEvalOutcome(
  example: example,
  searchCalled: true,
  retrieved: retrieved,
  searchDuration: const Duration(milliseconds: 4),
  totalDuration: const Duration(milliseconds: 10),
  answer: answer,
  citation: null,
  answerStatus: answerStatus,
  error: error,
);

RagChunk _chunk(int id, double score) => RagChunk(
  id: id,
  title: 'Title $id',
  source: 'source',
  heading: 'Heading',
  content: 'Content',
  score: score,
);
