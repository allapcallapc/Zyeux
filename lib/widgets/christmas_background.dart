import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Height of the light garland strip at the top of every screen: the app
/// is pushed down by this much so the bulbs never sit on a title.
const double kGarlandHeight = 24;

/// The app's backdrop, behind every screen: a winter night with a garland
/// of blinking Christmas lights along the top and a forest of snowy white
/// trees at the bottom. On big screens (the TV) snow falls too; phones
/// keep a calm, still sky.
class ChristmasBackground extends StatefulWidget {
  const ChristmasBackground({super.key, required this.child});

  final Widget child;

  @override
  State<ChristmasBackground> createState() => _ChristmasBackgroundState();
}

class _ChristmasBackgroundState extends State<ChristmasBackground> with SingleTickerProviderStateMixin {
  // One long loop; the painter derives the blinking and the snow from it.
  late final _clock = AnimationController(vsync: this, duration: const Duration(seconds: 60))..repeat();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final snow = size.shortestSide >= 600;
    return Stack(children: [
      Positioned.fill(
        child: RepaintBoundary(
          child: CustomPaint(painter: _NightPainter(_clock, snow: snow)),
        ),
      ),
      Padding(padding: const EdgeInsets.only(top: kGarlandHeight), child: widget.child),
    ]);
  }
}

class _NightPainter extends CustomPainter {
  _NightPainter(this.clock, {required this.snow}) : super(repaint: clock);

  final Animation<double> clock;
  final bool snow;

  static const _bulbColors = [
    Color(0xFFFF5252),
    Color(0xFFFFD740),
    Color(0xFF69F0AE),
    Color(0xFF40C4FF),
    Color(0xFFFF80AB),
  ];

  /// Seconds since the loop started.
  double get _t => clock.value * 60;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.night);
    if (snow) _paintSnow(canvas, size);
    _paintForest(canvas, size);
    _paintGarland(canvas, size);
  }

  /// Two rows of snowy pines: pale, small ones far away, whiter ones in front.
  void _paintForest(Canvas canvas, Size size) {
    // Low enough to leave the screen to the game, tall enough to read as a
    // forest on a TV.
    final forest = math.min(size.height * 0.2, 170.0);
    final ground = size.height - forest * 0.1;

    final far = Paint()..color = const Color(0xFFC9D6EA).withValues(alpha: 0.18);
    final farStep = forest * 0.42;
    for (var i = 0; i * farStep < size.width + farStep; i++) {
      final h = forest * (0.62 + 0.25 * _noise(i * 37));
      _tree(canvas, Offset(i * farStep + farStep * 0.3, ground), h, far);
    }

    final near = Paint()..color = const Color(0xFFF4F8FF).withValues(alpha: 0.42);
    final nearStep = forest * 1.15;
    for (var i = 0; i * nearStep < size.width + nearStep; i++) {
      final h = forest * (0.75 + 0.25 * _noise(i * 53 + 7));
      _tree(canvas, Offset(i * nearStep + nearStep * 0.2 * _noise(i * 11), ground + 3), h, near);
    }

    canvas.drawRect(
      Rect.fromLTRB(0, ground, size.width, size.height),
      Paint()..color = const Color(0xFFF4F8FF).withValues(alpha: 0.5),
    );
  }

  /// A pine: three stacked triangles, widest at the bottom.
  void _tree(Canvas canvas, Offset base, double h, Paint paint) {
    final w = h * 0.55;
    final path = Path();
    for (var i = 0; i < 3; i++) {
      final top = base.dy - h + i * h * 0.28;
      final half = w * (0.55 + i * 0.22) / 2;
      final bottom = top + h * 0.42;
      path
        ..moveTo(base.dx, top)
        ..lineTo(base.dx + half, bottom)
        ..lineTo(base.dx - half, bottom)
        ..close();
    }
    canvas.drawPath(path, paint);
  }

  /// A wire sagging between hooks, with a colored bulb hanging under each
  /// hook and each sag, blinking out of step.
  void _paintGarland(Canvas canvas, Size size) {
    const span = 48.0;
    const top = 2.0, sag = 10.0;
    double wireY(double x) => top + sag * math.sin(math.pi * (x % span) / span).abs();

    final wire = Path()..moveTo(0, wireY(0));
    for (var x = 4.0; x <= size.width + 4; x += 4) {
      wire.lineTo(x, wireY(x));
    }
    canvas.drawPath(
      wire,
      Paint()
        ..color = const Color(0xFF2D3A2A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    final cap = Paint()..color = const Color(0xFF4A5548);
    final glow = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    var i = 0;
    for (var x = span / 2; x < size.width + span; x += span / 2, i++) {
      final y = wireY(x);
      final color = _bulbColors[i % _bulbColors.length];
      // Each bulb blinks on its own slow rhythm.
      final phase = _noise(i * 29) * 2 * math.pi;
      final on = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(_t * 2.2 + phase));
      final center = Offset(x, y + 9);
      canvas.drawCircle(center, 9, glow..color = color.withValues(alpha: 0.35 * on));
      canvas.drawRect(Rect.fromCenter(center: Offset(x, y + 3), width: 4, height: 4), cap);
      canvas.drawOval(
        Rect.fromCenter(center: center, width: 8, height: 12),
        Paint()..color = Color.lerp(color.withValues(alpha: 0.45), color, on)!,
      );
    }
  }

  /// Slow flakes, each with its own size, speed and drift.
  void _paintSnow(Canvas canvas, Size size) {
    final count = (size.width / 22).clamp(30, 90).toInt();
    final flake = Paint();
    for (var i = 0; i < count; i++) {
      final speed = 14 + 22 * _noise(i * 13 + 3); // pixels per second
      final travel = size.height + 20;
      final y = (_noise(i * 7 + 1) * travel + _t * speed) % travel - 10;
      final x = _noise(i * 17 + 5) * size.width + 8 * math.sin(_t * 0.6 + i);
      final r = 1.0 + 1.6 * _noise(i * 23 + 9);
      canvas.drawCircle(Offset(x, y), r, flake..color = Colors.white.withValues(alpha: 0.35 + 0.4 * _noise(i * 31)));
    }
  }

  /// A fixed pseudo-random value in [0, 1) for [seed]: the forest and the
  /// flakes stay put from frame to frame.
  static double _noise(int seed) {
    final v = math.sin(seed * 12.9898 + 78.233) * 43758.5453;
    return v - v.floorToDouble();
  }

  @override
  bool shouldRepaint(_NightPainter old) => old.snow != snow;
}
