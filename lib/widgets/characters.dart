import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The Christmas characters a question's eyes can peek through. The names
/// match backend/src/game-logic.ts's CHARACTERS - keep both in step.
enum ChristmasCharacter {
  snowman('Bonhomme de neige', 44, Rect.fromLTWH(22, 18, 56, 56), (left: 27, top: 15, width: 46, height: 63)),
  gingerbread("Bonhomme pain d'épices", 42, Rect.fromLTWH(21, 13, 58, 58), (left: 24, top: 12, width: 52, height: 66)),
  reindeer('Renne', 52, Rect.fromLTWH(20, 28, 60, 66), (left: 21, top: 24, width: 58, height: 80)),
  elf('Lutin', 58, Rect.fromLTWH(23, 35, 54, 54), (left: 26, top: 39, width: 48, height: 59)),
  santa('Père Noël', 54, Rect.fromLTWH(22, 30, 56, 58), (left: 24, top: 35, width: 52, height: 69)),
  penguin('Pingouin', 46, Rect.fromLTWH(20, 22, 60, 54), (left: 26, top: 21, width: 48, height: 61)),
  turkey('Dinde rôtie', 50, Rect.fromLTWH(20, 26, 60, 56), (left: 24, top: 23, width: 52, height: 62));

  const ChristmasCharacter(this.label, this.eyeCenterY, this.head, this.faceSlot);

  final String label;

  /// Where the middle of the eye window is, in the 100 x 133 drawing grid.
  final double eyeCenterY;

  /// The oval the person's face fills at the reveal (grid units): the
  /// character's head, under its hat and accessories. Used when there's no
  /// cut-out face (the face photo grows into it).
  final Rect head;

  /// Where a cut-out face goes at the reveal (grid units): its top edge
  /// tucks under the hat brim, it spans the width between the decorations
  /// (ears, antlers, beard...), and [height] stops the chin on top of the
  /// body. The face keeps its proportions inside: as wide as the slot
  /// unless that would make it taller, then as tall. Tuned by eye.
  final ({double left, double top, double width, double height}) faceSlot;

  static ChristmasCharacter? fromName(String? name) =>
      ChristmasCharacter.values.where((c) => c.name == name).firstOrNull;
}

/// How the eyes show through the character: one window over both eyes
/// (with the bridge of the nose), or one round hole per eye.
enum EyeShape {
  pill('Ovale'),
  circles('Deux ronds');

  const EyeShape(this.label);

  final String label;

  static EyeShape fromName(String? name) =>
      EyeShape.values.where((s) => s.name == name).firstOrNull ?? EyeShape.pill;

  /// The holes, for an eye box of [size] at the origin. In circles mode,
  /// [spacing] is the distance between the two circles' centers, as a
  /// fraction of the box width - the cropper shows the same circles, so
  /// each eye is placed in its hole.
  Path holes(Size size, {double spacing = kDefaultEyeSpacing}) {
    if (this == EyeShape.pill) {
      return Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2)));
    }
    final c = eyeCircles(size, spacing);
    return Path()
      ..addOval(Rect.fromCircle(center: c.left, radius: c.radius))
      ..addOval(Rect.fromCircle(center: c.right, radius: c.radius));
  }
}

const double kDefaultEyeSpacing = 0.5;
const double kMinEyeSpacing = 0.25;
const double kMaxEyeSpacing = 0.8;

/// The two eye circles in a box of [size]: centered at [spacing] apart
/// (fraction of the width) around the middle, as big as fits without
/// leaving the box or touching each other. photo_prep.dart's cropEyes masks
/// with the same circles.
({Offset left, Offset right, double radius}) eyeCircles(Size size, double spacing) {
  final s = spacing.clamp(kMinEyeSpacing, kMaxEyeSpacing);
  final gap = s * size.width;
  final radius = math.min(
    size.height / 2,
    math.min(gap / 2 * 0.95, (size.width - gap) / 2),
  );
  final cy = size.height / 2;
  return (
    left: Offset(size.width / 2 - gap / 2, cy),
    right: Offset(size.width / 2 + gap / 2, cy),
    radius: radius,
  );
}

/// Width / height of the eye window - the eye cropper uses the same ratio so
/// the crop fills the window exactly.
const double kEyeAspect = 2.4;

/// Drawings are laid out on a 100 x 133 grid (portrait, 3:4).
const double _gridW = 100;
const double _gridH = 133;
const double _windowW = 56;
const double _windowH = _windowW / kEyeAspect;

/// Where the eyes were cut from the face photo - lets the reveal grow the
/// whole face out of the eye window, eyes staying in place.
class FaceBox {
  const FaceBox({
    required this.eyeRect,
    this.angle = 0,
    this.aspect,
    this.cutoutAspect,
    this.nose,
    this.lip,
  });

  /// Fractions of the face photo's size.
  final Rect eyeRect;

  /// Tilt of the eye box, degrees clockwise.
  final double angle;

  /// The face photo's width / height. Null for questions saved before it
  /// was recorded: the face is then just centered on the eyes.
  final double? aspect;

