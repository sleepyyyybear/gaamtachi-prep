// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:gaamtachi/content/faq_data.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';
import 'package:gaamtachi/services/zvec_rag_knowledge_service.dart';
import 'package:path/path.dart' as p;
import 'package:zvec/zvec.dart';

import 'openai_compatible_models.dart';
import 'rag_eval_runtime.dart' as runtime;
import 'rag_eval_support.dart';

Future<void> main(List<String> arguments) async {
  final hasResolvedZvecLibrary =
      arguments.isNotEmpty && arguments.first == '--_zvec-library-ready';
  final cliArguments = hasResolvedZvecLibrary
      ? arguments.skip(1).toList()
      : arguments;

  try {
    final options = _Options.parse(cliArguments);
    if (options.help) {
      stdout.writeln(_usage);
      return;
    }
    final endpointSettings = _EmbeddingEndpointSettings.fromEnvironment(
      Platform.environment,
    );

    final overridePath = Platform.environment['ZVEC_LIBRARY_PATH'];
    if (!hasResolvedZvecLibrary &&
        (overridePath == null || overridePath.isEmpty)) {
      await runtime.runWithZvecLibrary(arguments);
      return;
    }
    if (overridePath != null && overridePath.isNotEmpty) {
      if (!await File(overridePath).exists()) {
        throw FileSystemException(
          'ZVEC_LIBRARY_PATH does not exist',
          overridePath,
        );
      }
    }

    await _runEvaluation(options, endpointSettings);
  } catch (error, stackTrace) {
    stderr.writeln('Zvec retrieval evaluation failed: $error');
    stderr.writeln(stackTrace);
    exitCode = 1;
  }
}

const _usage = '''
Evaluate only the app's local Zvec hybrid retrieval (dense + full-text + RRF).

Usage:
  dart run tool/evaluation/evaluate_zvec_retrieval.dart \\
    --dataset tool/evaluation/retrieval_queries.jsonl [options]

  dart run tool/evaluation/evaluate_zvec_retrieval.dart \\
    --faq-questions [options]

Options:
  --dataset PATH          JSONL query set with optional relevant_ids labels
  --faq-questions         Use all English and Vietnamese FAQ question variants
  --collection PATH       Extracted Zvec collection or checksummed bundle
  --output PATH           Write aggregate JSON report
  --jsonl-output PATH     Flush each query result as one JSONL line
  --top-k INT             Number of retrieved passages (default: 3)
  --candidate-limit INT   Dense/FTS candidate count (default: 40)
  --min-score FLOAT       Grounded-score cutoff, between 0 and 1 (default: 0.65)
  --help                  Show this help

Set OPENAI_API_URL to the shared API base URI (for example, https://host/v1),
OPENAI_EMBEDDING_MODEL to the deployed embedding model ID, and OPENAI_API_KEY
when the endpoint requires bearer authentication. Chat model configuration is
not used by this retrieval-only command.
The Zvec macOS library is located from the package SDK cache automatically;
set ZVEC_LIBRARY_PATH to override that lookup.
''';

class _Options {
  const _Options({
    required this.datasetPath,
    required this.faqQuestions,
    required this.collectionPath,
    required this.outputPath,
    required this.jsonlOutputPath,
    required this.topK,
    required this.candidateLimit,
    required this.minScore,
    required this.help,
  });

  final String? datasetPath;
  final bool faqQuestions;
  final String? collectionPath;
  final String? outputPath;
  final String? jsonlOutputPath;
  final int topK;
  final int candidateLimit;
  final double minScore;
  final bool help;

