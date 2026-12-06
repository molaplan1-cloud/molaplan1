import 'dart:async';
import 'dart:typed_data';

import '../core/friendly_error.dart';
import '../core/plat.dart';
import '../drivers/camera_driver.dart';
import '../drivers/driver.dart';
import '../devices/provider.dart';
import '../drivers/registry.dart';
import '../models/models.dart';
import '../devices/rtsp_route.dart';
import '../devices/rtsp_still.dart';
import 'protocol.dart';
import 'remote_client.dart';

/// Where requests currently go. [home] = straight to the devices on the LAN,
/// [remote] = through the home bridge, [offline] = neither works.
enum LinkStatus { home, remote, offline }

/// How the last successful call for a connection actually went – not how it is
/// configured to fall back. The tile badge and connection list use this. [none] = the last
/// attempt reached the device by no route (MPL-34 "Ei yhteyttä").
enum LiveRoute { lan, bridge, cloud, none }

/// Sends an operation through a specific account home rather than the one this device paired to.
typedef RouterHomeCall = Future<T> Function<T>(
  String home,
  Future<T> Function(RemoteClient client) request,
);

/// R250: the web app cannot reach home-network devices itself (browsers block plain-HTTP LAN
/// requests, raw TCP/UDP, Modbus, mDNS and Bluetooth). Such a tile works only in the Molaplan
/// app or through the user's home bridge. [marker] is matched by the tile status.
class AppOnlyError implements Exception {
  AppOnlyError([this.detail = '']);
  final String detail;
  static const marker = 'molaplan:app_only';
  @override
  String toString() =>
      '$marker – works only in the Molaplan app or through a home bridge${detail.isEmpty ? '' : ' ($detail)'}';
}

bool isNetworkError(Object e) {
  if (e is TimeoutException) return true;
  return awayKinds.contains(classifyError(e));
}

/// Chooses LAN or relay. Tries the LAN first; after a network failure that the
/// relay could fix, everything goes through the relay for [remoteHold], then the
/// LAN is tried again (so coming home switches back automatically).
class RemoteRouter {
  RemoteRouter({
    this.localTimeout = const Duration(seconds: 6),
    this.remoteHold = const Duration(seconds: 60),
    this.remotePollSeconds = 5,
    this.remoteCameraSeconds = 2,
  });

  RemoteClient? client;

  /// Uses another bridge from the signed-in account when a connection belongs to another place.
  RouterHomeCall? callHome;

  /// R250: no direct LAN access (the web app): everything goes through the home bridge; without
  /// a bridge a home-network device reports [AppOnlyError].
  bool remoteOnly = Plat.isWeb;
  final Duration localTimeout;
  final Duration remoteHold;
  final int remotePollSeconds;
  int remoteCameraSeconds;

  LinkStatus? status;
  DateTime? _remoteUntil;

  /// t174u: when the home bridge last answered (status page "viimeksi nähty").
  DateTime? bridgeSeen;
  void Function()? onChange;

  bool get enabled => client != null;

  /// t232u: is this device on the home bridge's own network? null = not checked yet (LAN first,
  /// as before); true = verified (same private network); false = another network, or the bridge
  /// cannot tell (old version). Reachability of some local IP alone never means "at home":
  /// with false everything goes through the bridge first and the status never says 'Kotona'.
  bool? sameNetwork;
  bool get awayFromBridge => enabled && sameNetwork == false;

  /// Connections that only this device reaches (its own LAN devices while paired to another site).
  final _localHere = <String, DateTime>{};

  /// Last successful path per connection id: (route, bridge home when [LiveRoute.bridge]).
  final _lastRoute = <String, (LiveRoute, String?)>{};

  bool get preferRemote =>
      enabled && (remoteOnly || awayFromBridge || (_remoteUntil != null && DateTime.now().isBefore(_remoteUntil!)));

  /// t232u: result of the network check (see RemoteState.checkHomeNetwork).
  void applySameNetwork(bool v) {
    sameNetwork = v;
    if (!v && status == LinkStatus.home) _status(LinkStatus.remote);
    if (v) _localHere.clear();
    onChange?.call();
  }

  /// Watch streams: this connection answers on this device's own LAN (see [_localHere]).
  bool localHere(String? key) {
    final t = key == null ? null : _localHere[key];
    return t != null && DateTime.now().isBefore(t);
  }

