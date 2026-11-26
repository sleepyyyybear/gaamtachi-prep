import '../models/local_llm_engine.dart';
import 'advisor_gateway.dart';
import 'advisor_guard.dart';
import 'advisor_redactor.dart';
import 'llm_trace.dart';
import 'rag_knowledge_service.dart';

/// On-device implementation of [StagedAdvisorGateway].
///
/// Executes an end-to-end edge AI pipeline:
/// 1. PII Redaction & Sanitization.
/// 2. Asymmetric Domain Gating (clinical vs conversational).
/// 3. Offline RAG retrieval with vector & BM25 hybrid search.
/// 4. Zero-hallucination Clinical Deferral if guideline evidence is insufficient.
/// 5. On-device LLM generation with constitutional prompt grounding.
/// 6. Multi-layer Safety Interception (AdvisorGuard + Profanity/Slur audit).
class EdgeAdvisorGateway implements StagedAdvisorGateway {
  const EdgeAdvisorGateway({
    required this.llm,
    this.rag,
    this.redactor = const AdvisorRedactor(),
    this.guard = const AdvisorGuard(),
    this.trace = const LlmTrace(),
    this.minClinicalRelevanceScore = 0.70,
  });

  final LocalLlmEngine llm;
  final RagKnowledgeService? rag;
  final AdvisorRedactor redactor;
  final AdvisorGuard guard;
  final LlmTrace trace;
  final double minClinicalRelevanceScore;

  static String clinicalDeferralMessage(String? lang) {
    if (lang == 'en') {
      return "I couldn't find verified medical guidelines for this question in Gaâmtachi's offline database. For your safety, please consult a healthcare provider or your local clinic.";
    }
    return 'Mình chưa tìm thấy hướng dẫn y khoa chính xác về câu hỏi này trong cơ sở dữ liệu ngoại tuyến của Gaâmtachi. Để đảm bảo an toàn tuyệt đối cho sức khỏe của bạn, hãy liên hệ bác sĩ hoặc phòng khám gần nhất nhé!';
  }

  static String clinicalDeferralCitation(String? lang) {
    if (lang == 'en') {
      return 'Gaâmtachi Medical Guidelines';
    }
    return 'Hướng dẫn y tế Gaâmtachi';
  }

