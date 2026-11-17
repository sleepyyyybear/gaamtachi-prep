import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/clinics_seed.dart';
import 'package:gaamtachi/data/clinic_directory_service.dart';
import 'package:gaamtachi/domain/clinic.dart';
import 'package:gaamtachi/security/signed_envelope.dart';
import 'package:gaamtachi/services/phone_dialer.dart';
import 'package:gaamtachi/store/app_store.dart';

import 'support/signing.dart';

Map<String, Object?> clinic(String id, {String phone = '028 1234 5678', Object? services}) => {
      'id': id,
      'name': 'Clinic $id',
      'district': 'District 1',
      'hours': '8:00 to 17:00',
      'phone': phone,
      'services': services ?? ['pep', 'prep', 'hivTest'],
    };

String listJson({
  Object? version = 3,
  String updatedAt = '2026-10-01T00:00:00Z',
  Object? hotline = const {'name': 'Hotline', 'number': '1800 1234'},
  Object? clinics,
}) =>
    jsonEncode({
      'version': version,
      'updatedAt': updatedAt,
      if (hotline != null) 'hotline': hotline,
      'clinics': clinics ?? [clinic('a'), clinic('b')],
    });

class FakeSource implements ClinicSource {
  FakeSource(this.body);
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
  late TestSigner signer;

  setUpAll(() async => signer = await TestSigner.create());

  /// A signed clinic list. Takes the same arguments as [listJson].
  Future<String> sl({
    int version = 3,
    String updatedAt = '2026-10-01T00:00:00Z',
    Object? clinics,
    DateTime? expiresAt,
  }) =>
      signer.sign(
        type: ClinicDirectoryService.type,
        version: version,
        expiresAt: expiresAt,
        data: jsonDecode(listJson(version: version, updatedAt: updatedAt, clinics: clinics)) as Map<String, Object?>,
      );

  ClinicDirectoryService mk({required ClinicCache cache, required ClinicSource source}) =>
      ClinicDirectoryService(cache: cache, source: source, verifier: signer.verifier);

  group('parse', () {
    test('a good list', () {
      final d = ClinicDirectory.parse(listJson());
      expect(d.version, 3);
      expect(d.clinics.length, 2);
      expect(d.hotline.number, '1800 1234');
      expect(d.clinics.first.services, {ClinicService.pep, ClinicService.prep, ClinicService.hivTest});
    });

    test('unknown service names are ignored, not fatal', () {
      final d = ClinicDirectory.parse(listJson(clinics: [clinic('a', services: ['pep', 'telehealth'])]));
      expect(d.clinics.single.services, {ClinicService.pep});
    });

    test('the whole list is refused when anything is wrong', () {
      final bad = <String, String>{
        'not json': 'hello',
        'not an object': '[]',
        'version as text': listJson(version: '3'),
        'version zero': listJson(version: 0),
        'bad date': listJson(updatedAt: 'yesterday'),
        'no hotline': listJson(hotline: null),
        'hotline text instead of number': listJson(hotline: {'name': 'H', 'number': 'call me'}),
        'empty list': listJson(clinics: <Object>[]),
        'duplicate ids': listJson(clinics: [clinic('a'), clinic('a')]),
        'link in phone': listJson(clinics: [clinic('a', phone: 'https://evil.example')]),
        'command in phone': listJson(clinics: [clinic('a', phone: '123;rm -rf')]),
        'phone too short': listJson(clinics: [clinic('a', phone: '12')]),
        'blank name': listJson(clinics: [
          {...clinic('a'), 'name': '  '}
        ]),
        'huge text': listJson(clinics: [
          {...clinic('a'), 'name': 'x' * 500}
        ]),
        'control character': listJson(clinics: [
          {...clinic('a'), 'name': 'a\u0007b'}
        ]),
        'too many clinics': listJson(clinics: [for (var i = 0; i < 301; i++) clinic('c$i')]),
      };
      bad.forEach((why, json) {
        expect(() => ClinicDirectory.parse(json), throwsA(isA<ClinicDirectoryError>()), reason: why);
      });
    });

    test('round trip through the cache format', () {
      final d = ClinicDirectory.parse(listJson());
      final back = ClinicDirectory.parse(d.encode());
      expect(back.version, d.version);
      expect(back.clinics.map((c) => c.id), ['a', 'b']);
    });

    test('dial string keeps digits and a leading plus only', () {
      expect(ClinicDirectory.dialString('+84 28 1234 5678'), '+842812345678');
      expect(ClinicDirectory.dialString('(028) 123-4567'), '0281234567');
      expect(ClinicDirectory.dialString('[PHONE]'), '');
    });

    test('staleness: placeholder never, real list after 90 days', () {
      expect(kSeedDirectory.isStale(now), isFalse);
      final fresh = ClinicDirectory.parse(listJson(updatedAt: '2026-10-01T00:00:00Z'));
      final old = ClinicDirectory.parse(listJson(updatedAt: '2026-01-01T00:00:00Z'));
      expect(fresh.isStale(now), isFalse);
      expect(old.isStale(now), isTrue);
    });
  });

