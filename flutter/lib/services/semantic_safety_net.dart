import 'dart:async';
import 'dart:convert';

import 'embedding_model.dart';
import 'safety_router.dart';

/// Example sentences per category, already turned into vectors by
/// `tool/build_safety_vectors.py` with the SAME model the phone runs. The file is part of
/// the app (not downloaded), is reviewed by clinicians, and names its model and size so a
/// mismatch turns the net off instead of giving wrong answers.
class ReferenceVectors {
  const ReferenceVectors({required this.model, required this.dims, required this.thresholds, required this.vectors});
  final String model;
  final int dims;

  /// Per category: how similar a message must be to one example to count as a hit.
  final Map<String, double> thresholds;
  final Map<String, List<List<double>>> vectors;

  /// Null when the file is not usable (wrong shape, wrong sizes, unknown category).
  static ReferenceVectors? tryParse(String json) {
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      final dims = (m['dims'] as num).toInt();
      final th = (m['thresholds'] as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as num).toDouble()));
      final vec = <String, List<List<double>>>{};
      (m['vectors'] as Map<String, dynamic>).forEach((cat, rows) {
        vec[cat] = [
          for (final r in rows as List) [for (final x in r as List) (x as num).toDouble()]
        ];
      });
      for (final e in vec.entries) {
        if (!th.containsKey(e.key)) return null;
        if (e.value.any((r) => r.length != dims)) return null;
      }
      return ReferenceVectors(model: m['model'] as String, dims: dims, thresholds: th, vectors: vec);
    } catch (_) {
      return null;
    }
  }
}

/// A second look, after the rules. It can ONLY add a hit; it never clears one, so the rule
/// router stays the authority and a broken or missing model costs nothing.
abstract class SemanticSafetyNet {
  Future<SafetyResult> look(List<String> candidates);
}

class NoSemanticSafetyNet implements SemanticSafetyNet {
  const NoSemanticSafetyNet();
  @override
  Future<SafetyResult> look(List<String> candidates) async => SafetyResult.none;
}

class CosineSafetyNet implements SemanticSafetyNet {
  CosineSafetyNet({required this.model, required this.reference, this.timeout = const Duration(seconds: 2)});
  final EmbeddingModel model;
  final ReferenceVectors reference;
  final Duration timeout;

  /// Built only when the model and the vectors belong together.
  bool get compatible => model.id == reference.model && model.dims == reference.dims;

  @override
  Future<SafetyResult> look(List<String> candidates) async {
    if (!compatible) return SafetyResult.none;
    try {
      return await _look(candidates).timeout(timeout, onTimeout: () => SafetyResult.none);
    } catch (_) {
      return SafetyResult.none;
    }
  }

  Future<SafetyResult> _look(List<String> candidates) async {
    String? bestCat;
    var bestMargin = 0.0;
    for (final text in candidates) {
      if (text.trim().isEmpty) continue;
      final v = await model.embed(text);
      if (v == null || v.length != reference.dims) continue;
      for (final e in reference.vectors.entries) {
        final limit = reference.thresholds[e.key]!;
        for (final r in e.value) {
          final margin = cosine(v, r) - limit;
          if (margin >= 0 && (bestCat == null || margin > bestMargin)) {
            bestCat = e.key;
            bestMargin = margin;
          }
        }
      }
    }
    if (bestCat == null) return SafetyResult.none;
    return SafetyResult(SafetyLevel.helpCard, category: bestCat, ruleId: 'semantic:$bestCat');
  }
}
