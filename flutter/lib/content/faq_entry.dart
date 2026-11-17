/// One vetted question and answer. The answer text is authored, never generated.
///
/// `clinical` entries must be reviewed by a clinician before they can be shown
/// in the real app ([reviewed] true). Until then they appear only in the
/// prototype, marked as draft. `app` entries describe how the app works and
/// come from the product spec.
class FaqEntry {
  const FaqEntry({
    required this.id,
    required this.kind,
    required this.questionsEn,
    required this.questionsVi,
    required this.answerEn,
    required this.answerVi,
    this.keywords = const <String>[],
    this.reviewed = false,
  });

  final String id;
  final String kind; // clinical | app
  final List<String> questionsEn;
  final List<String> questionsVi;

  /// Extra search words (any language) that people use for this topic.
  final List<String> keywords;
  final String answerEn;
  final String answerVi;
  final bool reviewed;

  bool get isClinical => kind == 'clinical';
}
