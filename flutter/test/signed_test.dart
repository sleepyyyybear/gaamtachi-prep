import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/clinical_engine.dart';
import 'package:gaamtachi/domain/clinical_timeline.dart';
import 'package:gaamtachi/security/signed_envelope.dart';

import 'support/signing.dart';

// Made by tool/sign_payload.py (Python, `cryptography` library) so this test
// proves the app and the publisher agree byte for byte.
//   type clinical-config, version 3, issued 2026-10-01, expires 2027-10-01,
//   data {"hello":"world"}, key id k1.
const List<int> _pyPublicKey = [
  12, 145, 68, 211, 109, 87, 198, 118, 23, 130, 96, 83, 48, 7, 203, 47,
  37, 148, 15, 217, 136, 47, 143, 205, 31, 57, 71, 150, 51, 94, 26, 61,
];
const String _pyEnvelope =
    '{"keyId":"k1","payload":"eyJ0eXBlIjoiY2xpbmljYWwtY29uZmlnIiwidmVyc2lvbiI6MywiaXNzdWVkQXQiOiIyMDI2LTEwLTAxVDAwOjAwOjAwWiIsImV4cGlyZXNBdCI6IjIwMjctMTAtMDFUMDA6MDA6MDBaIiwiZGF0YSI6eyJoZWxsbyI6IndvcmxkIn19","signature":"LuOpDjbIInEsYHig5cQI2HY5cObcdILB4vGchxf7qZkDVF3TpiMhGQvZL0E+xzXI/7j/7ZBZQbZZFf07MdY/BQ=="}';

Matcher _refusedFor(String part) =>
    throwsA(isA<SignatureError>().having((e) => e.reason, 'reason', contains(part)));

