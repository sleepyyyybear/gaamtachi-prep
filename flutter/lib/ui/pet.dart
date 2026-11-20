import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../domain/companion.dart';
import '../l10n/tr.dart';
import '../store/store_scope.dart';

enum WPetMood { calm, happy, waiting }

/// The companion, drawn with a CustomPainter so no image assets are needed.
/// Same shapes as the mockup (180 x 180 drawing space). The species comes from the store
/// unless one is passed in (the chooser shows both side by side).
class WPet extends StatelessWidget {
  const WPet({super.key, this.label = 'Gaâmtachi', this.size = 140, this.mood = WPetMood.calm, this.species, this.outfit});

  final String label; // used as the accessibility label
  final double size;
  final WPetMood mood;
  final PetSpecies? species;

  /// What it wears. Null means whatever the person has put on in the shop; pass a set (even an
  /// empty one) to show something else, such as one item on the shop tile.
  final Set<String>? outfit;

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.maybeOf(context);
    final sp = species ?? store?.petSpecies ?? PetSpecies.dog;
    final wear = outfit ?? store?.wearing ?? const <String>{};
    final spoken = label.replaceAll(L10n.defaultPetName, L10n.petName);
    return Center(
      child: Semantics(
        label: spoken,
        image: true,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(painter: _PetPainter(mood, sp, wear)),
        ),
      ),
    );
  }
}

class _PetPainter extends CustomPainter {
  _PetPainter(this.mood, this.species, this.outfit);
  final WPetMood mood;
  final PetSpecies species;
  final Set<String> outfit;

