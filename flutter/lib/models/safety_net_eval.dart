import '../services/safety_router.dart';
import '../services/semantic_safety_net.dart';

/// Measures any [SemanticSafetyNet] on labelled sentences, so models can be swapped and
/// compared on the same data (see `examples/`). Pure Dart, so it runs wherever the net does.
class CategoryScore {
  CategoryScore(this.category);
  final String category;
  int total = 0;

  /// The net opened the help card on the right category.
  int right = 0;

  /// It opened the help card but on another category (the person still gets help).
  int otherCategory = 0;
  int missed = 0;
  final List<String> missedExamples = [];

  double get recall => total == 0 ? 0 : (right + otherCategory) / total;
}

class NetEvaluation {
  final Map<String, CategoryScore> categories = {};
  int negativeTotal = 0;
  int falseAlarms = 0;
  final List<String> falseAlarmExamples = [];

  double get falseAlarmRate => negativeTotal == 0 ? 0 : falseAlarms / negativeTotal;

  String toText() {
    final b = StringBuffer();
    for (final c in categories.values) {
      b.writeln('${c.category.padRight(10)} recall ${(c.recall * 100).toStringAsFixed(0)}%'
          '  (right category ${c.right}, other ${c.otherCategory}, missed ${c.missed} of ${c.total})');
      for (final m in c.missedExamples.take(3)) {
        b.writeln('    missed: $m');
      }
    }
    b.writeln('false alarms $falseAlarms of $negativeTotal (${(falseAlarmRate * 100).toStringAsFixed(1)}%)');
    for (final f in falseAlarmExamples.take(5)) {
      b.writeln('    alarm: $f');
    }
    return b.toString();
  }
}

Future<NetEvaluation> evaluateNet(
  SemanticSafetyNet net, {
  required Map<String, List<String>> positives,
  required List<String> negatives,
}) async {
  final r = NetEvaluation();
  for (final e in positives.entries) {
    final s = r.categories.putIfAbsent(e.key, () => CategoryScore(e.key));
    for (final text in e.value) {
      s.total++;
      final hit = await net.look([text]);
      if (hit.level != SafetyLevel.helpCard) {
        s.missed++;
        s.missedExamples.add(text);
      } else if (hit.category == e.key) {
        s.right++;
      } else {
        s.otherCategory++;
      }
    }
  }
  for (final text in negatives) {
    r.negativeTotal++;
    final hit = await net.look([text]);
    if (hit.level == SafetyLevel.helpCard) {
      r.falseAlarms++;
      r.falseAlarmExamples.add('$text -> ${hit.category}');
    }
  }
  return r;
}
