/// Not a browser: push comes through the ntfy listener instead.
bool get webPushSupported => false;

/// Asks permission and subscribes; returns (endpoint, p256dh, auth) or null.
Future<(String, String, String)?> webPushSubscribe(String vapidPublicKey) async => null;
