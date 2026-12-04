import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../app/theme.dart';
import '../l10n/l10n.dart';
import 'pet.dart';

class Star {
  Star(this.x, this.y, this.speed);
  double x; // 0..1 across
  double y; // 0 at the top, 1 at the bottom
  final double speed; // fractions of the height per second
}

/// The rules of "Catch the stars", with no drawing, so they can be tested.
/// No timer, no lives, no score to beat: a missed star just goes away.
class StarField {
  StarField({Random? random, this.spawnEvery = 1.1, this.catchWidth = 0.14, this.maxStars = 8})
      : _rnd = random ?? Random();

  final Random _rnd;
  final double spawnEvery;
  final double catchWidth;
  final int maxStars;

  /// The band near the bottom where Gaâmtachi can catch a star.
  static const double catchTop = 0.78;
  static const double catchBottom = 0.97;

  final List<Star> stars = <Star>[];
  int caught = 0;
  double bongX = 0.5;
  double _sinceSpawn = 0;

  void moveBong(double x) => bongX = x.clamp(0.05, 0.95).toDouble();

  void step(double dt) {
    _sinceSpawn += dt;
    while (_sinceSpawn >= spawnEvery) {
      _sinceSpawn -= spawnEvery;
      if (stars.length < maxStars) {
        stars.add(Star(0.08 + _rnd.nextDouble() * 0.84, 0, 0.22 + _rnd.nextDouble() * 0.12));
      }
    }
    for (final s in stars) {
      s.y += s.speed * dt;
    }
    stars.removeWhere((s) {
      if (s.y >= catchTop && s.y <= catchBottom && (s.x - bongX).abs() <= catchWidth) {
        caught++;
        return true;
      }
      return s.y > 1.05;
    });
  }
}

/// "Catch the stars": drag Gaâmtachi left and right. Just for fun: nothing is saved, no
/// events, no coins. It pauses by itself when the app goes to the background.
class WStarGame extends StatefulWidget {
  const WStarGame({super.key, this.random});

  /// Tests pass a seeded Random.
  final Random? random;

  @override
  State<WStarGame> createState() => _WStarGameState();
}

class _WStarGameState extends State<WStarGame> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final StarField _field = StarField(random: widget.random);
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _field.stars.add(Star(0.5, 0.1, 0.22));
    WidgetsBinding.instance.addObserver(this);
    _ticker.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    var dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt > 0.05) dt = 0.05; // a hiccup never makes stars jump
    final calm = MediaQuery.of(context).disableAnimations ? 0.5 : 1.0; // slower with reduced motion
    setState(() => _field.step(dt * calm));
  }

  void _pause() {
    if (_paused) return;
    _paused = true;
    if (_ticker.isActive) _ticker.stop();
  }

  void _resume() {
    if (!_paused) return;
    _paused = false;
    _last = Duration.zero;
    _ticker.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _pause();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.tr('Stars caught: {n}', {'n': _field.caught}),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: WColors.selectedInkFor(context),
            )),
        const SizedBox(height: 8),
        SizedBox(
          height: 340,
          child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth, h = box.maxHeight;
            const bong = 72.0;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (d) => _field.moveBong(d.localPosition.dx / w),
              onTapDown: (d) => _field.moveBong(d.localPosition.dx / w),
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: WColors.goodSurfaceFor(context),
                    borderRadius: BorderRadius.circular(WRadius.row)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(WRadius.row),
                  child: Stack(
                    children: [
                      for (final s in _field.stars)
                        Positioned(
                          left: s.x * w - 14,
                          top: s.y * h - 14,
                          child: const Icon(Icons.star, size: 28, color: WColors.coin),
                        ),
                      Positioned(
                        left: _field.bongX * w - bong / 2,
                        top: h * 0.87 - bong / 2,
                        child: const WPet(label: 'Play area', size: bong, mood: WPetMood.happy),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(_paused ? _resume : _pause),
          icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
          label: Text(context.tr(_paused ? 'Keep playing' : 'Pause')),
        ),
      ],
    );
  }
}
