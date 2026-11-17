import 'dart:async';
import 'dart:convert';

import '../services/safety_router.dart';
import '../services/semantic_safety_net.dart';
import 'laya_classifier.dart';

/// What the Laya safety net asks and how sure it must be. Lives in a file that ships with the
/// models (`laya_safety.json`), so the question, the situations and the limits can be changed
/// and tested without changing code. See `examples/laya_safety.json`.
class LayaSafetyConfig {
  const LayaSafetyConfig({
    required this.model,
    required this.instructions,
    required this.none,
    required this.situations,
    required this.thresholds,
    required this.window,
    required this.temperatures,
  });

  /// Names the checkpoint this was tuned for. A different model needs its own tuning.
  final String model;
  final String instructions;

  /// The label and description of "nothing urgent".
  final MapEntry<String, String> none;

  /// Category -> description, in the order shown to the model.
  final Map<String, String> situations;

  /// Category -> the probability the model must reach for the help card to open.
  final Map<String, double> thresholds;
  final int window;
  final LayaTemperatures temperatures;

  List<String> get labels => [none.key, ...situations.keys];
  List<String> get options => [
        '${none.key}: ${none.value}',
        for (final e in situations.entries) '${e.key}: ${e.value}',
      ];

  /// Null when the file is not usable.
  static LayaSafetyConfig? tryParse(String json) {
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      final sit = (m['situations'] as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String));
      final th = (m['thresholds'] as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as num).toDouble()));
      final none = m['none'] as Map<String, dynamic>;
      if (sit.isEmpty || sit.containsKey(none['label'])) return null;
      for (final c in sit.keys) {
        if (!th.containsKey(c)) return null;
      }
      final temp = m['temperature'] as Map<String, dynamic>? ?? const {};
      return LayaSafetyConfig(
        model: m['model'] as String,
        instructions: m['instructions'] as String,
        none: MapEntry(none['label'] as String, none['description'] as String),
        situations: sit,
        thresholds: th,
        window: (m['window'] as num?)?.toInt() ?? 256,
        temperatures: LayaTemperatures(
          choice: (temp['default'] as num?)?.toDouble() ?? 1.0,
          byOptions: ((temp['by_options'] as Map<String, dynamic>?) ?? const {})
              .map((k, v) => MapEntry(k, (v as num).toDouble())),
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

/// The second safety net on Laya: one question per message ("which situation does this
/// describe?"), six options in one pass. A hit is a situation other than "nothing urgent" whose
/// probability reaches its threshold. Like every second net it can only ADD a help hit; any
/// failure or a slow model means "no opinion". Several candidates (voice alternatives) are tried
/// in turn.
class LayaSafetyNet implements SemanticSafetyNet {
  LayaSafetyNet({required this.classifier, required this.config, this.timeout = const Duration(seconds: 3)});

  final LayaClassifier classifier;
  final LayaSafetyConfig config;
  final Duration timeout;

  @override
  Future<SafetyResult> look(List<String> candidates) async {
    try {
      return await _look(candidates).timeout(timeout, onTimeout: () => SafetyResult.none);
    } catch (_) {
      return SafetyResult.none;
    }
  }

  Future<SafetyResult> _look(List<String> candidates) async {
    final labels = config.labels;
    String? bestCat;
    var bestMargin = 0.0;
    for (final text in candidates) {
      if (text.trim().isEmpty) continue;
      final p = await classifier.choose(text, config.instructions, config.options);
      if (p == null || p.length != labels.length) continue;
      for (var i = 1; i < labels.length; i++) {
        final margin = p[i] - config.thresholds[labels[i]]!;
        if (margin >= 0 && (bestCat == null || margin > bestMargin)) {
          bestCat = labels[i];
          bestMargin = margin;
        }
      }
    }
    if (bestCat == null) return SafetyResult.none;
    return SafetyResult(SafetyLevel.helpCard, category: bestCat, ruleId: 'laya:$bestCat');
  }
}
