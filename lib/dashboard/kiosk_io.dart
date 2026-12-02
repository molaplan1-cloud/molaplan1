import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../core/plat.dart';

/// Full-screen on Android (immersive) and on desktop (window manager). Returns false when
/// the platform could not do it.
Future<bool> platformFullscreen(bool on, void Function() onExternalExit) async {
  try {
    if (Plat.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      return true;
    }
    if (Plat.isDesktop && !Plat.isFlutterTest) {
      await windowManager.ensureInitialized();
      await windowManager.setFullScreen(on);
      return true;
    }
  } catch (e) {
    debugPrint('fullscreen: $e');
  }
  return false;
}
