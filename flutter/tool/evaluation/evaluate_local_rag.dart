// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gaamtachi/content/faq_data.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/edge_advisor_gateway.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';
import 'package:gaamtachi/services/zvec_rag_knowledge_service.dart';
import 'package:path/path.dart' as p;
import 'package:zvec/zvec.dart';

import 'openai_compatible_models.dart';
import 'rag_eval_runtime.dart' as runtime;
import 'rag_eval_support.dart';

const _modelInferenceTimeout = Duration(minutes: 3);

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
    final endpointSettings = OpenAiCompatibleModelConfig.fromEnvironment(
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
    stderr.writeln('Evaluation failed: $error');
    stderr.writeln(stackTrace);
    exitCode = 1;
  }
}

const _usage = '''
Run the app's RAG advisor flow with remote OpenAI-compatible inference and local Zvec retrieval.

Usage:
  dart run tool/evaluation/evaluate_local_rag.dart \\
    --dataset tool/evaluation/my_queries.jsonl [options]

  dart run tool/evaluation/evaluate_local_rag.dart \\
    --faq-questions [options]

Options:
  --faq-questions              Use every authored FAQ question in English and
                                Vietnamese instead of a JSONL dataset
  --collection PATH            Extracted Zvec collection or checksummed bundle
                                (defaults to assets/models/knowledge_corpus.zvec.bundle)
  --output PATH                 Write full per-query JSON report
  --jsonl-output PATH           Flush each per-query result as one JSONL line
  --top-k INT                   App retrieval result count (default: 3)
  --sampling-top-k INT          Generation sampler top-k (default: 20)
  --candidate-limit INT         Dense/FTS candidate count (default: 40)
  --min-score FLOAT             Zvec grounded-score cutoff (default: 0.65)
  --defer-score FLOAT            EdgeAdvisorGateway deferral cutoff (default: 0.70)
  --max-tokens INT              Clinical answer token limit (default: 512)
  --temperature FLOAT           Clinical generation temperature (default: 0.7)
  --top-p FLOAT                 Clinical generation top-p (default: 0.8)
  --min-p FLOAT                 Clinical generation min-p (default: 0.0)
  --presence-penalty FLOAT      Clinical generation presence penalty (default: 1.5)
  --seed INT                    Clinical generation seed (default: 42)
  --help                        Show this help

Set OPENAI_API_URL to the shared API base URI (for example, https://host/v1),
and OPENAI_API_KEY when the endpoint requires bearer authentication.
OPENAI_CHAT_MODEL defaults to the endpoint model ID VisionPsy2-850M-q4_k_m-imat
(without the .gguf file extension), and OPENAI_EMBEDDING_MODEL defaults to
embeddinggemma-2-UD-Q4_K_XL; set either variable when the endpoint uses another ID.
The Zvec macOS library is located from the package SDK cache automatically;
set ZVEC_LIBRARY_PATH to override it.
''';

class _Options {
  const _Options({
    required this.datasetPath,
    required this.faqQuestions,
    required this.collectionPath,
    required this.outputPath,
    required this.jsonlOutputPath,
    required this.topK,
    required this.samplingTopK,
    required this.candidateLimit,
    required this.minScore,
    required this.deferScore,
    required this.maxTokens,
    required this.temperature,
    required this.topP,
    required this.minP,
    required this.presencePenalty,
    required this.seed,
    required this.help,
  });

  final String? datasetPath;
  final bool faqQuestions;
  final String? collectionPath;
  final String? outputPath;
  final String? jsonlOutputPath;
  final int topK;
  final int samplingTopK;
  final int candidateLimit;
  final double minScore;
  final double deferScore;
  final int maxTokens;
  final double temperature;
  final double topP;
  final double minP;
  final double presencePenalty;
  final int seed;
  final bool help;

