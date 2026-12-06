// MPL-39 / R787 – a camera in another place, behind its home bridge: the "where am I" locator decides
// that this device is away (even with the same 192.168.1.x addresses in both places), the camera is not
// tried directly, and a refused login is explained in plain Finnish with the bridge and its version.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/devices/rtsp_route.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/remote/e2e.dart';
import 'package:molaplan/remote/protocol.dart';
import 'package:molaplan/remote/remote_client.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/net_health.dart';
import 'package:molaplan/state/stores.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/camera_view.dart';
import 'package:molaplan/ui/connections_page.dart';
import 'package:molaplan/ui/rtsp_view.dart' as rv;
import 'package:molaplan/ui/theme.dart';

class _Client extends RemoteClient {
  _Client(this.handler)
    : super(
        PairedHome(
          relay: 'http://127.0.0.1:9',
          home: 'home-b',
          dev: '1' * 16,
          seed: b64(List.filled(32, 1)),
          bridgePub: b64(List.filled(32, 2)),
          token: 't',
          name: 'Kaukainen',
        ),
      );
  final FutureOr<Object?> Function(String op) handler;
  final calls = <String>[];
  final specs = <Map<String, dynamic>?>[];
  @override
  Future<Object?> call(
    String op, {
    Map<String, dynamic>? conn,
    Map<String, dynamic>? spec,
    Object? value,
    Duration? timeout,
  }) async {
    calls.add(op);
    specs.add(spec);
    return handler(op);
  }
}

late NetHealth _oldNet;

/// Place A = where this device is (192.168.1.x, no bridge). Place B = the camera's place: a home
/// bridge `home-b`, a camera at 192.168.1.35 (the same /24 as here!). Paired to B's bridge.
Future<(AppState, ConnectionConfig, TileConfig, _Client, ServerSocket)> _setup({
  required FutureOr<Object?> Function(String op) bridge,
  bool atCameraPlace = false,
}) async {
  // A "camera" on this machine that counts every connection: a direct attempt would show up here.
  final cam = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await st.load();
  NetHealth.instance.locals = ['192.168.1.20'];
  final a = st.config.places.first
    ..name = 'Paikka A'
    ..lanNets = ['192.168.1'];
  final b = await st.addPlace('Paikka B', bridgeHome: 'home-b');
  if (atCameraPlace) {
    a.lanNets = [];
    b.lanNets = ['192.168.1'];
  }
  st.account.vaultBridges['home-b'] = {'home': 'home-b', 'name': 'Kaukainen'};
  final roomB = st.config.dashboards.where((d) => d.placeId == b.id).firstOrNull ??
      await st.addDashboard('Huone B', placeId: b.id);
  final conn = ConnectionConfig(
    id: 'cam1',
    name: 'Piha',
    type: 'camera',
    settings: {
      'baseUrl': 'http://192.168.1.35',
      'bridgeHome': 'home-b',
      'username': 'u',
      'rtsp': 'rtsp://{{host}}:554/stream1',
      'rtspSub': 'rtsp://{{host}}:554/stream2',
    },
    secrets: {'password': 'x'},
  );
  st.config.connections.add(conn);
  final tile = TileConfig(id: 'tc1', type: TileType.camera, title: 'Piha', connectionId: 'cam1', read: {'mode': 'rtsp'});
  roomB.tiles.add(tile);
  final client = _Client(bridge);
  st.remote.router.client = client;
  st.remote.router.callHome = <T>(home, request) => request(client);
  st.remote.paired = client.paired;
  st.remote.router.sameNetwork = atCameraPlace;
  await st.save();
  return (st, conn, tile, client, cam);
}

