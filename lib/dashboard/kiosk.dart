/// R750 (t358u): full-screen kiosk view for wall displays: no app bar, menus or banners, the
/// screen stays on, and a small button in the corner leaves it.
library;

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'kiosk_io.dart' if (dart.library.js_interop) 'kiosk_web.dart' as impl;

class Kiosk extends ChangeNotifier {
  Kiosk._();
  static final instance = Kiosk._();

  bool _active = false;
  bool get active => _active;

  Future<void> set(bool on) async {
    if (_active == on) return;
    _active = on;
    notifyListeners();
    try {
      await impl.platformFullscreen(on, () {
        if (_active) {
          _active = false;
          notifyListeners();
          _wake(false);
        }
      });
      await _wake(on);
    } catch (e) {
      debugPrint('kiosk: $e');
    }
  }

  Future<void> _wake(bool on) async {
    try {
      if (on) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }
}