  /// The cut-out face's width / height, and its nose tip and upper lip
  /// (fractions of the cut-out): where Rudolph's nose, Santa's moustache...
  /// go at the reveal. Null on questions from before they were recorded.
  final double? cutoutAspect;
  final Offset? nose;
  final Offset? lip;

  static FaceBox? fromJson(Object? json) {
    if (json is! Map) return null;
    double? n(Object? v) => (v as num?)?.toDouble();
    final x = n(json['x']), y = n(json['y']), w = n(json['w']), h = n(json['h']);
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) return null;
    Offset? point(Object? p) =>
        p is List && p.length == 2 && p[0] is num && p[1] is num ? Offset(n(p[0])!, n(p[1])!) : null;
    return FaceBox(
      eyeRect: Rect.fromLTWH(x, y, w, h),
      angle: n(json['angle']) ?? 0,
      aspect: n(json['faceAspect']),
      cutoutAspect: n(json['cutoutAspect']),
      nose: point(json['nose']),
      lip: point(json['lip']),
    );
  }
}

/// A Christmas character with real eyes in its face: [eyes] is shown
/// through the eye window, between the character's back and front layers
/// (so a hat brim or a nose can overlap the photo, like a cut-out).
///
/// With a [face] and [reveal] > 0, the eye window grows into the character's
/// head and the person's whole face fills it, while the drawn face features
/// (window frame, carrot nose, cheeks...) fade away and the hat and the
/// other accessories stay on: the person becomes the character.
class CharacterFrame extends StatelessWidget {
  const CharacterFrame({
    super.key,
    required this.character,
    required this.eyes,
    this.shape = EyeShape.pill,
    this.spacing = kDefaultEyeSpacing,
    this.face,
    this.faceBox,
    this.cutout,
    this.reveal = 0,
  });

  final ChristmasCharacter character;
  final EyeShape shape;

  /// Distance between the eye circles (circles mode), fraction of the window.
  final double spacing;

  /// Fills the eye window (use BoxFit.cover for a photo).
  final Widget eyes;

  /// The full face photo, for the reveal (used when there's no [cutout]).
  final ImageProvider? face;
  final FaceBox? faceBox;

  /// The face alone, background removed: at the reveal it takes the place
  /// of the character's drawn head (which fades out), under its hat and
  /// accessories.
  final ImageProvider? cutout;

  /// 0 = only the eyes; 1 = the face is the character's head.
  final double reveal;