  static _Options parse(List<String> args) {
    final values = <String, String>{};
    var help = false;
    var faqQuestions = false;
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
        'sampling-top-k',
        'candidate-limit',
        'min-score',
        'defer-score',
        'max-tokens',
        'temperature',
        'top-p',
        'min-p',
        'presence-penalty',
        'seed',
      }.contains(name)) {
        throw FormatException('Unknown option: $argument');
      }
      if (values.containsKey(name)) {
        throw FormatException('Option $argument was provided more than once');
      }
      values[name] = args[++index];
    }

    String? requiredPath(String name) {
      final value = values[name];
      if (!help && (value == null || value.trim().isEmpty)) {
        throw FormatException('Required option --$name is missing');
      }
      return value;
    }

    if (!help && faqQuestions == values.containsKey('dataset')) {
      throw const FormatException(
        'Provide exactly one of --dataset or --faq-questions',
      );
    }

    String? outputPath(String name) {
      final value = values[name];
      if (value != null && value.trim().isEmpty) {
        throw FormatException('Option --$name cannot be empty');
      }
      return value;
    }

    final reportPath = outputPath('output');
    final jsonlPath = outputPath('jsonl-output');
    if (reportPath != null &&
        jsonlPath != null &&
        p.equals(p.absolute(reportPath), p.absolute(jsonlPath))) {
      throw const FormatException(
        'Options --output and --jsonl-output must use different paths',
      );
    }

    int integer(String name, int fallback, {int minimum = 1}) {
      final value = values[name];
      if (value == null) return fallback;
      final parsed = int.tryParse(value);
      if (parsed == null || parsed < minimum) {
        throw FormatException('--$name must be an integer >= $minimum');
      }
      return parsed;
    }

    double decimal(
      String name,
      double fallback, {
      required double minimum,
      required double maximum,
      bool minimumExclusive = false,
    }) {
      final value = values[name];
      if (value == null) return fallback;
      final parsed = double.tryParse(value);
      if (parsed == null ||
          !parsed.isFinite ||
          (minimumExclusive ? parsed <= minimum : parsed < minimum) ||
          parsed > maximum) {
        final rangeStart = minimumExclusive ? '>' : '>=';
        throw FormatException(
          '--$name must be $rangeStart $minimum and <= $maximum',
        );
      }
      return parsed;
    }

    return _Options(
      datasetPath: faqQuestions ? null : requiredPath('dataset'),
      faqQuestions: faqQuestions,
      collectionPath: values['collection'],
      outputPath: reportPath,
      jsonlOutputPath: jsonlPath,
      topK: integer('top-k', 3),
      samplingTopK: integer('sampling-top-k', 20, minimum: 0),
      candidateLimit: integer('candidate-limit', 40),
      minScore: decimal('min-score', 0.65, minimum: 0, maximum: 1),
      deferScore: decimal('defer-score', 0.70, minimum: 0, maximum: 1),
      maxTokens: integer('max-tokens', 512),
      temperature: decimal('temperature', 0.7, minimum: 0, maximum: 2),
      topP: decimal(
        'top-p',
        0.8,
        minimum: 0,
        maximum: 1,
        minimumExclusive: true,
      ),
      minP: decimal('min-p', 0.0, minimum: 0, maximum: 1),
      presencePenalty: decimal(
        'presence-penalty',
        1.5,
        minimum: -2,
        maximum: 2,
      ),
      seed: integer('seed', 42, minimum: -0x7fffffff),
      help: help,
    );
  }
}

class _CapturingRagKnowledgeService implements RagKnowledgeService {
  _CapturingRagKnowledgeService(this.delegate);

  final ZvecRagKnowledgeService delegate;
  List<RagChunk> lastResults = const [];
  Duration lastSearchDuration = Duration.zero;
  bool searchWasCalled = false;

  void reset() {
    lastResults = const [];
    lastSearchDuration = Duration.zero;
    searchWasCalled = false;
  }

  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async {
    searchWasCalled = true;
    final stopwatch = Stopwatch()..start();
    try {
      lastResults = await delegate.search(
        query: query,
        topK: topK,
        candidateLimit: candidateLimit,
        minScore: minScore,
        categoryFilter: categoryFilter,
      );
      return lastResults;
    } finally {
      stopwatch.stop();
      lastSearchDuration = stopwatch.elapsed;
    }
  }

