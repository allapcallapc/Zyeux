import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'package:web/web.dart' as web;

import 'photo_prep.dart';

/// web/face_cutout.js: MediaPipe's face outline, in the browser.
@JS('zyeuxFaceOutline')
external JSPromise<JSArray<JSNumber>?> _faceOutline(JSUint8Array bytes);

/// Widest a cut-out face gets: plenty for a character's head on a TV.
const _cutoutMaxWidth = 700;

/// The face's outline (forehead, cheeks, chin) in fractions of the photo's
/// size, or null if no face was found - or the detector couldn't load
/// (offline...): callers then use [fallbackOutline].
Future<List<Offset>?> detectFaceOutline(Uint8List bytes) async {
  try {
    final result = await _faceOutline(bytes.toJS).toDart.timeout(const Duration(seconds: 40));
    if (result == null) return null;
    final n = result.toDart.map((v) => v.toDartDouble).toList();
    return [for (var i = 0; i + 1 < n.length; i += 2) Offset(n[i], n[i + 1])];
  } catch (_) {
    return null;
  }
}

/// An oval face outline guessed from where the eyes are: for photos with no
/// detectable face (a dog...).
List<Offset> fallbackOutline(Rect eyeRect, double angleDegrees, double aspect) {
  // Work in pixels of a photo 1 wide and 1/aspect tall, so circles stay round.
  final eyeW = eyeRect.width;
  final eyes = Offset(eyeRect.center.dx, eyeRect.center.dy / aspect);
  final faceW = eyeW * 1.15;
  final faceH = faceW * 1.35;
  final a = angleDegrees * math.pi / 180;
  // The face's center is a bit below the eyes, along the tilted face.
  final center = eyes + Offset(-math.sin(a), math.cos(a)) * (faceH * 0.12);
  return [
    for (var i = 0; i < 40; i++)
      () {
        final t = i * 2 * math.pi / 40;
        final p = Offset(math.cos(t) * faceW / 2, math.sin(t) * faceH / 2);
        final r = Offset(p.dx * math.cos(a) - p.dy * math.sin(a), p.dx * math.sin(a) + p.dy * math.cos(a));
        final q = center + r;
        return Offset(q.dx, q.dy * aspect);
      }(),
  ];
}

/// The face inside [outline] (fractions of the photo), cut out of [face]
/// with a transparent background, as a PNG: what's pasted on the
/// character's head at the reveal.
Future<Uint8List> cutOutFace(FacePhoto face, List<Offset> outline) async {
  // In pixels, a little bigger than the outline so the edge isn't tight.
  final pts = [for (final p in outline) Offset(p.dx * face.width, p.dy * face.height)];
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
  return buffer.toDart.asUint8List();
}
