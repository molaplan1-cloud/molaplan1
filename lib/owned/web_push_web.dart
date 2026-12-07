import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

bool get webPushSupported {
  try {
    return globalContext.has('PushManager') && web.window.navigator.has('serviceWorker');
  } catch (_) {
    return false;
  }
}

Uint8List _unb64url(String s) {
  final t = s.replaceAll('-', '+').replaceAll('_', '/');
  return base64.decode(t + '=' * ((4 - t.length % 4) % 4));
}

Future<(String, String, String)?> webPushSubscribe(String vapidPublicKey) async {
  if (!webPushSupported) return null;
  final perm = (await web.Notification.requestPermission().toDart).toDart;
  if (perm != 'granted') return null;
  final reg = await web.window.navigator.serviceWorker.ready.toDart;
  final opts = web.PushSubscriptionOptionsInit(userVisibleOnly: true, applicationServerKey: _unb64url(vapidPublicKey).toJS);
  final sub = await reg.pushManager.subscribe(opts).toDart;
  final j = sub.toJSON();
  final endpoint = j.endpoint;
  final keys = j.keys;
  final p256dh = keys.getProperty<JSString?>('p256dh'.toJS)?.toDart;
  final auth = keys.getProperty<JSString?>('auth'.toJS)?.toDart;
  if (p256dh == null || auth == null) return null;
  return (endpoint, p256dh, auth);
}