  /// A live push from the inner driver proves that this connection is reachable on this
  /// device's LAN. Do not call [markHome]: the paired bridge may belong to a different place.
  void markLocalHere(String key) => _localHere[key] = DateTime.now().add(const Duration(minutes: 10));

  /// MPL-34: true when [key]'s device is on this device's own LAN right now (its private
  /// address is in one of this device's subnets). Such a device is tried directly first even when
  /// the paired home bridge is elsewhere – the bridge is only its fallback. Set by AppState.
  bool Function(String key)? preferLocal;

  /// MPL-34: called when the shown route of a connection changes (place network learning).
  void Function(String key, LiveRoute route)? onRoute;

  bool _hereFirst(String? key) => key != null && (localHere(key) || (preferLocal?.call(key) ?? false));

  /// Forgets the live route (the device was moved or re-configured).
  void forgetRoute(String key) {
    _localHere.remove(key);
    if (_lastRoute.remove(key) != null) onChange?.call();
  }

  /// The path the last successful call for [key] actually took, or null if none yet.
  LiveRoute? lastRoute(String? key) => key == null ? null : _lastRoute[key]?.$1;

  /// The home id of the bridge used for the last [LiveRoute.bridge] call, if known.
  String? lastRouteBridgeHome(String? key) => key == null ? null : _lastRoute[key]?.$2;

  /// Records the path a successful (or locally answered) call took. Rebuilds listeners
  /// when the shown route changes.
  void markRoute(String? key, LiveRoute route, {String? bridgeHome}) {
    if (key == null || key.isEmpty) return;
    if (route == LiveRoute.lan) {
      _localHere[key] = DateTime.now().add(const Duration(minutes: 10));
    }
    final next = (route, route == LiveRoute.bridge ? bridgeHome : null);
    if (_lastRoute[key] == next) return;
    _lastRoute[key] = next;
    onRoute?.call(key, route);
    onChange?.call();
  }

  /// A failure that no route could fix: the device is unreachable right now.
  void _markFailed(String? key, Object e) {
    if (isNetworkError(e) || e is RemoteUnavailable || e is RemoteDeviceError || e is AppOnlyError) {
      markRoute(key, LiveRoute.none);
    }
  }

  void _status(LinkStatus s) {
    if (status == s) return;
    status = s;
    onChange?.call();
  }

  void reset() {
    _remoteUntil = null;
    sameNetwork = null;
    _localHere.clear();
    _lastRoute.clear();
    status = null;
    onChange?.call();
  }

  Future<T> run<T>(
    Future<T> Function() local,
    Future<T> Function(RemoteClient) remote, {
    String? key,
    String? bridgeHome,
  }) async {
    try {
      return await _run(local, remote, key: key, bridgeHome: bridgeHome);
    } catch (e) {
      _markFailed(key, e);
      rethrow;
    }
  }

