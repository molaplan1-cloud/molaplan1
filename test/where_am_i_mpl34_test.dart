// MPL-34 (pt374u): "Missä olen", where each place's home bridge is, devices grouped by live route,
// moving devices between places, and no bridge assumed for devices on this device's own LAN.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/remote/e2e.dart';
import 'package:molaplan/remote/remote_client.dart';
import 'package:molaplan/remote/router.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/net_health.dart';
import 'package:molaplan/state/place_locator.dart';
import 'package:molaplan/state/stores.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/connections_page.dart';
import 'package:molaplan/ui/place_status.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_widget.dart';

class _Client extends RemoteClient {
  _Client({String home = 'home-b', String name = 'Silta', required this.handler})
    : super(
        PairedHome(
          relay: 'http://127.0.0.1:9',
          home: home,
          dev: '1' * 16,
          seed: b64(List.filled(32, 1)),
          bridgePub: b64(List.filled(32, 2)),
          token: 't',
          name: name,
        ),
      );
  final FutureOr<Object?> Function(String op) handler;
  int calls = 0;

  @override
  Future<Object?> call(
    String op, {
    Map<String, dynamic>? conn,
    Map<String, dynamic>? spec,
    Object? value,
    Duration? timeout,
  }) async {
    calls++;
    return handler(op);
  }
}

class _Drv extends Driver {
  _Drv(String id) : super(ConnectionConfig(id: id, name: 'd', type: 'http'));
  @override
  Future<Object?> read(Map<String, dynamic> spec) async => 1.0;
  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) async => null;
  @override
  Future<String> test() async => 'ok';
}

PlaceConfig _p(String id, {List<String> nets = const [], String? gw, String? ssid, String? bridge}) =>
    PlaceConfig(id: id, name: id)
      ..lanNets = List.of(nets)
      ..lanGateway = gw
      ..lanSsid = ssid
      ..bridgeHome = bridge;

late NetHealth _oldNet;

/// Place "A" (no bridge, this device's LAN 192.168.8.x) and place "B" (home bridge home-b,
/// devices on 192.168.50.x somewhere else). Paired to B's bridge, which reports another network.
Future<AppState> _twoPlaces({bool paired = true}) async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await st.load();
  NetHealth.instance.locals = ['192.168.8.20'];
  final a = st.config.places.first..name = 'Paikka A';
  final b = await st.addPlace('Paikka B', bridgeHome: 'home-b');
  st.account.vaultBridges['home-b'] = {'home': 'home-b', 'name': 'Silta'};
  final roomA = st.config.dashboards.firstWhere((d) => d.placeId == a.id);
  final roomB = st.config.dashboards.where((d) => d.placeId == b.id).firstOrNull ??
      await st.addDashboard('Huone B', placeId: b.id);
  st.config.connections.addAll([
    ConnectionConfig(id: 'a1', name: 'Laite A1', type: 'http', settings: {'baseUrl': 'http://192.168.8.50'}),
    ConnectionConfig(id: 'a2', name: 'Laite A2', type: 'http', settings: {'baseUrl': 'http://192.168.8.51'}),
    ConnectionConfig(
      id: 'b1',
      name: 'Laite B1',
      type: 'http',
      settings: {'baseUrl': 'http://192.168.50.39', 'bridgeHome': 'home-b'},
    ),
  ]);
  roomA.tiles.addAll([
    TileConfig(id: 'ta1', type: TileType.value, title: 'A1', connectionId: 'a1', read: {'path': 'v'}),
    TileConfig(id: 'ta2', type: TileType.value, title: 'A2', connectionId: 'a2', read: {'path': 'v'}),
  ]);
  roomB.tiles.add(TileConfig(id: 'tb1', type: TileType.value, title: 'B1', connectionId: 'b1', read: {'path': 'v'}));
  for (final id in ['a1', 'a2', 'b1']) {
    st.debugSetDriver(id, _Drv(id));
  }
  if (paired) {
    final c = _Client(handler: (_) async => 'remote');
    st.remote.router.client = c;
    st.remote.paired = c.paired;
    st.remote.router.sameNetwork = false;
  }
  await st.save();
  return st;
}

