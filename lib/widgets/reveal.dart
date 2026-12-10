import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/backend_config.dart';
import 'characters.dart';
import 'eye_photo.dart';

/// The reveal: the character wiggles, sparkles burst, the eye window grows
/// into the person's face (which stays dressed as the character), then the
/// name pops up. Plays once, when it first appears.
class RevealingCharacter extends StatefulWidget {
  const RevealingCharacter({
    super.key,
    required this.character,
    required this.eyesPhotoId,
    required this.name,
    this.facePhotoId,
    this.cutoutPhotoId,
    this.faceBox,
    this.shape = EyeShape.pill,
    this.spacing = kDefaultEyeSpacing,
    this.nameSize = 48,
    this.showName = true,
  });

  final ChristmasCharacter character;
  final String eyesPhotoId;
  final String? facePhotoId;
  final String? cutoutPhotoId;
  final FaceBox? faceBox;
  final EyeShape shape;
  final double spacing;
  final String name;
  final double nameSize;
  /// False on the TV: the right answer is already highlighted among the
  /// choices, so the character gets the whole height.
  final bool showName;

  @override
  State<RevealingCharacter> createState() => _RevealingCharacterState();
}

class _RevealingCharacterState extends State<RevealingCharacter> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200))
    ..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// [t] mapped to 0..1 over [begin]..[end].
  static double _interval(double t, double begin, double end) => ((t - begin) / (end - begin)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final faceId = widget.facePhotoId;
    // Same loading strategy as EyePhoto (see its comment).
    final face = faceId == null
        ? null
        : NetworkImage(BackendConfig.photoUrl(faceId), webHtmlElementStrategy: WebHtmlElementStrategy.fallback);
    final cutoutId = widget.cutoutPhotoId;
    final cutout = cutoutId == null
        ? null
        : NetworkImage(BackendConfig.photoUrl(cutoutId), webHtmlElementStrategy: WebHtmlElementStrategy.fallback);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        // 0.00-0.30 wiggle, 0.25-0.70 the face grows in, 0.20-0.90 sparkles,
        // 0.65-1.00 the name pops up.
        final wiggle = _interval(t, 0, 0.3);
        final angle = math.sin(wiggle * math.pi * 8) * 0.07 * (1 - wiggle);
        final grow = _interval(t, 0.25, 0.7);
        final bounce = 1 + 0.08 * math.sin(math.pi * grow);
        final sparkles = _interval(t, 0.2, 0.9);
        final name = Curves.elasticOut.transform(_interval(t, 0.65, 1));
        return Column(children: [
          Expanded(
            child: Stack(alignment: Alignment.center, children: [
              Positioned.fill(child: CustomPaint(painter: _SparklesPainter(sparkles))),
              Transform.rotate(
                angle: angle,
                child: Transform.scale(
                  scale: bounce,
                  child: CharacterFrame(
                    character: widget.character,
                    shape: widget.shape,
                    spacing: widget.spacing,
                    eyes: EyePhoto(photoId: widget.eyesPhotoId, radius: 0, fit: BoxFit.cover),
                    face: face,
                    faceBox: widget.faceBox,
                    cutout: cutout,
                    reveal: face == null && cutout == null ? 0 : grow,
                  ),
                ),
              ),
            ]),
          ),
          if (widget.showName) ...[
          SizedBox(height: widget.nameSize * 0.2),
          Transform.scale(
            scale: name,
            child: FittedBox(
              child: Text(
                widget.name,
                style: TextStyle(
                  fontSize: widget.nameSize,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFFF9A825),
                  shadows: const [Shadow(blurRadius: 12, color: Colors.black54)],
                ),
              ),
            ),
          ),
          ],
        ]);
      },
    );
  }
}

/// Gold and white four-point stars bursting out from the middle.
class _SparklesPainter extends CustomPainter {
  _SparklesPainter(this.t);

  final double t;

  static const _count = 18;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide * 0.62;
    final fade = math.sin(math.pi * t);
    for (var i = 0; i < _count; i++) {
      // Fixed pseudo-random spread so every reveal looks the same.
      final a = i * 2 * math.pi / _count + (i.isEven ? 0.15 : -0.2);
      final speed = 0.55 + 0.45 * ((i * 37) % 10) / 10;
      final r = maxR * (0.25 + 0.75 * t * speed);
      final p = center + Offset(math.cos(a), math.sin(a)) * r;
      final s = size.shortestSide * (0.018 + 0.014 * ((i * 53) % 7) / 7) * (0.6 + 0.4 * fade);
      final color = (i % 3 == 0 ? Colors.white : const Color(0xFFFFD54F)).withValues(alpha: fade);
      canvas.drawPath(_star(p, s), Paint()..color = color);
    }
  }

  Path _star(Offset c, double r) {
    final inner = r * 0.32;
    final path = Path();
    for (var k = 0; k < 8; k++) {
      final radius = k.isEven ? r : inner;
      final a = k * math.pi / 4 - math.pi / 2;
      final p = c + Offset(math.cos(a), math.sin(a)) * radius;
      k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(_SparklesPainter old) => old.t != t;
}
