import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/clinics_seed.dart';
import 'package:gaamtachi/domain/clinic.dart';

void main() {
  test('the built-in clinics pass the same checks as a signed list', () {
    // Same strict parser the app uses for updates; the placeholder hotline is swapped for a
    // valid number because it is the one thing the seed deliberately leaves open.
    final json = ClinicDirectory(
      version: 1,
      updatedAt: kSeedDirectory.updatedAt,
      hotline: const Hotline(name: 'Hotline', number: '1800 0000'),
      clinics: kSeedDirectory.clinics,
    ).encode();
    final back = ClinicDirectory.parse(json);
    expect(back.clinics.length, kSeedDirectory.clinics.length);
  });

  test('every built-in clinic has a dialable number and PrEP', () {
    for (final c in kSeedDirectory.clinics) {
      expect(ClinicDirectory.dialString(c.phone).length, greaterThanOrEqualTo(9), reason: c.id);
      expect(c.services, contains(ClinicService.prep), reason: c.id);
      expect(c.name, isNot(contains('[')), reason: c.id);
    }
  });

  test('the hotline stays a placeholder until a real one is confirmed', () {
    expect(kSeedDirectory.hotline.number, startsWith('['));
  });
}
