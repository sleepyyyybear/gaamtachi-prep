import 'dart:convert';
import 'dart:io';

import 'package:gaamtachi/content/faq_entry.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';

class RagEvalJsonlWriter {
  RagEvalJsonlWriter._(this._file);

  final RandomAccessFile _file;

  static Future<RagEvalJsonlWriter> open(String path) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    return RagEvalJsonlWriter._(await file.open(mode: FileMode.write));
  }

  Future<void> writeRecord(Map<String, Object?> record) async {
    await _file.writeString('${jsonEncode(record)}\n');
    await _file.flush();
  }

  Future<void> close() => _file.close();
}

class RagEvalExample {
  const RagEvalExample({
    required this.id,
    required this.query,
    required this.relevantIds,
    required this.expectedAnswerContains,
    required this.summary,
  });

  final String id;
  final String query;

  /// Null means unlabelled; an empty set is an explicit no-relevant-result case.
  final Set<int>? relevantIds;
  final List<String> expectedAnswerContains;
  final Map<String, Object?> summary;

  static List<RagEvalExample> parseJsonLines(String content) {
    final examples = <RagEvalExample>[];
    final lines = content.split('\n');
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index].trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      try {
        final decoded = jsonDecode(line);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Each row must be a JSON object');
        }
        examples.add(_fromJson(decoded, index + 1));
      } on FormatException catch (error) {
        throw FormatException('Dataset line ${index + 1}: ${error.message}');
      } on TypeError catch (error) {
        throw FormatException('Dataset line ${index + 1}: $error');
      }
    }
    if (examples.isEmpty) {
      throw const FormatException('Dataset contains no query rows');
    }
    return examples;
  }

  static RagEvalExample _fromJson(Map<String, dynamic> json, int lineNumber) {
    final rawQuery = json['query'];
    if (rawQuery is! String || rawQuery.trim().isEmpty) {
      throw const FormatException('"query" must be a non-empty string');
    }

    final rawId = json['id'];
    if (rawId != null && rawId is! String && rawId is! num) {
      throw const FormatException('"id" must be a string or number');
    }
    final id = (rawId?.toString() ?? 'line-$lineNumber').trim();
    if (id.isEmpty) throw const FormatException('"id" must not be empty');

    Set<int>? relevantIds;
    if (json.containsKey('relevant_ids')) {
      final rawRelevantIds = json['relevant_ids'];
      if (rawRelevantIds is! List || rawRelevantIds.any((id) => id is! int)) {
        throw const FormatException(
          '"relevant_ids" must be an array of integers',
        );
      }
      relevantIds = rawRelevantIds.cast<int>().toSet();
    }

    final rawExpected = json['expected_answer_contains'] ?? const <Object?>[];
    if (rawExpected is! List || rawExpected.any((value) => value is! String)) {
      throw const FormatException(
        '"expected_answer_contains" must be an array of strings',
      );
    }
    final expected = rawExpected.cast<String>();
    if (expected.any((phrase) => phrase.trim().isEmpty)) {
      throw const FormatException(
        '"expected_answer_contains" phrases must not be empty',
      );
    }

    final rawSummary = json['summary'] ?? const <String, Object?>{};
    if (rawSummary is! Map ||
        rawSummary.keys.any((key) => key is! String) ||
        rawSummary.values.any(
          (value) =>
              value != null &&
              value is! String &&
              value is! num &&
              value is! bool,
        )) {
      throw const FormatException(
        '"summary" must be an object containing only string, number, boolean, or null values',
      );
    }
    final summary = Map<String, Object?>.from(rawSummary);
    if (summary['language'] != null && summary['language'] is! String) {
      throw const FormatException('"summary.language" must be a string');
    }

    return RagEvalExample(
      id: id,
      query: rawQuery.trim(),
      relevantIds: relevantIds,
      expectedAnswerContains: List.unmodifiable(expected),
      summary: Map<String, Object?>.unmodifiable(summary),
    );
  }
}

List<RagEvalExample> faqQuestionExamples(Iterable<FaqEntry> entries) {
  final examples = <RagEvalExample>[];
  for (final entry in entries) {
    for (final (language, questions) in [
      ('en', entry.questionsEn),
      ('vi', entry.questionsVi),
    ]) {
      for (var index = 0; index < questions.length; index++) {
        examples.add(
          RagEvalExample(
            id: '${entry.id}-$language-${index + 1}',
            query: questions[index],
            relevantIds: null,
            expectedAnswerContains: const [],
            summary: {'language': language},
          ),
        );
      }
    }
  }
  return List.unmodifiable(examples);
}