  Future<T> _run<T>(
    Future<T> Function() local,
    Future<T> Function(RemoteClient) remote, {
    String? key,
    String? bridgeHome,
  }) async {
    final c = client;
    final clientMatchesHome = bridgeHome == null || c?.paired.home == bridgeHome;
    final routeHome = (bridgeHome != null && bridgeHome.isNotEmpty) ? bridgeHome : c?.paired.home;
    Future<T> throughBridge(Future<T> Function() send) async {
      final v = await send();
      markRoute(key, LiveRoute.bridge, bridgeHome: routeHome);
      return v;
    }

    Future<T> throughLan(Future<T> Function() send) async {
      final v = await send();
      markRoute(key, LiveRoute.lan);
      return v;
    }

    if (remoteOnly) {
      if (bridgeHome != null && !clientMatchesHome) {
        final call = callHome;
        if (call == null) throw RemoteUnavailable('not_paired');
        return throughBridge(() => call<T>(bridgeHome, remote));
      }
      if (c == null) throw AppOnlyError('no bridge');
      return throughBridge(() => _viaRemote(c, remote, null));
    }
    // This location belongs to another bridge than the currently paired one. On native apps,
    // first use the device's own LAN (it may be at that place); otherwise ask that exact bridge.
    // The global "home/away" indicator describes the paired bridge and must not steer another site.
    if (bridgeHome != null && !clientMatchesHome) {
      Object localError;
      try {
        return await throughLan(() => local().timeout(localTimeout));
      } catch (e) {
        if (!isNetworkError(e)) {
          markRoute(key, LiveRoute.lan);
          rethrow;
        }
        localError = e;
      }
      final call = callHome;
      if (call == null) throw localError;
      try {
        return await throughBridge(() => call<T>(bridgeHome, remote));
      } on RemoteUnavailable catch (e) {
        throw e.reason == 'not_paired' ? localError : e;
      }
    }
    if (c == null) return throughLan(local);
    // MPL-34: this device's own LAN device while the paired bridge is in another place (or the
    // router holds "remote" after a bridge call): directly first, the bridge only as fallback. The
    // global home/away status describes the paired bridge and is not touched.
    if (!remoteOnly && (awayFromBridge || preferRemote) && _hereFirst(key)) {
      Object localError;
      try {
        return await throughLan(() => local().timeout(localTimeout));
      } catch (e) {
        if (!isNetworkError(e)) {
          markRoute(key, LiveRoute.lan);
          rethrow;
        }
        localError = e;
      }
      try {
        return await throughBridge(() => _viaRemote(c, remote, localError));
      } on RemoteDeviceError {
        throw localError;
      }
    }
    if (awayFromBridge) {
      // Not on the bridge's network: the bridge first. A device the bridge cannot reach but this
      // device can (its own LAN) still works, without claiming 'Kotona'.
      if (localHere(key)) return throughLan(local);
      try {
        return await throughBridge(() => _viaRemote(c, remote, null));
      } catch (e) {
        if (e is! RemoteDeviceError && e is! RemoteUnavailable) rethrow;
        try {
          return await throughLan(() => local().timeout(localTimeout));
        } catch (_) {
          throw e;
        }
      }
    }
    if (preferRemote) return throughBridge(() => _viaRemote(c, remote, null));
    Object localError;
    try {
      final v = await local().timeout(localTimeout);
      _remoteUntil = null;
      _status(LinkStatus.home);
      markRoute(key, LiveRoute.lan);
      return v;
    } catch (e) {
      if (!isNetworkError(e)) {
        _status(LinkStatus.home); // the device answered: we are home
        markRoute(key, LiveRoute.lan);
        rethrow;
      }
      localError = e;
    }
    return throughBridge(() => _viaRemote(c, remote, localError));
  }

  /// Straight through the relay (camera frames while away).
  Future<T> viaRemote<T>(
    Future<T> Function(RemoteClient) remote, {
    String? bridgeHome,
    String? key,
  }) async {
    try {
      return await _viaRemoteRouted(remote, bridgeHome: bridgeHome, key: key);
    } catch (e) {
      _markFailed(key, e);
      rethrow;
    }
  }

  Future<T> _viaRemoteRouted<T>(
    Future<T> Function(RemoteClient) remote, {
    String? bridgeHome,
    String? key,
  }) async {
    final c = client;
    final routeHome = (bridgeHome != null && bridgeHome.isNotEmpty) ? bridgeHome : c?.paired.home;
    if (bridgeHome != null && c?.paired.home != bridgeHome) {
      final call = callHome;
      if (call == null) throw RemoteUnavailable('not_paired');
      final v = await call<T>(bridgeHome, remote);
      markRoute(key, LiveRoute.bridge, bridgeHome: routeHome);
      return v;
    }
    if (c == null) throw remoteOnly ? AppOnlyError('no bridge') : RemoteUnavailable('not_paired');
    final v = await _viaRemote(c, remote, null);
    markRoute(key, LiveRoute.bridge, bridgeHome: routeHome);
    return v;
  }

  /// t246u: the bridge answered a check (ping / network check). Before any device request went
  /// through the router the status was still null ('Yhdistetään…' forever on a device whose tiles
  /// are all internet services): now it says where requests would go.
  void bridgeAnswered() {
    bridgeSeen = DateTime.now();
    if (status == null || status == LinkStatus.offline) {
      _status(sameNetwork == true ? LinkStatus.home : LinkStatus.remote);
    }
  }

  /// The bridge check failed and nothing has worked yet.
  void bridgeUnreachable() {
    if (status == null) _status(LinkStatus.offline);
  }

  /// A LAN push value arrived: we are home.
  void markHome() {
    _remoteUntil = null;
    if (enabled && !awayFromBridge) _status(LinkStatus.home);
  }

