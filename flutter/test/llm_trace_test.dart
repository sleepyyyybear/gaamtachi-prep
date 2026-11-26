import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/llm_trace.dart';

void main() {
  test(
    'records structured metadata without prompt or response text by default',
    () {
      final lines = <String>[];
      final trace = LlmTrace(writer: lines.add, includeContent: false);
      final requestId = trace.start(backend: 'llamaCpp', mode: 'companion');
      trace.prompt(requestId, [
        LlmChatMessage.user('private question'),
      ], const LlmGenerationParams(maxTokens: 32));
      trace.output(requestId, 'private answer', durationMs: 125);

      final output = lines.join('\n');
      expect(output, contains('[LLM_TRACE]'));
      expect(output, contains('"event":"prompt"'));
      expect(output, contains('"inputChars":16'));
      expect(output, contains('"durationMs":125'));
      expect(output, isNot(contains('private question')));
      expect(output, isNot(contains('private answer')));
    },
  );

  test('includes prompt and response content only when explicitly enabled', () {
    final lines = <String>[];
    final trace = LlmTrace(writer: lines.add, includeContent: true);
    final requestId = trace.start(backend: 'mlxSwift', mode: 'clinical');
    trace.prompt(requestId, [
      LlmChatMessage.user('trace question'),
    ], const LlmGenerationParams());
    trace.output(requestId, 'trace answer', durationMs: 10);

    final output = lines.join('\n');
    expect(output, contains('trace question'));
    expect(output, contains('trace answer'));
  });
}
