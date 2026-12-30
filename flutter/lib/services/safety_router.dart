/// Shared by Pet Chat and for non-crisis local safety checks in the AI Advisor.
/// Order in production:
///   1. language-free triggers (help button, chips, structured triggers)
///   2. [RuleSafetyRouter]: fast rules, English and Vietnamese, works offline
///   3. [SemanticSafetyNet] (embedding similarity, optional): can only ADD a help-card hit
///   4. everything else
/// Pet Chat and non-crisis Advisor hits short-circuit to the fixed help card.
/// The Advisor sends crisis questions to its gateway for remote handling.
enum SafetyLevel { none, sympathy, helpCard }

class SafetyResult {
  const SafetyResult(this.level, {this.category, this.ruleId});
  final SafetyLevel level;

  /// crisis | coercion | allergic | symptoms | exposure | low_mood
  final String? category;

  /// Which rule fired. Stored with the event instead of the text, so a clinician
  /// can see what fired without reading anything the user wrote.
  final String? ruleId;

  static const SafetyResult none = SafetyResult(SafetyLevel.none);
}

abstract class SafetyRouter {
  /// [candidates] may include alternate phrasings for the same input.
  SafetyResult check(List<String> candidates);
}
