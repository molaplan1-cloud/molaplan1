import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool _listening = false;

/// Browser full screen (the page the PWA runs in). Esc leaves it; [onExternalExit] tells the
/// app so its own state follows.
Future<bool> platformFullscreen(bool on, void Function() onExternalExit) async {
  try {
    if (!_listening) {
      _listening = true;
      web.document.addEventListener(
        'fullscreenchange',
        ((web.Event _) {
          if (web.document.fullscreenElement == null) onExternalExit();
        }).toJS,
      );
    }
    if (on) {
      await web.document.documentElement?.requestFullscreen().toDart;
    } else if (web.document.fullscreenElement != null) {
      await web.document.exitFullscreen().toDart;
    }
    return true;
  } catch (_) {
    return false;
  }
}
