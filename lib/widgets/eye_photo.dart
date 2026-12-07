import 'package:flutter/material.dart';

import '../config/backend_config.dart';

/// An eye photo from GET /photos/:photoId (cached forever by the browser:
/// a new upload gets a new id).
class EyePhoto extends StatelessWidget {
  const EyePhoto({super.key, required this.photoId, this.radius = 16});

  final String photoId;
  final double radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.network(
          BackendConfig.photoUrl(photoId),
          fit: BoxFit.contain,
          // Show the photo with a plain <img> tag: the browser loads and
          // decodes it like any web page image. Flutter's default path
          // (fetch + decode in its own renderer) left photos blank on
          // phones.
          webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : const Center(child: CircularProgressIndicator()),
          errorBuilder: (_, _, _) => const Icon(Icons.visibility_off, size: 64),
        ),
      );
}