  @override
  Widget build(BuildContext context) {
    final raw = reveal.clamp(0.0, 1.0);
    final t = Curves.easeInOutCubic.transform(raw);
    final showCutout = cutout != null && t > 0;
    final showFace = !showCutout && face != null && t > 0;
    final faded = showCutout || showFace;
    return AspectRatio(
      aspectRatio: _gridW / _gridH,
      child: LayoutBuilder(builder: (context, constraints) {
        final u = constraints.maxWidth / _gridW;
        Rect px(Rect r) => Rect.fromLTRB(r.left * u, r.top * u, r.right * u, r.bottom * u);
        final window = px(_windowRect(character));
        final head = px(character.head);
        // Where the revealed face's nose and lip land (grid units), so the
        // nose-ish decorations can move onto them as the face appears.
        var noseShift = Offset.zero;
        var lipShift = Offset.zero;
        var chinShift = Offset.zero;
        final box = faceBox;
        if (showCutout && box != null && box.cutoutAspect != null && box.nose != null && box.lip != null) {
          final slot = character.faceSlot;
          final w = math.min(slot.width, slot.height * box.cutoutAspect!);
          final h = w / box.cutoutAspect!;
          final faceRect = Rect.fromLTWH(slot.left + (slot.width - w) / 2, slot.top, w, h);
          // Scarves go just under the chin, never over it.
          final neck = _neckTops[character];
          if (neck != null) chinShift = Offset(0, faceRect.bottom - 1 - neck) * t;
          Offset at(Offset p) => Offset(faceRect.left + p.dx * w, faceRect.top + p.dy * h);
          final nose = at(box.nose!);
          final lip = at(box.lip!);
          final anchors = _faceAnchors[character];
          if (anchors?.nose != null) noseShift = (nose - anchors!.nose!) * t;
          // The moustache goes between the nose and the lip.
          if (anchors?.lip != null) lipShift = ((nose + lip) / 2 - anchors!.lip!) * t;
        }
        return Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _CharacterPainter(character, shape, spacing, _Layer.back))),
          if (!showCutout || t < 1)
            Positioned.fill(
              child: Opacity(
                opacity: showCutout ? 1 - t : 1,
                child: CustomPaint(painter: _CharacterPainter(character, shape, spacing, _Layer.head)),
              ),
            ),
          if (!faded || t < 1)
            Positioned.fromRect(
              rect: window,
              child: Opacity(
                opacity: showCutout ? 1 - t : 1,
                child: ClipPath(
                  clipper: _HolesClipper(shape, spacing),
                  child: ColoredBox(color: Colors.black, child: SizedBox.expand(child: eyes)),
                ),
              ),
            ),
          if (showCutout)
            // Fills the face slot so the hat, ears... touch it, its chin
            // resting on top of the body. Pops in with a little overshoot.
            Positioned(
              left: character.faceSlot.left * u,
              top: character.faceSlot.top * u,
              width: character.faceSlot.width * u,
              height: character.faceSlot.height * u,
              child: Transform.scale(
                scale: 0.3 + 0.7 * Curves.easeOutBack.transform(raw),
                child: Opacity(
                  opacity: t,
                  child: Image(image: cutout!, fit: BoxFit.contain, alignment: Alignment.topCenter),
                ),
              ),
            ),
          if (showFace)
            Positioned.fill(
              child: ClipPath(
                clipper: _MorphClipper(window, head, t),
                child: _FaceLayer(image: face!, box: faceBox, window: window, head: head, t: t),
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: faded ? 1 - t : 1,
                child: CustomPaint(painter: _CharacterPainter(character, shape, spacing, _Layer.features)),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _CharacterPainter(
                  character,
                  shape,
                  spacing,
                  _Layer.accessories,
                  noseShift: noseShift,
                  lipShift: lipShift,
                  chinShift: chinShift,
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }
}

/// The eye window's pill shape growing into the head's oval.
class _MorphClipper extends CustomClipper<Path> {
  _MorphClipper(this.window, this.head, this.t);

  final Rect window;
  final Rect head;
  final double t;

  @override
  Path getClip(Size size) {
    final from = RRect.fromRectAndRadius(window, Radius.circular(window.height / 2));
    final to = RRect.fromRectXY(head, head.width / 2, head.height / 2);
    return Path()..addRRect(RRect.lerp(from, to, t)!);
  }

  @override
  bool shouldReclip(_MorphClipper old) => old.t != t || old.window != window || old.head != head;
}

/// The face photo placed so its eyes sit on the eye window, zooming out
/// (eyes staying put) until the face fits the head.
class _FaceLayer extends StatelessWidget {
  const _FaceLayer({required this.image, required this.box, required this.window, required this.head, required this.t});

  final ImageProvider image;
  final FaceBox? box;
  final Rect window;
  final Rect head;
  final double t;

  @override
  Widget build(BuildContext context) {
    final b = box;
    final aspect = b?.aspect;
    if (b == null || aspect == null) {
      // No measurements: fill the head with the face, centered on its eyes.
      final eyes = b?.eyeRect.center ?? const Offset(0.5, 0.4);
      return Stack(children: [
        Positioned.fromRect(
          rect: head,
          child: Opacity(
            opacity: t,
            child: Image(image: image, fit: BoxFit.cover, alignment: Alignment(eyes.dx * 2 - 1, eyes.dy * 2 - 1)),
          ),
        ),
      ]);
    }
    // At t = 0 the eye box exactly fills the eye window (like the cropped
    // eyes); at t = 1 the eyes take 55% of the head's width.
    final startW = window.width / b.eyeRect.width;
    // At the end the eyes take ~55% of the head's width, but the photo is
    // zoomed in more if needed so it always covers the whole head (its
    // edges must never show), whatever the eyes' place in the photo.
    final cx = b.eyeRect.center.dx.clamp(0.05, 0.95);
    final cy = b.eyeRect.center.dy.clamp(0.05, 0.95);
    final endW = [
      0.55 * head.width / b.eyeRect.width,
      (head.width / 2) / math.min(cx, 1 - cx),
      aspect * (window.center.dy - head.top) / cy,
      aspect * (head.bottom - window.center.dy) / (1 - cy),
    ].reduce(math.max) * 1.04;
    final shownW = startW + (endW - startW) * t;
    final shownH = shownW / aspect;
    final transform = Matrix4.identity()
      ..translate(window.center.dx, window.center.dy)
      ..rotateZ(-b.angle * math.pi / 180)
      ..translate(-b.eyeRect.center.dx * shownW, -b.eyeRect.center.dy * shownH);
    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: shownW,
      maxWidth: shownW,
      minHeight: shownH,
      maxHeight: shownH,
      child: Transform(
        transform: transform,
        child: Image(
          image: image,
          width: shownW,
          height: shownH,
          fit: BoxFit.fill,
        ),
      ),
    );
  }
}

/// Shows the part [rect] (fractions of the photo) of a photo whose
/// width/height ratio is [imageAspect], tilted by [angleDegrees] around its
/// center and straightened, scaled to fill its box - a live preview of the
/// crop, before it's cut and uploaded (photo_prep.dart's cropEyes).
class CroppedImage extends StatelessWidget {
  const CroppedImage({
    super.key,
    required this.image,
    required this.imageAspect,
    required this.rect,
    this.angleDegrees = 0,
  });

  final ImageProvider image;
  final double imageAspect;
  final Rect rect;
  final double angleDegrees;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final shownW = box.maxWidth / rect.width;
      final shownH = shownW / imageAspect;
      final transform = Matrix4.identity()
        ..translate(box.maxWidth / 2, box.maxHeight / 2)
        ..rotateZ(-angleDegrees * math.pi / 180)
        ..translate(-rect.center.dx * shownW, -rect.center.dy * shownH);
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: shownW,
          maxWidth: shownW,
          minHeight: shownH,
          maxHeight: shownH,
          child: Transform(
            transform: transform,
            child: Image(image: image, width: shownW, height: shownH, fit: BoxFit.fill),
          ),
        ),
      );
    });
  }
}

