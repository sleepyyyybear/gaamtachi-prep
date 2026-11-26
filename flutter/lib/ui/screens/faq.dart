import 'package:material_ui/material_ui.dart';

import '../../content/faq_data.dart';
import '../../content/faq_entry.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

class FaqScreen extends StatefulWidget {
  const FaqScreen({super.key});

  @override
  State<FaqScreen> createState() => _FaqScreenState();
}

class _FaqScreenState extends State<FaqScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(FaqEntry entry, AppLang language, String query) {
    final searchableText = [
      ...(language == AppLang.vi ? entry.questionsVi : entry.questionsEn),
      language == AppLang.vi ? entry.answerVi : entry.answerEn,
      ...entry.keywords,
    ].join(' ').toLowerCase();
    final terms = query.trim().toLowerCase().split(RegExp(r'\s+'));
    return terms.every((term) => searchableText.contains(term));
  }

  @override
  Widget build(BuildContext context) {
    final language = LangScope.of(context);
    final entries = kFaq
        .where((entry) => entry.reviewed && _matches(entry, language, _query))
        .toList();

    return WScaffold(
      title: 'Frequently asked questions',
      nav: 1,
      children: [
        TextField(
          key: const ValueKey('faq-search-field'),
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: context.tr('Search questions'),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: context.tr('Clear search'),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: const Icon(Icons.clear),
                  ),
            border: const OutlineInputBorder(),
          ),
        ),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(context.tr('No FAQs match your search.')),
          )
        else
          for (final entry in entries)
            Card(
              clipBehavior: Clip.antiAlias,
              margin: EdgeInsets.zero,
              child: ExpansionTile(
                key: ValueKey(entry.id),
                title: Text(
                  language == AppLang.vi
                      ? entry.questionsVi.first
                      : entry.questionsEn.first,
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      language == AppLang.vi ? entry.answerVi : entry.answerEn,
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