void main() {
  setUp(() => _oldNet = NetHealth.instance);
  tearDown(() {
    NetHealth.instance = _oldNet;
    rv.rtspSupported = false;
  });

  test('away: the located place is not the camera place → bridge, although the addresses look local', () async {
    final (st, conn, _, _, cam) = await _setup(bridge: (_) async => 'x');
    addTearDown(cam.close);
    // The camera's 192.168.1.35 is in this device's own /24 – the old network check says "not away".
    expect(NetHealth.instance.awayFromLan('192.168.1.35'), isFalse);
    final d = st.cameraRouteFor(conn);
    expect(d.route, CameraRtspRoute.bridge);
  });

  test('at the camera place (its bridge on this network): direct first', () async {
    final (st, conn, _, _, cam) = await _setup(bridge: (_) async => 'x', atCameraPlace: true);
    addTearDown(cam.close);
    expect(st.cameraRouteFor(conn).route, CameraRtspRoute.direct);
  });

  test('bridgeNameOf names the camera\'s own bridge', () async {
    final (st, _, _, _, cam) = await _setup(bridge: (_) async => 'x');
    addTearDown(cam.close);
    expect(st.bridgeNameOf('home-b'), 'Kaukainen');
  });

  testWidgets('a refused login through the bridge: plain Finnish, the bridge and its version, no ffmpeg hint', (
    tester,
  ) async {
    rv.rtspSupported = true; // as on Windows – the away decision must still skip the player entirely
    final (st, _, tile, client, cam) = await _setup(
      bridge: (op) {
        if (op == 'ping') return {'v': 1, 'app': '0.20.70'}; // an older bridge: no version in the answer
        throw RemoteDeviceError('RTSP still: the camera refused the login (RTSP 401)');
      },
    );
    addTearDown(cam.close);
    var direct = 0;
    cam.listen((_) => direct++);
    await tester.pumpWidget(
      AppScope(
        state: st,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: Scaffold(body: SizedBox(width: 500, height: 300, child: CameraView(tile: tile))),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(find.textContaining('Kamera hylkäsi tunnukset – tarkista käyttäjätunnus ja salasana (kameratili)'), findsOneWidget);
    expect(find.textContaining('Kotisilta "Kaukainen" (v0.20.70)'), findsOneWidget);
    expect(find.textContaining('Päivitä kotisilta'), findsOneWidget); // older than v0.20.73
    expect(find.textContaining('ffmpeg'), findsNothing);
    expect(client.calls.first, 'snapshot'); // straight to the bridge
    expect(find.byType(rv.RtspView), findsNothing);
    expect(direct, 0);
    await tester.tap(find.byKey(const ValueKey('cam-tech')));
    await tester.pumpAndSettle();
    expect(find.textContaining('route: through the home bridge'), findsOneWidget);
    expect(find.textContaining('rtsp://'), findsNothing);
    st.dispose();
  });

  Future<void> openEditor(WidgetTester tester, AppState st, ConnectionConfig conn) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        state: st,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: Scaffold(body: ConnectionEditor(initial: conn, isNew: false)),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> pressTest(WidgetTester tester) async {
    final b = find.byKey(const ValueKey('camera-login-test'));
    await tester.ensureVisible(b);
    await tester.tap(b);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
  }

  testWidgets('Testaa kameran tunnukset: away, the bridge makes one check; ok → plain "Tunnukset kelpaavat"', (tester) async {
    final (st, conn, _, client, cam) = await _setup(
      bridge: (op) {
        if (op == 'ping') return {'v': 1, 'app': '0.20.74'};
        return {'status': 200, 'codec': 'H264', 'bridge': '0.20.74', 'tech': ['bridge: RTSP DESCRIBE 192.168.1.35:554/stream2: 200']};
      },
    );
    addTearDown(cam.close);
    var direct = 0;
    cam.listen((_) => direct++);
    await openEditor(tester, st, conn);
    expect(find.text('Testaa kameran tunnukset'), findsOneWidget);
    await pressTest(tester);
    expect(find.textContaining('Tunnukset kelpaavat'), findsOneWidget);
    expect(find.textContaining('Kotisilta "Kaukainen" (v0.20.74)'), findsOneWidget);
    expect(client.calls.where((c) => c == 'snapshot').length, 1); // exactly one try
    expect(client.specs.firstWhere((s) => s?['check'] == true)!['mode'], 'rtsp');
    expect(direct, 0);
    st.dispose();
  });

  testWidgets('Testaa kameran tunnukset: refused login via the bridge, with lock and e-mail hints', (tester) async {
    final (st, conn, _, _, cam) = await _setup(
      bridge: (op) {
        if (op == 'ping') return {'v': 1, 'app': '0.20.74'};
        return {'status': 401, 'email': true, 'lock': true, 'bridge': '0.20.74', 'tech': ['bridge: camera offered: Digest (realm "x")']};
      },
    );
    addTearDown(cam.close);
    conn.settings['username'] = 'someone@example.com';
    await openEditor(tester, st, conn);
    await pressTest(tester);
    expect(find.textContaining('Kamera hylkäsi tunnukset'), findsOneWidget);
    expect(find.textContaining('Käyttäjätunnus näyttää sähköpostilta'), findsOneWidget);
    expect(find.textContaining('odota noin 30 min'), findsOneWidget);
    await tester.tap(find.text('Tekniset tiedot'));
    await tester.pumpAndSettle();
    expect(find.textContaining('camera offered: Digest (realm "x")'), findsOneWidget);
    expect(find.textContaining(RegExp(r'rtsp://[^/ ]*@')), findsNothing);
    st.dispose();
  });

  testWidgets('Testaa kameran tunnukset: a bridge older than v0.20.74 answers with a picture → works', (tester) async {
    final (st, conn, _, _, cam) = await _setup(
      bridge: (op) => op == 'ping' ? {'v': 1, 'app': '0.20.73'} : Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
    );
    addTearDown(cam.close);
    await openEditor(tester, st, conn);
    await pressTest(tester);
    expect(find.textContaining('Tunnukset kelpaavat'), findsOneWidget);
    st.dispose();
  });
}