Rect _windowRect(ChristmasCharacter c) =>
    Rect.fromLTWH((_gridW - _windowW) / 2, c.eyeCenterY - _windowH / 2, _windowW, _windowH);

// --- Drawings -------------------------------------------------------------
// Simple original shapes in the 100 x 133 grid. `front: false` is drawn
// under the eye photo, `front: true` over it.

class _HolesClipper extends CustomClipper<Path> {
  _HolesClipper(this.shape, this.spacing);

  final EyeShape shape;
  final double spacing;

  @override
  Path getClip(Size size) => shape.holes(size, spacing: spacing);

  @override
  bool shouldReclip(_HolesClipper old) => old.shape != shape || old.spacing != spacing;
}

enum _Layer { back, head, features, accessories }

/// Where each character's nose-ish decoration is drawn (grid units): at the
/// reveal it slides onto the real face's nose tip ([nose]) or between its
/// nose and upper lip ([lip], for a moustache).
const Map<ChristmasCharacter, ({Offset? nose, Offset? lip})> _faceAnchors = {
  // The carrot's thick end (rounded, around x 50-54) covers the real nose.
  ChristmasCharacter.snowman: (nose: Offset(53, 62.5), lip: null),
  ChristmasCharacter.reindeer: (nose: Offset(50, 80), lip: null),
  ChristmasCharacter.penguin: (nose: Offset(50, 63), lip: null),
  ChristmasCharacter.santa: (nose: null, lip: Offset(50, 77)),
};

/// Top of each character's scarf (grid units): at the reveal it moves to
/// just under the real face's chin.
const Map<ChristmasCharacter, double> _neckTops = {
  ChristmasCharacter.snowman: 72,
  ChristmasCharacter.penguin: 71,
};

class _CharacterPainter extends CustomPainter {
  _CharacterPainter(
    this.character,
    this.shape,
    this.spacing,
    this.layer, {
    this.noseShift = Offset.zero,
    this.lipShift = Offset.zero,
    this.chinShift = Offset.zero,
  });

  /// How far (grid units) the nose-ish decorations move to land on the
  /// revealed face (see _faceAnchors).
  final Offset noseShift;
  final Offset lipShift;

  /// How far the scarf moves to sit under the revealed face's chin.
  final Offset chinShift;

  final ChristmasCharacter character;
  final EyeShape shape;
  final double spacing;
  final _Layer layer;

  bool get front => layer == _Layer.features || layer == _Layer.accessories;

  /// The character's drawn head (snowball, gingerbread head...): hidden at
  /// the reveal when the cut-out face takes its place.
  bool get _h => layer == _Layer.head;

  /// Drawn face parts: window frame, nose, cheeks... (fade at the reveal).
  bool get _f => layer == _Layer.features;

  /// Hats, scarves, antlers... (stay on the person at the reveal).
  bool get _a => layer == _Layer.accessories;

  @override
  void paint(Canvas canvas, Size size) {
    final d = _Draw(canvas, size.width / _gridW);
    switch (character) {
      case ChristmasCharacter.snowman:
        front ? _snowmanFront(d) : _snowmanBack(d);
      case ChristmasCharacter.gingerbread:
        front ? _gingerFront(d) : _gingerBack(d);
      case ChristmasCharacter.reindeer:
        front ? _reindeerFront(d) : _reindeerBack(d);
      case ChristmasCharacter.elf:
        front ? _elfFront(d) : _elfBack(d);
      case ChristmasCharacter.santa:
        front ? _santaFront(d) : _santaBack(d);
      case ChristmasCharacter.penguin:
        front ? _penguinFront(d) : _penguinBack(d);
      case ChristmasCharacter.turkey:
        front ? _turkeyFront(d) : _turkeyBack(d);
    }
  }

  void _frame(_Draw d, Color color) {
    final window = _windowRect(character);
    final holes = shape
        .holes(Size(window.width * d.u, window.height * d.u), spacing: spacing)
        .shift(Offset(window.left * d.u, window.top * d.u));
    d.canvas.drawPath(
      holes,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * d.u,
    );
  }

  // Snowman
  void _snowmanBack(_Draw d) {
    if (_h) {
      d.circle(const Offset(50, 46), 28, _C.snow, stroke: _C.snowShade);
      return;
    }
    d.line(const Offset(24, 92), const Offset(6, 76), _C.branch, 2.5);
    d.line(const Offset(11, 80), const Offset(4, 82), _C.branch, 2);
    d.line(const Offset(76, 92), const Offset(94, 76), _C.branch, 2.5);
    d.line(const Offset(89, 80), const Offset(96, 82), _C.branch, 2);
    d.circle(const Offset(50, 101), 31, _C.snow, stroke: _C.snowShade);
    for (final y in const <double>[94, 106, 118]) {
      d.circle(Offset(50, y), 2.6, _C.coal);
    }
  }