  @override
  Future<void> close() => delegate.close();
}

Future<void> _runEvaluation(
  _Options options,
  OpenAiCompatibleModelConfig endpointSettings,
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

  final modelManifestJson = await File(
    p.join(projectRoot, 'assets', 'models', 'manifest.json'),
  ).readAsString();
  final modelManifest = jsonDecode(modelManifestJson) as Map<String, dynamic>;
  final examples = options.faqQuestions
      ? faqQuestionExamples(kFaq)
      : RagEvalExample.parseJsonLines(await datasetFile!.readAsString());
  final embeddingConfig =
      (modelManifest['embedding'] as Map<String, dynamic>)['config']
          as Map<String, dynamic>;
  final embeddingIdentity = embeddingConfig['model_id'] as String;
  final embeddingDims = (embeddingConfig['dims'] as num).toInt();

  final scratch = await Directory.systemTemp.createTemp('gaamtachi-rag-eval-');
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
  final llm = OpenAiCompatibleLlmEngine(
    endpoint: endpoint,
    modelId: endpointSettings.chatModelId,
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
    stderr.writeln(
      'Model inference timeout per query: '
      '${_modelInferenceTimeout.inMilliseconds} ms.',
    );
    stderr.writeln('Chat model: ${endpointSettings.chatModelId}');
    stderr.writeln('Embedding model: ${endpointSettings.embeddingModelId}');
    await llm.initialize(modelPath: endpointSettings.chatModelId);
    rag = await ZvecRagKnowledgeService.open(
      collectionPath: collectionPath,
      embeddingModel: embeddingModel,
    );
    final capturingRag = _CapturingRagKnowledgeService(rag);

    final gateway = EdgeAdvisorGateway(
      llm: llm,
      rag: capturingRag,
      ragTopK: options.topK,
      ragCandidateLimit: options.candidateLimit,
      ragMinScore: options.minScore,
      minClinicalRelevanceScore: options.deferScore,
      clinicalGenerationParams: LlmGenerationParams(
        maxTokens: options.maxTokens,
        temperature: options.temperature,
        topK: options.samplingTopK,
        topP: options.topP,
        minP: options.minP,
        presencePenalty: options.presencePenalty,
        seed: options.seed,
      ),
    );

    final jsonlOutputPath = options.jsonlOutputPath;
    if (jsonlOutputPath != null) {
      final jsonlFile = File(p.absolute(jsonlOutputPath));
      jsonlWriter = await RagEvalJsonlWriter.open(jsonlFile.path);
      stderr.writeln('Incremental JSONL results: ${jsonlFile.path}');
    }

    final outcomes = <RagEvalOutcome>[];
    for (var index = 0; index < examples.length; index++) {
      final example = examples[index];
      capturingRag.reset();
      final summary = <String, Object?>{
        'language': 'en',
        'regimen': 'PrEP',
        'streak': 0,
        ...example.summary,
      };
      stderr.writeln(
        'Round ${index + 1}/${examples.length} input [${example.id}]: '
        '${jsonEncode(example.query)}',
      );
      final stopwatch = Stopwatch()..start();
      AdvisorReply? reply;
      var answerStatus = 'answered';
      String? evaluationError;
      try {
        reply = await gateway
            .askWithProgress(question: example.query, summary: summary)
            .timeout(
              _modelInferenceTimeout,
              onTimeout: () => throw TimeoutException(
                'Model inference exceeded '
                '${_modelInferenceTimeout.inSeconds} seconds '
                'for query ${example.id}.',
              ),
            );
        final language = summary['language'] as String?;
        if (reply.text ==
            EdgeAdvisorGateway.clinicalDeferralMessage(language)) {
          answerStatus = 'deferred';
        } else if (!capturingRag.searchWasCalled) {
          answerStatus = 'companion';
        }
      } on TimeoutException catch (error) {
        answerStatus = 'error';
        evaluationError = error.toString();
      } on OpenAiCompatibleException catch (error) {
        answerStatus = 'error';
        evaluationError = error.toString();
      } finally {
        stopwatch.stop();
      }
      stderr.writeln(
        'Round ${index + 1}/${examples.length} output '
        '[${example.id}; $answerStatus]: ${jsonEncode(reply?.text)}',
      );
      if (evaluationError != null) {
        stderr.writeln('Round error [${example.id}]: $evaluationError');
      }

      final outcome = RagEvalOutcome(
        example: example,
        searchCalled: capturingRag.searchWasCalled,
        retrieved: List.unmodifiable(capturingRag.lastResults),
        searchDuration: capturingRag.lastSearchDuration,
        totalDuration: stopwatch.elapsed,
        answer: reply?.text,
        citation: reply?.citation,
        answerStatus: answerStatus,
        error: evaluationError,
      );
      outcomes.add(outcome);
      await jsonlWriter?.writeRecord(_outcomeJson(outcome));
      stderr.writeln(
        'Completed ${index + 1}/${examples.length}: ${example.id}',
      );
    }

    await _writeReport(
      options,
      outcomes,
      chatModelId: endpointSettings.chatModelId,
      embeddingModelId: endpointSettings.embeddingModelId,
    );
  } finally {
    if (jsonlWriter != null) await jsonlWriter.close();
    if (rag != null) await rag.close();
    await llm.dispose();
    endpoint.close();
    if (Zvec.isInitialized) Zvec.shutdown();
    if (await scratch.exists()) await scratch.delete(recursive: true);
  }
}

