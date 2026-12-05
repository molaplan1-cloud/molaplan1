// MPL-34 / t373u: the tile badge and lists show the live route of the last successful
// call (LAN / home bridge / cloud), not a configured fallback bridgeHome.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/devices/provider.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/remote/e2e.dart';
import 'package:molaplan/remote/remote_client.dart';
import 'package:molaplan/remote/router.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/stores.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/connections_page.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_route_badge.dart';
import 'package:molaplan/ui/tile_widget.dart';

class _Client extends RemoteClient {
  _Client({String home = 'home-1', this.name = 'Koti', required this.handler})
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
  final String name;
  final FutureOr<Object?> Function(String op) handler;

  @override
  Future<Object?> call(
    String op, {
    Map<String, dynamic>? conn,
    Map<String, dynamic>? spec,
    Object? value,
    Duration? timeout,
  }) async => handler(op);
}

class _Drv extends Driver {
  _Drv(String id) : super(ConnectionConfig(id: id, name: 'd', type: 'http'));
  @override
  Future<Object?> read(Map<String, dynamic> spec) async => 3.5;
  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) async =>
      null;
  @override
  Future<String> test() async => 'ok';
}

Future<AppState> _state() async {
  final st = AppState(
    configStore: MemoryConfigStore(),
    secretStore: MemorySecretStore(),
  );
  await st.load();
  return st;
}

