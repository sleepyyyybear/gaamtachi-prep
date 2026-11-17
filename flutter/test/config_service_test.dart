import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/clinic_directory_service.dart';
import 'package:gaamtachi/data/clinical_config_service.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/security/signed_envelope.dart';
import 'package:gaamtachi/store/app_store.dart';

import 'support/signing.dart';

class _Src implements ClinicSource {
  _Src(this.body);
  String? body;
  bool fail = false;
  int calls = 0;
  @override
  Future<String> fetch() async {
    calls++;
    if (fail) throw Exception('offline');
    return body!;
  }
}

void main() {
  final now = DateTime(2026, 10, 23, 20);
  const base = ClinicalConfig();
  late TestSigner signer;

  setUpAll(() async => signer = await TestSigner.create());

  Map<String, Object?> data([Map<String, Object?> change = const {}]) => {
        ...base.toData(),
        'source': 'Test guideline 2026',
        'reviewedBy': 'Dr Test',
        'reviewedOn': '2026-10-20',
        ...change,
      };

  Future<String> file(int version,
          {Map<String, Object?> change = const {}, DateTime? effectiveFrom, DateTime? expiresAt}) =>
      signer.sign(
          type: ClinicalConfigService.type,
          version: version,
          effectiveFrom: effectiveFrom,
          expiresAt: expiresAt,
          data: data(change));

  ClinicalConfigService mk({ClinicCache? cache, required ClinicSource source, SignedEnvelope? verifier}) =>
      ClinicalConfigService(
        cache: cache ?? InMemoryClinicCache(),
        source: source,
        verifier: verifier ?? signer.verifier,
        baseline: base,
      );

  group('service', () {
    test('a good file is accepted and applies from now', () async {
      final svc = mk(source: _Src(await file(1, change: {'onTimeMinutes': 90})));
      expect(await svc.refresh(now), ConfigRefresh.updated);
      expect(svc.timeline.at(now).onTimeWindow, const Duration(minutes: 90));
      expect(svc.timeline.at(now).version, 'v1');
      expect(svc.timeline.at(now.subtract(const Duration(seconds: 1))).version, 'placeholder-0');
    });

    test('a start date in the past is moved to now; one in the future is kept', () async {
      final past = _Src(await file(1, effectiveFrom: DateTime(2026, 1, 1)));
      final a = mk(source: past);
      await a.refresh(now);
      expect(a.timeline.entries.single.effectiveFrom, now);

      final fut = now.add(const Duration(days: 10));
      final b = mk(source: _Src(await file(1, effectiveFrom: fut)));
      await b.refresh(now);
      expect(b.timeline.entries.single.effectiveFrom, fut);
      expect(b.timeline.at(now).version, 'placeholder-0');
    });

    test('an older file is refused, an equal one changes nothing', () async {
      final src = _Src(await file(5));
      final svc = mk(source: src);
      await svc.refresh(now);
      src.body = await file(4);
      expect(await svc.refresh(now, force: true), ConfigRefresh.rejected);
      src.body = await file(5, change: {'onTimeMinutes': 30});
      expect(await svc.refresh(now, force: true), ConfigRefresh.unchanged);
      expect(svc.timeline.at(now).onTimeWindow, base.onTimeWindow);
    });

    test('a new file never starts before the one before it', () async {
      final fut = now.add(const Duration(days: 10));
      final src = _Src(await file(1, effectiveFrom: fut));
      final svc = mk(source: src);
      await svc.refresh(now);
      src.body = await file(2);
      await svc.refresh(now, force: true);
      expect(svc.timeline.entries.last.effectiveFrom, fut);
    });

    test('bad data, bad signature, wrong type, expired: all refused, settings unchanged', () async {
      final cases = <String>[
        await file(1, change: {'onTimeMinutes': 5}),
        TestSigner.tamper(await file(1)),
        await signer.sign(type: 'clinic-directory', version: 1, data: data()),
        await file(1, expiresAt: now.subtract(const Duration(days: 1))),
        data().toString(),
      ];
      for (final c in cases) {
        final svc = mk(source: _Src(c));
        expect(await svc.refresh(now), ConfigRefresh.rejected);
        expect(svc.timeline.entries, isEmpty);
      }
    });

    test('with no trusted key nothing is accepted', () async {
      final svc = mk(source: _Src(await file(1)), verifier: const SignedEnvelope([]));
      expect(await svc.refresh(now), ConfigRefresh.rejected);
      expect(svc.timeline.entries, isEmpty);
    });

    test('offline, failures and the weekly rule', () async {
      final src = _Src(await file(1));
      final svc = mk(source: src);
      expect(await svc.refresh(now, online: false), ConfigRefresh.skipped);
      expect(src.calls, 0);
      src.fail = true;
      expect(await svc.refresh(now), ConfigRefresh.failed);
      expect(await svc.refresh(now.add(const Duration(days: 2))), ConfigRefresh.skipped);
      src.fail = false;
      expect(await svc.refresh(now.add(const Duration(days: 8))), ConfigRefresh.updated);
    });

    test('accepted settings survive a restart, and are checked again on load', () async {
      final cache = InMemoryClinicCache();
      final svc = mk(cache: cache, source: _Src(await file(2, change: {'onTimeMinutes': 90})));
      await svc.refresh(now);

      final again = mk(cache: cache, source: _Src(await file(2)));
      final tl = await again.load(now.add(const Duration(days: 400))); // long after any expiry
      expect(tl.at(now).onTimeWindow, const Duration(minutes: 90));

      // Someone edits the stored file: it is simply ignored.
      final stored = jsonDecode((await cache.read())!) as Map<String, Object?>;
      final item = (stored['entries']! as List).single as Map<String, Object?>;
      item['envelope'] = TestSigner.tamper(item['envelope']! as String);
      await cache.write(jsonEncode(stored));
      final tampered = mk(cache: cache, source: _Src(await file(2)));
      expect((await tampered.load(now)).entries, isEmpty);

      await cache.write('{broken');
      expect((await mk(cache: cache, source: _Src(await file(2))).load(now)).entries, isEmpty);
    });

    test('the file kept is the signed one, not a rewritten copy', () async {
      final cache = InMemoryClinicCache();
      final svc = mk(cache: cache, source: _Src(await file(1)));
      await svc.refresh(now);
      expect(await cache.read(), contains('signature'));
    });
  });

  group('store', () {
    test('loadConfig applies what was stored; the config getter follows the clock', () async {
      final cache = InMemoryClinicCache();
      final first = mk(cache: cache, source: _Src(await file(1, change: {'onTimeMinutes': 90})));
      await first.refresh(now);

      final s = AppStore(configService: mk(cache: cache, source: _Src(await file(1))));
      expect(s.config.version, 'placeholder-0');
      await s.loadConfig();
      expect(s.config.version, 'v1');
      expect(s.config.onTimeWindow, const Duration(minutes: 90));
    });

    test('refreshConfig updates the app; offline does not fetch', () async {
      final src = _Src(await file(1, change: {'onTimeMinutes': 90}));
      final s = AppStore(configService: mk(source: src));
      s.toggleOnline(false);
      expect(await s.refreshConfig(), ConfigRefresh.skipped);
      expect(src.calls, 0);
      s.toggleOnline(true);
      expect(await s.refreshConfig(force: true), ConfigRefresh.updated);
      expect(s.config.onTimeWindow, const Duration(minutes: 90));
    });

    test('a store with no config service keeps the built-in settings', () async {
      final s = AppStore();
      expect(await s.refreshConfig(), ConfigRefresh.skipped);
      await s.loadConfig();
      expect(s.config.version, 'placeholder-0');
    });

    test('a past dose keeps the rules it was judged under', () async {
      final src = _Src(await file(1));
      final s = AppStore(configService: mk(source: src));
      s.advance(const Duration(hours: 1)); // an hour after the due time: on time under the built-in 2 h window
      s.logDose();
      final coins = s.coins;
      final streak = s.streak;
      s.advance(const Duration(minutes: 1));

      // New settings: only 15 minutes counts as on time. They start now.
      src.body = await file(2, change: {'onTimeMinutes': 15});
      expect(await s.refreshConfig(force: true), ConfigRefresh.updated);

      expect(s.config.onTimeWindow, const Duration(minutes: 15));
      expect(s.coins, coins);
      expect(s.streak, streak);
    });
  });
}