  void _snowmanFront(_Draw d) {
    if (_f) {
      _frame(d, _C.coal);
      d.circle(const Offset(33, 60), 3.5, _C.cheek);
      d.circle(const Offset(67, 60), 3.5, _C.cheek);
      for (final p in const [Offset(40, 66), Offset(45, 68.5), Offset(50, 69.5), Offset(55, 68.5), Offset(60, 66)]) {
        d.circle(p, 1.3, _C.coal);
      }
    }
    if (_a) {
      // The carrot nose: on the real nose at the reveal.
      d.shifted(noseShift, () {
        d.path([const Offset(51, 59), const Offset(67, 62.5), const Offset(51, 66)], _C.carrot);
        // A rounded thick end, so it looks stuck on the nose.
        d.circle(const Offset(51.5, 62.5), 3.6, _C.carrot);
        d.line(const Offset(56, 61), const Offset(57, 63.5), _C.carrotLine, 0.7);
        d.line(const Offset(60, 61.8), const Offset(61, 63.6), _C.carrotLine, 0.7);
      });
      d.rrect(const Rect.fromLTRB(33, 0, 67, 18), 1.5, _C.hat);
      d.rrect(const Rect.fromLTRB(33, 12, 67, 17), 0, _C.red);
      d.rrect(const Rect.fromLTRB(24, 17, 76, 22), 2, _C.hat);
      d.oval(const Rect.fromLTWH(58, 10, 6, 3.5), _C.holly);
      d.oval(const Rect.fromLTWH(63, 9, 6, 3.5), _C.holly);
      d.circle(const Offset(63.5, 13), 1.6, _C.berry);
      d.shifted(chinShift, () {
        d.rrect(const Rect.fromLTRB(27, 72, 73, 79), 3, _C.red);
        d.rrect(const Rect.fromLTRB(57, 75, 65, 95), 2, _C.red);
        for (final x in const <double>[33, 41, 49]) {
          d.line(Offset(x, 72.5), Offset(x, 78.5), _C.snow, 1.2);
        }
        d.line(const Offset(57.5, 86), const Offset(64.5, 86), _C.snow, 1.2);
      });
    }
  }


  // Gingerbread
  void _gingerBack(_Draw d) {
    if (_h) {
      d.circle(const Offset(50, 42), 29, _C.ginger);
      return;
    }
    d.line(const Offset(32, 78), const Offset(10, 93), _C.ginger, 15);
    d.line(const Offset(68, 78), const Offset(90, 93), _C.ginger, 15);
    d.line(const Offset(41, 108), const Offset(35, 126), _C.ginger, 17);
    d.line(const Offset(59, 108), const Offset(65, 126), _C.ginger, 17);
    d.rrect(const Rect.fromLTRB(28, 62, 72, 116), 16, _C.ginger);
  }


  void _gingerFront(_Draw d) {
    if (_f) {
      _frame(d, _C.icing);
      d.circle(const Offset(30, 57), 3, _C.cheek);
      d.circle(const Offset(70, 57), 3, _C.cheek);
      d.arc(const Rect.fromLTRB(40, 52, 60, 66), 0.2 * math.pi, 0.6 * math.pi, _C.icing, 1.8);
    }
    if (_a) {
      d.zigzag(const Offset(9, 86), const Offset(17, 97), _C.icing);
      d.zigzag(const Offset(83, 97), const Offset(91, 86), _C.icing);
      d.zigzag(const Offset(29, 124), const Offset(41, 128), _C.icing);
      d.zigzag(const Offset(59, 128), const Offset(71, 124), _C.icing);
      d.circle(const Offset(50, 78), 3.2, _C.red);
      d.circle(const Offset(50, 90), 3.2, _C.holly);
      d.circle(const Offset(50, 102), 3.2, _C.red);
    }
  }


  // Reindeer
  void _reindeerBack(_Draw d) {
    if (_h) {
      d.oval(Rect.fromCenter(center: const Offset(50, 62), width: 62, height: 70), _C.fur);
      d.oval(Rect.fromCenter(center: const Offset(50, 87), width: 34, height: 24), _C.furLight);
      return;
    }
    for (final side in [-1.0, 1.0]) {
      Offset m(double x, double y) => Offset(50 + side * (50 - x), y);
      d.line(m(38, 30), m(25, 2), _C.antler, 3.5);
      d.line(m(31, 16), m(15, 11), _C.antler, 3);
      d.line(m(28, 9), m(36, 0), _C.antler, 3);
      d.rotatedOval(m(19, 40), 18, 8.5, side * -0.45, _C.fur);
      d.rotatedOval(m(19, 40), 10, 4, side * -0.45, _C.furLight);
    }
    // A body, so a revealed face's chin and the collar rest on something.
    d.rrect(const Rect.fromLTRB(30, 92, 70, 133), 14, _C.fur);
    d.oval(Rect.fromCenter(center: const Offset(50, 118), width: 24, height: 26), _C.furLight);
  }


