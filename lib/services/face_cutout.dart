import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:web/web.dart' as web;

import 'photo_prep.dart';

/// web/face_cutout.js: MediaPipe's face landmarks, in the browser.
@JS('zyeuxFaceOutline')
external JSPromise<JSArray<JSNumber>?> _faceOutline(JSUint8Array bytes);

/// Widest a cut-out face gets: plenty for a character's head on a TV.
const _cutoutMaxWidth = 700;

/// Points of a face in a photo, in fractions of the photo's size: its
/// outline (forehead, cheeks, chin), the tip of its nose and the top of its
/// upper lip - where the reveal puts Rudolph's nose, Santa's moustache... -
/// and the corners of the eyes (left to right on the photo; null when
/// guessed), to place the eye box by itself.
typedef FaceLandmarks = ({List<Offset> outline, Offset nose, Offset lip, List<Offset>? eyeCorners});

/// Number of points on the detected outline (web/face_cutout.js's OVAL).
const _outlinePoints = 36;

/// The face's landmarks, or null if no face was found - or the detector
/// couldn't load (offline...): callers then use [fallbackLandmarks].
Future<FaceLandmarks?> detectFace(Uint8List bytes) async {
  try {
    final result = await _faceOutline(bytes.toJS).toDart.timeout(const Duration(seconds: 40));
    if (result == null) return null;
    final n = result.toDart.map((v) => v.toDartDouble).toList();
    final points = [for (var i = 0; i + 1 < n.length; i += 2) Offset(n[i], n[i + 1])];
    if (points.length < _outlinePoints + 2) return null;
    return (
      outline: points.sublist(0, _outlinePoints),
      nose: points[_outlinePoints],
      lip: points[_outlinePoints + 1],
      eyeCorners: points.length >= _outlinePoints + 6 ? points.sublist(_outlinePoints + 2, _outlinePoints + 6) : null,
    );
  } catch (_) {
    return null;
  }
}

/// An oval face guessed from where the eyes are, with the nose and lip
/// where they usually are: for photos with no detectable face (a dog...).
FaceLandmarks fallbackLandmarks(Rect eyeRect, double angleDegrees, double aspect) {
  // Work in pixels of a photo 1 wide and 1/aspect tall, so circles stay round.
  final eyeW = eyeRect.width;
  final eyes = Offset(eyeRect.center.dx, eyeRect.center.dy / aspect);
  final faceW = eyeW * 1.15;
  final faceH = faceW * 1.35;
  final a = angleDegrees * math.pi / 180;
  final down = Offset(-math.sin(a), math.cos(a));
  Offset back(Offset q) => Offset(q.dx, q.dy * aspect);
  // The face's center is a bit below the eyes, along the tilted face.
  final center = eyes + down * (faceH * 0.12);
  return (
    outline: [
      for (var i = 0; i < 40; i++)
        () {
          final t = i * 2 * math.pi / 40;
          final p = Offset(math.cos(t) * faceW / 2, math.sin(t) * faceH / 2);
          final r = Offset(p.dx * math.cos(a) - p.dy * math.sin(a), p.dx * math.sin(a) + p.dy * math.cos(a));
          return back(center + r);
        }(),
    ],
    nose: back(eyes + down * (faceH * 0.24)),
    lip: back(eyes + down * (faceH * 0.36)),
    eyeCorners: null,
  );
}

/// [r] (fractions of the photo) moved, and shrunk if needed, to stay inside
/// the photo: the server refuses a box that sticks out (an eye at the very
/// edge of a cropped photo).
Rect _inside(Rect r) {
  final w = math.min(r.width, 1.0), h = math.min(r.height, 1.0);
  return Rect.fromLTWH(r.left.clamp(0.0, 1.0 - w), r.top.clamp(0.0, 1.0 - h), w, h);
}

