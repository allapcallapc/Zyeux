import 'package:flutter/material.dart';

import 'characters.dart';

/// The face photo with a box over the eyes: drag the box (or tap where the
/// eyes are) to move it; [EyeCropper.resize] gives the size for a slider.
/// The box keeps the eye window's shape ([kEyeAspect]), so the crop fills
/// the character's eye window exactly.
class EyeCropper extends StatelessWidget {
  const EyeCropper({
    super.key,
    required this.image,
    required this.imageSize,
    required this.rect,
    required this.onChanged,
    this.onDragging,
  });

  final ImageProvider image;
  final Size imageSize;

  /// Fractions of the photo's width/height.
  final Rect rect;
  final ValueChanged<Rect> onChanged;

  /// True while a finger/mouse is on the photo - the editor stops scrolling
  /// meanwhile, so dragging the box doesn't scroll the page on a phone.
  final ValueChanged<bool>? onDragging;

  /// A box [width] wide (fraction of the photo) at the same center.
  static Rect resize(Rect rect, double width, Size imageSize) {
    final height = width * imageSize.width / kEyeAspect / imageSize.height;
    return clamp(Rect.fromCenter(center: rect.center, width: width, height: height));
  }

  /// The default box: across the upper-middle of the face.
  static Rect initial(Size imageSize) =>
      resize(const Rect.fromLTWH(0.2, 0.3, 0.6, 0.1), 0.6, imageSize);

  static Rect clamp(Rect r) {
    final w = r.width.clamp(0.05, 1.0);
    final h = r.height.clamp(0.02, 1.0);
    return Rect.fromLTWH(r.left.clamp(0.0, 1 - w), r.top.clamp(0.0, 1 - h), w, h);
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 380),
        child: AspectRatio(
          aspectRatio: imageSize.aspectRatio,
          child: LayoutBuilder(builder: (context, box) {
            final size = Size(box.maxWidth, box.maxHeight);
            return Listener(
              onPointerDown: (_) => onDragging?.call(true),
              onPointerUp: (_) => onDragging?.call(false),
              onPointerCancel: (_) => onDragging?.call(false),
              child: GestureDetector(
                onTapUp: (d) => onChanged(clamp(Rect.fromCenter(
                  center: Offset(d.localPosition.dx / size.width, d.localPosition.dy / size.height),
                  width: rect.width,
                  height: rect.height,
                ))),
                onPanUpdate: (d) =>
                    onChanged(clamp(rect.shift(Offset(d.delta.dx / size.width, d.delta.dy / size.height)))),
                child: Stack(fit: StackFit.expand, children: [
                  Image(image: image, fit: BoxFit.fill),
                  CustomPaint(painter: _CropOverlay(rect)),
                ]),
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _CropOverlay extends CustomPainter {
  _CropOverlay(this.rect);

  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Rect.fromLTWH(
      rect.left * size.width,
      rect.top * size.height,
      rect.width * size.width,
      rect.height * size.height,
    );
    final window = RRect.fromRectAndRadius(box, Radius.circular(box.height / 2));
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRRect(window)),
      Paint()..color = Colors.black54,
    );
    canvas.drawRRect(
      window,
      Paint()
        ..color = const Color(0xFFF9A825)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_CropOverlay old) => old.rect != rect;
}
