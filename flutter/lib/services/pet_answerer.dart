import '../content/faq_data.dart';
import '../content/faq_entry.dart';
import 'faq_retriever.dart';
import '../l10n/tr.dart';

enum AnswerKind { answer, suggestion, unknown }

class PetAnswer {
  const PetAnswer(this.text, {this.sourceId, this.kind = AnswerKind.answer});
  final String text;
  final String? sourceId; // FAQ entry shown on the small source card
  final AnswerKind kind;
}

/// Retrieval answer in the pet's voice. Every fact comes from vetted text.
///   question -> retrieve (see [FaqRetriever]) -> confident: authored answer
///   -> unsure: "did you mean" -> nothing close: "I don't know that one yet".
abstract class PetAnswerer {
  PetAnswer answer(String question, {bool? vietnamese});
}

/// Thresholds. STARTING VALUES, tune on real questions.
class AnswerThresholds {
  const AnswerThresholds({this.answerFrom = 0.6, this.suggestFrom = 0.35, this.margin = 0.08});

  /// Coverage at or above this answers directly.
  final double answerFrom;

  /// Between this and [answerFrom] the pet asks "did you mean".
  final double suggestFrom;

  /// If the runner-up is within this margin and is a different topic, ask instead of guessing.
  final double margin;
}

class FaqPetAnswerer implements PetAnswerer {
  FaqPetAnswerer(
    Iterable<FaqEntry> entries, {
    this.allowDrafts = false,
    this.thresholds = const AnswerThresholds(),
    this.defaultVietnamese = false,
  })  : _entries = [for (final e in entries) if (allowDrafts || e.reviewed) e],
        _retriever = FaqRetriever([for (final e in entries) if (allowDrafts || e.reviewed) e]);

  /// The shipped FAQ. Draft (unreviewed) entries are shown only when
  /// [allowDrafts] is true, which only the prototype does.
  factory FaqPetAnswerer.standard({bool allowDrafts = false, bool vietnamese = false}) =>
      FaqPetAnswerer(kFaq, allowDrafts: allowDrafts, defaultVietnamese: vietnamese);

  final bool allowDrafts;
  final AnswerThresholds thresholds;
  final bool defaultVietnamese;
  final List<FaqEntry> _entries;
  final FaqRetriever _retriever;

  static const String _draftEn = '[Draft, not clinician-reviewed] ';
  static const String _draftVi = '[Bản nháp, chưa được bác sĩ duyệt] ';

  int get entryCount => _entries.length;

  @override
  PetAnswer answer(String question, {bool? vietnamese}) {
    final vi = vietnamese ?? (looksVietnamese(question) || defaultVietnamese);
    final matches = _retriever.search(question);
    if (matches.isEmpty) return _unknown(vi);

    final top = matches.first;
    final close = matches.length > 1 &&
        top.coverage - matches[1].coverage < thresholds.margin &&
        matches[1].entry.id != top.entry.id &&
        top.coverage < 0.95;

    // One lone word is thin. Answer from it only when that word belongs to exactly
    // one entry ("pause", "coins"); otherwise offer the closest question.
    final words = contentTokens(question).toSet();
    final enoughWords =
        words.length >= 2 || (words.length == 1 && _retriever.docFreq(words.first) == 1);

    if (top.coverage >= thresholds.answerFrom && !close && enoughWords) {
      // Authored text, shown as written. If a model is ever allowed to reword it,
      // run the result through AnswerVerifier first and fall back to this text.
      var text = vi ? top.entry.answerVi : top.entry.answerEn;
      if (allowDrafts && !top.entry.reviewed) text = (vi ? _draftVi : _draftEn) + text;
      return PetAnswer(text, sourceId: top.entry.id);
    }
    if (top.coverage >= thresholds.suggestFrom || (top.coverage >= thresholds.answerFrom && !enoughWords)) {
      final q = (vi ? top.entry.questionsVi : top.entry.questionsEn).first;
      return PetAnswer(
        vi
            ? 'Mình chưa chắc mình hiểu đúng. Bạn muốn hỏi: "$q"? Bạn có thể nói rõ hơn một chút, hoặc hỏi Trợ lý AI.'
            : tr('I\'m not sure I got that. Did you mean: "{q}"? You can say it with a few more words, or ask the AI Advisor.', {'q': q}),
        kind: AnswerKind.suggestion,
      );
    }
    return _unknown(vi);
  }

  PetAnswer _unknown(bool vi) => PetAnswer(
        vi
            ? 'Mình chưa biết câu này. Bạn muốn hỏi Trợ lý AI hay tìm phòng khám?'
            : "I don't know that one yet. Want to ask the AI Advisor, or find your clinic?",
        kind: AnswerKind.unknown,
      );
}
