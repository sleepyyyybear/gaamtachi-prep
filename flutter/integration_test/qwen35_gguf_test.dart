import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

const _enabled = bool.fromEnvironment('RUN_QWEN35_GGUF_TEST');
const _modelFile = 'Qwen3.5-0.8B-IQ4_NL.gguf';
const _modelPathOverride = String.fromEnvironment('QWEN35_GGUF_PATH');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group(
    'Qwen3.5 0.8B IQ4_NL on-device smoke tests',
    () {
      late LlamaEngine engine;
      var engineLoaded = false;

      setUpAll(() async {
        final modelPath = _modelPathOverride.isNotEmpty
            ? _modelPathOverride
            : '${(await getApplicationSupportDirectory()).path}/models/$_modelFile';
        if (!await File(modelPath).exists()) {
          throw StateError(
            'Qwen3.5 GGUF not found at $modelPath. Provision the pinned '
            'model before running this opt-in integration suite.',
          );
        }
        engine = await LlamaEngine.load(
          LlamaModel(ModelSource.path(modelPath)),
          params: const ModelParams(
            contextSize: 1024,
            gpuLayers: 0,
            numberOfThreads: 2,
          ),
        );
        engineLoaded = true;
      });

      tearDownAll(() async {
        if (engineLoaded) await engine.dispose();
      });

      testWidgets('loads the pinned model and allocates a context', (
        tester,
      ) async {
        expect(await engine.getContextSize(), greaterThan(0));
      });

      for (final promptCase in const [
        (
          name: 'follows a short exact-output instruction',
          prompt: 'Reply with exactly this text and nothing else: QWEN_READY',
          expected: 'QWEN_READY',
        ),
        (
          name: 'answers simple arithmetic',
          prompt: 'What is 17 + 25? Reply with only the number.',
          expected: '42',
        ),
        (
          name: 'understands a Vietnamese arithmetic prompt',
          prompt: 'Chỉ trả lời bằng chữ số: 17 + 25 bằng bao nhiêu?',
          expected: '42',
        ),
      ]) {
        testWidgets(promptCase.name, (tester) async {
          final response = await engine.create(
            [
              LlamaChatMessage.fromText(
                role: LlamaChatRole.user,
                text: promptCase.prompt,
              ),
            ],
            params: const GenerationParams(maxTokens: 48, temp: 0, seed: 7),
          ).text();

          expect(response.trim(), isNotEmpty);
          expect(response.toUpperCase(), contains(promptCase.expected));
        });
      }

      testWidgets('retains a fact across turns', (tester) async {
        final session = ChatSession(
          engine,
          systemPrompt: 'Be concise and follow the user instructions.',
        );
        await session.send('Remember this code word: COBALT. Reply only ACK.');
        final response = await session.send(
          'What was the code word? Reply with only it.',
        );

        expect(response.text.toUpperCase(), contains('COBALT'));
      });
    },
    skip: _enabled
        ? false
        : 'Enable the 507 MB device model test with '
              '--dart-define=RUN_QWEN35_GGUF_TEST=true',
  );
}
