import 'package:flutter/material.dart';

import '../config/backend_config.dart';
import 'practice_eyes.dart';

/// A photo (eyes or face) from GET /photos/:photoId (cached forever by the browser:
/// a new upload gets a new id).
class EyePhoto extends StatelessWidget {
  const EyePhoto({super.key, required this.photoId, this.radius = 16, this.fit = BoxFit.contain});

  final String photoId;
  final double radius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => photoId == kPracticePhotoId
      ? ClipRRect(borderRadius: BorderRadius.circular(radius), child: const PracticeEyes())
      : ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.network(
          BackendConfig.photoUrl(photoId),
          fit: fit,
          width: double.infinity,
          height: double.infinity,
          // Drawn by Flutter itself, so it can be clipped to any shape (the
          // eye holes, the face growing into the head). If the browser can't
          // fetch/decode it that way, fall back to a plain <img> tag (which
          // only clips to rectangles). Photos are small since the app
          // shrinks them before upload, so phones decode them fine.
          webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : const Center(child: CircularProgressIndicator()),
          errorBuilder: (_, _, _) => const Icon(Icons.visibility_off, size: 64),
        ),
      );
}
