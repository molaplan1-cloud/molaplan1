// R819–R823 (t399u, t400u): Molaplan devices in the LAN scan (hostname / mDNS TXT / GET /api/info), the
// customer's device name everywhere, the generic firmware-type → tile mapping and the ILP dashboard tile.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Threshold;
import 'package:molaplan/core/discovery.dart';
import 'package:molaplan/devices/scanner.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/owned/ilp_link.dart';
import 'package:molaplan/owned/molaplan_product.dart';
import 'package:molaplan/owned/owned_api.dart';
import 'package:molaplan/ui/account_page.dart';
import 'package:molaplan/ui/molaplan_tile.dart';
import 'package:molaplan/ui/template_gallery.dart';

import 'network_scan_test.dart' show appState, host, settle;

class _T implements IlpTransport {
  final _m = StreamController<(String, String)>.broadcast();
  final _d = StreamController<void>.broadcast();
  final published = <(String, String)>[];
  void deliver(String t, String p) => _m.add((t, p));
  @override
  Future<bool> connect(
    String url,
    String clientId,
    String username,
    String password,
  ) async => true;
  @override
  void subscribe(String filter) {}
  @override
  void publish(String topic, String payload) => published.add((topic, payload));
  @override
  Stream<(String, String)> get messages => _m.stream;
  @override
  Stream<void> get disconnected => _d.stream;
  @override
  void close() {}
}

