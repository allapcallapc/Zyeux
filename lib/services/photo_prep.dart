import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:web/web.dart' as web;

import '../widgets/characters.dart' show eyeCircles, kDefaultEyeSpacing;

/// Photos at or under this size are decoded at full size; bigger ones (a
/// Galaxy A17 takes 50 MP / ~10 MB shots) are scaled down while decoding.
const _maxFullDecodeBytes = 1500 * 1024;

/// Width big face photos are scaled down to: plenty for a TV.
const _faceWidth = 1600;

/// Widest the cropped eyes get.
const _eyesMaxWidth = 900;

/// A face photo ready to crop: re-encoded as a plain JPEG with its EXIF
/// rotation applied, so the eye rectangle means the same thing in the
/// editor, in the crop and in the game.
typedef FacePhoto = ({Uint8List bytes, int width, int height});

/// Decodes and re-encodes a picked (or downloaded) face photo with the
/// browser's own decoder (createImageBitmap + OffscreenCanvas): fast and
/// light on a phone. image_picker's own `maxWidth` resize drew the
/// full-size photo on a regular canvas, which phones choked on.
Future<FacePhoto> prepareFacePhoto(Uint8List bytes) async {
  final blob = web.Blob(<web.BlobPart>[bytes.toJS].toJS);
  final bitmap = await web.window
      .createImageBitmap(
        blob,
        bytes.length > _maxFullDecodeBytes
            ? web.ImageBitmapOptions(resizeWidth: _faceWidth, resizeQuality: 'high')
            : web.ImageBitmapOptions(),
      )
      .toDart;
  // Read the size first: _encodeJpeg closes the bitmap, and a closed
  // bitmap reports 0 x 0.
  final width = bitmap.width;
  final height = bitmap.height;
  return (bytes: await _encodeJpeg(bitmap, 0.9), width: width, height: height);
}

/// Cuts [rect] (fractions of the photo's size), tilted by [angleDegrees]
/// around its center, out of [face], straightened, as a JPEG: the eyes
/// players see during a question.
///
/// With [circlesOnly], everything outside the two eye circles is painted
/// black, so the uploaded image doesn't show the bridge of the nose either
/// (see EyeShape.circles - same circle positions).
Future<Uint8List> cropEyes(
  FacePhoto face,
  Rect rect, {
  double angleDegrees = 0,
  bool circlesOnly = false,
  double spacing = kDefaultEyeSpacing,
}) async {
  final blob = web.Blob(<web.BlobPart>[face.bytes.toJS].toJS);
  final bitmap = await web.window.createImageBitmap(blob).toDart;
  final boxW = rect.width * face.width;
  final boxH = rect.height * face.height;
  final outW = math.max(1, math.min(boxW, _eyesMaxWidth.toDouble()).round());
  final outH = math.max(1, (boxH * outW / boxW).round());
  final canvas = web.OffscreenCanvas(outW, outH);
  final context = canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
  context.imageSmoothingQuality = 'high';
  // Map the tilted box onto the output: scale to the output size, put the
  // box's center in the middle, turn the photo back by the box's tilt.
  context.scale(outW / boxW, outH / boxH);
  context.translate(boxW / 2, boxH / 2);
  context.rotate(-angleDegrees * math.pi / 180);
  context.translate(-rect.center.dx * face.width, -rect.center.dy * face.height);
  context.drawImage(bitmap, 0, 0);
  bitmap.close();
  if (circlesOnly) {
    context.resetTransform();
    final c = eyeCircles(Size(outW.toDouble(), outH.toDouble()), spacing);
    context.globalCompositeOperation = 'destination-in';
    context.beginPath();
    context.arc(c.left.dx, c.left.dy, c.radius, 0, 2 * math.pi);
    context.closePath();
    context.moveTo(c.right.dx + c.radius, c.right.dy);
    context.arc(c.right.dx, c.right.dy, c.radius, 0, 2 * math.pi);
    context.fill();
    context.globalCompositeOperation = 'destination-over';
    context.fillStyle = 'black'.toJS;
    context.fillRect(0, 0, outW, outH);
  }
  final jpeg = await canvas.convertToBlob(web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.88)).toDart;
  final buffer = await jpeg.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

Future<Uint8List> _encodeJpeg(web.ImageBitmap bitmap, double quality) async {
  final canvas = web.OffscreenCanvas(bitmap.width, bitmap.height);
  final context = canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
  context.drawImage(bitmap, 0, 0);
  bitmap.close();
  final jpeg = await canvas.convertToBlob(web.ImageEncodeOptions(type: 'image/jpeg', quality: quality)).toDart;
  final buffer = await jpeg.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

/// [face] turned by a quarter turn: clockwise when [clockwise], otherwise
/// counter-clockwise. For photos that come out sideways.
Future<FacePhoto> rotateFace(FacePhoto face, {required bool clockwise}) async {
  final blob = web.Blob(<web.BlobPart>[face.bytes.toJS].toJS);
  final bitmap = await web.window.createImageBitmap(blob).toDart;
  final width = bitmap.height;
  final height = bitmap.width;
  final canvas = web.OffscreenCanvas(width, height);
  final context = canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
  context.translate(width / 2, height / 2);
  context.rotate((clockwise ? 1 : -1) * math.pi / 2);
  context.drawImage(bitmap, -bitmap.width / 2, -bitmap.height / 2);
  bitmap.close();
  final jpeg = await canvas.convertToBlob(web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.9)).toDart;
  final buffer = await jpeg.arrayBuffer().toDart;
  return (bytes: buffer.toDart.asUint8List(), width: width, height: height);
}