void _size(WidgetTester t) {
  t.view.physicalSize = const Size(800, 600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Tooltip _tip(WidgetTester tester, Key key) => tester.widget<Tooltip>(
  find.descendant(of: find.byKey(key), matching: find.byType(Tooltip)),
);

void main() {
  test('connectionHasLanTarget recognises home-network addresses only', () {
    expect(
      connectionHasLanTarget(
        ConnectionConfig(
          name: 'MHI',
          type: 'heatpump',
          settings: {'address': '192.168.50.39'},
        ),
      ),
      isTrue,
    );
    expect(
      connectionHasLanTarget(
        ConnectionConfig(
          name: 'Cam',
          type: 'camera',
          settings: {'rtspUrl': 'rtsp://10.0.0.8/stream'},
        ),
      ),
      isTrue,
    );
    expect(
      connectionHasLanTarget(
        ConnectionConfig(
          name: 'Host',
          type: 'http',
          settings: {'baseUrl': 'http://pump.local'},
        ),
      ),
      isTrue,
    );
    expect(
      connectionHasLanTarget(
        ConnectionConfig(
          name: 'Cloud',
          type: 'price',
          settings: {'url': 'https://api.example.com'},
        ),
      ),
      isFalse,
    );
    expect(
      connectionHasLanTarget(
        ConnectionConfig(
          name: 'BLE',
          type: 'http',
          settings: {'viaBridge': true, 'serial': '1'},
        ),
      ),
      isFalse,
    );
  });

  test('wrap: a LAN device saved with viaBridge stays local-first; no-LAN viaBridge is bridge-only', () {
    final router = RemoteRouter()..client = _Client(handler: (_) async => null);
    final lan = ConnectionConfig(
      name: 'MHI',
      type: 'heatpump',
      settings: {'address': '192.168.50.39', 'viaBridge': true},
    );
    expect(router.wrap(lan), isA<RoutedDriver>());
    expect(router.wrap(lan), isNot(isA<BridgeOnlyDriver>()));

    final withHome = ConnectionConfig(
      name: 'MHI',
      type: 'heatpump',
      settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
    );
    expect(router.wrap(withHome), isA<RoutedDriver>());
    expect((router.wrap(withHome) as RoutedDriver).bridgeHome, 'home-1');

    final ble = ConnectionConfig(
      name: 'BLE',
      type: 'http',
      settings: {'viaBridge': true, 'serial': '1'},
    );
    expect(router.wrap(ble), isA<BridgeOnlyDriver>());
  });

  test('run: a local success is LiveRoute.lan even when a fallback bridge is configured', () async {
    final router = RemoteRouter();
    final v = await router.run(
      () async => 'ok',
      (c) async => 'remote',
      key: 'c1',
      bridgeHome: 'home-1',
    );
    expect(v, 'ok');
    expect(router.lastRoute('c1'), LiveRoute.lan);
    expect(router.lastRouteBridgeHome('c1'), isNull);
  });

  test('run: a remote fallback is LiveRoute.bridge with the home id', () async {
    final router = RemoteRouter(localTimeout: const Duration(milliseconds: 20))
      ..client = _Client(handler: (_) async => 'remote');
    final v = await router.run(
      () async => throw TimeoutException('lan'),
      (c) async => 'remote',
      key: 'c1',
      bridgeHome: 'home-1',
    );
    expect(v, 'remote');
    expect(router.lastRoute('c1'), LiveRoute.bridge);
    expect(router.lastRouteBridgeHome('c1'), 'home-1');
  });

  testWidgets(
    'tile badge: configured bridgeHome alone does not show the bridge icon',
    (tester) async {
      _size(tester);
      final st = await _state();
      const id = 'c1';
      st.config.connections.add(
        ConnectionConfig(
          id: id,
          name: 'Mitsubishi',
          type: 'heatpump',
          settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
        ),
      );
      st.debugSetDriver(id, _Drv(id));
      final t = TileConfig(
        id: 'temp',
        type: TileType.value,
        title: 'Lämpötila',
        unit: '°C',
        connectionId: id,
        read: {'path': 't'},
        w2: 4,
        h2: 4,
      );
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: MaterialApp(
            theme: molaplanTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 280,
                height: 220,
                child: TileWidget(tile: t, control: true),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('tile-route-temp')), findsNothing);
      expect(find.byIcon(Icons.router_outlined), findsNothing);
    },
  );

  testWidgets('tile badge: live LAN, bridge and cloud states and tooltips', (
    tester,
  ) async {
    _size(tester);
    final st = await _state();
    st.account.vaultBridges['home-1'] = {'home': 'home-1', 'name': 'Koti'};
    const lanId = 'lan';
    const brId = 'br';
    const cloudId = 'cloud';
    st.config.connections.addAll([
      ConnectionConfig(
        id: lanId,
        name: 'MHI',
        type: 'heatpump',
        settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
      ),
      ConnectionConfig(
        id: brId,
        name: 'MHI away',
        type: 'heatpump',
        settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
      ),
      ConnectionConfig(id: cloudId, name: 'Hinta', type: 'price'),
    ]);
    st.debugSetDriver(lanId, _Drv(lanId));
    st.debugSetDriver(brId, _Drv(brId));
    st.debugSetDriver(cloudId, _Drv(cloudId));
    st.remote.router.markRoute(lanId, LiveRoute.lan);
    st.remote.router.markRoute(brId, LiveRoute.bridge, bridgeHome: 'home-1');

    TileConfig tile(String id, String conn) => TileConfig(
      id: id,
      type: TileType.value,
      title: id,
      unit: '°C',
      connectionId: conn,
      read: {'path': 't'},
      w2: 4,
      h2: 4,
    );

    await tester.pumpWidget(
      AppScope(
        state: st,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 240,
                  height: 200,
                  child: TileWidget(tile: tile('t-lan', lanId), control: true),
                ),
                SizedBox(
                  width: 240,
                  height: 200,
                  child: TileWidget(tile: tile('t-br', brId), control: true),
                ),
                SizedBox(
                  width: 240,
                  height: 200,
                  child: TileWidget(
                    tile: tile('t-cloud', cloudId),
                    control: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      _tip(tester, const ValueKey('tile-route-t-lan')).message,
      'Suora yhteys (lähiverkko)',
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tile-route-t-lan')),
        matching: find.byIcon(Icons.lan_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tile-route-t-lan')),
        matching: find.byIcon(Icons.router_outlined),
      ),
      findsNothing,
    );

    expect(
      _tip(tester, const ValueKey('tile-route-t-br')).message,
      'Kotisillan Koti kautta',
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tile-route-t-br')),
        matching: find.byIcon(Icons.router_outlined),
      ),
      findsOneWidget,
    );
    expect(find.text('Kotisilta'), findsOneWidget);

    expect(_tip(tester, const ValueKey('tile-route-t-cloud')).message, 'Pilvi');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tile-route-t-cloud')),
        matching: find.byIcon(Icons.cloud_outlined),
      ),
      findsOneWidget,
    );

    await tester.longPress(find.byKey(const ValueKey('tile-route-t-lan')));
    await tester.pumpAndSettle();
    expect(find.text('Suora yhteys (lähiverkko)'), findsWidgets);
  });

  testWidgets('tile details sheet states the live route in words', (
    tester,
  ) async {
    _size(tester);
    final st = await _state();
    const id = 'c1';
    st.config.connections.add(
      ConnectionConfig(
        id: id,
        name: 'Mitsubishi',
        type: 'heatpump',
        settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
      ),
    );
    st.debugSetDriver(id, _Drv(id));
    st.remote.router.markRoute(id, LiveRoute.lan);
    final t = TileConfig(
      id: 'temp',
      type: TileType.value,
      title: 'Lämpötila',
      unit: '°C',
      connectionId: id,
      read: {'path': 't'},
      w2: 4,
      h2: 4,
    );
    await tester.pumpWidget(
      AppScope(
        state: st,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 280,
              height: 220,
              child: TileWidget(tile: t, control: true),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.longPress(find.text('Lämpötila'));
    await tester.pumpAndSettle();
    expect(find.text('Suora yhteys (lähiverkko)'), findsWidgets);
  });

  testWidgets(
    'connections page shows the live route, not a configured fallback',
    (tester) async {
      _size(tester);
      final st = await _state();
      st.account.vaultBridges['home-1'] = {'home': 'home-1', 'name': 'Koti'};
      st.config.connections.add(
        ConnectionConfig(
          id: 'c1',
          name: 'Mitsubishi',
          type: 'heatpump',
          settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
        ),
      );
      st.remote.router.markRoute('c1', LiveRoute.lan);
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: const MaterialApp(home: ConnectionsPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('connection-route-c1')), findsOneWidget);
      expect(find.textContaining('Suora yhteys (lähiverkko)'), findsOneWidget);
      expect(find.textContaining('Kotisillan'), findsNothing);
    },
  );

  testWidgets(
    'place summary does not say devices are through the bridge just because they have a fallback',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await _state();
      await st.setOnboardingDone(true);
      final p = st.config.places.first;
      p.name = 'Varasto';
      p.bridgeHome = 'home-1';
      st.account.vaultBridges['home-1'] = {'home': 'home-1', 'name': 'Vrasto'};
      st.config.connections.add(
        ConnectionConfig(
          id: 'c1',
          name: 'Mitsubishi',
          type: 'heatpump',
          settings: {'address': '192.168.50.39', 'bridgeHome': 'home-1'},
        ),
      );
      st.config.dashboards.first.tiles.add(
        TileConfig(
          id: 'temp',
          type: TileType.value,
          title: 'Lämpötila',
          unit: '°C',
          connectionId: 'c1',
          read: {'path': 't'},
        ),
      );
      await st.save();
      await tester.pumpWidget(MolaplanApp(state: st));
      await tester.pumpAndSettle();
      final places = tester
          .widget<Text>(find.byKey(const ValueKey('summary-places')))
          .data!;
      expect(places, contains('Varasto:'));
      expect(places, contains('kotisilta Vrasto'));
      expect(places, isNot(contains('sillan kautta')));
      expect(places, isNot(contains('Kotisillan kautta')));
      expect(places, isNot(contains('through the bridge')));
    },
  );
}
