import '../devices/modbus_scan.dart';
import '../devices/scanner.dart';
import '../devices/registry.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/friendly_error.dart';
import '../drivers/camera_driver.dart';
import '../drivers/driver.dart';
import '../devices/rtsp_still.dart';
import '../drivers/registry.dart';
import '../models/models.dart';
import '../version.dart';
import 'e2e.dart';
import 'protocol.dart';

/// Largest camera frame sent over the relay (base64 must fit in a 1 MB frame).
const maxRemoteImageBytes = 700 * 1024;

/// A big camera picture (4–8 MP) made small enough for the relay: max 1280 px wide, JPEG.
/// Returns null when it cannot be decoded.
Future<Uint8List?> shrinkForRemote(Uint8List jpeg) => Isolate.run(() {
  final im = img.decodeImage(jpeg);
  if (im == null) return null;
  var q = 75;
  var out = img.encodeJpg(im.width > 1280 ? img.copyResize(im, width: 1280) : im, quality: q);
  while (out.length > maxRemoteImageBytes && q > 35) {
    q -= 15;
    out = img.encodeJpg(img.copyResize(im, width: (im.width > 960 ? 960 : im.width)), quality: q);
  }
  return out.length > maxRemoteImageBytes ? null : out;
});

/// Runs remote requests with the normal drivers, on the bridge's LAN.
/// Drivers are cached per connection config and closed after [idle].
class RemoteExecutor {
  RemoteExecutor({
    this.configProvider,
    this.idle = const Duration(minutes: 10),
    Driver Function(ConnectionConfig)? create,
    this.discover,
    this.scan,
    this.flowEnergy,
  }) : _create = create ?? createDriver;

  /// R684 (t337u): "flow_energy" op – the bridge's recorded kWh / € of an energy flow tile.
  final Map<String, dynamic> Function(Map<String, dynamic> spec)? flowEnergy;

  /// "discover" op: finds devices of a brand on the bridge's LAN (phone away from home).
  /// Default: the brand's own LAN scan. The app adds mDNS on top.
  final Future<List<Map<String, dynamic>>> Function(String provider)? discover;

  /// "scan" op: the whole-LAN "Etsi laitteet" scan on the bridge's network (reply is E2E encrypted).
  final Future<List<Map<String, dynamic>>> Function()? scan;

  static Future<List<Map<String, dynamic>>> defaultScan() async => [for (final h in await scanNetwork()) h.toJson()];

  static Future<List<Map<String, dynamic>>> defaultDiscover(String provider) async {
    final p = providerById(provider);
    if (p == null) return const [];
    final found = await p.scan(await localIPv4s());
    return [for (final c in found) c.toJson()];
  }

  /// Bridge-side setup the phone can copy ("config" op). Includes secrets.
  final Map<String, dynamic>? Function()? configProvider;
  final Duration idle;
  final Driver Function(ConnectionConfig) _create;
  final _cache = <String, ({Driver d, DateTime used})>{};
  final _activeWatches = <String, int>{};
  Timer? _sweep;

  Future<Driver> _driver(Map<String, dynamic> conn) async {
    final key = await sha256Hex(jsonEncode(conn));
    final hit = _cache[key];
    final d = hit?.d ?? _create(ConnectionConfig.fromJson(conn));
    _cache[key] = (d: d, used: DateTime.now());
    _sweep ??= Timer.periodic(const Duration(minutes: 1), (_) => _expire());
    return d;
  }

  /// Opens a persistent LAN event stream on the bridge for event-driven automations. A null
  /// stream means this driver only supports reads and the caller should use a modest fallback.
  Future<Stream<Object?>?> watch(Map<String, dynamic> conn, Map<String, dynamic> spec) async {
    final key = await sha256Hex(jsonEncode(conn));
    final source = (await _driver(conn)).watch(spec);
    if (source == null) return null;
    _activeWatches.update(key, (count) => count + 1, ifAbsent: () => 1);
    var released = false;
    void release() {
      if (released) return;
      released = true;
      final count = _activeWatches[key] ?? 0;
      if (count <= 1) {
        _activeWatches.remove(key);
      } else {
        _activeWatches[key] = count - 1;
      }
    }

    late final StreamController<Object?> output;
    StreamSubscription<Object?>? subscription;
    output = StreamController<Object?>(
      onListen: () {
        subscription = source.listen(
          output.add,
          onError: (Object error, StackTrace stack) => output.addError(error, stack),
          onDone: () {
            release();
            unawaited(output.close());
          },
        );
      },
      onCancel: () async {
        await subscription?.cancel();
        release();
      },
    );
    return output.stream;
  }