  static _Options parse(List<String> args) {
    final values = <String, String>{};
    var faqQuestions = false;
    var help = false;
    for (var index = 0; index < args.length; index++) {
      final argument = args[index];
      if (argument == '--help' || argument == '-h') {
        help = true;
        continue;
      }
      if (argument == '--faq-questions') {
        if (faqQuestions) {
          throw const FormatException(
            'Option --faq-questions was provided more than once',
          );
        }
        faqQuestions = true;
        continue;
      }
      if (!argument.startsWith('--')) {
        throw FormatException('Unexpected argument: $argument');
      }
      if (index + 1 >= args.length || args[index + 1].startsWith('--')) {
        throw FormatException('Missing value for $argument');
      }
      final name = argument.substring(2);
      if (!const {
        'dataset',
        'collection',
        'output',
        'jsonl-output',
        'top-k',
        'candidate-limit',
        'min-score',
      }.contains(name)) {
        throw FormatException('Unknown option: $argument');
      }
      if (values.containsKey(name)) {
        throw FormatException('Option $argument was provided more than once');
      }
      values[name] = args[++index];
    }

    if (!help && (faqQuestions == values.containsKey('dataset'))) {
      throw const FormatException(
        'Provide exactly one of --dataset or --faq-questions',
      );
    }

    String? optionalPath(String name) {
      final value = values[name];
      if (value != null && value.trim().isEmpty) {
        throw FormatException('Option --$name cannot be empty');
      }
      return value;
    }

    int positiveInt(String name, int defaultValue) {
      final value = values[name];
      if (value == null) return defaultValue;
      final parsed = int.tryParse(value);
      if (parsed == null || parsed <= 0) {
        throw FormatException('Option --$name must be a positive integer');
      }
      return parsed;
    }

    double scoreThreshold() {
      final value = values['min-score'];
      if (value == null) return 0.65;
      final parsed = double.tryParse(value);
      if (parsed == null || !parsed.isFinite || parsed < 0 || parsed > 1) {
        throw const FormatException(
          'Option --min-score must be a finite number between 0 and 1',
        );
      }
      return parsed;
    }

    return _Options(
      datasetPath: optionalPath('dataset'),
      faqQuestions: faqQuestions,
      collectionPath: optionalPath('collection'),
      outputPath: optionalPath('output'),
      jsonlOutputPath: optionalPath('jsonl-output'),
      topK: positiveInt('top-k', 3),
      candidateLimit: positiveInt('candidate-limit', 40),
      minScore: scoreThreshold(),
      help: help,
    );
  }
}

class _EmbeddingEndpointSettings {
  const _EmbeddingEndpointSettings({
    required this.baseUrl,
    required this.embeddingModelId,
    required this.apiKey,
  });

  final String baseUrl;
  final String embeddingModelId;
  final String? apiKey;

  factory _EmbeddingEndpointSettings.fromEnvironment(
    Map<String, String> environment,
  ) {
    String requiredValue(String name) {
      final value = environment[name]?.trim();
      if (value == null || value.isEmpty) {
        throw StateError('Set $name in the environment before evaluation.');
      }
      return value;
    }

    final baseUrl = requiredValue('OPENAI_API_URL');
    OpenAiCompatibleEndpoint.validateBaseUrl(baseUrl);
    final apiKey = environment['OPENAI_API_KEY']?.trim();
    return _EmbeddingEndpointSettings(
      baseUrl: baseUrl,
      embeddingModelId: requiredValue('OPENAI_EMBEDDING_MODEL'),
      apiKey: apiKey == null || apiKey.isEmpty ? null : apiKey,
    );
  }
}

