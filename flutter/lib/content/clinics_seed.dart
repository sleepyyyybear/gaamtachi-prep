import '../domain/clinic.dart';

/// Ships inside the app so the help card works on the very first launch, with no connection.
///
/// These four entries come from each clinic's own website (checked 9 Nov 2026; sources and
/// open questions in docs/clinic_research.md). They are a starting point, NOT a vetted list:
/// the team must call each one before launch, and the signed list from the backend replaces
/// this one on first update. Clinics change hours, numbers and free-PrEP programmes often
/// (several free programmes were paused in 2025 when donor funding changed), so nothing here
/// says PrEP is free.
///
/// Left as a placeholder on purpose: the hotline. No national or community hotline number has
/// been confirmed yet, and a wrong number on a help card is worse than none.
final ClinicDirectory kSeedDirectory = ClinicDirectory(
  version: 0,
  updatedAt: DateTime.utc(2026, 11, 9),
  isPlaceholder: true,
  hotline: const Hotline(name: 'Hotline', number: '[HOTLINE NUMBER]'),
  clinics: const [
    Clinic(
      id: 'seed-shp-hanoi',
      name: 'Phòng khám SHP, Bệnh viện Đại học Y Hà Nội',
      district: 'Đống Đa, Hà Nội',
      hours: 'T2, T4, T5, T6: 8:00–12:00, 13:30–17:00; T3, T7: 8:00–12:00',
      phone: '0364 092 086',
      services: {ClinicService.prep},
    ),
    Clinic(
      id: 'seed-pride-hcm',
      name: 'Phòng khám cộng đồng Pride VN',
      district: 'P. Trung Mỹ Tây, TP. Hồ Chí Minh',
      hours: '8:00–20:00 hằng ngày',
      phone: '0339 172 799',
      services: {ClinicService.pep, ClinicService.prep, ClinicService.hivTest},
    ),
    Clinic(
      id: 'seed-galant-hcm',
      name: 'Phòng khám Galant (tư nhân), cơ sở Trần Bình Trọng',
      district: 'Quận 5, TP. Hồ Chí Minh',
      hours: '8:00–20:00 hằng ngày',
      phone: '0943 108 138',
      services: {ClinicService.prep, ClinicService.hivTest},
    ),
    Clinic(
      id: 'seed-galant-hanoi',
      name: 'Phòng khám Galant (tư nhân), cơ sở Trung Kính',
      district: 'Cầu Giấy, Hà Nội',
      hours: 'Gọi để hỏi giờ mở cửa',
      phone: '0964 269 100',
      services: {ClinicService.prep, ClinicService.hivTest},
    ),
  ],
);