  void _reindeerFront(_Draw d) {
    if (_f) {
      _frame(d, _C.furDark);
      d.arc(const Rect.fromLTRB(43, 86, 57, 96), 0.15 * math.pi, 0.7 * math.pi, _C.furDark, 1.6);
    }
    if (_a) {
      // Rudolph's nose stays on: that's the whole point of being a reindeer.
      d.shifted(noseShift, () {
        d.circle(const Offset(50, 80), 7.5, _C.rudolph);
        d.circle(const Offset(47.5, 77.5), 2, Colors.white70);
      });
      d.rrect(const Rect.fromLTRB(29, 102, 71, 109), 3, _C.holly);
      d.circle(const Offset(50, 113), 5, _C.gold);
      d.line(const Offset(46, 114), const Offset(54, 114), _C.goldDark, 1);
    }
  }


  // Elf
  void _elfBack(_Draw d) {
    if (_h) {
      d.circle(const Offset(50, 62), 27, _C.skin);
      return;
    }
    d.path([const Offset(26, 52), const Offset(5, 38), const Offset(27, 68)], _C.skin);
    d.path([const Offset(74, 52), const Offset(95, 38), const Offset(73, 68)], _C.skin);
    d.rrect(const Rect.fromLTRB(26, 92, 74, 133), 10, _C.elfGreen);
    final collar = <Offset>[const Offset(18, 92)];
    for (var i = 0; i <= 8; i++) {
      collar.add(Offset(18 + i * 8, i.isEven ? 104 : 90));
    }
    collar.add(const Offset(82, 92));
    d.path(collar, _C.red);
  }


  void _elfFront(_Draw d) {
    if (_f) {
      _frame(d, _C.elfGreenDark);
      d.circle(const Offset(32, 74), 3.5, _C.cheek);
      d.circle(const Offset(68, 74), 3.5, _C.cheek);
      d.circle(const Offset(50, 73), 2.8, _C.skinDark);
      d.arc(const Rect.fromLTRB(42, 72, 58, 84), 0.2 * math.pi, 0.6 * math.pi, _C.mouth, 1.6);
    }
    if (_a) {
      final hat = Path()
        ..moveTo(19, 47)
        ..quadraticBezierTo(38, 8, 90, 7)
        ..quadraticBezierTo(70, 24, 81, 47)
        ..close();
      d.pathRaw(hat, _C.elfGreen);
      d.rrect(const Rect.fromLTRB(17, 40, 83, 48), 4, _C.red);
      d.circle(const Offset(90, 7), 4.5, _C.gold);
    }
  }


  // Santa
  void _santaBack(_Draw d) {
    if (_h) {
      d.circle(const Offset(50, 58), 29, _C.skin);
      return;
    }
    for (final p in const [
      Offset(24, 62),
      Offset(76, 62),
      Offset(26, 78),
      Offset(74, 78),
      Offset(36, 90),
      Offset(64, 90),
      Offset(50, 95),
    ]) {
      d.circle(p, 14, _C.snow, stroke: _C.snowShade);
    }
    d.rrect(const Rect.fromLTRB(24, 104, 76, 133), 12, _C.red);
    d.rrect(const Rect.fromLTRB(24, 112, 76, 118), 0, _C.hat);
    d.rrect(const Rect.fromLTRB(45, 111, 55, 119), 1.5, _C.gold);
  }


  void _santaFront(_Draw d) {
    if (_f) {
      _frame(d, _C.furDark);
      d.circle(const Offset(50, 71), 4, _C.santaNose);
      d.circle(const Offset(30, 70), 3.5, _C.cheek);
      d.circle(const Offset(70, 70), 3.5, _C.cheek);
    }
    if (_a) {
      final hat = Path()
        ..moveTo(22, 42)
        ..quadraticBezierTo(44, 0, 76, 10)
        ..quadraticBezierTo(91, 16, 90, 27)
        ..lineTo(78, 42)
        ..close();
      d.pathRaw(hat, _C.red);
      d.rrect(const Rect.fromLTRB(17, 36, 83, 45), 4.5, _C.snow);
      d.circle(const Offset(90, 28), 6, _C.snow);
      // The moustache stays on: everyone gets to be Santa.
      d.shifted(lipShift, () {
        d.oval(Rect.fromCenter(center: const Offset(42, 77), width: 18, height: 8), _C.snow);
        d.oval(Rect.fromCenter(center: const Offset(58, 77), width: 18, height: 8), _C.snow);
      });
    }
  }