  group('service', () {
    test('starts from the built-in list when nothing is cached', () async {
      final svc = mk(cache: InMemoryClinicCache(), source: FakeSource(await sl()));
      expect((await svc.load()).isPlaceholder, isTrue);
    });

    test('a damaged cache falls back to the built-in list', () async {
      final cache = InMemoryClinicCache();
      await cache.write('{broken');
      final svc = mk(cache: cache, source: FakeSource(await sl()));
      expect((await svc.load()).isPlaceholder, isTrue);
    });

    test('first update replaces the placeholder and is cached', () async {
      final cache = InMemoryClinicCache();
      final svc = mk(cache: cache, source: FakeSource(await sl(version: 1)));
      expect(await svc.refresh(now), ClinicRefresh.updated);
      expect(svc.current.version, 1);
      final again = mk(cache: cache, source: FakeSource(await sl()));
      expect((await again.load()).version, 1); // survives restart
    });

    test('an older list is refused, an equal one changes nothing', () async {
      final src = FakeSource(await sl(version: 5));
      final svc = mk(cache: InMemoryClinicCache(), source: src);
      await svc.refresh(now);
      src.body = await sl(version: 4);
      expect(await svc.refresh(now, force: true), ClinicRefresh.rejected);
      expect(svc.current.version, 5);
      src.body = await sl(version: 5);
      expect(await svc.refresh(now, force: true), ClinicRefresh.unchanged);
    });

    test('a bad download never replaces a good list', () async {
      final src = FakeSource(await sl(version: 2));
      final svc = mk(cache: InMemoryClinicCache(), source: src);
      await svc.refresh(now);
      src.body = await sl(version: 9, clinics: [clinic('x', phone: 'evil')]);
      expect(await svc.refresh(now, force: true), ClinicRefresh.rejected);
      expect(svc.current.version, 2);
      src.fail = true;
      expect(await svc.refresh(now, force: true), ClinicRefresh.failed);
      expect(svc.current.version, 2);
    });

    test('offline skips the network; a recent try waits a week', () async {
      final src = FakeSource(await sl());
      final svc = mk(cache: InMemoryClinicCache(), source: src);
      expect(await svc.refresh(now, online: false), ClinicRefresh.skipped);
      expect(src.calls, 0);
      await svc.refresh(now);
      expect(src.calls, 1);
      expect(await svc.refresh(now.add(const Duration(days: 3))), ClinicRefresh.skipped);
      expect(src.calls, 1);
      await svc.refresh(now.add(const Duration(days: 8)));
      expect(src.calls, 2);
    });

    group('signing', () {
      test('an unsigned list is refused even if it is perfectly valid', () async {
        final svc = mk(cache: InMemoryClinicCache(), source: FakeSource(listJson(version: 9)));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
        expect(svc.current.isPlaceholder, isTrue);
      });

      test('a list changed after signing is refused', () async {
        final svc = mk(cache: InMemoryClinicCache(), source: FakeSource(TestSigner.tamper(await sl(version: 4))));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
        expect(svc.current.isPlaceholder, isTrue);
      });

      test('a list signed by another key is refused', () async {
        final other = await TestSigner.create(seedByte: 9);
        final body = await other.sign(
            type: ClinicDirectoryService.type,
            version: 4,
            data: jsonDecode(listJson(version: 4)) as Map<String, Object?>);
        final svc = mk(cache: InMemoryClinicCache(), source: FakeSource(body));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
      });

      test('a file signed for another purpose is refused', () async {
        final body = await signer.sign(
            type: 'clinical-config',
            version: 4,
            data: jsonDecode(listJson(version: 4)) as Map<String, Object?>);
        final svc = mk(cache: InMemoryClinicCache(), source: FakeSource(body));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
      });

      test('the inner version must match the signed version', () async {
        final body = await signer.sign(
            type: ClinicDirectoryService.type,
            version: 8,
            data: jsonDecode(listJson(version: 2)) as Map<String, Object?>);
        final svc = mk(cache: InMemoryClinicCache(), source: FakeSource(body));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
      });

      test('an expired file is not accepted from the network', () async {
        final svc = mk(
            cache: InMemoryClinicCache(),
            source: FakeSource(await sl(expiresAt: now.subtract(const Duration(days: 1)))));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
      });

      test('a cache edited on the phone is ignored on load', () async {
        final cache = InMemoryClinicCache();
        final svc = mk(cache: cache, source: FakeSource(await sl(version: 6)));
        await svc.refresh(now);
        await cache.write(TestSigner.tamper((await cache.read())!));
        final again = mk(cache: cache, source: FakeSource(await sl()));
        expect((await again.load(now)).isPlaceholder, isTrue);
      });

      test('with no trusted key nothing is accepted', () async {
        final svc = ClinicDirectoryService(
            cache: InMemoryClinicCache(),
            source: FakeSource(await sl()),
            verifier: const SignedEnvelope([]));
        expect(await svc.refresh(now), ClinicRefresh.rejected);
        expect(svc.current.isPlaceholder, isTrue);
      });
    });
  });