  Future<T> _viaRemote<T>(RemoteClient c, Future<T> Function(RemoteClient) remote, Object? localError) async {
    try {
      final v = await remote(c);
      bridgeSeen = DateTime.now();
      _remoteUntil = DateTime.now().add(remoteHold);
      _status(LinkStatus.remote);
      return v;
    } on RemoteDeviceError {
      bridgeSeen = DateTime.now();
      // The bridge answered; the device at home did not.
      if (localError == null) {
        _remoteUntil = DateTime.now().add(remoteHold);
        _status(LinkStatus.remote);
      }
      rethrow;
    } on RemoteUnavailable catch (e) {
      _remoteUntil = null;
      if (localError == null || e.reason != 'not_paired') _status(LinkStatus.offline);
      // At home with the bridge down, show the original (LAN) error; away, explain the remote problem.
      throw localError != null && !isNetworkError(localError) ? localError : e;
    }
  }

  /// Internet services that work the same everywhere: never through the home bridge.
  static const internetOnlyTypes = {'ntfy', 'ntfy_device', 'price', 'airthings', 'homeconnect'};

  /// R250: types the web app could talk to itself (none for now: Home Assistant REST needs CORS
  /// set up in HA, so it goes through the bridge like everything else).
  static const webDirectTypes = <String>{};

  /// Internet services the browser reaches itself (CORS allowed): ntfy and the price feed.
  /// Others (e.g. the Airthings cloud) go through the bridge in the web app.
  static const webInternetTypes = {'ntfy', 'ntfy_device', 'price'};

  /// Wraps a connection's driver so it can go through the relay.
  Driver wrap(ConnectionConfig c) {
    if (c.type == 'camera') return RoutedCameraDriver(c, this);
    if (internetOnlyTypes.contains(c.type) && (!remoteOnly || webInternetTypes.contains(c.type))) {
      return createDriver(c);
    }
    final home = c.settings['bridgeHome'];
    final homeId = home is String && home.isNotEmpty ? home : null;
    if (remoteOnly && !webDirectTypes.contains(c.type)) {
      return RoutedDriver(
        _NoLocalDriver(c),
        this,
        bridgeHome: homeId,
      );
    }
    if (homeId != null) {
      return RoutedDriver(createDriver(c), this, bridgeHome: homeId);
    }
    // Bluetooth (or other non-LAN) sensors the home bridge is next to: only through the bridge.
    // A LAN address saved with the older viaBridge flag is local-first, with the paired
    // bridge as fallback – the flag must not force every request through the bridge.
    if (c.settings['viaBridge'] == true && client != null && !connectionHasLanTarget(c)) {
      return BridgeOnlyDriver(createDriver(c), this);
    }
    return RoutedDriver(createDriver(c), this);
  }
}

Map<String, dynamic> _wire(ConnectionConfig c) => c.toJson(includeSecrets: true);

/// R250: the "local" side in the web app – never touches the network.
class _NoLocalDriver extends Driver {
  _NoLocalDriver(super.config);
  @override
  Future<Object?> read(Map<String, dynamic> spec) => Future.error(AppOnlyError(config.type));
  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) => Future.error(AppOnlyError(config.type));
  @override
  Future<String> test() => Future.error(AppOnlyError(config.type));
  @override
  Stream<Object?>? watch(Map<String, dynamic> spec) => null;
}

/// Always through the home bridge (e.g. Airthings Wave over the bridge's Bluetooth).
class BridgeOnlyDriver extends Driver {
  BridgeOnlyDriver(this.inner, this.router) : super(inner.config);
  final Driver inner;
  final RemoteRouter router;
  Map<String, dynamic> get _conn {
    final j = _wire(config);
    (j['settings'] as Map)['viaBridge'] = false; // the bridge reads it itself
    return j;
  }

  @override
  Future<Object?> read(Map<String, dynamic> spec) =>
      router.viaRemote((c) => c.call('read', conn: _conn, spec: spec), key: config.id);
  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) =>
      router.viaRemote((c) => c.call('send', conn: _conn, spec: spec, value: value), key: config.id);
  @override
  Future<String> test() async =>
      '${await router.viaRemote((c) => c.call('test', conn: _conn), key: config.id)} (kotisilta / bridge)';
}

