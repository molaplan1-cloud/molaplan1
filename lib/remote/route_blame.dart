/// t373u: the add wizard's own routing. Two problems fixed here:
///  * a device on THIS device's own LAN is probed directly first (the paired / place bridge is only
///    the fallback), so an old bridge can never answer for a device the PC can reach itself;
///  * an error that came back from a home bridge is labelled with the bridge's name and app version
///    ("Kotisilta Koti (v0.20.63) …") and, when the bridge is too old for the device type, replaced by
///    "update the bridge" – it is never shown as if this device had produced it.
library;

import 'dart:async';

import '../drivers/driver.dart';
import 'protocol.dart';
import 'remote_client.dart';
import 'router.dart';

/// Compares dotted versions ("0.20.65" vs "0.20.66+107"). Unparseable parts count as 0.
int compareVersions(String a, String b) {
  List<int> parts(String v) =>
      v.split('+').first.split('.').map((x) => int.tryParse(x.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d < 0 ? -1 : 1;
  }
  return 0;
}

/// The app version a bridge reports in `ping` (since v0.20.67): the version, '' when the bridge
/// does not report one (older), null when it could not be asked.
Future<String?> bridgeAppVersion(RemoteRouter router, {String? bridgeHome}) async {
  try {
    final v = await router.viaRemote<Object?>(
      (c) => c.call('ping', timeout: const Duration(seconds: 5)),
      bridgeHome: bridgeHome,
    );
    if (v is Map) return '${v['app'] ?? ''}';
    return '';
  } catch (_) {
    return null;
  }
}

/// True when [error] text from the bridge carries the signature of the pre-0.20.65 MHI driver
/// (an https:// request to port 51443).
bool looksLikeOldMhiBridgeError(Object error) {
  final s = error.toString();
  return s.contains('MHI:') && s.contains('https://') && s.contains(':51443');
}

/// Builds the failure for a bridge error: label, version, "update the bridge" when needed.
Future<AddRouteFailure> blameBridge(
  RemoteRouter router, {
  required Object bridgeError,
  Object? localError,
  String? bridgeHome,
  String bridgeName = '',
  String minBridgeVersion = '',
}) async {
  final name = bridgeName.isEmpty ? '' : '$bridgeName ';
  String? ver;
  if (bridgeError is RemoteDeviceError) ver = await bridgeAppVersion(router, bridgeHome: bridgeHome);
  final verText = ver == null
      ? dtx('versio tuntematon', 'version unknown')
      : ver.isEmpty
      ? dtx('vanhempi kuin v0.20.67, ei ilmoita versiota', 'older than v0.20.67, reports no version')
      : 'v$ver';
  final outdated =
      bridgeError is RemoteDeviceError &&
      minBridgeVersion.isNotEmpty &&
      (looksLikeOldMhiBridgeError(bridgeError) ||
          (ver != null && (ver.isEmpty || compareVersions(ver, minBridgeVersion) < 0)));
  final human = outdated
      ? '${dtx('Kotisilta $name($verText) on vanha versio – päivitä silta (v$minBridgeVersion tai uudempi) ja yritä uudelleen.', 'The home bridge $name($verText) is out of date – update it (v$minBridgeVersion or newer) and try again.')}\n'
      : '';
  final lines = [
    if (localError != null) '${dtx('Tämä laite', 'This device')}: $localError',
    '${dtx('Kotisilta', 'Home bridge')} ${name.trim().isEmpty ? '' : '"${name.trim()}" '}($verText): $bridgeError',
  ];
  return AddRouteFailure(
    '$human${lines.join('\n')}',
    local: localError,
    bridge: bridgeError,
    bridgeName: bridgeName,
    bridgeVersion: ver,
    bridgeOutdated: outdated,
  );
}

/// Add-wizard driver: this device's own network first (unless [skipLocal]), then the home bridge,
/// with the bridge's errors labelled. Not used after the device has been added.
class LocalFirstDriver extends Driver {
  LocalFirstDriver(
    this.inner,
    this.router, {
    this.bridgeHome,
    this.bridgeName = '',
    this.minBridgeVersion = '',
    this.skipLocal = false,
    this.localTimeout = const Duration(seconds: 30),
  }) : super(inner.config);
  final Driver inner;
  final RemoteRouter router;
  final String? bridgeHome;
  final String bridgeName;
  final String minBridgeVersion;
  final bool skipLocal;
  final Duration localTimeout;

  Map<String, dynamic> get _conn {
    final j = config.toJson(includeSecrets: true);
    (j['settings'] as Map)['viaBridge'] = false; // the bridge reads it itself
    return j;
  }

  Future<T> _run<T>(Future<T> Function() local, Future<T> Function(RemoteClient) remote) async {
    Object? localError;
    if (!skipLocal) {
      try {
        return await local().timeout(localTimeout);
      } catch (e) {
        // The device answered (or the credentials are wrong): a bridge cannot do better.
        if (e is DeviceNoUsableReply || !isNetworkError(e)) rethrow;
        localError = e;
      }
    }
    try {
      return await router.viaRemote<T>(remote, bridgeHome: bridgeHome);
    } on RemoteUnavailable catch (e) {
      if (localError != null && e.reason == 'not_paired') throw localError;
      throw await blameBridge(
        router,
        bridgeError: e,
        localError: localError,
        bridgeHome: bridgeHome,
        bridgeName: bridgeName,
        minBridgeVersion: minBridgeVersion,
      );
    } on RemoteDeviceError catch (e) {
      throw await blameBridge(
        router,
        bridgeError: e,
        localError: localError,
        bridgeHome: bridgeHome,
        bridgeName: bridgeName,
        minBridgeVersion: minBridgeVersion,
      );
    }
  }

  @override
  Future<Object?> read(Map<String, dynamic> spec) =>
      _run<Object?>(() => inner.read(spec), (c) => c.call('read', conn: _conn, spec: spec));

  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) =>
      _run<Object?>(() => inner.send(spec, value: value), (c) => c.call('send', conn: _conn, spec: spec, value: value));

  @override
  Future<String> test() async => '${await _run<Object?>(inner.test, (c) => c.call('test', conn: _conn))}';

  @override
  Future<void> dispose() => inner.dispose();
}