Future<void> _runEvaluation(
  _Options options,
  _EmbeddingEndpointSettings endpointSettings,
) async {
  final projectRoot = runtime.evaluationProjectRoot();
  final datasetFile = options.datasetPath == null
      ? null
      : File(p.absolute(options.datasetPath!));
  if (datasetFile != null && !await datasetFile.exists()) {
    throw FileSystemException(
      'Required input file not found',
      datasetFile.path,
    );
  }

  final manifest =
      jsonDecode(
            await File(
              p.join(projectRoot, 'assets', 'models', 'manifest.json'),
            ).readAsString(),
          )
          as Map<String, dynamic>;
  final embeddingConfig =
      (manifest['embedding'] as Map<String, dynamic>)['config']
          as Map<String, dynamic>;
  final embeddingIdentity = embeddingConfig['model_id'] as String;
  final embeddingDims = (embeddingConfig['dims'] as num).toInt();
  final examples = options.faqQuestions
      ? faqQuestionExamples(kFaq)
      : RagEvalExample.parseJsonLines(await datasetFile!.readAsString());

  final scratch = await Directory.systemTemp.createTemp(
    'gaamtachi-zvec-retrieval-eval-',
  );
  final endpoint = OpenAiCompatibleEndpoint.fromBaseUrl(
    endpointSettings.baseUrl,
    apiKey: endpointSettings.apiKey,
  );
  final embeddingModel = OpenAiCompatibleEmbeddingModel(
    endpoint: endpoint,
    endpointModelId: endpointSettings.embeddingModelId,
    id: embeddingIdentity,
    dims: embeddingDims,
  );
  ZvecRagKnowledgeService? rag;
  RagEvalJsonlWriter? jsonlWriter;
  try {
    final collectionPath = await runtime.resolveZvecCollectionPath(
      projectRoot,
      scratch,
      options.collectionPath,
      embeddingModelId: embeddingIdentity,
      embeddingDims: embeddingDims,
    );
    stderr.writeln('Embedding model: ${endpointSettings.embeddingModelId}');
    stderr.writeln('Query count: ${examples.length}');
    stderr.writeln(
      'Retrieval settings: top-k=${options.topK}, '
      'candidate-limit=${options.candidateLimit}, min-score=${options.minScore}',
    );
    rag = await ZvecRagKnowledgeService.open(
      collectionPath: collectionPath,
      embeddingModel: embeddingModel,
    );

    final outputJsonlPath = options.jsonlOutputPath;
    if (outputJsonlPath != null) {
      final jsonlFile = File(p.absolute(outputJsonlPath));
      jsonlWriter = await RagEvalJsonlWriter.open(jsonlFile.path);
      stderr.writeln('Incremental JSONL results: ${jsonlFile.path}');
    }

    final outcomes = <RagEvalOutcome>[];
    for (var index = 0; index < examples.length; index++) {
      final example = examples[index];
      stderr.writeln(
        'Round ${index + 1}/${examples.length} input [${example.id}]: '
        '${jsonEncode(example.query)}',
      );
      final stopwatch = Stopwatch()..start();
      List<RagChunk> retrieved = const [];
      String? evaluationError;
      try {
        retrieved = await rag.search(
          query: example.query,
          topK: options.topK,
          candidateLimit: options.candidateLimit,
          minScore: options.minScore,
        );
      } catch (error) {
        evaluationError = error.toString();
      } finally {
        stopwatch.stop();
      }

      final outcome = RagEvalOutcome(
        example: example,
        searchCalled: true,
        retrieved: List.unmodifiable(retrieved),
        searchDuration: stopwatch.elapsed,
        totalDuration: stopwatch.elapsed,
        answer: null,
        citation: null,
        answerStatus: 'not_applicable',
        error: evaluationError,
      );
      outcomes.add(outcome);
      final record = _outcomeJson(outcome);
      await jsonlWriter?.writeRecord(record);
      stderr.writeln(
        'Round ${index + 1}/${examples.length} output [${example.id}]: '
        '${jsonEncode(record['retrieved'])}',
      );
      if (evaluationError != null) {
        stderr.writeln('Round error [${example.id}]: $evaluationError');
      }
      stderr.writeln(
        'Completed ${index + 1}/${examples.length}: ${example.id}',
      );
    }

    await _writeReport(
      options,
      outcomes,
      endpointSettings,
      embeddingIdentity,
      embeddingDims,
    );
  } finally {
    if (jsonlWriter != null) await jsonlWriter.close();
    if (rag != null) await rag.close();
    endpoint.close();
    if (Zvec.isInitialized) Zvec.shutdown();
    if (await scratch.exists()) await scratch.delete(recursive: true);
  }
}