/// Where the eye box goes for a detected face: centered on the eyes, as
/// tilted as they are, a bit wider than corner to corner. [size] is the
/// photo's size in pixels; [eyeAspect] the box's width / height. Also the
/// distance between the eyes' centers as a fraction of the box's width
/// ("Deux ronds" spacing). Null when the eyes weren't found.
({Rect rect, double angle, double spacing})? eyeBoxFor(FaceLandmarks marks, Size size, double eyeAspect) {
  final corners = marks.eyeCorners;
  if (corners == null || corners.length < 4) return null;
  Offset px(Offset p) => Offset(p.dx * size.width, p.dy * size.height);
  final left = px(corners[0]), right = px(corners[3]);
  final center = [for (final c in corners) px(c)].reduce((a, b) => a + b) / 4;
  final across = right - left;
  final width = across.distance * 1.45;
  final height = width / eyeAspect;
  final angle = math.atan2(across.dy, across.dx) * 180 / math.pi;
  final leftEye = (px(corners[0]) + px(corners[1])) / 2;
  final rightEye = (px(corners[2]) + px(corners[3])) / 2;
  return (
    spacing: (rightEye - leftEye).distance / width,
    rect: _inside(Rect.fromCenter(
      center: Offset(center.dx / size.width, center.dy / size.height),
      width: width / size.width,
      height: height / size.height,
    )),
    angle: angle.clamp(-30.0, 30.0),
  );
}

/// A cut-out face: the PNG, its width/height, and where its nose and lip
/// are in it (fractions of the cut-out's size).
typedef FaceCutout = ({Uint8List bytes, double aspect, Offset nose, Offset lip});

/// The face inside [marks]' outline, cut out of [face] with a transparent
/// background: what's pasted on the character's head at the reveal.
Future<FaceCutout> cutOutFace(FacePhoto face, FaceLandmarks marks) async {
  // In pixels, a little bigger than the outline so the edge isn't tight.
  Offset px(Offset p) => Offset(p.dx * face.width, p.dy * face.height);
  final pts = marks.outline.map(px).toList();
  final centroid = pts.reduce((a, b) => a + b) / pts.length.toDouble();
  final grown = [for (final p in pts) centroid + (p - centroid) * 1.04];
  var left = double.infinity, top = double.infinity, right = -double.infinity, bottom = -double.infinity;
  for (final p in grown) {
    left = math.min(left, p.dx);
    top = math.min(top, p.dy);
    right = math.max(right, p.dx);
    bottom = math.max(bottom, p.dy);
  }
  final boxW = right - left, boxH = bottom - top;
  final scale = math.min(1.0, _cutoutMaxWidth / boxW);
  final outW = math.max(1, (boxW * scale).round());
  final outH = math.max(1, (boxH * scale).round());

  final blob = web.Blob(<web.BlobPart>[face.bytes.toJS].toJS);
  final bitmap = await web.window.createImageBitmap(blob).toDart;
  final canvas = web.OffscreenCanvas(outW, outH);
  final context = canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
  context.imageSmoothingQuality = 'high';
  context.scale(scale, scale);
  context.translate(-left, -top);
  // A smooth closed curve through the outline's points: quadratic curves
  // between the midpoints of each side.
  context.beginPath();
  Offset mid(int i) => (grown[i % grown.length] + grown[(i + 1) % grown.length]) / 2;
  context.moveTo(mid(0).dx, mid(0).dy);
  for (var i = 1; i <= grown.length; i++) {
    final c = grown[i % grown.length];
    final m = mid(i);
    context.quadraticCurveTo(c.dx, c.dy, m.dx, m.dy);
  }
  context.closePath();
  context.clip();
  context.drawImage(bitmap, 0, 0);
  bitmap.close();
  final png = await canvas.convertToBlob(web.ImageEncodeOptions(type: 'image/png')).toDart;
  final buffer = await png.arrayBuffer().toDart;
  Offset inCutout(Offset p) {
    final q = px(p);
    return Offset((q.dx - left) / boxW, (q.dy - top) / boxH);
  }

  return (
    bytes: buffer.toDart.asUint8List(),
    aspect: boxW / boxH,
    nose: inCutout(marks.nose),
    lip: inCutout(marks.lip),
  );
}