Future<void> _writeReport(
  _Options options,
  List<RagEvalOutcome> outcomes, {
  required String chatModelId,
  required String embeddingModelId,
}) async {
  final retrievalMetrics = RagEvalMetrics.calculate(
    outcomes,
    topK: options.topK,
  );
  final answerMetrics = RagEvalAnswerMetrics.calculate(outcomes);
  final searchLatency = _latencyMetrics(
    outcomes
        .where((outcome) => outcome.searchCalled)
        .map((outcome) => outcome.searchDuration.inMicroseconds / 1000)
        .toList(),
  );
  final totalLatency = _latencyMetrics(
    outcomes
        .map((outcome) => outcome.totalDuration.inMicroseconds / 1000)
        .toList(),
  );

  final report = <String, Object?>{
    'query_source': options.faqQuestions ? 'faq_catalog' : 'jsonl_dataset',
    'models': {'llm': chatModelId, 'embedding': embeddingModelId},
    'configuration': {
      'top_k': options.topK,
      'sampling_top_k': options.samplingTopK,
      'candidate_limit': options.candidateLimit,
      'min_score': options.minScore,
      'defer_score': options.deferScore,
      'max_tokens': options.maxTokens,
      'temperature': options.temperature,
      'top_p': options.topP,
      'min_p': options.minP,
      'presence_penalty': options.presencePenalty,
      'seed': options.seed,
    },
    'query_count': outcomes.length,
    'failed_queries': outcomes.where((outcome) => outcome.error != null).length,
    'retrieval_metrics': {
      'labelled_queries': retrievalMetrics.labelledQueries,
      'positive_queries': retrievalMetrics.positiveQueries,
      'negative_queries': retrievalMetrics.negativeQueries,
      'precision_at_k': retrievalMetrics.precisionAtK,
      'recall_at_k': retrievalMetrics.recallAtK,
      'hit_rate_at_k': retrievalMetrics.hitRateAtK,
      'mean_reciprocal_rank': retrievalMetrics.meanReciprocalRank,
      'false_alarm_rate': retrievalMetrics.falseAlarmRate,
    },
    'latency_ms': {'retrieval': searchLatency, 'end_to_end': totalLatency},
    'answer_phrase_heuristic': {
      'evaluated_queries': answerMetrics.evaluatedQueries,
      'expected_phrases': answerMetrics.expectedPhraseCount,
      'matched_phrases': answerMetrics.matchedPhraseCount,
      'exact_phrase_match_rate': answerMetrics.exactPhraseMatchRate,
      'method':
          'case-insensitive substring matching; not a semantic quality score',
    },
    'queries': outcomes.map(_outcomeJson).toList(),
  };
  final prettyJson = const JsonEncoder.withIndent('  ').convert(report);

  final outputPath = options.outputPath;
  if (outputPath != null) {
    final outputFile = File(p.absolute(outputPath));
    await outputFile.parent.create(recursive: true);
    await outputFile.writeAsString('$prettyJson\n', flush: true);
    stdout.writeln('Detailed report written to ${outputFile.path}');
  }

  stdout.writeln('Queries: ${outcomes.length}');
  stdout.writeln(
    'Failed queries: ${outcomes.where((outcome) => outcome.error != null).length}',
  );
  stdout.writeln(
    'Retrieval labels: ${retrievalMetrics.labelledQueries} '
    '(${retrievalMetrics.positiveQueries} positive, '
    '${retrievalMetrics.negativeQueries} negative)',
  );
  stdout.writeln(
    'P@${options.topK}: ${_formatMetric(retrievalMetrics.precisionAtK)}  '
    'Recall@${options.topK}: ${_formatMetric(retrievalMetrics.recallAtK)}  '
    'Hit rate: ${_formatMetric(retrievalMetrics.hitRateAtK)}  '
    'MRR: ${_formatMetric(retrievalMetrics.meanReciprocalRank)}  '
    'False alarms: ${_formatMetric(retrievalMetrics.falseAlarmRate)}',
  );
  stdout.writeln(
    'Latency ms: retrieval p50=${_formatMetric(searchLatency['p50'])}, '
    'p95=${_formatMetric(searchLatency['p95'])}; end-to-end '
    'p50=${_formatMetric(totalLatency['p50'])}, '
    'p95=${_formatMetric(totalLatency['p95'])}',
  );
  if (answerMetrics.evaluatedQueries > 0) {
    stdout.writeln(
      'Answer phrase heuristic: ${answerMetrics.matchedPhraseCount}/'
      '${answerMetrics.expectedPhraseCount} phrases; exact-query rate '
      '${_formatMetric(answerMetrics.exactPhraseMatchRate)} '
      '(${answerMetrics.evaluatedQueries} queries)',
    );
  }
  if (outputPath == null) {
    stdout.writeln('Per-query detail:');
    for (final outcome in outcomes) {
      final ids = outcome.retrieved
          .map((chunk) => '${chunk.id}:${chunk.score.toStringAsFixed(3)}')
          .join(', ');
      stdout.writeln(
        '  ${outcome.example.id} [${outcome.searchCalled ? 'RAG' : 'companion'}; '
        '${outcome.answerStatus}; search=${_milliseconds(outcome.searchDuration)}ms; '
        'total=${_milliseconds(outcome.totalDuration)}ms] '
        'ids=[$ids]',
      );
      if (outcome.answer != null) stdout.writeln('    ${outcome.answer}');
    }
  }
  if (outputPath == null) stdout.writeln(prettyJson);
}

Map<String, Object?> _outcomeJson(RagEvalOutcome outcome) => {
  'id': outcome.example.id,
  'query': outcome.example.query,
  'summary': outcome.example.summary,
  'relevant_ids': outcome.example.relevantIds == null
      ? null
      : (outcome.example.relevantIds!.toList()..sort()),
  'searched': outcome.searchCalled,
  'route': outcome.searchCalled ? 'clinical_rag' : 'companion',
  'answer_status': outcome.answerStatus,
  'expected_answer_contains': outcome.example.expectedAnswerContains,
  'search_latency_ms': _milliseconds(outcome.searchDuration),
  'end_to_end_latency_ms': _milliseconds(outcome.totalDuration),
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
  'answer': outcome.answer,
  'citation': outcome.citation,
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