Future<void> _writeReport(
  _Options options,
  List<RagEvalOutcome> outcomes,
  _EmbeddingEndpointSettings endpointSettings,
  String embeddingIdentity,
  int embeddingDims,
) async {
  final metrics = RagEvalMetrics.calculate(outcomes, topK: options.topK);
  final latency = _latencyMetrics(
    outcomes.map((outcome) => _milliseconds(outcome.searchDuration)).toList(),
  );
  final report = <String, Object?>{
    'evaluation': 'zvec_retrieval',
    'embedding_model': endpointSettings.embeddingModelId,
    'corpus_embedding_identity': embeddingIdentity,
    'embedding_dimensions': embeddingDims,
    'settings': {
      'top_k': options.topK,
      'candidate_limit': options.candidateLimit,
      'min_score': options.minScore,
    },
    'query_count': outcomes.length,
    'failed_queries': outcomes.where((outcome) => outcome.error != null).length,
    'retrieval_metrics': {
      'labelled_queries': metrics.labelledQueries,
      'positive_queries': metrics.positiveQueries,
      'negative_queries': metrics.negativeQueries,
      'precision_at_k': metrics.precisionAtK,
      'recall_at_k': metrics.recallAtK,
      'hit_rate_at_k': metrics.hitRateAtK,
      'mean_reciprocal_rank': metrics.meanReciprocalRank,
      'false_alarm_rate': metrics.falseAlarmRate,
      'note':
          'Metrics use labelled queries only; failed searches count as misses.',
    },
    'latency_ms': latency,
    'results': outcomes.map(_outcomeJson).toList(),
  };
  final json = const JsonEncoder.withIndent('  ').convert(report);
  final outputPath = options.outputPath;
  if (outputPath != null) {
    final outputFile = File(p.absolute(outputPath));
    await outputFile.parent.create(recursive: true);
    await outputFile.writeAsString('$json\n', flush: true);
    stdout.writeln('Detailed report written to ${outputFile.path}');
  }

  stdout.writeln('Queries: ${outcomes.length}');
  stdout.writeln(
    'Failed searches: ${outcomes.where((outcome) => outcome.error != null).length}',
  );
  stdout.writeln(
    'Retrieval labels: ${metrics.labelledQueries} '
    '(${metrics.positiveQueries} positive, ${metrics.negativeQueries} negative)',
  );
  stdout.writeln(
    'P@${options.topK}: ${_formatMetric(metrics.precisionAtK)}  '
    'Recall@${options.topK}: ${_formatMetric(metrics.recallAtK)}  '
    'Hit rate: ${_formatMetric(metrics.hitRateAtK)}  '
    'MRR: ${_formatMetric(metrics.meanReciprocalRank)}  '
    'False alarms: ${_formatMetric(metrics.falseAlarmRate)}',
  );
  stdout.writeln(
    'Search latency ms: mean=${_formatMetric(latency['mean'])}, '
    'p50=${_formatMetric(latency['p50'])}, p95=${_formatMetric(latency['p95'])}',
  );
  if (outputPath == null) stdout.writeln(json);
}

Map<String, Object?> _outcomeJson(RagEvalOutcome outcome) => {
  'id': outcome.example.id,
  'query': outcome.example.query,
  'relevant_ids': outcome.example.relevantIds == null
      ? null
      : (outcome.example.relevantIds!.toList()..sort()),
  'search_latency_ms': _milliseconds(outcome.searchDuration),
  'retrieved': outcome.retrieved
      .map(
        (chunk) => {
          'id': chunk.id,
          'score': chunk.score,
          'title': chunk.title,
          'heading': chunk.heading,
          'source': chunk.source,
          'content': chunk.content,
        },
      )
      .toList(),
  'error': outcome.error,
};

Map<String, double?> _latencyMetrics(List<double> values) {
  if (values.isEmpty) return {'mean': null, 'p50': null, 'p95': null};
  final sorted = values.toList()..sort();
  double percentile(double value) =>
      sorted[(value * (sorted.length - 1)).round()];
  return {
    'mean': values.reduce((sum, value) => sum + value) / values.length,
    'p50': percentile(0.5),
    'p95': percentile(0.95),
  };
}

double _milliseconds(Duration duration) => duration.inMicroseconds / 1000;

String _formatMetric(num? value) =>
    value == null ? 'n/a' : value.toStringAsFixed(3);