  group('store', () {
    test('hotline and clinic buttons open the dialer; nothing is logged', () async {
      final dial = RecordingPhoneDialer();
      final s = AppStore(dialer: dial);
      final before = s.log.length;
      await s.callHotline();
      await s.callClinic('seed-pride-hcm');
      expect(dial.dialed, ['[HOTLINE NUMBER]', '0339 172 799']);
      expect(await s.callClinic('nope'), isFalse);
      expect(s.log.length, before);
    });

    test('placeholder list says so; a real list shows its date', () async {
      final svc = mk(
          cache: InMemoryClinicCache(), source: FakeSource(await sl(updatedAt: '2026-10-01T00:00:00Z')));
      final s = AppStore(clinicService: svc);
      expect(s.clinicsNote, contains('Nov 9'));
      expect(await s.refreshClinics(force: true), ClinicRefresh.updated);
      expect(s.clinicsNote, contains('Oct 1'));
      expect(s.clinicList.length, 2);
      expect(s.hotlineNumber, '1800 1234');
      expect(s.clinicsStale, isFalse);
    });

    test('an out-of-date list is flagged', () async {
      final svc = mk(
          cache: InMemoryClinicCache(), source: FakeSource(await sl(updatedAt: '2026-01-01T00:00:00Z')));
      final s = AppStore(clinicService: svc);
      await s.refreshClinics(force: true);
      expect(s.clinicsStale, isTrue);
    });

    test('loadClinics reads the cache before any network', () async {
      final cache = InMemoryClinicCache();
      await cache.write(await sl(version: 7));
      final src = FakeSource(await sl(version: 7));
      final s = AppStore(clinicService: mk(cache: cache, source: src));
      await s.loadClinics();
      expect(s.directory.version, 7);
    });

    test('offline store does not fetch', () async {
      final src = FakeSource(await sl());
      final s = AppStore(clinicService: mk(cache: InMemoryClinicCache(), source: src));
      s.toggleOnline(false);
      expect(await s.refreshClinics(), ClinicRefresh.skipped);
      expect(src.calls, 0);
    });
  });
}