class RagEvalOutcome {
  const RagEvalOutcome({
    required this.example,
    required this.searchCalled,
    required this.retrieved,
    required this.searchDuration,
    required this.totalDuration,
    required this.answer,
    required this.citation,
    required this.answerStatus,
    this.error,
  });

  final RagEvalExample example;
  final bool searchCalled;
  final List<RagChunk> retrieved;
  final Duration searchDuration;
  final Duration totalDuration;
  final String? answer;
  final String? citation;
  final String answerStatus;
  final String? error;
}

class RagEvalMetrics {
  const RagEvalMetrics({
    required this.labelledQueries,
    required this.positiveQueries,
    required this.negativeQueries,
    required this.precisionAtK,
    required this.recallAtK,
    required this.hitRateAtK,
    required this.meanReciprocalRank,
    required this.falseAlarmRate,
  });

  final int labelledQueries;
  final int positiveQueries;
  final int negativeQueries;
  final double? precisionAtK;
  final double? recallAtK;
  final double? hitRateAtK;
  final double? meanReciprocalRank;
  final double? falseAlarmRate;

  factory RagEvalMetrics.calculate(
    List<RagEvalOutcome> outcomes, {
    required int topK,
  }) {
    final labelled = outcomes
        .where((outcome) => outcome.example.relevantIds != null)
        .toList();
    var positiveQueries = 0;
    var negativeQueries = 0;
    var retrievedCount = 0;
    var relevantRetrievedCount = 0;
    var totalRelevantCount = 0;
    var hitQueries = 0;
    var reciprocalRankTotal = 0.0;
    var falseAlarmQueries = 0;

    for (final outcome in labelled) {
      final relevantIds = outcome.example.relevantIds!;
      final retrieved = outcome.retrieved.take(topK).toList();
      retrievedCount += retrieved.length;

      if (relevantIds.isEmpty) {
        negativeQueries++;
        if (retrieved.isNotEmpty) falseAlarmQueries++;
        continue;
      }

      positiveQueries++;
      totalRelevantCount += relevantIds.length;
      var firstRelevantRank = 0;
      for (var index = 0; index < retrieved.length; index++) {
        if (relevantIds.contains(retrieved[index].id)) {
          relevantRetrievedCount++;
          if (firstRelevantRank == 0) firstRelevantRank = index + 1;
        }
      }
      if (firstRelevantRank > 0) {
        hitQueries++;
        reciprocalRankTotal += 1 / firstRelevantRank;
      }
    }

    return RagEvalMetrics(
      labelledQueries: labelled.length,
      positiveQueries: positiveQueries,
      negativeQueries: negativeQueries,
      precisionAtK: retrievedCount == 0
          ? null
          : relevantRetrievedCount / retrievedCount,
      recallAtK: totalRelevantCount == 0
          ? null
          : relevantRetrievedCount / totalRelevantCount,
      hitRateAtK: positiveQueries == 0 ? null : hitQueries / positiveQueries,
      meanReciprocalRank: positiveQueries == 0
          ? null
          : reciprocalRankTotal / positiveQueries,
      falseAlarmRate: negativeQueries == 0
          ? null
          : falseAlarmQueries / negativeQueries,
    );
  }
}

class RagEvalAnswerMetrics {
  const RagEvalAnswerMetrics({
    required this.evaluatedQueries,
    required this.expectedPhraseCount,
    required this.matchedPhraseCount,
    required this.exactPhraseMatchRate,
  });

  final int evaluatedQueries;
  final int expectedPhraseCount;
  final int matchedPhraseCount;
  final double? exactPhraseMatchRate;

  factory RagEvalAnswerMetrics.calculate(List<RagEvalOutcome> outcomes) {
    var evaluatedQueries = 0;
    var expectedPhraseCount = 0;
    var matchedPhraseCount = 0;
    var exactQueries = 0;

    for (final outcome in outcomes) {
      final expected = outcome.example.expectedAnswerContains;
      if (expected.isEmpty ||
          (outcome.answerStatus != 'answered' &&
              outcome.answerStatus != 'companion')) {
        continue;
      }
      evaluatedQueries++;
      expectedPhraseCount += expected.length;
      final answer = outcome.answer?.toLowerCase() ?? '';
      final matched = expected
          .where((phrase) => answer.contains(phrase.toLowerCase()))
          .length;
      matchedPhraseCount += matched;
      if (matched == expected.length) exactQueries++;
    }

    return RagEvalAnswerMetrics(
      evaluatedQueries: evaluatedQueries,
      expectedPhraseCount: expectedPhraseCount,
      matchedPhraseCount: matchedPhraseCount,
      exactPhraseMatchRate: evaluatedQueries == 0
          ? null
          : exactQueries / evaluatedQueries,
    );
  }
}