void main() {
  final now = DateTime.utc(2026, 10, 23);
  const py = SignedEnvelope([TrustedKey('k1', _pyPublicKey)]);

  group('envelope (cross-language vector)', () {
    test('a file signed by the Python tool opens', () async {
      final p = await py.open(_pyEnvelope, expectedType: 'clinical-config', now: now);
      expect(p.version, 3);
      expect(p.type, 'clinical-config');
      expect(p.data['hello'], 'world');
      expect(p.expiresAt, DateTime.utc(2027, 10, 1));
      expect(p.effectiveFrom, isNull);
    });

    test('wrong purpose is refused', () {
      expect(py.open(_pyEnvelope, expectedType: 'clinic-directory', now: now), _refusedFor('wrong file type'));
    });

    test('unknown key id is refused', () {
      final m = jsonDecode(_pyEnvelope) as Map<String, Object?>..['keyId'] = 'k2';
      expect(py.open(jsonEncode(m), expectedType: 'clinical-config', now: now), _refusedFor('unknown key'));
    });

    test('changed content is refused', () {
      final m = jsonDecode(_pyEnvelope) as Map<String, Object?>;
      final text = utf8.decode(base64Decode(m['payload']! as String)).replaceFirst('"version":3', '"version":4');
      m['payload'] = base64Encode(utf8.encode(text));
      expect(py.open(jsonEncode(m), expectedType: 'clinical-config', now: now), _refusedFor('signature does not match'));
    });

    test('a signature of the wrong length is refused', () {
      final m = jsonDecode(_pyEnvelope) as Map<String, Object?>..['signature'] = base64Encode(List.filled(63, 1));
      expect(py.open(jsonEncode(m), expectedType: 'clinical-config', now: now), _refusedFor('signature length'));
    });

    test('expired is refused, but accepted when reading our own storage', () async {
      final late = DateTime.utc(2027, 10, 2);
      await expectLater(py.open(_pyEnvelope, expectedType: 'clinical-config', now: late), _refusedFor('expired'));
      final p = await py.open(_pyEnvelope, expectedType: 'clinical-config', now: late, checkExpiry: false);
      expect(p.version, 3);
    });

    test('no trusted keys: fails closed', () {
      expect(const SignedEnvelope([]).open(_pyEnvelope, expectedType: 'clinical-config', now: now),
          _refusedFor('no trusted keys'));
    });

    test('garbage is refused, not thrown as something else', () async {
      for (final junk in ['', 'x', '[]', '{}', '{"keyId":1}', '{"keyId":"k1","payload":"!!","signature":"!!"}']) {
        await expectLater(py.open(junk, expectedType: 'clinical-config', now: now), throwsA(isA<SignatureError>()));
      }
    });
  });

  group('envelope (Dart signer)', () {
    late TestSigner signer;
    setUpAll(() async => signer = await TestSigner.create());

    test('round trip keeps effectiveFrom and data', () async {
      final env = await signer.sign(
        type: 'clinical-config',
        version: 5,
        effectiveFrom: DateTime.utc(2026, 12, 1),
        data: {'a': 1},
      );
      final p = await signer.verifier.open(env, expectedType: 'clinical-config', now: now);
      expect(p.version, 5);
      expect(p.effectiveFrom, DateTime.utc(2026, 12, 1));
      expect(p.data, {'a': 1});
    });

    test('version must be a positive whole number', () async {
      final env = await signer.sign(type: 'clinical-config', version: 0, data: {});
      expect(signer.verifier.open(env, expectedType: 'clinical-config', now: now), _refusedFor('bad version'));
    });

    test('two trusted keys: either one works (key rotation)', () async {
      final other = await TestSigner.create(keyId: 'k2', seedByte: 9);
      final both = SignedEnvelope([signer.trusted, other.trusted]);
      for (final s in [signer, other]) {
        final env = await s.sign(type: 'clinical-config', version: 1, data: {});
        expect((await both.open(env, expectedType: 'clinical-config', now: now)).version, 1);
      }
    });
  });

  group('clinical settings data', () {
    const base = ClinicalConfig();
    Map<String, Object?> data([Map<String, Object?> change = const {}]) => {...base.toData(), ...change};

    test('the built-in settings survive a round trip', () {
      final back = ClinicalConfigData.fromData(base.toData(), number: 4);
      expect(back.version, 'v4');
      expect(back.onTimeWindow, base.onTimeWindow);
      expect(back.mildMax, base.mildMax);
      expect(back.moderateMax, base.moderateMax);
      expect(back.petAnxiousFrom, base.petAnxiousFrom);
      expect(back.petWaitingFrom, base.petWaitingFrom);
      expect(back.awayAfter, base.awayAfter);
      expect(back.preDoseMin, base.preDoseMin);
      expect(back.preDoseMax, base.preDoseMax);
      expect(back.followUps, base.followUps);
      expect(back.pepWindow, base.pepWindow);
      expect(back.injectionInterval, base.injectionInterval);
    });

    test('a changed number comes through', () {
      final c = ClinicalConfigData.fromData(data({'onTimeMinutes': 90}), number: 2);
      expect(c.onTimeWindow, const Duration(minutes: 90));
    });

    test('a missing key is refused', () {
      for (final k in base.toData().keys) {
        final d = data()..remove(k);
        expect(() => ClinicalConfigData.fromData(d, number: 2), throwsA(isA<ClinicalConfigError>()), reason: k);
      }
    });

    test('numbers outside the hard bounds are refused', () {
      final bad = <Map<String, Object?>>[
        {'onTimeMinutes': 5},
        {'onTimeMinutes': 1000},
        {'mildMaxMinutes': 60}, // below onTime
        {'moderateMaxMinutes': 90000},
        {'petAnxiousMinutes': 1},
        {'petWaitingMinutes': 30}, // below anxious
        {'awayAfterMinutes': 60},
        {'preDoseMinMinutes': 5},
        {'preDoseMaxMinutes': 60}, // below min
        {'pepWindowMinutes': 60},
        {'pepWindowMinutes': 99999},
        {'injectionIntervalMinutes': 100},
        {'followUpMinutes': <int>[]},
        {'followUpMinutes': [60, 30]},
        {'followUpMinutes': [1, 2, 3, 4, 5, 6]},
        {'followUpMinutes': [30000]},
        {'onTimeMinutes': '120'},
        {'onTimeMinutes': 120.5},
        {'reviewedBy': ''},
        {'source': 5},
      ];
      for (final c in bad) {
        expect(() => ClinicalConfigData.fromData(data(c), number: 2), throwsA(isA<ClinicalConfigError>()),
            reason: '$c');
      }
    });
  });

  group('timeline', () {
    const a = ClinicalConfig(version: 'a');
    final b = ClinicalConfig(version: 'b', onTimeWindow: const Duration(minutes: 30));
    final t1 = DateTime.utc(2026, 11, 1);
    final tl = ClinicalTimeline(a).plus(ConfigEntry(1, t1, b));

    test('before the start the old settings apply, from the start the new ones', () {
      expect(tl.at(t1.subtract(const Duration(seconds: 1))).version, 'a');
      expect(tl.at(t1).version, 'b');
      expect(tl.at(t1.add(const Duration(days: 9))).version, 'b');
      expect(tl.latestNumber, 1);
      expect(tl.latestEffectiveFrom, t1);
    });

    test('empty timeline is the baseline', () {
      expect(ClinicalTimeline(a).at(t1).version, 'a');
      expect(ClinicalTimeline(a).latestNumber, 0);
      expect(ClinicalTimeline(a).latestEffectiveFrom, isNull);
    });

    test('engineAt classifies with the settings of that moment', () {
      final due = DateTime.utc(2026, 10, 30, 20);
      final late = due.add(const Duration(hours: 1));
      expect(tl.engineAt(due).classify(due, late), DoseOutcome.onTime);
      final due2 = DateTime.utc(2026, 11, 2, 20);
      expect(tl.engineAt(due2).classify(due2, due2.add(const Duration(hours: 1))), DoseOutcome.mildlyLate);
    });
  });
}