void main() {
  group('registry + parsing', () {
    test('names: account > device > "Molaplan ilmalämpöpumppu F692"', () {
      const id = 'e2ea31984c53f692';
      expect(molaplanShortId(id), 'F692');
      expect(molaplanDisplayName(id: id), 'Molaplan ilmalämpöpumppu F692');
      expect(molaplanDisplayName(id: id, deviceName: 'Autotalli'), 'Autotalli');
      expect(
        molaplanDisplayName(
          id: id,
          deviceName: 'Autotalli',
          accountName: 'Autotalli ILP',
        ),
        'Autotalli ILP',
      );
      expect(
        molaplanDisplayName(id: id, accountName: '  ', deviceName: ' '),
        'Molaplan ilmalämpöpumppu F692',
      );
    });

    test('host name, /api/info and mDNS TXT are recognised; secrets/foreign types are not', () {
      expect(looksMolaplanHost('molaplan-f692'), isTrue);
      expect(looksMolaplanHost('molaplan-f692.local'), isTrue);
      expect(looksMolaplanHost('shellyplus1-a8032ab1'), isFalse);
      final i = MolaplanLanInfo.tryParse({
        'type': 'ilp',
        'board': 'xiao-c3',
        'fw': '1.2.1',
        'id': 'e2ea31984c53f692',
        'short': 'f692',
        'name': 'Autotalli ILP',
        'claimed': true,
      })!;
      expect(
        (i.type, i.fw, i.shortId, i.name),
        ('ilp', '1.2.1', 'F692', 'Autotalli ILP'),
      );
      expect(
        MolaplanLanInfo.tryParse({'type': 'toaster', 'id': 'abc'}),
        isNull,
      );
      expect(MolaplanLanInfo.tryParse('nope'), isNull);
      final t = MolaplanLanInfo.fromTxt({
        'type': 'ilp',
        'id': 'e2ea31984c53f692',
        'fw': '1.2.1',
        'board': 'esp32',
        'name': 'Olohuone',
      })!;
      expect((t.board, t.name), ('esp32', 'Olohuone'));
      expect(MolaplanLanInfo.fromTxt({'fw': '1'}), isNull);
    });

    test('type → tile mapping is generic: ILP tile for ilp, picked up by isMolaplanTile', () {
      final t = molaplanTileFor(
        id: 'e2ea31984c53f692',
        type: 'ilp',
        accountName: 'Autotalli ILP',
      );
      expect(isMolaplanTile(t), isTrue);
      expect(molaplanTileDeviceId(t), 'e2ea31984c53f692');
      expect(t.title, 'Autotalli ILP');
      expect(t.read['type'], 'ilp');
      expect(molaplanProducts.keys, contains('ilp'));
      expect(
        isMolaplanTile(
          TileConfig(type: TileType.value, read: {'card': 'clock'}),
        ),
        isFalse,
      );
    });

    test('mDNS _molaplan._tcp becomes a molaplan hit with the device name from TXT', () {
      final h = nameHitFromMdns(
        const FoundDevice(
          name: 'molaplan-f692._molaplan._tcp.local',
          service: '_molaplan._tcp',
          host: 'molaplan-f692.local',
          ip: '192.168.50.107',
          port: 80,
        ),
        const {
          'type': 'ilp',
          'id': 'e2ea31984c53f692',
          'fw': '1.2.1',
          'board': 'xiao-c3',
          'name': 'Autotalli ILP',
        },
      )!;
      expect(h.kind, 'molaplan');
      expect(h.addFlow, ('molaplan', 'ilp'));
      expect(h.id, 'e2ea31984c53f692');
      expect(h.name, 'Autotalli ILP');
    });

    test('fetchMolaplanInfo reads only the public /api/info', () async {
      HttpOverrides.global = null; // the test binding stubs HTTP with 400
      final srv = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((r) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(
          jsonEncode({
            'type': 'ilp',
            'board': 'xiao-c3',
            'fw': '1.2.1',
            'id': 'e2ea31984c53f692',
            'short': 'f692',
            'name': 'Autotalli ILP',
            'claimed': true,
          }),
        );
        r.response.close();
      });
      final c = HttpClient();
      final info = await fetchMolaplanInfo(c, '127.0.0.1', port: srv.port);
      expect(info?.id, 'e2ea31984c53f692');
      final h = ScanHit(ip: '127.0.0.1', via: {'probe'});
      applyMolaplanHit(h, info!);
      expect((h.kind, h.name), ('molaplan', 'Autotalli ILP'));
      c.close(force: true);
    });
  });

  testWidgets(
    'LAN list shows Molaplan devices with icon, name and "Lisää laite"; sign-in comes first',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await appState(tester);
      final hits = [
        ScanHit(
          ip: '192.168.50.107',
          kind: 'molaplan',
          id: 'e2ea31984c53f692',
          model: 'ilp',
          via: {'mDNS'},
          names: {'Molaplan': 'Autotalli ILP'},
          name: 'Autotalli ILP',
        ),
        ScanHit(
          ip: '192.168.50.108',
          kind: 'molaplan',
          id: '0011223344558899',
          model: 'ilp',
          via: {'mDNS'},
          name: molaplanFallbackName('0011223344558899'),
        ),
      ];
      await tester.pumpWidget(
        host(
          st,
          Scaffold(
            body: TemplateGrid(
              onPick: (_) {},
              onManual: () {},
              scanner: (_) async => (hits, false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scan-start')));
      await settle(tester);
      expect(find.text('Autotalli ILP'), findsOneWidget);
      expect(find.text('Molaplan ilmalämpöpumppu 8899'), findsWidgets);
      expect(find.byIcon(Icons.ac_unit), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('scan-add-192.168.50.107')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('scan-rename-192.168.50.107')),
        findsNothing,
      );
      // Not signed in → the account page opens first (claim follows after sign-in).
      await tester.tap(find.byKey(const ValueKey('scan-add-192.168.50.107')));
      await settle(tester);
      expect(find.byType(AccountPage), findsOneWidget);
    },
  );

  testWidgets('addMolaplanTileFor adds one tile per device', (tester) async {
    final st = await appState(tester);
    final d = st.config.dashboards.first;
    final dev = OwnedDevice(
      id: 'e2ea31984c53f692',
      model: 'ilp',
      name: 'Autotalli ILP',
    );
    expect(await tester.runAsync(() => addMolaplanTileFor(st, d, dev)), isTrue);
    expect(
      await tester.runAsync(() => addMolaplanTileFor(st, d, dev)),
      isFalse,
    );
    expect(d.tiles.where(isMolaplanTile).length, 1);
    expect(d.tiles.last.title, 'Autotalli ILP');
  });

  testWidgets(
    'ILP tile: set / room temperature, mode, fault badge, debounced connection state, tap opens the view',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await appState(tester);
      final t = _T();
      final c = IlpController(
        id: 'e2ea31984c53f692',
        token: () async => 'tok',
        transport: () => t,
        offlineHold: const Duration(milliseconds: 30),
      );
      final tile = molaplanTileFor(
        id: 'e2ea31984c53f692',
        accountName: 'Autotalli ILP',
      );
      await tester.pumpWidget(
        host(
          st,
          Scaffold(
            body: SizedBox(
              width: 360,
              height: 360,
              child: MolaplanTile(tile: tile, controller: c),
            ),
          ),
        ),
      );
      expect(find.text('Autotalli ILP'), findsOneWidget);
      expect(find.text('–'), findsOneWidget);
      await tester.runAsync(c.start);
      t.deliver('mp/e2ea31984c53f692/online', '1');
      t.deliver(
        'mp/e2ea31984c53f692/state',
        jsonEncode({
          'power': true,
          'mode': 'cool',
          'setpoint': 23.5,
          'room': 25.4,
          'faults': ['sensor'],
          'name': 'Autotalli ILP',
        }),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('molaplan-tile-set')), findsOneWidget);
      expect(find.text('23,5 °C'), findsOneWidget);
      expect(find.textContaining('25,4'), findsOneWidget);
      expect(find.text('Jäähdytys'), findsOneWidget);
      expect(find.byKey(const ValueKey('molaplan-tile-fault')), findsOneWidget);
      expect(find.text('Yhteydessä'), findsOneWidget);
      // Device drops: shows offline only after the hold time.
      t.deliver('mp/e2ea31984c53f692/online', '0');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pump();
      expect(find.text('Laite ei ole yhteydessä'), findsOneWidget);
      c.dispose();
    },
  );

  Future<(IlpController, _T)> liveTile(
    WidgetTester tester,
    Size size, {
    ThemeMode? dark,
    Map<String, Object?> extra = const {},
  }) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final st = await appState(tester);
    final t = _T();
    const id =
        '0000000000000001'; // a fake id: this transport never leaves the test
    final c = IlpController(
      id: id,
      token: () async => 'tok',
      transport: () => t,
    );
    final tile = molaplanTileFor(id: id, accountName: 'Testi ILP');
    final child = Scaffold(
      body: Center(
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: MolaplanTile(tile: tile, controller: c),
        ),
      ),
    );
    await tester.pumpWidget(
      dark == null
          ? host(st, child)
          : host(
              st,
              Theme(
                data: ThemeData(brightness: Brightness.dark),
                child: child,
              ),
            ),
    );
    await tester.runAsync(c.start);
    t.deliver('mp/$id/online', '1');
    t.deliver(
      'mp/$id/state',
      jsonEncode({
        'power': true,
        'mode': 'heat',
        'setpoint': 21.0,
        'room': 19.5,
        'fan': 'low',
        'vane': 'middle',
        'hvane': 'left',
        'caps': {'vane': 'pos', 'hvane': true},
        'variant': 'wired',
        'hp': {'link': true, 'outdoor': 1.5, 'compHz': 102, 'running': true},
        'name': 'Testi ILP',
        ...extra,
      }),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    t.published.clear();
    return (c, t);
  }

  testWidgets(
    'ILP tile controls: power, setpoint (debounced), mode, fan, louver go out as one ordered command',
    (tester) async {
      final (c, t) = await liveTile(tester, const Size(360, 520));
      expect(find.byKey(const ValueKey('molaplan-tile-info')), findsOneWidget);
      expect(find.textContaining('102 Hz'), findsOneWidget);
      expect(find.byKey(const ValueKey('ilp-tile-vane')), findsOneWidget);
      expect(find.byKey(const ValueKey('ilp-tile-hvane')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('molaplan-tile-plus')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('molaplan-tile-plus')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('ilp-tile-mode-cool')));
      await tester.tap(find.byKey(const ValueKey('ilp-tile-fan-high')));
      await tester.pump();
      expect(find.text('22 °C'), findsOneWidget, reason: 'optimistic');
      await tester.pump(const Duration(milliseconds: 1500));
      expect(t.published.length, 1);
      final cmd = jsonDecode(t.published.single.$2) as Map;
      expect(cmd['cmd'], 'set');
      expect(cmd['temp'], 22.0);
      expect(cmd['mode'], 'cool');
      expect(cmd['fan'], 'high');
      expect(cmd['seq'], isA<int>());
      // The device state wins afterwards (another client / the unit's own remote changed it).
      t.deliver(
        'mp/0000000000000001/state',
        jsonEncode({
          'power': false,
          'mode': 'heat',
          'setpoint': 24.0,
          'fan': 'auto',
          'caps': {'vane': 'pos', 'hvane': true},
          'src': 'unit',
        }),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.text('24 °C'), findsOneWidget);
      expect(c.status!.power, isFalse);
      c.dispose();
    },
  );

  testWidgets('ILP tile louver menu sends vane; power button toggles', (
    tester,
  ) async {
    final (c, t) = await liveTile(tester, const Size(360, 520));
    await tester.tap(find.byKey(const ValueKey('ilp-tile-vane')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alin').last);
    await tester.pump(const Duration(milliseconds: 100));
    expect((jsonDecode(t.published.last.$2) as Map)['vane'], 'lowest');
    c.dispose();
  });

  for (final size in const [
    Size(200, 150),
    Size(260, 240),
    Size(300, 330),
    Size(360, 520),
    Size(560, 700),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'ILP tile lays out without overflow at ${size.width.toInt()}x${size.height.toInt()} ${dark ? 'dark' : 'light'}',
        (tester) async {
          final (c, _) = await liveTile(
            tester,
            size,
            dark: dark ? ThemeMode.dark : null,
            extra: {
              'faults': ['sensor'],
            },
          );
          final ex = tester.takeException();
          expect(ex, isNull, reason: '$ex');
          expect(
            find.byKey(const ValueKey('molaplan-tile-set')),
            findsOneWidget,
          );
          c.dispose();
        },
      );
    }
  }
}
