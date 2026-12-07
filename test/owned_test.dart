// MPL-41: bought Molaplan devices – claim codes, claim / release calls, ILP status, the controller's
// traffic rules and the dedicated heat pump view.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' hide Threshold;
import 'package:molaplan/account/supabase_api.dart';
import 'package:molaplan/owned/ilp_link.dart';
import 'package:molaplan/owned/ilp_model.dart';
import 'package:molaplan/owned/owned_api.dart';
import 'package:molaplan/owned/wifi_setup.dart';
import 'package:molaplan/sharing/tile_links.dart';
import 'package:molaplan/ui/owned_pages.dart';

import 'camera_wizard_test.dart' show appState, host;

Session _session() => Session(
  access: 'tok',
  refresh: 'r',
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
  userId: 'u1',
  email: 'a@b.c',
);

class FakeTransport implements IlpTransport {
  bool ok = true;
  bool hang = false;
  String? user, pass, url, clientId;
  final subs = <String>[];
  final published = <(String, String)>[];
  final _msgs = StreamController<(String, String)>.broadcast();
  final _down = StreamController<void>.broadcast();
  @override
  Stream<(String, String)> get messages => _msgs.stream;
  @override
  Stream<void> get disconnected => _down.stream;
  void deliver(String t, String p) => _msgs.add((t, p));
  @override
  Future<bool> connect(
    String url,
    String clientId,
    String username,
    String password,
  ) async {
    this.url = url;
    this.clientId = clientId;
    user = username;
    pass = password;
    if (hang) return Completer<bool>().future;
    return ok;
  }

  @override
  void subscribe(String filter) => subs.add(filter);
  @override
  void publish(String topic, String payload) => published.add((topic, payload));
  @override
  void close() {}
}

const id = '0123456789abcdef';