class RoutedDriver extends Driver {
  RoutedDriver(this.inner, this.router, {this.bridgeHome}) : super(inner.config);
  final Driver inner;
  final RemoteRouter router;
  final String? bridgeHome;

  @override
  Future<Object?> read(Map<String, dynamic> spec) => router.run(
    () => inner.read(spec),
    (c) => c.call('read', conn: _wire(config), spec: spec),
    key: config.id,
    bridgeHome: bridgeHome,
  );

  /// Reads directly from this device's LAN, never from the paired bridge. Event-trigger
  /// fallbacks use this only for drivers without a push stream, so a relay snapshot can never
  /// masquerade as a local state transition.
  Future<Object?> readLocal(Map<String, dynamic> spec) async {
    final value = await inner.read(spec);
    router.markRoute(config.id, LiveRoute.lan);
    final pairedHome = router.client?.paired.home;
    if (bridgeHome == null || pairedHome == null || bridgeHome == pairedHome) {
      router.markHome();
    }
    return value;
  }

  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) => router.run(
    () => inner.send(spec, value: value),
    (c) => c.call('send', conn: _wire(config), spec: spec, value: value),
    key: config.id,
    bridgeHome: bridgeHome,
  );

  @override
  Future<String> test() async {
    final v = await router.run<Object?>(
      inner.test,
      (c) => c.call('test', conn: _wire(config)),
      key: config.id,
      bridgeHome: bridgeHome,
    );
    return router.status == LinkStatus.remote ? '$v (etäyhteys / remote)' : '$v';
  }

  /// Push streams on the LAN; polling through the relay when away.
  @override
  Stream<Object?>? watch(Map<String, dynamic> spec) =>
      watchWithSource(spec)?.map((event) => event.value);

  /// Same display stream as [watch], with the origin of each value. Dashboard consumers need
  /// remote snapshots while away, but automations must only receive values produced by the local
  /// driver push stream; a relay poll is not a sensor edge.
  Stream<RoutedWatchEvent>? watchWithSource(Map<String, dynamic> spec) {
    if (inner.watch(spec) == null) return null; // probe only: a fresh stream is made on listen
    late StreamController<RoutedWatchEvent> out;
    StreamSubscription? sub;
    Timer? poll;
    var closed = false;

    late void Function() startLocal;
    Future<void> pollOnce() async {
      try {
        final v = await read(spec);
        if (closed) return;
        out.add(RoutedWatchEvent(v, localPush: false));
        if ((!router.preferRemote && router.status == LinkStatus.home) || router.localHere(config.id)) {
          poll?.cancel();
          poll = null;
          startLocal();
        }
      } catch (e) {
        if (!closed) out.addError(e);
      }
    }

    void startRemote() {
      sub?.cancel();
      sub = null;
      poll?.cancel();
      unawaited(pollOnce());
      poll = Timer.periodic(Duration(seconds: router.remotePollSeconds), (_) => pollOnce());
    }

    startLocal = () {
      final s = inner.watch(spec);
      if (s == null) return;
      sub = s.listen(
        (v) {
          router.markRoute(config.id, LiveRoute.lan);
          final pairedHome = router.client?.paired.home;
          if (bridgeHome == null || pairedHome == null || bridgeHome == pairedHome) {
            router.markHome();
          }
          out.add(RoutedWatchEvent(v, localPush: true));
        },
        onError: (Object e) {
          if (router.enabled && isNetworkError(e)) {
            startRemote();
          } else {
            out.addError(e);
          }
        },
      );
    };

    out = StreamController<RoutedWatchEvent>(
      onListen: () => router.preferRemote && !router.localHere(config.id) ? startRemote() : startLocal(),
      onCancel: () async {
        closed = true;
        poll?.cancel();
        await sub?.cancel();
      },
    );
    return out.stream;
  }

  /// LAN push events only. Automation triggers use this while their dashboard may be unmounted;
  /// unlike [watch], this never falls back to relay polling.
  Stream<Object?>? watchLocal(Map<String, dynamic> spec) {
    final stream = inner.watch(spec);
    if (stream == null) return null;
    return stream.map((value) {
      router.markRoute(config.id, LiveRoute.lan);
      final pairedHome = router.client?.paired.home;
      if (bridgeHome == null || pairedHome == null || bridgeHome == pairedHome) {
        router.markHome();
      }
      return value;
    });
  }

  @override
  Future<void> dispose() => inner.dispose();
}

