import 'dart:convert';

enum ClinicService { pep, prep, hivTest }

class Clinic {
  const Clinic({
    required this.id,
    required this.name,
    required this.district,
    required this.hours,
    required this.phone,
    this.services = const <ClinicService>{},
  });

  final String id;
  final String name;
  final String district;
  final String hours;
  final String phone;
  final Set<ClinicService> services;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'district': district,
        'hours': hours,
        'phone': phone,
        'services': [for (final s in services) s.name],
      };
}

class Hotline {
  const Hotline({required this.name, required this.number});
  final String name;
  final String number;
}

class ClinicDirectoryError implements Exception {
  const ClinicDirectoryError(this.message);
  final String message;
  @override
  String toString() => 'ClinicDirectoryError: $message';
}

/// The fixed list every user receives. No search, no location, no per-user
/// content, so fetching it reveals nothing about the person.
class ClinicDirectory {
  const ClinicDirectory({
    required this.version,
    required this.updatedAt,
    required this.hotline,
    required this.clinics,
    this.isPlaceholder = false,
  });

  /// Increases with every published list. Used to refuse an older list.
  final int version;
  final DateTime updatedAt;
  final Hotline hotline;
  final List<Clinic> clinics;

  /// True for the built-in list that ships with the app before the first update.
  final bool isPlaceholder;

  static const int maxClinics = 300;
  static const int maxText = 120;

  /// The phone formats we accept: digits with an optional leading + and common
  /// separators. Nothing that could smuggle a link or a command into a dial string.
  static final RegExp _phone = RegExp(r'^\+?[0-9][0-9 .()\-]{2,19}$');

  bool isStale(DateTime now, {Duration after = const Duration(days: 90)}) =>
      !isPlaceholder && now.difference(updatedAt) > after;

  Map<String, Object?> toJson() => {
        'version': version,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'hotline': {'name': hotline.name, 'number': hotline.number},
        'clinics': [for (final c in clinics) c.toJson()],
      };

  String encode() => jsonEncode(toJson());

  /// Strict. Any problem rejects the whole list, so a bad update can never
  /// replace a good cached one.
  static ClinicDirectory parse(String source) {
    final Object? root;
    try {
      root = jsonDecode(source);
    } on FormatException {
      throw const ClinicDirectoryError('not JSON');
    }
    if (root is! Map) throw const ClinicDirectoryError('not an object');
    final version = root['version'];
    if (version is! int || version < 1) throw const ClinicDirectoryError('bad version');
    final updated = DateTime.tryParse('${root['updatedAt']}');
    if (updated == null) throw const ClinicDirectoryError('bad updatedAt');

    final h = root['hotline'];
    if (h is! Map) throw const ClinicDirectoryError('no hotline');
    final hotline = Hotline(name: _text(h['name'], 'hotline name'), number: _number(h['number'], 'hotline number'));

    final raw = root['clinics'];
    if (raw is! List) throw const ClinicDirectoryError('no clinics');
    if (raw.isEmpty) throw const ClinicDirectoryError('empty clinic list');
    if (raw.length > maxClinics) throw const ClinicDirectoryError('too many clinics');

    final ids = <String>{};
    final clinics = <Clinic>[];
    for (final c in raw) {
      if (c is! Map) throw const ClinicDirectoryError('bad clinic');
      final id = _text(c['id'], 'clinic id');
      if (!ids.add(id)) throw ClinicDirectoryError('duplicate id $id');
      final services = <ClinicService>{};
      final sv = c['services'];
      if (sv is List) {
        for (final s in sv) {
          for (final known in ClinicService.values) {
            if (known.name == s) services.add(known); // unknown values are ignored on purpose
          }
        }
      }
      clinics.add(Clinic(
        id: id,
        name: _text(c['name'], 'clinic name'),
        district: _text(c['district'], 'district'),
        hours: _text(c['hours'], 'hours'),
        phone: _number(c['phone'], 'clinic phone'),
        services: services,
      ));
    }
    return ClinicDirectory(version: version, updatedAt: updated, hotline: hotline, clinics: clinics);
  }

  static String _text(Object? v, String what) {
    if (v is! String) throw ClinicDirectoryError('$what missing');
    final t = v.trim();
    if (t.isEmpty || t.length > maxText) throw ClinicDirectoryError('$what has a bad length');
    if (RegExp(r'[\u0000-\u001f]').hasMatch(t)) throw ClinicDirectoryError('$what has control characters');
    return t;
  }

  static String _number(Object? v, String what) {
    final t = _text(v, what);
    if (!_phone.hasMatch(t)) throw ClinicDirectoryError('$what is not a phone number');
    return t;
  }

  /// What to hand to the dialer: digits and a leading plus only.
  static String dialString(String number) {
    final plus = number.trimLeft().startsWith('+') ? '+' : '';
    return plus + number.replaceAll(RegExp(r'[^0-9]'), '');
  }
}