  static String companionCitation(String? lang) {
    if (lang == 'en') {
      return 'Gaâmtachi Companion';
    }
    return 'Gaâmtachi Bạn Đồng Hành';
  }

  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
  }) => askStaged(question: question, summary: summary);

  @override
  Future<AdvisorReply> askStaged({
    required String question,
    required Map<String, Object?> summary,
    void Function(String stage)? onStage,
  }) async {
    final traceId = trace.start(backend: llm.backendType.name, mode: 'pending');
    if (!llm.isLoaded) {
      trace.event(traceId, 'request.unavailable', {
        'reason': 'model_not_loaded',
      });
      throw const AdvisorUnavailable('offline');
    }

    void reportStage(String stage) {
      trace.event(traceId, 'stage', {'name': stage});
      onStage?.call(stage);
    }

    final lang = summary['language'] as String?;

    // Stage 1: Understanding & Redaction
    reportStage('understanding');
    final redacted = redactor.redact(question).text;
    final isClinical = RagKnowledgeService.isClinicalQuery(redacted);
    trace.event(traceId, 'request.classified', {
      'mode': isClinical ? 'clinical' : 'companion',
      'inputChars': redacted.length,
    });

    if (isClinical) {
      // Stage 2: Searching & Ranking
      reportStage('searching');
      final ragService = rag;
      final chunks = ragService != null
          ? await ragService.search(query: redacted, topK: 3)
          : const <RagChunk>[];

      reportStage('ranking');

      // Zero-hallucination Clinical Deferral policy:
      // If evidence is missing or confidence is below threshold, defer immediately.
      if (chunks.isEmpty || chunks.first.score < minClinicalRelevanceScore) {
        trace.event(traceId, 'request.deferred', {
          'reason': 'insufficient_evidence',
          'matchCount': chunks.length,
          'topScore': chunks.isEmpty ? null : chunks.first.score,
        });
        trace.event(traceId, 'request.complete', {'result': 'deferred'});
        return AdvisorReply(
          clinicalDeferralMessage(lang),
          clinicalDeferralCitation(lang),
        );
      }

      // Stage 3: Grounded Clinical Writing
      reportStage('writing');
      final contextText = RagKnowledgeService.formatContext(chunks);
      final systemPrompt = '''
You are Gaâmtachi, a caring, respectful on-device health companion for PrEP/PEP adherence.
Answer the user's question accurately, concisely, and warmly based ONLY on the verified medical guideline excerpts below.
If the excerpts do not contain the answer, say you do not know and advise visiting a clinic.
Never guess, invent medical dosages, or include URLs, external links, or phone numbers.
''';

      final userPrompt =
          '''
$contextText

User Question: $redacted
Regimen: ${summary['regimen'] ?? 'PrEP'}
''';

      final messages = [
        LlmChatMessage.system(systemPrompt),
        LlmChatMessage.user(userPrompt),
      ];

      final rawOutput = await _completeWithTrace(
        traceId,
        messages,
        const LlmGenerationParams(maxTokens: 512, temperature: 0.2),
      );

      // Stage 4: Output Safety Checking
      reportStage('checking');
      final citations = chunks.map((c) {
        final h = c.heading.trim();
        final version = h.length > 60 ? '${h.substring(0, 57)}…' : h;
        final t = c.title.trim();
        final title = t.length > 120 ? '${t.substring(0, 117)}…' : t;
        return AdvisorCitation(title, version);
      }).toList();

      final problem = guard.problem(rawOutput, citations);
      if (problem != null) {
        trace.event(traceId, 'output.rejected', {'reason': problem});
        if (problem == 'profanity') {
          trace.event(traceId, 'request.complete', {'result': 'rejected'});
          throw const AdvisorUnavailable('badAnswer');
        }
        trace.event(traceId, 'request.complete', {'result': 'deferred'});
        return AdvisorReply(
          clinicalDeferralMessage(lang),
          clinicalDeferralCitation(lang),
        );
      }

      final citationStr = citations
          .take(2)
          .map((c) => c.toString())
          .where((s) => s.isNotEmpty)
          .join(' · ');

      trace.event(traceId, 'output.accepted', {
        'outputChars': rawOutput.trim().length,
        'citationCount': citations.length,
      });
      trace.event(traceId, 'request.complete', {'result': 'answered'});
      return AdvisorReply(
        rawOutput.trim(),
        citationStr.isNotEmpty ? citationStr : clinicalDeferralCitation(lang),
      );
    } else {
      // Conversational / Companion Mode
      reportStage('writing');
      final systemPrompt = '''
You are Gaâmtachi, a friendly, encouraging companion pet.
Chat warmly, give encouragement, or answer general non-medical questions.
Do not give clinical prescriptions or medical diagnoses.
Keep your answers concise, kind, and supportive.
''';

      final userPrompt =
          '''
User message: $redacted
Companion streak: ${summary['streak'] ?? 0} days
''';

      final messages = [
        LlmChatMessage.system(systemPrompt),
        LlmChatMessage.user(userPrompt),
      ];

      final rawOutput = await _completeWithTrace(
        traceId,
        messages,
        const LlmGenerationParams(maxTokens: 256, temperature: 0.7),
      );

      // Output Safety Checking for non-clinical mode (citations not required)
      reportStage('checking');
      const nonClinicalGuard = AdvisorGuard(requireCitations: false);
      final problem = nonClinicalGuard.problem(rawOutput, const []);
      if (problem != null) {
        trace.event(traceId, 'output.rejected', {'reason': problem});
        if (problem == 'profanity') {
          trace.event(traceId, 'request.complete', {'result': 'rejected'});
          throw const AdvisorUnavailable('badAnswer');
        }
        trace.event(traceId, 'request.complete', {'result': 'fallback'});
        return AdvisorReply(
          lang == 'en'
              ? 'I am always here to support your health journey! Reach out whenever you need.'
              : 'Mình luôn ở đây để đồng hành cùng bạn! Cứ nhắn cho mình bất cứ khi nào nhé.',
          companionCitation(lang),
        );
      }

      trace.event(traceId, 'output.accepted', {
        'outputChars': rawOutput.trim().length,
        'citationCount': 0,
      });
      trace.event(traceId, 'request.complete', {'result': 'answered'});
      return AdvisorReply(rawOutput.trim(), companionCitation(lang));
    }
  }

  Future<String> _completeWithTrace(
    String traceId,
    List<LlmChatMessage> messages,
    LlmGenerationParams params,
  ) async {
    trace.prompt(traceId, messages, params);
    trace.event(traceId, 'generation.start');
    final stopwatch = Stopwatch()..start();
    try {
      final output = await llm.complete(messages, params: params);
      stopwatch.stop();
      trace.output(traceId, output, durationMs: stopwatch.elapsedMilliseconds);
      return output;
    } catch (error) {
      stopwatch.stop();
      trace.failure(traceId, 'generation', error);
      rethrow;
    }
  }
}
