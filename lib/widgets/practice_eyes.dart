import 'package:flutter/material.dart';

import 'characters.dart';

/// The practice question's photo id (backend/src/game-logic.ts
/// PRACTICE_PHOTO_ID): no photo, these eyes are drawn instead.
const kPracticePhotoId = 'practice';

/// Santa's eyes, drawn: twinkling blue eyes under bushy white eyebrows, for
/// the practice question. Fills the eye window like a photo would, with the
/// eyes where the default circles are.
class PracticeEyes extends StatelessWidget {
  const PracticeEyes({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.expand(child: CustomPaint(painter: _SantaEyesPainter()));
}

class _SantaEyesPainter extends CustomPainter {
  const _SantaEyesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFF2C6A0));
    final c = eyeCircles(size, kDefaultEyeSpacing);
    final r = c.radius;
    for (final (center, side) in [(c.left, -1.0), (c.right, 1.0)]) {
      // Rosy cheek under the eye.
      canvas.drawCircle(
        center + Offset(side * r * 0.25, r * 0.95),
        r * 0.45,
        Paint()..color = const Color(0x55E5737A),
      );
      // The eye.
      final eye = Rect.fromCenter(center: center + Offset(0, r * 0.1), width: r * 1.25, height: r * 0.72);
      canvas.drawOval(eye, Paint()..color = Colors.white);
      canvas.drawCircle(eye.center, r * 0.3, Paint()..color = const Color(0xFF3B7DD8));
      canvas.drawCircle(eye.center, r * 0.15, Paint()..color = const Color(0xFF1B1B1B));
      canvas.drawCircle(eye.center + Offset(-r * 0.08, -r * 0.09), r * 0.07, Paint()..color = Colors.white);
      canvas.drawOval(
        eye,
        Paint()
          ..color = const Color(0xFF7A4A33)
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.06,
      );
      // Bushy white eyebrow, a few fluffy puffs.
      final brow = Paint()..color = Colors.white;
      for (var i = 0; i < 5; i++) {
        final t = i / 4;
        canvas.drawCircle(
          center + Offset((t - 0.5) * r * 1.4, -r * (0.62 + 0.12 * (1 - (2 * t - 1).abs()))),
          r * 0.2,
          brow,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SantaEyesPainter oldDelegate) => false;
}
