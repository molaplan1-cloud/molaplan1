/// MPL-41: the signed-in user's Molaplan devices, cached for the views and the notification listener.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../notify/ntfy_listen.dart';
import '../state/app_state.dart';
import 'owned_api.dart';

class OwnedStore extends ChangeNotifier {
  OwnedStore._();
  static final OwnedStore instance = OwnedStore._();

  List<OwnedDevice> devices = const [];
  bool loading = false;
  Object? error;

  /// Test hook.
  static OwnedDeviceApi Function(AppState st)? apiFor;

  OwnedDeviceApi api(AppState st) =>
      apiFor?.call(st) ?? OwnedDeviceApi(st.account.api, st.account.freshSession);

  Future<void> refresh(AppState st) async {
    if (!st.account.signedIn) {
      devices = const [];
      _topics(st);
      notifyListeners();
      return;
    }
    loading = true;
    notifyListeners();
    try {
      devices = await api(st).list();
      error = null;
    } catch (e) {
      error = e;
    }
    loading = false;
    _topics(st);
    notifyListeners();
  }

  void _topics(AppState st) {
    final t = [for (final d in devices) if ((d.notifyTopic ?? '').isNotEmpty) d.notifyTopic!];
    if (listEquals(t, NtfyListen.ownedTopics)) return;
    NtfyListen.ownedTopics = t;
    unawaited(NtfyListen.sync(
      connections: st.config.connections,
      notify: st.config.automation.notify,
      notifyInApp: st.config.notifyInApp,
      notifyFetchSuccess: st.config.notifyFetchSuccess,
    ));
  }

  OwnedDevice? byId(String id) => devices.where((d) => d.id == id).firstOrNull;
}

/// R799: a claim link opened in the browser (…/app/?claim=CODE) waits here until the home view is up.
String? pendingClaimCode;
