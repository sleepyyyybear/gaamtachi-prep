import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/content/faq_data.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/faq.dart';

Widget faqHost(AppLang language) => LangScope(
  lang: language,
  child: MaterialApp(
    home: WScaffold(
      title: 'Frequently asked questions',
      children: const [FaqContent()],
    ),
  ),
);

Finder faqQuestion(String question) => find.descendant(
  of: find.byType(ExpansionTile),
  matching: find.text(question),
);

void main() {
  setUp(() => L10n.lang = AppLang.en);

  testWidgets('shows only reviewed FAQ questions in English, collapsed', (
    tester,
  ) async {
    await tester.pumpWidget(faqHost(AppLang.en));
    final firstEntry = kFaq.firstWhere((entry) => entry.reviewed);

    expect(faqQuestion(firstEntry.questionsEn.first), findsOneWidget);
    expect(find.text(firstEntry.answerEn), findsNothing);

    final unreviewedEntry = kFaq.firstWhere((entry) => !entry.reviewed);
    await tester.enterText(
      find.byKey(const ValueKey('faq-search-field')),
      unreviewedEntry.questionsEn.first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('No FAQs match your search.'), findsOneWidget);
  });

  testWidgets('shows only reviewed FAQ questions in Vietnamese', (
    tester,
  ) async {
    L10n.lang = AppLang.vi;
    await tester.pumpWidget(faqHost(AppLang.vi));
    final entry = kFaq.firstWhere((entry) => entry.id == 'faq-prep-what-is');

    expect(find.text('Câu hỏi thường gặp'), findsOneWidget);
    expect(find.text('Tìm câu hỏi'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('faq-search-field')),
      entry.questionsVi.first,
    );
    await tester.pumpAndSettle();
    expect(faqQuestion(entry.questionsVi.first), findsOneWidget);
    expect(find.text(entry.answerVi), findsNothing);
  });

  testWidgets('search filters localized FAQ entries and shows an empty state', (
    tester,
  ) async {
    await tester.pumpWidget(faqHost(AppLang.en));
    await tester.enterText(
      find.byKey(const ValueKey('faq-search-field')),
      'What is PrEP?',
    );
    await tester.pumpAndSettle();

    expect(faqQuestion('What is PrEP?'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNWidgets(1));

    await tester.enterText(
      find.byKey(const ValueKey('faq-search-field')),
      'no matching question',
    );
    await tester.pumpAndSettle();
    expect(find.text('No FAQs match your search.'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets('FAQ answers expand and collapse when tapped', (tester) async {
    await tester.pumpWidget(faqHost(AppLang.en));
    final entry = kFaq.firstWhere((entry) => entry.reviewed);

    expect(find.text(entry.answerEn), findsNothing);
    await tester.tap(find.text(entry.questionsEn.first));
    await tester.pumpAndSettle();
    expect(find.text(entry.answerEn), findsOneWidget);

    await tester.tap(find.text(entry.questionsEn.first));
    await tester.pumpAndSettle();
    expect(find.text(entry.answerEn), findsNothing);
  });
}
