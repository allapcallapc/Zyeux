import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The browser's full screen, for the TV screen: hides the address bar and,
/// on a phone mirrored to a TV, the status bar too.
class Fullscreen {
  static bool get supported => web.document.fullscreenEnabled;

  static bool get active => web.document.fullscreenElement != null;

  /// Enters or leaves full screen. Entering also turns a phone sideways
  /// (only allowed in full screen, and not by every browser: best effort).
  static Future<void> toggle() async {
    try {
      if (active) {
        await web.document.exitFullscreen().toDart;
      } else {
        await web.document.documentElement?.requestFullscreen().toDart;
        try {
          await web.window.screen.orientation.lock('landscape').toDart;
        } catch (_) {}
      }
    } catch (_) {
      // Refused (not from a tap, or not allowed): nothing to do.
    }
  }

  /// Calls [onChange] when full screen starts or ends (also with Esc or the
  /// back gesture). Returns a function that stops listening.
  static void Function() listen(void Function() onChange) {
    final listener = ((web.Event _) => onChange()).toJS;
    web.document.addEventListener('fullscreenchange', listener);
    return () => web.document.removeEventListener('fullscreenchange', listener);
  }
}
