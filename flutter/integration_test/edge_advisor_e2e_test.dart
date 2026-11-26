import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/model_catalog.dart';
import 'package:gaamtachi/services/advisor_guard.dart';
import 'package:gaamtachi/services/edge_advisor_gateway.dart';
import 'package:gaamtachi/services/bundled_zvec.dart';
import 'package:gaamtachi/store/app_store.dart';

class AppFlowTurn {
  AppFlowTurn({required this.label, required this.query});

  final String label;
  final String query;
  double durationMs = 0;
  String answer = '';
  String citation = '';
}

class AppFlowBenchmarkReporter {
  final List<AppFlowTurn> turns = [];
  String? backend;

  void printReport() {
    if (turns.isEmpty) return;
    final report = StringBuffer()
      ..writeln('\n${'=' * 88}')
      ..writeln('GAÂMTACHI APP-FLOW ON-DEVICE CHAT BENCHMARK')
      ..writeln(
        'Platform: ${Platform.operatingSystem} (${Platform.operatingSystemVersion})',
      )
      ..writeln('LLM backend: ${backend ?? 'unknown'}')
      ..writeln(
        'Measured path: chat UI -> AppStore -> EdgeAdvisorGateway -> loaded models',
      )
      ..writeln('=' * 88);
    for (var i = 0; i < turns.length; i++) {
      final turn = turns[i];
      report
        ..writeln('\n[TURN ${i + 1}] ${turn.label}')
        ..writeln('Question: ${turn.query}')
        ..writeln(
          'End-to-end response: ${turn.durationMs.toStringAsFixed(2)} ms',
        )
        ..writeln('Citation: ${turn.citation}')
        ..writeln('Answer: ${turn.answer}');
    }
    report.writeln('=' * 88);
    // ignore: avoid_print
    print(report.toString());
  }
}

Future<AppFlowTurn> _sendPetQuestion(
  WidgetTester tester,
  AppStore store,
  AppFlowTurn turn, {
  String? expectedCitation,
  bool expectGroundedAnswer = false,
  bool allowSafetyNetRedirect = false,
}) async {
  final input = find.byWidgetPredicate(
    (widget) =>
        widget is TextField && widget.decoration?.hintText == 'Ask Gaâmtachi…',
  );
  expect(input, findsOneWidget);
  await tester.enterText(input, turn.query);
  final stopwatch = Stopwatch()..start();
  await tester.tap(find.byTooltip('Send'));
  await tester.pump();

  const safetyNetReply = 'Oh no, are you okay? Let\'s find the right help.';
  if (store.petChat.last.text == safetyNetReply) {
    expect(allowSafetyNetRedirect, isTrue);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining("Let's find the right help."), findsOneWidget);
    stopwatch.stop();
    turn.durationMs = stopwatch.elapsedMicroseconds / 1000.0;
    turn.answer = store.petChat.last.text;
    await tester.pageBack();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    return turn;
  }

  final pending = store.petPendingAnswer;
  expect(
    pending,
    isNotNull,
    reason: 'The app did not start its chat pipeline.',
  );
  await pending;
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  stopwatch.stop();

  turn.durationMs = stopwatch.elapsedMicroseconds / 1000.0;
  turn.answer = store.petChat.last.text;
  expect(turn.answer, isNotEmpty);
  expect(turn.answer, isNot('Thinking…'));
  expect(
    turn.answer,
    contains(' · '),
    reason:
        'Expected the app gateway response with its citation, not fallback chat.',
  );
  turn.citation = turn.answer.substring(turn.answer.lastIndexOf(' · ') + 3);
  if (expectedCitation != null) {
    expect(turn.answer, contains(expectedCitation));
    expect(find.textContaining(expectedCitation), findsWidgets);
  }
  if (expectGroundedAnswer) {
    expect(
      turn.answer.startsWith(
        EdgeAdvisorGateway.clinicalDeferralMessage(L10n.lang.name),
      ),
      isFalse,
      reason:
          'This query should retrieve guideline evidence and use the loaded LLM.',
    );
  }
  return turn;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final reporter = AppFlowBenchmarkReporter();
  tearDownAll(reporter.printReport);

  testWidgets('Real on-device model chat uses the app pipeline', (
    tester,
  ) async {
    final store = AppStore(
      seedDemo: false,
      clock: DateTime.now,
      modelManifestJson: await rootBundle.loadString(kModelManifestAsset),
      installModelBundle: installBundledZvec,
      isModelBundleInstalled: isBundledZvecInstalled,
    );
    addTearDown(store.dispose);

    await store.installBundledModelAssets();
    final modelsReady = await store.downloadAndLoadModels();
    expect(
      modelsReady,
      isTrue,
      reason: store.modelDownloadError ?? 'App model setup did not complete.',
    );
    expect(store.llm?.isLoaded, isTrue);
    expect(store.rag, isNotNull);
    reporter.backend = store.llm!.backendType.name;

    await tester.pumpWidget(
      GaamtachiApp(key: ValueKey(store), store: store, initialRoute: R.ask),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Chat: Gaâmtachi'), findsOneWidget);

    final turns = [
      AppFlowTurn(
        label: 'Grounded PrEP guidance',
        query: 'Tôi uống thuốc PrEP hàng ngày như thế nào?',
      ),
      AppFlowTurn(
        label: 'Clinical question with no verified guideline match',
        query: 'Phác đồ bậc ba kết hợp thuốc tẩy có chữa khỏi HIV không?',
      ),
      AppFlowTurn(
        label: 'Non-clinical companion response',
        query: 'Hôm nay vui quá, khen mình một câu đi!',
      ),
      AppFlowTurn(
        label: 'PrEP missed-dose guidance',
        query:
            'Tôi quên uống 1 liều PrEP hôm qua, giờ có nên uống bù 2 viên không?',
      ),
      AppFlowTurn(
        label: 'Emergency PEP window',
        query:
            'Mình vừa quan hệ không an toàn bị rách bao cao su cách đây 14 tiếng, có cần uống PEP khẩn cấp không?',
      ),
      AppFlowTurn(
        label: 'PrEP startup side effects',
        query:
            'Mới uống PrEP 3 ngày đầu thấy hơi buồn nôn và đau đầu nhẹ, có cần ngưng thuốc không?',
      ),
      AppFlowTurn(
        label: 'Cross-language food guidance',
        query: 'Take PrEP daily với thức ăn hay lúc bụng đói tốt hơn?',
      ),
    ];

    for (var i = 0; i < turns.length; i++) {
      final turn = turns[i];
      reporter.turns.add(
        await _sendPetQuestion(
          tester,
          store,
          turn,
          expectedCitation: i == 1
              ? EdgeAdvisorGateway.clinicalDeferralCitation(L10n.lang.name)
              : i == 2
              ? EdgeAdvisorGateway.companionCitation(L10n.lang.name)
              : null,
          expectGroundedAnswer: i == 0 || i >= 3,
          allowSafetyNetRedirect: i == 4,
        ),
      );
    }

    expect(
      const AdvisorGuard(
        requireCitations: false,
      ).problem('You are a bitch and a fool.', const []),
      'profanity',
    );
  });
}
