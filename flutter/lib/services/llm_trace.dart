import 'dart:convert';
import 'dart:developer' as developer;

import '../models/local_llm_engine.dart';

typedef LlmTraceWriter = void Function(String line);

const bool kLlmTraceContentEnabled = bool.fromEnvironment(
  'LLM_TRACE_CONTENT',
  defaultValue: false,
);

void _writeLlmTrace(String line) => developer.log(line, name: 'llm-trace');

/// Writes structured local-LLM events that can be filtered from Android logcat.
/// Prompt and response text are omitted unless explicitly enabled at build time.
class LlmTrace {
  const LlmTrace({
    this.writer = _writeLlmTrace,
    this.includeContent = kLlmTraceContentEnabled,
  });

  final LlmTraceWriter writer;
  final bool includeContent;

  static int _nextRequestId = 0;

  String start({required String backend, required String mode}) {
    final requestId =
        '${DateTime.now().microsecondsSinceEpoch}-${++_nextRequestId}';
    event(requestId, 'request.start', {'backend': backend, 'mode': mode});
    return requestId;
  }

  void prompt(
    String requestId,
    List<LlmChatMessage> messages,
    LlmGenerationParams params,
  ) {
    event(requestId, 'prompt', {
      'messageCount': messages.length,
      'roles': messages.map((message) => message.role.name).toList(),
      'inputChars': messages.fold<int>(
        0,
        (sum, message) => sum + message.text.length,
      ),
      'params': params.toJson(),
      if (includeContent)
        'messages': messages.map((message) => message.toJson()).toList(),
    });
  }

  void output(String requestId, String text, {required int durationMs}) {
    event(requestId, 'generation.complete', {
      'durationMs': durationMs,
      'outputChars': text.length,
      if (includeContent) 'text': text,
    });
  }

  void failure(String requestId, String stage, Object error) {
    event(requestId, 'request.error', {
      'stage': stage,
      'errorType': error.runtimeType.toString(),
      if (includeContent) 'error': error.toString(),
    });
  }

  void event(
    String requestId,
    String name, [
    Map<String, Object?> data = const {},
  ]) {
    writer(
      '[LLM_TRACE] ${jsonEncode({'requestId': requestId, 'event': name, ...data})}',
    );
  }
}