  void _expire() {
    final now = DateTime.now();
    _cache.removeWhere((key, v) {
      if ((_activeWatches[key] ?? 0) > 0) return false;
      final old = now.difference(v.used) > idle;
      if (old) unawaited(v.d.dispose());
      return old;
    });
  }

  /// One request -> one response map ({id, ok, v} or {id, ok:false, e, k}).
  Future<Map<String, dynamic>> run(Map<String, dynamic> r) async {
    final id = r['id'];
    try {
      final v = await _run(r).timeout(const Duration(seconds: 20));
      return {'id': id, 'ok': true, 'v': encodeValue(v)};
    } catch (e) {
      return {'id': id, 'ok': false, 'e': e.toString(), 'k': classifyError(e).name};
    }
  }

  Future<Object?> _run(Map<String, dynamic> r) async {
    final op = r['op'];
    switch (op) {
      case 'ping':
        return {'v': remoteProtocolVersion, 'app': appVersion};
      case 'config':
        return configProvider?.call();
      case 'discover':
        final provider = '${(r['spec'] as Map?)?['provider'] ?? ''}';
        return (discover ?? defaultDiscover)(provider);
      case 'scan':
        return (scan ?? defaultScan)();
      case 'modbus_scan':
        return modbusScanJson(Map<String, dynamic>.from((r['spec'] as Map?) ?? const {}));
      case 'flow_energy':
        final fe = flowEnergy;
        if (fe == null) throw DriverException('Unknown op $op');
        return fe(Map<String, dynamic>.from((r['spec'] as Map?) ?? const {}));
    }
    final conn = r['conn'];
    if (conn is! Map) throw DriverException('Connection missing');
    final spec = Map<String, dynamic>.from((r['spec'] as Map?) ?? const {});
    final d = await _driver(Map<String, dynamic>.from(conn));
    switch (op) {
      case 'read':
        return d.read(spec);
      case 'send':
        return d.send(spec, value: r['value']);
      case 'test':
        return d.test();
      case 'snapshot':
        if (d is! CameraDriver) throw DriverException('Not a camera');
        final path = (spec['path'] ?? '').toString();
        final mode = (spec['mode'] ?? 'mjpeg').toString();
        Uint8List bytes;
        if (mode == 'rtsp') {
          // t331ua0: a camera with no snapshot address: one frame of its RTSP stream.
          final u = d.rtspUrl(sub: true, stream: (spec['stream'] as num?)?.toInt() ?? 0);
          if (u == null) throw DriverException('No RTSP address');
          if (spec['check'] == true) {
            // "Testaa kameran tunnukset": exactly one DESCRIBE, answered with a small summary (no picture).
            return (await RtspStill.check(u)).toJson(appVersion);
          }
          try {
            bytes = await RtspStill.grabShared(u);
          } on RtspStillException catch (e) {
            // MPL-39: the app on the other end must know which bridge (and version) made the attempt
            // and why it failed – the text carries both, never the login.
            throw RtspStillException(
              e.wireText(appVersion),
              status: e.status,
              tech: e.tech,
              passwordMissing: e.passwordMissing,
              noDecoder: e.noDecoder,
              cooldownSeconds: e.cooldownSeconds,
              emailUser: e.emailUser,
              lockSuspect: e.lockSuspect,
            );
          }
        } else {
          bytes = mode == 'snapshot'
              ? await d.snapshot(path)
              : await d.mjpeg(path).first.timeout(const Duration(seconds: 10));
        }
        if (bytes.length > maxRemoteImageBytes) bytes = await shrinkForRemote(bytes) ?? bytes;
        if (bytes.length > maxRemoteImageBytes) {
          throw DriverException(
            'Image too large for remote (${bytes.length ~/ 1024} KB) – lower the camera resolution',
          );
        }
        return bytes;
    }
    throw DriverException('Unknown op $op');
  }

  Future<void> dispose() async {
    _sweep?.cancel();
    for (final v in _cache.values) {
      await v.d.dispose();
    }
    _cache.clear();
  }
}
