// t373u: the add wizard probes this device's own LAN first, and bridge errors are labelled with the
// bridge's name and app version (an old bridge returned the pre-0.20.65 MHI error verbatim).
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/devices/provider.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/remote/e2e.dart';
import 'package:molaplan/remote/executor.dart';
import 'package:molaplan/remote/protocol.dart';
import 'package:molaplan/remote/remote_client.dart';
import 'package:molaplan/remote/route_blame.dart';
import 'package:molaplan/remote/router.dart';
import 'package:molaplan/version.dart';

const oldMhiError =
    'MHI: ClientException with SocketException: HTTP connection timed out after 0:00:06.000000, host: 192.168.50.39, port: 51443, uri=https://192.168.50.39:51443/beaver/command/getDeviceInfo';

class _Bridge extends RemoteClient {
  _Bridge(this.handler)
    : super(
        PairedHome(
          relay: 'http://127.0.0.1:9',
          home: '0' * 32,
          dev: '1' * 16,
          seed: b64(List.filled(32, 1)),
          bridgePub: b64(List.filled(32, 2)),
          token: 't',
          name: 'Koti',
        ),
      );
  final FutureOr<Object?> Function(String op) handler;
  final calls = <String>[];
  @override
  Future<Object?> call(
    String op, {
    Map<String, dynamic>? conn,
    Map<String, dynamic>? spec,
    Object? value,
    Duration? timeout,
  }) async {
    calls.add(op);
    return handler(op);
  }
}

class _Local extends Driver {
  _Local(this.behaviour) : super(ConnectionConfig(name: 'x', type: 'heatpump', settings: {'address': '192.168.50.39'}));
  final Future<Object?> Function() behaviour;
  int calls = 0;
  @override
  Future<Object?> read(Map<String, dynamic> spec) {
    calls++;
    return behaviour();
  }

  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) => read(spec);
  @override
  Future<String> test() async => 'ok';
}

LocalFirstDriver _driver(_Local l, _Bridge b, {bool skipLocal = false, String min = '0.20.65'}) {
  final router = RemoteRouter()..client = b;
  return LocalFirstDriver(
    l,
    router,
    bridgeHome: '0' * 32,
    bridgeName: 'Koti',
    minBridgeVersion: min,
    skipLocal: skipLocal,
  );
}

void main() {
  test('compareVersions', () {
    expect(compareVersions('0.20.65', '0.20.66'), -1);
    expect(compareVersions('0.20.66+107', '0.20.66'), 0);
    expect(compareVersions('0.21.0', '0.20.99'), 1);
  });

  test('the device on this LAN answers directly: the bridge is never asked', () async {
    final b = _Bridge((op) => throw RemoteDeviceError(oldMhiError));
    final l = _Local(() async => 'units');
    expect(await _driver(l, b).read({}), 'units');
    expect(b.calls, isEmpty);
  });

  test('a device that answered locally (no usable reply) is not sent to the bridge', () async {
    final b = _Bridge((op) => throw RemoteDeviceError(oldMhiError));
    final l = _Local(() async => throw DeviceNoUsableReply('Laitteeseen saatiin yhteys …'));
    await expectLater(_driver(l, b).read({}), throwsA(isA<DeviceNoUsableReply>()));
    expect(b.calls, isEmpty);
  });

  test(
    'local unreachable + old bridge returning the old https error: "Kotisilta … vanha versio", both errors kept',
    () async {
      final b = _Bridge((op) {
        if (op == 'ping') return {'v': 1}; // no 'app' = older than v0.20.67
        throw RemoteDeviceError(oldMhiError);
      });
      final l = _Local(() async => throw const SocketException('Connection timed out'));
      try {
        await _driver(l, b).read({});
        fail('expected a failure');
      } catch (e) {
        expect(e, isA<AddRouteFailure>());
        final err = explain(e);
        expect(err.problem, AddProblem.bridgeOld);
        expect(err.detail, startsWith('Kotisilta Koti '));
        expect(err.detail, contains('vanha versio'));
        expect(err.detail, contains('v0.20.65'));
        expect(err.detail, contains('Tämä laite: SocketException'));
        expect(err.detail, contains('uri=https://192.168.50.39:51443')); // the bridge's raw error stays visible
      }
      expect(b.calls, ['read', 'ping']);
    },
  );

  test('an up-to-date bridge is named with its version; the problem stays "not reached"', () async {
    final b = _Bridge((op) {
      if (op == 'ping') return {'v': 1, 'app': appVersion};
      throw RemoteDeviceError(
        'MHI: SocketException: Connection timed out (http://192.168.50.39:51443/x, connect, 6001 ms)',
      );
    });
    final l = _Local(() async => throw const SocketException('Connection timed out'));
    try {
      await _driver(l, b).read({});
      fail('expected a failure');
    } catch (e) {
      final err = explain(e);
      expect(err.problem, AddProblem.unreachable);
      expect(err.detail, contains('Kotisilta "Koti" (v$appVersion)'));
      expect(err.detail, contains('Tämä laite:'));
    }
  });

  test('bridge only (candidate found by the bridge): the error is labelled, local is not tried', () async {
    final b = _Bridge((op) {
      if (op == 'ping') return {'v': 1};
      throw RemoteDeviceError(oldMhiError);
    });
    final l = _Local(() async => 'never');
    try {
      await _driver(l, b, skipLocal: true).read({});
      fail('expected a failure');
    } catch (e) {
      expect(explain(e).problem, AddProblem.bridgeOld);
      expect(explain(e).detail, isNot(contains('Tämä laite')));
    }
    expect(l.calls, 0);
  });

  test('the executor reports the app version in ping', () async {
    final r = await RemoteExecutor().run({'id': 1, 'op': 'ping'});
    expect(r['ok'], isTrue);
    expect((r['v'] as Map)['app'], appVersion);
  });

  test('the old pre-0.20.65 MHI signature is recognised', () {
    expect(looksLikeOldMhiBridgeError(RemoteDeviceError(oldMhiError)), isTrue);
    expect(looksLikeOldMhiBridgeError(RemoteDeviceError('MHI: SocketException (http://1.2.3.4:51443/x)')), isFalse);
  });
}