void main() {
  group('claim code', () {
    test('typed, spaced, lower case and links', () {
      expect(parseClaimCode('abcd-efgh-23'), 'ABCDEFGH23');
      expect(parseClaimCode(' ABCD EFGH 23 '), 'ABCDEFGH23');
      expect(
        parseClaimCode('https://molaplan.com/app/?claim=ABCD-EFGH-23'),
        'ABCDEFGH23',
      );
      expect(parseClaimCode('molaplan://claim/ABCDEFGH23'), 'ABCDEFGH23');
      expect(prettyClaimCode('ABCDEFGH23'), 'ABCD-EFGH-23');
    });
    test('rejects wrong length and letters that are not used (0, 1, I, O)', () {
      expect(parseClaimCode('ABCDEFGH2'), isNull);
      expect(parseClaimCode('ABCDEFGH0O'), isNull);
      expect(parseClaimCode(''), isNull);
      expect(parseClaimCode('https://evil.example/?x=1'), isNull);
    });
    test('the label link opens the claim page (consumed once)', () {
      final l = WebLaunch.parse(
        Uri.parse('https://molaplan.com/app/?claim=ABCD-EFGH-23'),
      );
      expect(l, isA<ClaimLaunch>());
      expect((l as ClaimLaunch).code, 'ABCDEFGH23');
      expect(l.consumeOnce, isTrue);
      expect(
        WebLaunch.parse(Uri.parse('https://molaplan.com/app/?claim=bad')),
        isNull,
      );
    });
  });

  group('OwnedDeviceApi', () {
    late List<http.Request> calls;
    OwnedDeviceApi apiWith(
      Object? Function(http.Request) reply, {
      int status = 200,
    }) {
      calls = [];
      final client = MockClient((r) async {
        calls.add(r);
        return http.Response(
          jsonEncode(reply(r)),
          status,
          headers: {'content-type': 'application/json'},
        );
      });
      return OwnedDeviceApi(AccountApi(client: client), () async => _session());
    }

    test('claim sends the normalised code to mp_claim_device', () async {
      final a = apiWith(
        (_) => {'ok': true, 'id': id, 'model': 'ilp', 'name': 'Olohuone'},
      );
      final r = await a.claim('abcd efgh 23', name: ' Olohuone ');
      expect(r.ok, isTrue);
      expect(r.id, id);
      expect(calls.single.url.path, endsWith('/rpc/mp_claim_device'));
      expect(jsonDecode(calls.single.body), {
        'p_code': 'ABCDEFGH23',
        'p_name': 'Olohuone',
      });
      expect(
        calls.single.headers['Authorization'] ??
            calls.single.headers['authorization'],
        'Bearer tok',
      );
    });
    test('server answers map to problems', () async {
      for (final (e, p) in [
        ('bad_code', ClaimProblem.badCode),
        ('already_claimed', ClaimProblem.alreadyClaimed),
        ('rate_limited', ClaimProblem.rateLimited),
        ('not_signed_in', ClaimProblem.notSignedIn),
      ]) {
        final r = await apiWith((_) => {'ok': false, 'error': e})
            .claim('ABCDEFGH23');
        expect(r.problem, p);
        expect(claimProblemText(p).$1, isNotEmpty);
      }
    });
    test('a malformed code is refused without a call', () async {
      final a = apiWith((_) => {'ok': true});
      expect((await a.claim('123')).problem, ClaimProblem.badCode);
      expect(calls, isEmpty);
    });
    test('release returns the new one-time code', () async {
      final a = apiWith((_) => {'ok': true, 'code': 'ZZZZ2222YY'});
      expect(await a.release(id), 'ZZZZ2222YY');
      expect(jsonDecode(calls.single.body), {'p_id': id});
      final b = apiWith((_) => {'ok': false});
      expect(await b.release(id), isNull);
    });
    test('list reads only the public columns (never the hashes)', () async {
      final a = apiWith(
        (_) => [
          {
            'id': id,
            'model': 'ilp',
            'name': '',
            'notify_topic': 'mpn-x',
            'claimed_at': '2026-12-07T10:00:00Z',
          },
        ],
      );
      final l = await a.list();
      expect(l.single.displayName, 'Molaplan ilmalämpöpumppu CDEF');
      expect(l.single.notifyTopic, 'mpn-x');
      final sel = calls.single.url.queryParameters['select']!;
      expect(sel, isNot(contains('hash')));
      expect(sel, isNot(contains('secret')));
    });
  });

  test('IlpStatus parses the firmware JSON', () {
    final s = IlpStatus.fromJson({
      'power': true,
      'mode': 'cool',
      'setpoint': 23.5,
      'fan': 'low',
      'room': 24.1,
      'faults': ['sensor', 'frost'],
      'fw': '1.0.0',
      'brand': 'DAIKIN',
      'ts': 1796637600000,
    });
    expect(s.mode, 'cool');
    expect(s.setpoint, 23.5);
    expect(s.faults, ['sensor', 'frost']);
    expect(s.ts, isNotNull);
    expect(IlpStatus.fromJson({'mode': 'weird', 'ts': 12345}).mode, 'heat');
    expect(
      IlpStatus.fromJson({'ts': 12345}).ts,
      isNull,
      reason: 'uptime, not a clock time',
    );
    expect(ilpFaultText('frost').$1, contains('jäätymis'));
    final w = IlpStatus.fromJson({
      'variant': 'wired',
      'brand': 'mitsubishi_cn105',
      'vane': 'middle',
      'room': 21.5,
      'hp': {
        'link': true,
        'outdoor': -4.5,
        'compHz': 26,
        'running': true,
        'error': '0601',
      },
      'faults': ['hp_error'],
    });
    expect(w.wired, isTrue);
    expect(
      (w.hpLink, w.outdoor, w.compressorHz, w.running, w.hpError),
      (true, -4.5, 26.0, true, '0601'),
    );
    expect(IlpStatus.fromJson({'variant': 'usb'}).variant, 'ir');
    expect(IlpStatus.fromJson({}).hpLink, isNull);
    expect(ilpFaultText('hp_link').$1, contains('sisäyksikköön'));
    expect(
      ilpWiredBrands.map((b) => b.$1),
      containsAll([
        'mitsubishi_cn105',
        'panasonic_cnt',
        'mhi_spi',
        'midea',
        'gree',
        'daikin_s21',
        'toshiba',
      ]),
    );
  });

  group('IlpController', () {
    late FakeTransport t;
    IlpController make({String? token = 'tok'}) {
      t = FakeTransport();
      return IlpController(
        id: id,
        token: () async => token,
        transport: () => t,
        cooldown: const Duration(milliseconds: 300),
        debounce: const Duration(milliseconds: 100),
      );
    }

    test('logs in as user with the access token, subscribes only this device, asks status once', () async {
      final c = make();
      await c.start();
      expect(t.user, 'user');
      expect(t.pass, 'tok');
      expect(t.url, '$mqttBrokerBase$id');
      expect(t.subs, ['mp/$id/#']);
      expect(t.published, [('mp/$id/cmd', '{"cmd":"status"}')]);
      expect(c.state, IlpLinkState.connected);
      c.dispose();
    });

    test('state, online and last update', () async {
      final c = make();
      await c.start();
      t.deliver('mp/$id/online', '1');
      t.deliver(
        'mp/$id/state',
        jsonEncode({
          'power': true,
          'setpoint': 21,
          'faults': ['ir'],
          'ts': 1796637600000,
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.deviceOnline, isTrue);
      expect(c.status!.faults, ['ir']);
      expect(c.lastUpdate, DateTime.fromMillisecondsSinceEpoch(1796637600000));
      t.deliver('mp/$id/online', '0');
      await Future<void>.delayed(Duration.zero);
      expect(c.deviceOnline, isFalse);
      c.dispose();
    });

    test(
      'setpoint taps are debounced and merged; commands respect the cooldown',
      () async {
        final c = make();
        await c.start();
        t.published.clear();
        c.setSetpoint(21.5);
        c.setSetpoint(22);
        c.setSetpoint(22.5);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(t.published.length, 1);
        final first = jsonDecode(t.published.last.$2) as Map;
        expect(first['seq'], isA<int>());
        expect({...first}..remove('seq'), {'cmd': 'set', 'temp': 22.5});
        c.setMode('cool');
        c.setFan('high');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(t.published.length, 1, reason: 'still in the cooldown');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(t.published.length, 2);
        final second = jsonDecode(t.published.last.$2) as Map;
        expect(
          second['seq'] as int,
          greaterThan(first['seq'] as int),
          reason: 'commands are ordered',
        );
        expect({...second}..remove('seq'), {
          'cmd': 'set',
          'mode': 'cool',
          'fan': 'high',
        });
        c.dispose();
      },
    );

    test('louver: optimistic vane / hvane, ordered by seq, the device state is the truth (rollback), stale notice', () async {
      final c = make();
      await c.start();
      t.deliver('mp/$id/online', '1');
      t.deliver(
        'mp/$id/state',
        jsonEncode({
          'power': true,
          'setpoint': 21,
          'vane': 'high',
          'hvane': 'middle',
          'caps': {'vane': 'pos', 'hvane': true},
          'seq': 5,
          'src': 'unit',
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.status!.hvaneCap, isTrue);
      expect(c.status!.vane, 'high');
      expect(c.status!.src, 'unit');
      t.published.clear();
      c.setVane('lowest');
      c.setHVane('leftmax');
      expect(c.status!.vane, 'lowest');
      expect(c.status!.hvane, 'leftmax');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final cmd = jsonDecode(t.published.last.$2) as Map;
      expect(cmd['vane'], 'lowest');
      expect(cmd['hvane'], 'leftmax');
      expect(cmd['seq'] as int, greaterThan(5));
      // Another client was faster: the device refuses and re-publishes its real state.
      t.deliver('mp/$id/resp', '{"ok":false,"error":"stale"}');
      t.deliver(
        'mp/$id/state',
        jsonEncode({
          'power': true,
          'setpoint': 21,
          'vane': 'auto',
          'hvane': 'right',
          'seq': (cmd['seq'] as int) + 10,
          'src': 'app',
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.notice!.$1, contains('uudempi'));
      expect(c.status!.vane, 'auto');
      expect(c.status!.hvane, 'right');
      // The next command is ordered after what the device already applied, even with a slow clock.
      t.published.clear();
      c.setSwing(false);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(
        (jsonDecode(t.published.last.$2) as Map)['seq'] as int,
        greaterThan((cmd['seq'] as int) + 10),
      );
      c.dispose();
    });

    test(
      'device cooldown answer → resend later; rate limit / offline → notice',
      () async {
        final c = make();
        await c.start();
        c.setPower(true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final n = t.published.length;
        t.deliver('mp/$id/resp', '{"ok":false,"error":"rate_limited"}');
        await Future<void>.delayed(Duration.zero);
        expect(c.notice!.$1, contains('Liian monta'));
        t.deliver('mp/$id/resp', '{"ok":false,"error":"device_offline"}');
        await Future<void>.delayed(Duration.zero);
        expect(c.notice!.$1, contains('ei ole yhteydessä'));
        t.deliver('mp/$id/resp', '{"ok":true}');
        await Future<void>.delayed(Duration.zero);
        expect(c.notice, isNull);
        expect(t.published.length, n);
        c.dispose();
      },
    );

    test('without a session there is no connection attempt', () async {
      final c = make(token: null);
      await c.start();
      expect(c.state, IlpLinkState.notOwner);
      expect(t.user, isNull);
      c.dispose();
    });

    test('a hung broker connect times out to a clear error, not a spinning Yhdistetään', () async {
      t = FakeTransport()..hang = true;
      final c = IlpController(
        id: id,
        token: () async => 'tok',
        transport: () => t,
        connectTimeout: const Duration(milliseconds: 40),
        offlineHold: const Duration(milliseconds: 80),
      );
      final started = c.start();
      // Let the timeout fire.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(c.state, IlpLinkState.noConnection);
      expect(c.linkBadge.$1, 'Ei yhteyttä palveluun');
      await started;
      c.dispose();
    });

    test(
      'broker connected but device LWT 0 shows last seen, not Yhdistetään',
      () async {
        final seen = DateTime(2026, 12, 7, 18, 5);
        t = FakeTransport();
        final c = IlpController(
          id: id,
          token: () async => 'tok',
          transport: () => t,
          lastSeen: seen,
          offlineHold: Duration.zero,
        );
        await c.start();
        t.deliver('mp/$id/online', '0');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(c.state, IlpLinkState.connected);
        expect(c.linkBadge.$3, 'offline');
        expect(c.linkBadge.$1, 'Laite ei ole yhteydessä');
        expect(c.lastSeen, seen);
        c.dispose();
      },
    );

    test('diag snapshot is stored; diag_log is requested', () async {
      final c = make();
      await c.start();
      t.deliver(
        'mp/$id/diag',
        jsonEncode({
          'fw': '1.2.1',
          'board': 'xiao-c3',
          'rssi': -80,
          'wifi': true,
          'mqtt': true,
          'log': [
            {'ms': 10, 'k': 'wifi', 'd': 'up'},
          ],
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.diag!.fw, '1.2.1');
      expect(c.diag!.rssiVerdict.$1, contains('erittäin heikko'));
      expect(c.diag!.log, isNotEmpty);
      t.published.clear();
      c.requestDiag();
      expect(jsonDecode(t.published.last.$2), {'cmd': 'diag_log'});
      c.dispose();
    });

    test(
      'short flaps are debounced and counted; badge says yhteys katkeilee',
      () async {
        t = FakeTransport();
        final c = IlpController(
          id: id,
          token: () async => 'tok',
          transport: () => t,
          cooldown: const Duration(milliseconds: 300),
          debounce: const Duration(milliseconds: 100),
          offlineHold: const Duration(milliseconds: 80),
        );
        await c.start();
        t.deliver('mp/$id/online', '1');
        await Future<void>.delayed(Duration.zero);
        expect(c.linkBadge.$1, 'Yhteydessä');
        t.deliver('mp/$id/online', '0');
        await Future<void>.delayed(Duration.zero);
        expect(c.deviceOnline, isFalse);
        expect(c.deviceSettledOffline, isFalse);
        expect(c.linkBadge.$1, 'Yhteydessä');
        t.deliver('mp/$id/online', '1');
        t.deliver('mp/$id/online', '0');
        await Future<void>.delayed(Duration.zero);
        expect(c.flapCount, 2);
        expect(c.linkFlapping, isTrue);
        expect(c.linkBadge.$1, 'Yhteys katkeilee');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(c.deviceSettledOffline, isTrue);
        // Flapping still wins over settled offline.
        expect(c.linkBadge.$1, 'Yhteys katkeilee');
        c.dispose();
      },
    );
  });

  test('Wi-Fi from the app: code + network to the device setup page', () async {
    late http.Request req;
    final ok = await sendWifiToDevice(
      setupCode: '1234 5678',
      ssid: 'Koti',
      password: 'pw',
      client: MockClient((r) async {
        req = r;
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(ok, WifiSetupResult.ok);
    expect(req.url.toString(), 'http://192.168.4.1/api/wifi');
    expect(jsonDecode(req.body), {
      'code': '12345678',
      'ssid': 'Koti',
      'pass': 'pw',
    });
    final bad = await sendWifiToDevice(
      setupCode: '0',
      ssid: 'x',
      password: 'y',
      client: MockClient((_) async => http.Response('', 401)),
    );
    expect(bad, WifiSetupResult.wrongCode);
  });

  testWidgets(
    'ILP view: dial, room temperature, faults, offline and Edistyneet',
    (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await appState(tester);
      final t = FakeTransport();
      final c = IlpController(
        id: id,
        token: () async => 'tok',
        transport: () => t,
        offlineHold: const Duration(milliseconds: 30),
      );
      await tester.runAsync(c.start);
      await tester.pumpWidget(
        host(
          st,
          IlpPage(
            device: OwnedDevice(id: id, model: 'ilp', name: 'Olohuone'),
            controller: c,
          ),
        ),
      );
      t.deliver('mp/$id/online', '1');
      t.deliver(
        'mp/$id/state',
        jsonEncode({
          'power': true,
          'mode': 'heat',
          'setpoint': 21.5,
          'room': 20.3,
          'faults': ['sensor'],
          'ts': 1796637600000,
        }),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      expect(find.text('Olohuone'), findsOneWidget);
      expect(find.text('21,5 °C'), findsOneWidget);
      expect(find.text('Huone: 20,3 °C'), findsOneWidget);
      expect(find.text('Yhteydessä'), findsOneWidget);
      expect(find.byKey(const ValueKey('ilp-fault-sensor')), findsOneWidget);
      expect(find.byKey(const ValueKey('ilp-updated')), findsOneWidget);
      expect(find.text('Lämmitys'), findsOneWidget);
      expect(find.text('Edistyneet'), findsOneWidget);
      expect(
        find.text('Vapauta laite'),
        findsNothing,
        reason: 'behind Edistyneet',
      );
      await tester.tap(find.text('Edistyneet'));
      await tester.pumpAndSettle();
      expect(find.text('Vapauta laite'), findsOneWidget);

      t.deliver('mp/$id/online', '0');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      expect(
        find.text('Yhteydessä'),
        findsOneWidget,
        reason: 'a short drop is debounced',
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.textContaining('Laite ei ole yhteydessä'), findsOneWidget);
      final plus = tester.widget<IconButton>(
        find.byKey(const ValueKey('ilp-plus')),
      );
      expect(
        plus.onPressed,
        isNull,
        reason: 'no commands to an offline device',
      );
      c.dispose();
    },
  );

  testWidgets(
    'ILP wired variant: indoor unit card, fault code, wired brand list',
    (tester) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await appState(tester);
      final t = FakeTransport();
      final c = IlpController(
        id: id,
        token: () async => 'tok',
        transport: () => t,
      );
      await tester.runAsync(c.start);
      await tester.pumpWidget(
        host(
          st,
          IlpPage(
            device: OwnedDevice(id: id, model: 'ilp', name: 'Olohuone'),
            controller: c,
          ),
        ),
      );
      t.deliver('mp/$id/online', '1');
      t.deliver(
        'mp/$id/state',
        jsonEncode({
          'power': true,
          'mode': 'heat',
          'setpoint': 22,
          'room': 21.5,
          'variant': 'wired',
          'brand': 'mhi_spi',
          'hp': {
            'link': true,
            'outdoor': -4.5,
            'compHz': 38,
            'running': true,
            'error': 'E5',
          },
          'faults': ['hp_error'],
          'ts': 1796637600000,
        }),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('ilp-unit')), findsOneWidget);
      expect(find.text('-4,5 °C'), findsOneWidget);
      expect(find.text('38,0 Hz'), findsOneWidget);
      expect(find.text('Koodi E5'), findsOneWidget);
      await tester.tap(find.text('Edistyneet'));
      await tester.pumpAndSettle();
      expect(find.text('Johdotettu sisäyksikköön'), findsOneWidget);
      expect(find.text('Mitsubishi Heavy (CNS)'), findsOneWidget);
      t.published.clear();
      c.setVariant('ir');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      expect(
        t.published.map((m) => jsonDecode(m.$2)),
        anyElement(equals({'cmd': 'config', 'variant': 'ir', 'brand': ''})),
      );
      c.dispose();
    },
  );

  testWidgets('claim page asks to sign in first', (tester) async {
    final st = await appState(tester);
    await tester.pumpWidget(
      host(st, const ClaimDevicePage(initialCode: 'ABCDEFGH23')),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('claim-signin')), findsOneWidget);
    expect(find.byKey(const ValueKey('claim-submit')), findsNothing);
  });

  test('clientId is browser-safe (no 1<<32 bound) and an unexpected connect error ends in noConnection', () async {
    // Regression (web only): Random().nextInt(1 << 32) threw RangeError in the browser and left the
    // view on "Yhdistetään…" forever.
    final src = File('lib/owned/ilp_link.dart').readAsStringSync();
    expect(
      RegExp(r'nextInt\(\s*1\s*<<\s*(3[2-9]|[4-9]\d)').hasMatch(src),
      isFalse,
    );
    final t = FakeTransport();
    final c = IlpController(
      id: 'deadbeefdeadbeef',
      token: () async => 'tok',
      transport: () => t,
      offlineHold: const Duration(milliseconds: 30),
    );
    await c.start();
    expect(t.clientId, matches(RegExp(r'^app-[0-9a-f]{1,8}$')));
    c.dispose();
    final boom = IlpController(
      id: 'deadbeefdeadbeef',
      token: () async => throw StateError('boom'),
      transport: () => FakeTransport(),
    );
    await boom.start();
    expect(boom.state, IlpLinkState.noConnection);
    boom.dispose();
  });
}