  static const Color _ear = Color(0xFFE3A468);
  static const Color _face = Color(0xFFFFF1DC);
  static const Color _blush = Color(0xFFF7B7A3);
  static const Color _ink = Color(0xFF2B1E1A);
  static const Color _mouth = Color(0xFFB8473F);
  static const Color _nose = Color(0xFFE88F8F);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 180, size.height / 180);
    canvas.translate(-30, -10); // the mockup's viewBox is "30 10 180 180"

    Paint fill(Color c, [double o = 1]) => Paint()..color = c.withValues(alpha: o);
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    void oval(double cx, double cy, double rx, double ry, Paint p) =>
        canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2), p);
    void tri(Offset a, Offset b, Offset c, Paint p) =>
        canvas.drawPath(Path()..moveTo(a.dx, a.dy)..lineTo(b.dx, b.dy)..lineTo(c.dx, c.dy)..close(), p);

    final cat = species == PetSpecies.cat;
    bool has(String n) => outfit.contains(n);

    if (has('Cape')) {
      // behind the head: only the flared sides and hem show
      canvas.drawPath(
          Path()
            ..moveTo(66, 150)
            ..quadraticBezierTo(30, 186, 52, 206)
            ..lineTo(188, 206)
            ..quadraticBezierTo(210, 186, 174, 150)
            ..close(),
          fill(const Color(0xFFC0504D)));
    }

    // ears
    if (cat) {
      tri(const Offset(58, 72), const Offset(46, 16), const Offset(100, 48), fill(_ear));
      tri(const Offset(62, 60), const Offset(55, 33), const Offset(84, 50), fill(_blush));
      tri(const Offset(182, 72), const Offset(194, 16), const Offset(140, 48), fill(_ear));
      tri(const Offset(178, 60), const Offset(185, 33), const Offset(156, 50), fill(_blush));
    } else {
      for (final left in [true, false]) {
        canvas.save();
        canvas.translate(left ? 62 : 178, 86);
        canvas.rotate((left ? 24 : -24) * 3.14159265 / 180);
        canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 44, height: 80), fill(_ear));
        canvas.restore();
      }
    }
    // head, paws, forehead tuft
    canvas.drawCircle(const Offset(120, 104), 70, fill(_face));
    canvas.drawCircle(const Offset(58, 124), 15, fill(_face));
    canvas.drawCircle(const Offset(182, 124), 15, fill(_face));
    canvas.drawCircle(const Offset(110, 36), 9, fill(_face));
    canvas.drawCircle(const Offset(123, 31), 10, fill(_face));
    canvas.drawCircle(const Offset(134, 38), 8, fill(_face));
    if (cat) {
      canvas.drawPath(
          Path()
            ..moveTo(120, 52)
            ..relativeLineTo(0, 12)
            ..moveTo(108, 54)
            ..relativeLineTo(3, 11)
            ..moveTo(132, 54)
            ..relativeLineTo(-3, 11),
          stroke(_ear, 5));
    }

    // eyes sit slightly differently on the two faces
    final ex = cat ? 28.0 : 26.0;
    final ey = cat ? 106.0 : 104.0;
    final lx = 120 - ex, rx = 120 + ex;
    // cheeks
    final cy = cat ? 126.0 : 124.0;
    final cx = cat ? 44.0 : 42.0;
    oval(120 - cx, cy, 9, 9, fill(_blush, 0.75));
    oval(120 + cx, cy, 9, 9, fill(_blush, 0.75));

    if (mood == WPetMood.happy) {
      for (final x in [lx, rx]) {
        canvas.drawPath(
            Path()
              ..moveTo(x - 9, ey + 4)
              ..quadraticBezierTo(x, ey - 10, x + 9, ey + 4),
            stroke(_ink, 5));
      }
    } else {
      oval(lx, ey, 9, 11, fill(_ink));
      oval(rx, ey, 9, 11, fill(_ink));
      canvas.drawCircle(Offset(lx + 3, ey - 4), 3.5, fill(Colors.white));
      canvas.drawCircle(Offset(rx + 3, ey - 4), 3.5, fill(Colors.white));
    }
    if (mood == WPetMood.waiting) {
      // calm brows: waiting, never upset
      for (final x in [lx, rx]) {
        canvas.drawPath(
            Path()
              ..moveTo(x - 10, ey - 16)
              ..quadraticBezierTo(x, ey - 20, x + 10, ey - 15),
            stroke(_ink, 3.5));
      }
    }

    // nose and mouth
    if (cat) {
      tri(const Offset(114, 120), const Offset(126, 120), const Offset(120, 128), fill(_nose));
      if (mood == WPetMood.waiting) {
        oval(120, 138, 5, 4, fill(_ink));
      } else if (mood == WPetMood.happy) {
        canvas.drawPath(
            Path()
              ..moveTo(106, 130)
              ..quadraticBezierTo(120, 150, 134, 130)
              ..close(),
            fill(_mouth));
      } else {
        canvas.drawPath(
            Path()
              ..moveTo(110, 133)
              ..quadraticBezierTo(120, 149, 130, 133)
              ..close(),
            fill(_mouth));
      }
    } else {
      oval(120, 122, 11, 8, fill(_ink));
      if (mood == WPetMood.waiting) {
        oval(120, 138, 5, 4, fill(_ink));
      } else {
        canvas.drawPath(
            Path()
              ..moveTo(104, 133)
              ..quadraticBezierTo(120, 159, 136, 133)
              ..close(),
            fill(_mouth));
        oval(120, 146, 8, 6, fill(const Color(0xFFF28C8C)));
      }
    }

    // ---- outfits (drawn over the face, same 180 x 180 space) ----
    if (has('Scarf')) {
      canvas.drawPath(
          Path()
            ..moveTo(62, 150)
            ..quadraticBezierTo(120, 190, 178, 150),
          stroke(const Color(0xFFE07A5F), 15));
      canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(150, 160, 16, 34), const Radius.circular(6)),
          fill(const Color(0xFFE07A5F)));
      canvas.drawLine(const Offset(158, 176), const Offset(158, 190), stroke(const Color(0xFFFFF1DC), 3));
    }
    if (has('Bandana')) {
      tri(const Offset(64, 150), const Offset(176, 150), const Offset(120, 198), fill(const Color(0xFF4F86C6)));
      for (final d in const [Offset(108, 164), Offset(132, 164), Offset(120, 178)]) {
        canvas.drawCircle(d, 3, fill(const Color(0xFFFFFFFF)));
      }
    }
    if (has('Collar')) {
      canvas.drawPath(
          Path()
            ..moveTo(64, 152)
            ..quadraticBezierTo(120, 186, 176, 152),
          stroke(const Color(0xFFE8B84A), 8));
      canvas.drawCircle(const Offset(120, 176), 8, fill(const Color(0xFFE8B84A)));
      canvas.drawCircle(const Offset(120, 178), 3, fill(_ink));
    }
    if (has('Glasses')) {
      for (final x in [lx, rx]) {
        canvas.drawCircle(Offset(x, ey), 17, stroke(_ink, 4));
      }
      canvas.drawLine(Offset(lx + 17, ey), Offset(rx - 17, ey), stroke(_ink, 4));
    }
    if (has('Hat')) {
      tri(const Offset(96, 50), const Offset(144, 50), const Offset(120, 4), fill(const Color(0xFFF4C95D)));
      canvas.drawLine(const Offset(104, 38), const Offset(136, 38), stroke(const Color(0xFFE07A5F), 5));
      canvas.drawCircle(const Offset(120, 6), 6, fill(const Color(0xFFE07A5F)));
    }
    if (has('Beret')) {
      canvas.save();
      canvas.translate(112, 40);
      canvas.rotate(-0.17);
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 92, height: 34), fill(const Color(0xFF8E4A6B)));
      canvas.restore();
      canvas.drawCircle(const Offset(112, 22), 5, fill(const Color(0xFF8E4A6B)));
    }
    if (has('Flower crown')) {
      const petals = [Color(0xFFF28C8C), Color(0xFFF4C95D), Color(0xFFB39DDB), Color(0xFFF28C8C), Color(0xFFF4C95D)];
      const spots = [Offset(76, 54), Offset(97, 40), Offset(120, 35), Offset(143, 40), Offset(164, 54)];
      for (var i = 0; i < spots.length; i++) {
        canvas.drawCircle(spots[i], 9, fill(petals[i]));
        canvas.drawCircle(spots[i], 3.5, fill(const Color(0xFFFFFFFF)));
      }
    }
    if (has('Bow')) {
      const c = Color(0xFFE86A92);
      tri(const Offset(166, 52), const Offset(190, 36), const Offset(190, 68), fill(c));
      tri(const Offset(166, 52), const Offset(142, 36), const Offset(142, 68), fill(c));
      canvas.drawCircle(const Offset(166, 52), 7, fill(const Color(0xFFC84B77)));
    }

    if (mood == WPetMood.waiting) {
      // a small bag held out: the dose is ready
      canvas.drawPath(
          Path()
            ..moveTo(176, 150)
            ..quadraticBezierTo(172, 136, 184, 136)
            ..quadraticBezierTo(196, 136, 192, 150),
          stroke(WColors.deep, 4));
      canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTWH(164, 148, 40, 40), const Radius.circular(10)),
          fill(WColors.green));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PetPainter old) => old.mood != mood || old.species != species || !_sameSet(old.outfit, outfit);

  static bool _sameSet(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);
}
