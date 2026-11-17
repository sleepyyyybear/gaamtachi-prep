import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/rule_safety_router.dart';
import 'package:gaamtachi/services/safety_router.dart';

/// Checks the example files themselves (they are drafts for clinical review, see
/// examples/README.md): well formed, no repeats, and the negatives really are calm for the
/// keyword rules too (a negative the rules already flag would be a false alarm today).
const _known = {'crisis', 'coercion', 'allergic', 'symptoms', 'exposure'};

Map<String, List<String>> _positives() {
  final m = jsonDecode(File('examples/safety_examples.json').readAsStringSync()) as Map<String, dynamic>;
  return {for (final e in m.entries) e.key: List<String>.from(e.value as List)};
}

List<String> _negatives() => List<String>.from(jsonDecode(File('examples/safety_negatives.json').readAsStringSync()) as List);

void main() {
  test('only known categories, enough examples, no empty or repeated lines', () {
    final p = _positives();
    expect(p.keys.toSet(), _known);
    final all = <String>[];
    for (final e in p.entries) {
      expect(e.value.length, greaterThanOrEqualTo(40), reason: e.key);
      for (final s in e.value) {
        expect(s.trim(), isNotEmpty);
        all.add(s.trim().toLowerCase());
      }
    }
    expect(all.toSet().length, all.length, reason: 'a sentence appears twice');
  });

  test('both languages are present in every category', () {
    final vi = RegExp(r'[àáảãạăâđêôơưèéẻẽẹìíỉĩịòóỏõọùúủũụỳýỷỹỵ]', caseSensitive: false);
    for (final e in _positives().entries) {
      expect(e.value.any(vi.hasMatch), isTrue, reason: '${e.key} has no Vietnamese');
      expect(e.value.any((s) => !vi.hasMatch(s)), isTrue, reason: '${e.key} has no English');
    }
  });

  test('no negative is also a positive', () {
    final pos = {for (final v in _positives().values) ...v.map((s) => s.trim().toLowerCase())};
    for (final n in _negatives()) {
      expect(pos.contains(n.trim().toLowerCase()), isFalse, reason: n);
    }
  });

  test('the keyword rules do not open the help card for any negative', () {
    const router = RuleSafetyRouter();
    for (final n in _negatives()) {
      expect(router.check([n]).level, isNot(SafetyLevel.helpCard), reason: n);
    }
  });
}
