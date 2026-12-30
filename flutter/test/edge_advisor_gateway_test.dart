import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/advisor_redactor.dart';
import 'package:gaamtachi/services/edge_advisor_gateway.dart';
import 'package:gaamtachi/services/llm_trace.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';

class MockLocalLlmEngine implements LocalLlmEngine {
  MockLocalLlmEngine({
    this.loaded = true,
    this.completeResponse = 'Uống 1 viên mỗi ngày cùng một khung giờ cố định.',
  });

  bool loaded;
  String completeResponse;
  final List<List<LlmChatMessage>> capturedMessages = [];
  LlmGenerationParams? lastParams;

  @override
  LlmBackendType get backendType => LlmBackendType.mlxSwift;

  @override
  bool get isLoaded => loaded;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
    loaded = true;
  }

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async {
    capturedMessages.add(messages);
    lastParams = params;
    return completeResponse;
  }

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async* {
    yield completeResponse;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    loaded = false;
  }
}

class MockRagKnowledgeService implements RagKnowledgeService {
  MockRagKnowledgeService({this.results = const []});

  List<RagChunk> results;
  String? lastQuery;
  int? lastTopK;
  int? lastCandidateLimit;
  double? lastMinScore;

  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async {
    lastQuery = query;
    lastTopK = topK;
    lastCandidateLimit = candidateLimit;
    lastMinScore = minScore;
    return results;
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('EdgeAdvisorGateway', () {
    test(
      'throws AdvisorUnavailable("offline") when llm is not loaded',
      () async {
        final llm = MockLocalLlmEngine(loaded: false);
        final gateway = EdgeAdvisorGateway(llm: llm);

        expect(
          () => gateway.ask(question: 'Chào bạn', summary: {}),
          throwsA(
            isA<AdvisorUnavailable>().having(
              (e) => e.reason,
              'reason',
              'offline',
            ),
          ),
        );
      },
    );

    test(
      'clinical query with high confidence retrieved evidence generates grounded answer',
      () async {
        final llm = MockLocalLlmEngine(
          completeResponse:
              'Bạn nên uống thuốc PrEP mỗi ngày một viên vào một giờ cố định.',
        );
        final rag = MockRagKnowledgeService(
          results: const [
            RagChunk(
              id: 1,
              title: 'Hướng dẫn PrEP Quốc Gia',
              source: 'moh_prep.md',
              heading: 'Liều dùng hàng ngày',
              content: 'Uống một viên mỗi ngày.',
              score: 0.88,
            ),
          ],
        );

        final stages = <String>[];
        final gateway = EdgeAdvisorGateway(llm: llm, rag: rag);

        final reply = await gateway.askWithProgress(
          question: 'Uống PrEP hàng ngày như thế nào?',
          summary: {'regimen': 'PrEP daily', 'language': 'vi'},
          onStage: stages.add,
        );

        expect(stages, ['understanding', 'searching', 'ranking', 'writing']);
        expect(rag.lastQuery, contains('PrEP'));
        expect(
          reply.text,
          'Bạn nên uống thuốc PrEP mỗi ngày một viên vào một giờ cố định.',
        );
        expect(reply.citation, contains('Hướng dẫn PrEP Quốc Gia'));
        expect(llm.capturedMessages, isNotEmpty);
        expect(
          llm.capturedMessages.first.last.text,
          contains('Hướng dẫn PrEP Quốc Gia'),
        );
        expect(
          llm.capturedMessages.first.first.text,
          contains('Trả lời bằng tiếng Việt, 1-3 câu ngắn, dưới 50 từ.'),
        );
        expect(
          llm.capturedMessages.first.first.text,
          contains('Xưng "mình", gọi người dùng là "bạn".'),
        );
        expect(
          llm.capturedMessages.first.first.text,
          isNot(contains('Reply in English')),
        );
      },
    );

    test(
      'returns generated content without client-side content screening',
      () async {
        final llm = MockLocalLlmEngine(
          completeResponse: 'Please visit https://example.com for help.',
        );
        final rag = MockRagKnowledgeService(
          results: const [
            RagChunk(
              id: 1,
              title: 'PrEP guidance',
              source: 'guide.md',
              heading: 'Overview',
              content: 'PrEP guidance.',
              score: 0.9,
            ),
          ],
        );
        final gateway = EdgeAdvisorGateway(llm: llm, rag: rag);

        final reply = await gateway.ask(
          question: 'What is PrEP?',
          summary: {'language': 'en'},
        );

        expect(reply.text, 'Please visit https://example.com for help.');
        expect(
          llm.capturedMessages.first.first.text,
          contains('Reply in English, in 1-3 short sentences, under 50 words.'),
        );
        expect(
          llm.capturedMessages.first.first.text,
          contains('Never judge the user.'),
        );
        expect(
          llm.capturedMessages.first.first.text,
          isNot(contains('Trả lời bằng tiếng Việt')),
        );
      },
    );

    test(
      'forwards configurable retrieval and clinical generation settings',
      () async {
        final llm = MockLocalLlmEngine(
          completeResponse: 'Take PrEP daily and contact a clinic if unsure.',
        );
        final rag = MockRagKnowledgeService(
          results: const [
            RagChunk(
              id: 1,
              title: 'PrEP guidance',
              source: 'guide.md',
              heading: 'Missed dose',
              content: 'Contact a clinic for advice after a missed dose.',
              score: 0.9,
            ),
          ],
        );
        const generationParams = LlmGenerationParams(
          maxTokens: 88,
          temperature: 0.1,
          topP: 0.75,
          seed: 7,
        );
        final gateway = EdgeAdvisorGateway(
          llm: llm,
          rag: rag,
          ragTopK: 5,
          ragCandidateLimit: 25,
          ragMinScore: 0.41,
          minClinicalRelevanceScore: 0.5,
          clinicalGenerationParams: generationParams,
        );

        await gateway.ask(
          question: 'I missed my PrEP medication, what should I do?',
          summary: {'language': 'en'},
        );

        expect(rag.lastTopK, 5);
        expect(rag.lastCandidateLimit, 25);
        expect(rag.lastMinScore, 0.41);
        expect(llm.lastParams, generationParams);
        expect(llm.lastParams?.topK, 20);
        expect(llm.lastParams?.minP, 0.0);
        expect(llm.lastParams?.presencePenalty, 1.5);
      },
    );

    test(
      'clinical query with low retrieval confidence triggers zero-hallucination deferral',
      () async {
        final llm = MockLocalLlmEngine(
          completeResponse: 'I am inventing a fake dose.',
        );
        final rag = MockRagKnowledgeService(
          results: const [
            RagChunk(
              id: 2,
              title: 'Unrelated Paper',
              source: 'unrelated.md',
              heading: 'Background',
              content: 'General text.',
              score: 0.52, // Below 0.70 threshold
            ),
          ],
        );

        final gateway = EdgeAdvisorGateway(
          llm: llm,
          rag: rag,
          minClinicalRelevanceScore: 0.70,
        );

        final reply = await gateway.ask(
          question: 'Phác đồ bậc ba liều thế nào?',
          summary: {'language': 'vi'},
        );

        // Model complete() was NEVER called because deferral occurred in ranking
        expect(llm.capturedMessages, isEmpty);
        expect(reply.text, EdgeAdvisorGateway.clinicalDeferralMessage('vi'));
        expect(reply.citation, 'Hướng dẫn y tế Gaâmtachi');
      },
    );

    test(
      'conversational query searches RAG and defers without evidence',
      () async {
        final llm = MockLocalLlmEngine(
          completeResponse:
              'Hôm nay trời rất đẹp! Hãy giữ tinh thần thật thoải mái và lạc quan nhé.',
        );
        final rag = MockRagKnowledgeService();

        final stages = <String>[];
        final gateway = EdgeAdvisorGateway(llm: llm, rag: rag);

        final reply = await gateway.askWithProgress(
          question: 'Kể cho mình một câu chuyện vui được không?',
          summary: {'streak': 5, 'language': 'vi'},
          onStage: stages.add,
        );

        expect(stages, ['understanding', 'searching', 'ranking']);
        expect(rag.lastQuery, 'Kể cho mình một câu chuyện vui được không?');
        expect(reply.text, EdgeAdvisorGateway.clinicalDeferralMessage('vi'));
        expect(reply.citation, 'Hướng dẫn y tế Gaâmtachi');
        expect(llm.capturedMessages, isEmpty);
      },
    );

    test(
      'logs local generation lifecycle without logging user or model text',
      () async {
        final lines = <String>[];
        final gateway = EdgeAdvisorGateway(
          llm: MockLocalLlmEngine(completeResponse: 'private generated reply'),
          rag: MockRagKnowledgeService(
            results: const [
              RagChunk(
                id: 1,
                title: 'PrEP guidance',
                source: 'guide.md',
                heading: 'Overview',
                content: 'PrEP guidance.',
                score: 0.9,
              ),
            ],
          ),
          trace: LlmTrace(writer: lines.add, includeContent: false),
        );

        await gateway.ask(
          question: 'private incoming text',
          summary: {'language': 'en'},
        );

        final output = lines.join('\n');
        expect(output, contains('"event":"request.classified"'));
        expect(output, contains('"event":"stage"'));
        expect(output, contains('"event":"generation.start"'));
        expect(output, contains('"event":"generation.complete"'));
        expect(output, contains('"event":"request.complete"'));
        expect(output, isNot(contains('private incoming text')));
        expect(output, isNot(contains('private generated reply')));
      },
    );

    test(
      'redacts PII from clinical query before RAG retrieval and LLM prompt',
      () async {
        final llm = MockLocalLlmEngine();
        final rag = MockRagKnowledgeService(
          results: const [
            RagChunk(
              id: 3,
              title: 'PrEP',
              source: 'prep.md',
              heading: 'Overview',
              content: 'PrEP info',
              score: 0.95,
            ),
          ],
        );

        final gateway = EdgeAdvisorGateway(
          llm: llm,
          rag: rag,
          redactor: const AdvisorRedactor(),
        );

        await gateway.ask(
          question:
              'Tôi là test@example.com số điện thoại 0901234567 muốn hỏi về uống PrEP',
          summary: {},
        );

        expect(rag.lastQuery, isNot(contains('test@example.com')));
        expect(rag.lastQuery, isNot(contains('0901234567')));
        expect(rag.lastQuery, contains('[email]'));
        expect(rag.lastQuery, contains('[number]'));
      },
    );

    test(
      'content matched by the former profanity filter is returned',
      () async {
        final llm = MockLocalLlmEngine(
          completeResponse: 'You are a bitch and a fool.',
        );

        final gateway = EdgeAdvisorGateway(
          llm: llm,
          rag: MockRagKnowledgeService(
            results: const [
              RagChunk(
                id: 1,
                title: 'PrEP guidance',
                source: 'guide.md',
                heading: 'Overview',
                content: 'PrEP guidance.',
                score: 0.9,
              ),
            ],
          ),
        );

        final reply = await gateway.ask(
          question: 'Kể chuyện vui đi',
          summary: {},
        );

        expect(reply.text, 'You are a bitch and a fool.');
      },
    );

    test(
      'English language summary switches deferral text to English',
      () async {
        final gateway = EdgeAdvisorGateway(
          llm: MockLocalLlmEngine(),
          rag: MockRagKnowledgeService(results: const []), // Empty results
        );

        final reply = await gateway.ask(
          question: 'What is the dosage for PEP treatment?',
          summary: {'language': 'en'},
        );

        expect(reply.text, EdgeAdvisorGateway.clinicalDeferralMessage('en'));
        expect(reply.citation, 'Gaâmtachi Medical Guidelines');
      },
    );
  });
}