  // Penguin
  void _penguinBack(_Draw d) {
    if (_h) {
      // The black top of the head and the white face mask.
      d.oval(Rect.fromCenter(center: const Offset(50, 50), width: 72, height: 62), _C.penguin);
      d.oval(Rect.fromCenter(center: const Offset(50, 47), width: 66, height: 40), _C.snow);
      return;
    }
    d.rotatedOval(const Offset(14, 84), 14, 40, 0.3, _C.penguin);
    d.rotatedOval(const Offset(86, 84), 14, 40, -0.3, _C.penguin);
    d.oval(Rect.fromCenter(center: const Offset(50, 90), width: 78, height: 84), _C.penguin);
    d.oval(Rect.fromCenter(center: const Offset(50, 92), width: 54, height: 72), _C.snow);
    d.oval(Rect.fromCenter(center: const Offset(39, 129), width: 16, height: 7), _C.carrot);
    d.oval(Rect.fromCenter(center: const Offset(61, 129), width: 16, height: 7), _C.carrot);
  }


  void _penguinFront(_Draw d) {
    if (_f) _frame(d, _C.penguin);
    if (_a) {
      final beanie = Path()
        ..moveTo(28, 26)
        ..quadraticBezierTo(50, 2, 72, 26)
        ..close();
      d.pathRaw(beanie, _C.red);
      d.rrect(const Rect.fromLTRB(26, 22, 74, 28), 3, _C.snow);
      d.circle(const Offset(50, 10), 5, _C.snow);
      d.shifted(noseShift, () {
        d.path([const Offset(44, 61), const Offset(56, 61), const Offset(50, 69)], _C.carrot);
      });
      d.shifted(chinShift, () {
        d.rrect(const Rect.fromLTRB(25, 71, 75, 78), 3, _C.red);
        d.rrect(const Rect.fromLTRB(60, 74, 67, 92), 2, _C.red);
        d.line(const Offset(60.5, 86), const Offset(66.5, 86), _C.snow, 1.2);
      });
    }
  }


  // Turkey
  // Roast turkey standing up, like a cut-out on a classroom wall, dressed
  // for Christmas: golden body, wings, drumstick legs, round glasses, a
  // Santa hat and holly. The eyes peek through the glasses; at the reveal
  // the face sits under the hat.
  void _turkeyBack(_Draw d) {
    if (_h) return; // The roast stays: it's the costume.
    // Drumstick legs with their bones.
    for (final side in const [-1.0, 1.0]) {
      final hip = Offset(50 + side * 13, 98);
      final knee = Offset(50 + side * 17, 118);
      d.line(hip, knee, _C.roastDark, 13);
      d.line(knee, Offset(50 + side * 19, 127), _C.bone, 3.5);
      d.circle(Offset(50 + side * 17, 129), 2.6, _C.bone);
      d.circle(Offset(50 + side * 21, 128), 2.6, _C.bone);
    }
    // Wings.
    d.rotatedOval(const Offset(17, 74), 20, 38, 0.35, _C.roastDark);
    d.rotatedOval(const Offset(83, 74), 20, 38, -0.35, _C.roastDark);
    // The body: a big golden roast, shiny.
    d.oval(Rect.fromCenter(center: const Offset(50, 70), width: 70, height: 84), _C.roastDark);
    d.oval(Rect.fromCenter(center: const Offset(50, 68), width: 64, height: 78), _C.roast);
    d.rotatedOval(const Offset(34, 46), 14, 6, -0.7, _C.roastShine);
    d.rotatedOval(const Offset(62, 92), 16, 6, 0.3, _C.roastShine);
  }

  void _turkeyFront(_Draw d) {
    if (_f) {
      // Round glasses around the eye holes (or a frame round the window).
      if (shape == EyeShape.circles) {
        final window = _windowRect(character);
        final c = eyeCircles(Size(window.width, window.height), spacing);
        final o = window.topLeft;
        for (final e in [c.left, c.right]) {
          d.circleStroke(o + e, c.radius + 1.2, _C.glasses, 2.4);
        }
        d.line(o + c.left + Offset(c.radius + 1.2, 0), o + c.right - Offset(c.radius + 1.2, 0), _C.glasses, 2);
      } else {
        _frame(d, _C.glasses);
      }
    }
    if (_a) {
      // A Santa hat, flopping to the side, with its pompom.
      final hat = Path()
        ..moveTo(24, 22)
        ..quadraticBezierTo(42, -6, 70, 4)
        ..quadraticBezierTo(86, 10, 88, 24)
        ..lineTo(76, 22)
        ..close();
      d.pathRaw(hat, _C.red);
      d.rrect(const Rect.fromLTRB(20, 18, 80, 27), 4.5, _C.snow);
      d.circle(const Offset(88, 25), 5.5, _C.snow);
      // A holly sprig on the chest.
      d.rotatedOval(const Offset(45, 100), 9, 4.5, -0.4, _C.holly);
      d.rotatedOval(const Offset(55, 100), 9, 4.5, 0.4, _C.holly);
      d.circle(const Offset(48.5, 102), 2, _C.berry);
      d.circle(const Offset(51.5, 102), 2, _C.berry);
    }
  }




  @override
  bool shouldRepaint(_CharacterPainter old) =>
      old.character != character ||
      old.shape != shape ||
      old.spacing != spacing ||
      old.layer != layer ||
      old.noseShift != noseShift ||
      old.lipShift != lipShift ||
      old.chinShift != chinShift;
}