void main() {
  setUp(() => _oldNet = NetHealth.instance);
  tearDown(() => NetHealth.instance = _oldNet);

  group('locatePlace', () {
    test('privateNetOf: private IPv4 /24 only', () {
      expect(privateNetOf('192.168.8.20'), '192.168.8');
      expect(privateNetOf('10.1.2.3'), '10.1.2');
      expect(privateNetOf('172.20.0.9'), '172.20.0');
      expect(privateNetOf('8.8.8.8'), isNull);
      expect(privateNetOf('pump.local'), isNull);
    });

    test('devices that answer directly win over a shared subnet', () {
      final a = _p('a', nets: ['192.168.1']);
      final b = _p('b', nets: ['192.168.1']);
      final r = locatePlace(places: [a, b], nets: ['192.168.1'], lanLive: {'b': 2});
      expect(r.place, b);
      expect(r.reason, LocateReason.devices);
    });

    test('two places with the same subnet and nothing else are ambiguous', () {
      final r = locatePlace(places: [_p('a', nets: ['192.168.1']), _p('b', nets: ['192.168.1'])], nets: ['192.168.1']);
      expect(r.place, isNull);
      expect(r.reason, LocateReason.ambiguous);
    });

    test('gateway or Wi-Fi name tells same-subnet places apart', () {
      final a = _p('a', nets: ['192.168.1'], gw: '192.168.1.1', ssid: 'net-a');
      final b = _p('b', nets: ['192.168.1'], gw: '192.168.1.254');
      expect(locatePlace(places: [a, b], nets: ['192.168.1'], gateway: '192.168.1.254').place, b);
      expect(locatePlace(places: [a, b], nets: ['192.168.1'], ssid: 'net-a').place, a);
      // Another Wi-Fi with the same addresses is not place a.
      expect(locatePlace(places: [a], nets: ['192.168.1'], ssid: 'other').place, isNull);
    });

    test('no private network → not on any place; web → cannot tell; own bridge → its place', () {
      final a = _p('a', nets: ['192.168.1'], bridge: 'h');
      expect(locatePlace(places: [a], nets: const []).reason, LocateReason.none);
      expect(locatePlace(places: [a], nets: ['10.0.0']).place, isNull);
      expect(locatePlace(places: [a], nets: ['192.168.1'], web: true).reason, LocateReason.web);
      final own = locatePlace(places: [a], nets: const [], selfBridgeHome: 'h');
      expect(own.place, a);
      expect(own.reason, LocateReason.selfBridge);
    });

    test('place network fingerprint round-trips through JSON', () {
      final p = _p('a', nets: ['192.168.8'], gw: '192.168.8.1', ssid: 'x');
      final back = PlaceConfig.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
      expect(back.lanNets, ['192.168.8']);
      expect(back.lanGateway, '192.168.8.1');
      expect(back.lanSsid, 'x');
      final cfg = AppConfig()..moved['t:x'] = 'r@1';
      expect(AppConfig.fromJson(jsonDecode(jsonEncode(cfg.toJson())) as Map<String, dynamic>).moved, {'t:x': 'r@1'});
    });
  });

  group('AppState', () {
    test('where am I: a place device answering directly; the place learns its network', () async {
      final st = await _twoPlaces();
      final a = st.config.places.first;
      expect(st.whereAmI.place, isNull);
      st.remote.router.markRoute('a1', LiveRoute.lan);
      expect(st.currentPlace?.id, a.id);
      expect(st.whereAmI.reason, LocateReason.devices);
      expect(a.lanNets, contains('192.168.8'), reason: 'learned from the device that answered');
      // A device of the other place answering "directly" from another subnet teaches nothing.
      st.remote.router.markRoute('b1', LiveRoute.lan);
      expect(st.config.places.last.lanNets, isEmpty);
      // Later, with no device answered yet, the learned subnet alone still finds the place.
      st.remote.router.reset();
      expect(st.currentPlace?.id, a.id);
      expect(st.whereAmI.reason, LocateReason.subnet);
    });

    test('bridge location: elsewhere when the paired bridge is on another network, here when same', () async {
      final st = await _twoPlaces();
      final a = st.config.places.first;
      final b = st.config.places.last;
      expect(st.bridgeWhere(a), BridgeWhere.none);
      expect(st.bridgeWhere(b), BridgeWhere.elsewhere);
      st.remote.router.sameNetwork = true;
      expect(st.bridgeWhere(b), BridgeWhere.here);
    });

    test('bridge location without pairing follows where I am', () async {
      final st = await _twoPlaces(paired: false);
      final b = st.config.places.last;
      st.remote.router.markRoute('a1', LiveRoute.lan);
      expect(st.bridgeWhere(b), BridgeWhere.elsewhere, reason: 'I am at place A, the bridge belongs to B');
      NetHealth.instance.locals = null;
      st.remote.router.reset();
      expect(st.whereAmI.reason, LocateReason.checking);
      expect(st.bridgeWhere(b), BridgeWhere.unknown);
    });

    test('routing: this LAN\'s devices go direct first although the paired bridge is elsewhere', () async {
      final st = await _twoPlaces();
      final client = st.remote.router.client! as _Client;
      final router = st.remote.router;
      expect(router.awayFromBridge, isTrue);
      var localCalls = 0;
      final v = await router.run(() async {
        localCalls++;
        return 'local';
      }, (c) => c.call('read').then((x) => '$x'), key: 'a1');
      expect(v, 'local');
      expect(localCalls, 1);
      expect(client.calls, 0, reason: 'not sent through the other place\'s bridge');
      expect(router.lastRoute('a1'), LiveRoute.lan);
      // A device behind the remote bridge still goes through the bridge first.
      final w = await router.run(() async => 'local', (c) => c.call('read').then((x) => '$x'), key: 'b1', bridgeHome: 'home-b');
      expect(w, 'remote');
      expect(router.lastRoute('b1'), LiveRoute.bridge);
    });

    test('routing: a failure on every route is "no connection"', () async {
      final st = await _twoPlaces(paired: false);
      final router = st.remote.router;
      await expectLater(
        router.run<Object?>(() async => throw TimeoutException('x'), (c) async => null, key: 'a2'),
        throwsA(isA<TimeoutException>()),
      );
      expect(router.lastRoute('a2'), LiveRoute.none);
      router.forgetRoute('a2');
      expect(router.lastRoute('a2'), isNull);
    });

    test('move: connection and its cards go to the target place; bridge fallback follows it', () async {
      final st = await _twoPlaces();
      final a = st.config.places.first;
      final b = st.config.places.last;
      st.remote.router.markRoute('a1', LiveRoute.lan);
      final n = await st.moveConnectionsToPlace({'a1'}, b);
      expect(n, 1);
      final roomOf = {for (final d in st.config.dashboards) for (final t in d.tiles) t.id: d.placeId};
      expect(roomOf['ta1'], b.id);
      expect(roomOf['ta2'], a.id);
      expect(st.connection('a1')!.settings['bridgeHome'], 'home-b');
      expect(st.remote.router.lastRoute('a1'), isNull, reason: 'route forgotten after a move');
      expect(st.config.deleted.keys, isNot(contains('t:ta1')), reason: 'moved, not deleted');
      expect(st.config.moved['t:ta1'], startsWith(st.config.dashboards.firstWhere((d) => d.placeId == b.id).id));
      // Back to the place without a bridge: no bridge fallback left.
      await st.moveConnectionsToPlace({'a1'}, a);
      expect(st.connection('a1')!.settings.containsKey('bridgeHome'), isFalse);
      expect(st.connection('a1')!.settings.containsKey('viaBridge'), isFalse);
    });

    test('multi-move moves several devices at once', () async {
      final st = await _twoPlaces();
      final b = st.config.places.last;
      final n = await st.moveConnectionsToPlace({'a1', 'a2'}, b);
      expect(n, 2);
      expect(st.connectionsInPlace(b.id).map((c) => c.id).toSet(), {'a1', 'a2', 'b1'});
      expect(st.connectionsInPlace(st.config.places.first.id), isEmpty);
    });

    test('sync: a stale copy in the old place does not come back after a move', () async {
      final st = await _twoPlaces();
      final a = st.config.places.first;
      final b = st.config.places.last;
      final stale = jsonDecode(jsonEncode(st.syncConfig())) as Map<String, dynamic>;
      await st.moveConnectionsToPlace({'a1'}, b);
      // Another device still has ta1 in A's room (and now also gets the move mark + B copy).
      final fresh = jsonDecode(jsonEncode(st.syncConfig())) as Map<String, dynamic>;
      final merged = Map<String, dynamic>.of(fresh);
      final staleRoomA = (stale['dashboards'] as List).cast<Map<String, dynamic>>().firstWhere((d) => d['placeId'] == a.id);
      merged['dashboards'] = [
        for (final d in (fresh['dashboards'] as List).cast<Map<String, dynamic>>())
          if (d['id'] == staleRoomA['id']) staleRoomA else d,
      ];
      await st.applySynced(merged, null);
      final where = [
        for (final d in st.config.dashboards)
          for (final t in d.tiles)
            if (t.id == 'ta1') d.placeId,
      ];
      expect(where, [b.id]);
      // Even a device that missed the B copy relocates the card by the mark.
      final onlyOld = Map<String, dynamic>.of(fresh)
        ..['dashboards'] = [
          for (final d in (stale['dashboards'] as List).cast<Map<String, dynamic>>()) d,
        ];
      await st.applySynced(onlyOld, null);
      final again = [
        for (final d in st.config.dashboards)
          for (final t in d.tiles)
            if (t.id == 'ta1') d.placeId,
      ];
      expect(again, [b.id]);
    });
  });

  group('UI', () {
    void size(WidgetTester t, [Size s = const Size(1280, 900)]) {
      t.view.physicalSize = s;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    testWidgets('sidebar: "Olet nyt" line, bridge location per place, route counts', (tester) async {
      size(tester);
      final st = await _twoPlaces();
      await st.setOnboardingDone(true);
      st.remote.router.markRoute('a1', LiveRoute.lan);
      st.remote.router.markRoute('b1', LiveRoute.bridge, bridgeHome: 'home-b');
      await tester.pumpWidget(MolaplanApp(state: st));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('where-am-i-text'))).data,
        'Olet nyt: Paikka A (lähiverkko)',
      );
      final b = st.config.places.last;
      expect(
        tester.widget<Text>(find.byKey(ValueKey('place-bridge-${b.id}'))).data,
        'Kotisilta Silta – toisessa paikassa',
      );
      final a = st.config.places.first;
      expect(tester.widget<Text>(find.byKey(ValueKey('place-bridge-${a.id}'))).data, 'Olet täällä');
      final summary = tester.widget<Text>(find.byKey(const ValueKey('summary-places'))).data!;
      expect(summary, contains('kotisillan kautta'));
      expect(summary, contains('lähiverkossa'));
    });

    testWidgets('place status page groups devices by live route', (tester) async {
      size(tester);
      final st = await _twoPlaces();
      st.remote.router.markRoute('b1', LiveRoute.bridge, bridgeHome: 'home-b');
      final b = st.config.places.last;
      await tester.pumpWidget(
        AppScope(state: st, child: MaterialApp(theme: molaplanTheme(), home: PlaceStatusPage(placeId: b.id))),
      );
      await tester.pump();
      expect(find.byKey(ValueKey('place-group-${b.id}-bridge')), findsOneWidget);
      expect(find.text('Kotisillan Silta kautta (etänä)'), findsOneWidget);
      expect(find.text('Kotisilta Silta – toisessa paikassa'), findsOneWidget);
      expect(find.text('Et ole minkään paikan lähiverkossa'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('place-advanced-${b.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('place-remember-net-${b.id}')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('place-remember-net-${b.id}')));
      await tester.pumpAndSettle();
      expect(b.lanNets, ['192.168.8']);
    });

    testWidgets('Yhteydet: grouped per place and route; select two and move them', (tester) async {
      size(tester);
      final st = await _twoPlaces();
      st.remote.router.markRoute('a1', LiveRoute.lan);
      final a = st.config.places.first;
      final b = st.config.places.last;
      await tester.pumpWidget(
        AppScope(state: st, child: MaterialApp(theme: molaplanTheme(), home: const ConnectionsPage())),
      );
      await tester.pump();
      expect(find.byKey(ValueKey('connections-place-${a.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('connections-group-${a.id}-lan')), findsOneWidget);
      expect(find.byKey(ValueKey('connections-group-${a.id}-none')), findsOneWidget);
      expect(find.byKey(ValueKey('connections-place-${b.id}')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('connections-select')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('connection-select-a1')));
      await tester.tap(find.byKey(const ValueKey('connection-select-a2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('connections-move-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('move-place-${b.id}')));
      await tester.pumpAndSettle();
      expect(st.connectionsInPlace(b.id).map((c) => c.id).toSet(), {'a1', 'a2', 'b1'});
    });

    testWidgets('tile menu offers "Siirrä toiseen paikkaan…"', (tester) async {
      size(tester, const Size(800, 600));
      final st = await _twoPlaces();
      final room = st.config.dashboards.firstWhere((d) => d.placeId == st.config.places.first.id);
      final t = room.tiles.first;
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: MaterialApp(
            theme: molaplanTheme(),
            home: Scaffold(
              body: SizedBox(width: 280, height: 220, child: TileWidget(tile: t, dashboard: room, control: true)),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('tile-menu-${t.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('tile-menu-move-place-${t.id}')), findsOneWidget);
      expect(find.text('Siirrä toiseen paikkaan…'), findsOneWidget);
    });
  });
}
