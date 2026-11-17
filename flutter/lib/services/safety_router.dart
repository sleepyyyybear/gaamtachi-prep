/// Sits in front of EVERY text and voice input, including the AI Advisor box.
/// Order in production:
///   1. language-free triggers (help button, chips, structured triggers)
///   2. [RuleSafetyRouter]: fast rules, English and Vietnamese, works offline
///   3. [SemanticSafetyNet] (embedding similarity, optional): can only ADD a help-card hit
///   4. everything else
/// A help-card hit short-circuits to the fixed help card. No model writes
/// anything for self-harm, and flagged text is never sent to the server.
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
  /// [candidates] = several voice transcripts, not only the top one.
  SafetyResult check(List<String> candidates);
}
