import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Photos at or under this size are uploaded as they are.
const _maxUntouchedBytes = 1500 * 1024;

/// Width big photos are scaled down to: plenty for a TV.
const _targetWidth = 1600;

/// Shrinks a big phone photo (a Galaxy A17 takes 50 MP / ~10 MB shots)
/// before upload, using the browser's own image decoder
/// (createImageBitmap + OffscreenCanvas) - fast and light on a phone, and
/// it applies the photo's EXIF rotation.
///
/// image_picker's own `maxWidth` resize draws the full-size photo on a
/// regular canvas first, which phones choke on: the save then never
/// finished. Falls back to the original bytes if the browser can't do it.
Future<Uint8List> prepareEyePhoto(Uint8List bytes) async {
  if (bytes.length <= _maxUntouchedBytes) return bytes;
  try {
    final blob = web.Blob(<web.BlobPart>[bytes.toJS].toJS);
    final bitmap = await web.window
        .createImageBitmap(
          blob,
          web.ImageBitmapOptions(resizeWidth: _targetWidth, resizeQuality: 'high'),
        )
        .toDart;
    final canvas = web.OffscreenCanvas(bitmap.width, bitmap.height);
    final context = canvas.getContext('2d')! as web.OffscreenCanvasRenderingContext2D;
    context.drawImage(bitmap, 0, 0);
    bitmap.close();
    final jpeg = await canvas
        .convertToBlob(web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.85))
        .toDart;
    final buffer = await jpeg.arrayBuffer().toDart;
    return buffer.toDart.asUint8List();
  } catch (_) {
    return bytes;
  }
}