class RoutedWatchEvent {
  const RoutedWatchEvent(this.value, {required this.localPush});
  final Object? value;
  final bool localPush;
}

/// Camera: MJPEG on the LAN, throttled snapshots through the relay.
class RoutedCameraDriver extends CameraDriver {
  RoutedCameraDriver(super.config, this.router);
  final RemoteRouter router;

  Map<String, dynamic> get _c => _wire(config);
  String? get _bridgeHome {
    final home = config.settings['bridgeHome'];
    return home is String && home.isNotEmpty ? home : null;
  }

  bool get _hasHomeRoute => _bridgeHome != null && router.callHome != null;

  /// "Testaa kameran tunnukset": exactly one RTSP DESCRIBE with the stored login – made by this
  /// device, or by the camera's home bridge when [viaBridge]. Throws when the bridge cannot be reached.
  /// A bridge older than v0.20.74 does not know the check and answers with a picture (or a failure):
  /// a picture counts as "login works".
  Future<RtspCheck> checkLogin({bool viaBridge = false, int stream = 0}) async {
    final u = rtspUrl(sub: true, stream: stream);
    if (u == null) throw DriverException('No RTSP address');
    if (!viaBridge) return RtspStill.check(u);
    final v = await router.viaRemote<Object?>(
      (c) => c.call(
        'snapshot',
        conn: _c,
        spec: {'mode': 'rtsp', 'stream': stream, 'check': true},
        timeout: const Duration(seconds: 20),
      ),
      bridgeHome: _bridgeHome,
      key: config.id,
    );
    if (v is Map) return RtspCheck.fromJson(v);
    return const RtspCheck(
      status: 200,
      tech: [
        'bridge: a picture came back (bridge older than v0.20.74, no detailed check)',
      ],
    );
  }

  /// The camera lives on the home bridge's network (found or typed there): never probe it
  /// from this device, even if the app's "away" state is still unknown.
  bool get _forceRemote =>
      _bridgeHome == null &&
      router.client != null &&
      config.settings['viaBridge'] == true &&
      !connectionHasLanTarget(config);