/// Draws in grid units (scaled by [u]).
class _Draw {
  _Draw(this.canvas, this.u);

  final Canvas canvas;
  final double u;

  Offset _p(Offset o) => Offset(o.dx * u, o.dy * u);
  Rect _r(Rect r) => Rect.fromLTRB(r.left * u, r.top * u, r.right * u, r.bottom * u);

  void circle(Offset c, double r, Color color, {Color? stroke}) {
    canvas.drawCircle(_p(c), r * u, Paint()..color = color);
    if (stroke != null) {
      canvas.drawCircle(
        _p(c),
        r * u,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8 * u,
      );
    }
  }

  /// Runs [draw] moved by [delta] (grid units).
  void shifted(Offset delta, void Function() draw) {
    if (delta == Offset.zero) return draw();
    canvas.save();
    canvas.translate(delta.dx * u, delta.dy * u);
    draw();
    canvas.restore();
  }

  void circleStroke(Offset c, double r, Color color, double width) => canvas.drawCircle(
        _p(c),
        r * u,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * u,
      );

  void oval(Rect r, Color color) => canvas.drawOval(_r(r), Paint()..color = color);

  void rotatedOval(Offset c, double w, double h, double angle, Color color) {
    canvas.save();
    canvas.translate(c.dx * u, c.dy * u);
    canvas.rotate(angle);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w * u, height: h * u), Paint()..color = color);
    canvas.restore();
  }

  void rrect(Rect r, double radius, Color color) =>
      canvas.drawRRect(RRect.fromRectAndRadius(_r(r), Radius.circular(radius * u)), Paint()..color = color);

  void rrectStroke(Rect r, double radius, Color color, double width) => canvas.drawRRect(
        RRect.fromRectAndRadius(_r(r), Radius.circular(radius * u)),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * u,
      );

  void line(Offset a, Offset b, Color color, double width) => canvas.drawLine(
        _p(a),
        _p(b),
        Paint()
          ..color = color
          ..strokeWidth = width * u
          ..strokeCap = StrokeCap.round,
      );

  void arc(Rect r, double start, double sweep, Color color, double width) => canvas.drawArc(
        _r(r),
        start,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * u
          ..strokeCap = StrokeCap.round,
      );

  void path(List<Offset> points, Color color) {
    final p = Path()..moveTo(points.first.dx * u, points.first.dy * u);
    for (final o in points.skip(1)) {
      p.lineTo(o.dx * u, o.dy * u);
    }
    canvas.drawPath(p..close(), Paint()..color = color);
  }

  /// [path] is in grid units.
  void pathRaw(Path path, Color color) =>
      canvas.drawPath(path.transform(Matrix4.diagonal3Values(u, u, 1).storage), Paint()..color = color);

  /// A wavy icing line from [a] to [b].
  void zigzag(Offset a, Offset b, Color color) {
    const steps = 6;
    final dir = b - a;
    final normal = Offset(-dir.dy, dir.dx) / dir.distance * 1.6;
    final p = Path()..moveTo(a.dx * u, a.dy * u);
    for (var i = 1; i <= steps; i++) {
      final o = a + dir * (i / steps) + (i.isOdd ? normal : -normal);
      p.lineTo(o.dx * u, o.dy * u);
    }
    canvas.drawPath(
      p,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * u
        ..strokeJoin = StrokeJoin.round,
    );
  }
}

class _C {
  static const snow = Color(0xFFF7FAFC);
  static const snowShade = Color(0xFFB0BEC5);
  static const coal = Color(0xFF263238);
  static const branch = Color(0xFF6D4C41);
  static const hat = Color(0xFF212121);
  static const red = Color(0xFFD32F2F);
  static const holly = Color(0xFF2E7D32);
  static const berry = Color(0xFFE53935);
  static const cheek = Color(0x99F48FB1);
  static const carrot = Color(0xFFFB8C00);
  static const carrotLine = Color(0xFFE65100);
  static const ginger = Color(0xFFB0662E);
  static const icing = Color(0xFFFFFFFF);
  static const antler = Color(0xFF795548);
  static const fur = Color(0xFF8D6E63);
  static const furLight = Color(0xFFD7CCC8);
  static const furDark = Color(0xFF4E342E);
  static const rudolph = Color(0xFFE53935);
  static const gold = Color(0xFFFBC02D);
  static const goldDark = Color(0xFFF57F17);
  static const skin = Color(0xFFF5CBA7);
  static const skinDark = Color(0xFFE8A87C);
  static const mouth = Color(0xFF8D4F3A);
  static const elfGreen = Color(0xFF2E7D32);
  static const elfGreenDark = Color(0xFF1B5E20);
  static const santaNose = Color(0xFFEF9A9A);
  static const penguin = Color(0xFF263238);
  static const roast = Color(0xFFEE9A3A);
  static const roastDark = Color(0xFFC46A1E);
  static const roastShine = Color(0x55FFE0B2);
  static const glasses = Color(0xFF1A1A1A);
  static const bone = Color(0xFFF3E5C8);
}