  @override
  Future<Uint8List> snapshot(String path, {bool forceRemote = false}) async {
    final v = (_forceRemote || (forceRemote && (router.enabled || _hasHomeRoute) && !router.remoteOnly))
        ? await router.viaRemote<Object?>(
            (c) => c.call('snapshot', conn: _c, spec: {'mode': 'snapshot', 'path': path}),
            bridgeHome: _bridgeHome,
            key: config.id,
          )
        : await router.run<Object?>(
            () => super.snapshot(path),
            (c) => c.call('snapshot', conn: _c, spec: {'mode': 'snapshot', 'path': path}),
            key: config.id,
            bridgeHome: _bridgeHome,
          );
    return v as Uint8List;
  }

  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) => _forceRemote
      ? router.viaRemote((c) => c.call('send', conn: _c, spec: spec, value: value), bridgeHome: _bridgeHome, key: config.id)
      : router.run(
          () => super.send(spec, value: value),
          (c) => c.call('send', conn: _c, spec: spec, value: value),
          key: config.id,
          bridgeHome: _bridgeHome,
        );

  @override
  Future<String> test() async =>
      '${await (_forceRemote
          ? router.viaRemote<Object?>((c) => c.call('test', conn: _c), bridgeHome: _bridgeHome, key: config.id)
          : router.run<Object?>(super.test, (c) => c.call('test', conn: _c), key: config.id, bridgeHome: _bridgeHome))}';

  Stream<Uint8List> _remoteFrames(String path, {String mode = 'mjpeg', int stream = 0}) {
    late StreamController<Uint8List> out;
    Timer? t;
    var busy = false;
    Future<void> grab() async {
      if (busy) return; // throttle: never more than one frame in flight
      busy = true;
      try {
        final f = await router.viaRemote<Object?>(
          (c) => c.call('snapshot', conn: _c, spec: {'mode': mode, 'path': path, if (mode == 'rtsp') 'stream': stream}),
          bridgeHome: _bridgeHome,
          key: config.id,
        );
        if (!out.isClosed) out.add(f as Uint8List);
      } catch (e) {
        // A refused camera login is reported once, not every few seconds (cameras lock the account).
        if (mode == 'rtsp' && RtspBridgeFailure.parse(e)?.login == true) t?.cancel();
        if (!out.isClosed) out.addError(e);
      } finally {
        busy = false;
      }
    }

    // A picture from an RTSP stream costs the bridge a whole RTSP session: not faster than every 3 s.
    final secs = router.remoteCameraSeconds.clamp(mode == 'rtsp' ? 3 : 1, 60);
    out = StreamController<Uint8List>(
      onListen: () {
        grab();
        t = Timer.periodic(Duration(seconds: secs), (_) => grab());
      },
      onCancel: () => t?.cancel(),
    );
    return out.stream;
  }

  /// Fetch one RTSP still by trying this device's LAN and then the exact bridge assigned to the
  /// camera's place. The account's currently selected bridge can belong to a different place.
  Stream<Uint8List> _routedRtspStills({int stream = 0, Duration every = const Duration(seconds: 3)}) {
    late StreamController<Uint8List> out;
    Timer? timer;
    var busy = false;
    Future<void> grab() async {
      if (busy || out.isClosed) return;
      busy = true;
      try {
        final url = rtspUrl(sub: true, stream: stream);
        if (url == null) throw DriverException('No RTSP address');
        final frame = await router.run<Object?>(
          () => RtspStill.grab(url),
          (c) => c.call('snapshot', conn: _c, spec: {'mode': 'rtsp', 'stream': stream}),
          key: config.id,
          bridgeHome: _bridgeHome,
        );
        if (frame is! Uint8List) throw DriverException('Bridge returned no camera image');
        if (!out.isClosed) out.add(frame);
      } catch (e) {
        if ((e is RtspStillException && e.status == 401) || RtspBridgeFailure.parse(e)?.login == true) {
          timer?.cancel();
        }
        if (!out.isClosed) out.addError(e);
      } finally {
        busy = false;
      }
    }

    out = StreamController<Uint8List>(
      onListen: () {
        unawaited(grab());
        timer = Timer.periodic(every, (_) => unawaited(grab()));
      },
      onCancel: () => timer?.cancel(),
    );
    return out.stream;
  }

  @override
  Stream<Uint8List> rtspStills({
    int stream = 0,
    Duration every = const Duration(seconds: 3),
    bool viaBridge = false,
  }) {
    // MPL-39: this device is known to be away from the camera: no direct attempt at all, the
    // camera's own home bridge makes the pictures.
    if (viaBridge && !router.remoteOnly && (router.enabled || _hasHomeRoute)) {
      return _remoteFrames('', mode: 'rtsp', stream: stream);
    }
    if (router.remoteOnly) {
      return router.enabled
          ? _remoteFrames('', mode: 'rtsp', stream: stream)
          : _hasHomeRoute
          ? _remoteFrames('', mode: 'rtsp', stream: stream)
          : Stream<Uint8List>.error(AppOnlyError('camera'));
    }
    if ((router.enabled || _hasHomeRoute) && (_forceRemote || router.preferRemote)) {
      return _remoteFrames('', mode: 'rtsp', stream: stream);
    }
    if (_bridgeHome != null) return _routedRtspStills(stream: stream, every: every);
    return super.rtspStills(stream: stream, every: every, viaBridge: viaBridge);
  }

  @override
  Stream<Uint8List> mjpeg(String path, {bool forceRemote = false}) {
    if (router.remoteOnly) {
      return router.enabled || _hasHomeRoute
          ? _remoteFrames(path)
          : Stream<Uint8List>.error(AppOnlyError('camera'));
    }
    if (!router.enabled && !_hasHomeRoute) return super.mjpeg(path);
    if (forceRemote || router.preferRemote || _forceRemote) return _remoteFrames(path);
    late StreamController<Uint8List> out;
    StreamSubscription? sub;
    out = StreamController<Uint8List>(
      onListen: () {
        sub = super
            .mjpeg(path)
            .listen(
              out.add,
              onError: (Object e) {
                if (isNetworkError(e)) {
                  sub?.cancel();
                  sub = _remoteFrames(path).listen(out.add, onError: out.addError);
                } else {
                  out.addError(e);
                }
              },
              onDone: out.close,
            );
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

}
