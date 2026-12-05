// Heat pumps, local protocols (t267u–t270u): Daikin, Mitsubishi Heavy WF-RAC, NIBE/Thermia Modbus.
// No real hardware was available: every test runs against a mock device built to the documented
// protocol. UNTESTED ON HARDWARE.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:molaplan/heatpumps/daikin.dart';
import 'package:molaplan/heatpumps/gshp_modbus.dart';
import 'package:molaplan/heatpumps/hp_driver.dart';
import 'package:molaplan/heatpumps/hp_model.dart';
import 'package:molaplan/heatpumps/hp_providers.dart';
import 'package:molaplan/devices/provider.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/heatpumps/mhi_http.dart';
import 'package:molaplan/heatpumps/mhi_wfrac.dart';

import 'support/modbus_sim.dart';

/// Mock Daikin adapter: BRP069 (root paths) or Airbase (/skyfi).
class MockDaikin {
  MockDaikin({this.airbase = false});
  final bool airbase;
  late HttpServer server;
  final sets = <Map<String, String>>[];
  final ctrl = <String, String>{
    'ret': 'OK', 'pow': '1', 'mode': '4', 'stemp': '22.0', 'shum': '0', 'f_rate': 'A', 'f_dir': '0',
    'dt3': '24.0', 'dh3': '0', 'dt4': '22.0', 'dh4': '0', 'dt2': 'M', 'dh2': '50',
  };

  String get address => '127.0.0.1:${server.port}';

  Future<void> start() async {
    if (airbase) {
      ctrl
        ..['mode'] = '1'
        ..['f_rate'] = '1'
        ..['f_auto'] = '0'
        ..['f_airside'] = '0';
    }
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      var p = req.uri.path;
      final pre = airbase ? '/skyfi' : '';
      String body;
      if (!p.startsWith(pre)) {
        body = '';
        req.response.statusCode = 404;
      } else {
        p = p.substring(pre.length);
        body = switch (p) {
          '/common/basic_info' => 'ret=OK,type=aircon,ver=1_2_51,pow=1,name=%4f%6c%6f%68%75%6f%6e%65,mac=A1B2C3D4E5F6',
          '/aircon/get_control_info' => ctrl.entries.map((e) => '${e.key}=${e.value}').join(','),
          '/aircon/get_sensor_info' => 'ret=OK,htemp=21.5,hhum=-,otemp=-3.0,err=0,cmpfreq=34',
          '/aircon/set_control_info' => () {
            final q = req.uri.queryParameters;
            sets.add(q);
            ctrl.addAll(q);
            return 'ret=OK,adv=';
          }(),
          _ => 'ret=PARAM NG',
        };
      }
      req.response.write(body);
      await req.response.close();
    });
  }

  Future<void> stop() => server.close(force: true);
}

/// Mock MHI WF-RAC module on a loopback port.
class MockMhi {
  MockMhi({this.malformedInfo = false, this.phones = 0});
  final bool malformedInfo;

  /// Slots already taken by Smart M-Air phones (the module has four).
  final int phones;
  final ids = <String>{};
  late HttpServer server;
  final stat = MhiStat()
    ..operation = true
    ..mode = 2
    ..airFlow = 0
    ..presetTemp = 21
    ..modelNrRaw = 1;
  bool registered = false;
  final commands = <String>[];
  final bodies = <Map<String, dynamic>>[];

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final b = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
      final cmd = req.uri.pathSegments.last;
      commands.add(cmd);
      bodies.add(b);
      Map<String, dynamic> out;
      switch (cmd) {
        case 'getDeviceInfo':
          if (malformedInfo) {
            req.response.headers.contentType = ContentType.json;
            req.response.write(mhiRealGetDeviceInfoBody);
            await req.response.close();
            return;
          }
          out = {'result': 0, 'contents': {'airconId': 'aa11bb22cc33', 'macAddress': '0011223344', 'firmType': 'WF-RAC'}};
        case 'updateAccountInfo':
          final acc = '${(b['contents'] as Map)['accountId']}';
          if (!ids.contains(acc) && ids.length + phones >= 4) {
            out = {'result': 2}; // table full: the new client is refused
          } else {
            ids.add(acc);
            registered = true;
            out = {'result': 0};
          }
        case 'deleteAccountInfo':
          final acc = '${(b['contents'] as Map)['accountId']}';
          if (ids.remove(acc)) {
            registered = ids.isNotEmpty;
            out = {'result': 0};
          } else {
            out = {'result': 2};
          }
        case 'getAirconStat':
          out = {
            'result': 0,
            'contents': {
              'airconId': 'aa11bb22cc33',
              'numOfAccount': ids.length + phones,
              'airconStat': mhiFakeModuleFrame(stat, indoorRaw: 140, outdoorRaw: 100),
            },
          };
        case 'setAirconStat':
          if (!ids.contains(b['operatorId'])) {
            out = {'result': 2};
          } else {
            final s = mhiDecode('${(b['contents'] as Map)['airconStat']}');
            stat
              ..operation = s.operation
              ..mode = s.mode
              ..airFlow = s.airFlow
              ..presetTemp = s.presetTemp;
            out = {'result': 0, 'contents': {'airconStat': mhiFakeModuleFrame(stat)}};
          }
        default:
          out = {'result': 1};
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(out));
      await req.response.close();
    });
  }

  Future<void> stop() => server.close(force: true);
}

/// A picky embedded HTTP server like the WF-RAC module (t372u): the whole request must arrive in
/// one read with Content-Length, no chunking / Expect / gzip; replies with the real malformed JSON,
/// no Content-Length and `Connection: close`.
class PickyMhi {
  PickyMhi({this.mode = 'normal'});

  /// normal | slow (reply in pieces, connection kept open) | picky2 (drops requests that carry
  /// User-Agent / Connection headers) | closeNoReply | silent
  final String mode;
  late ServerSocket server;
  final requests = <String>[];
  final problems = <String>[];
  int get port => server.port;

  Future<void> start() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((sock) {
      sock.listen((data) async {
        final text = latin1.decode(data);
        requests.add(text);
        final he = text.indexOf('\r\n\r\n');
        final head = he < 0 ? text : text.substring(0, he);
        final lower = head.toLowerCase();
        final cl = RegExp(r'content-length:\s*(\d+)').firstMatch(lower)?.group(1);
        if (he < 0 || cl == null) problems.add('no Content-Length / headers split over segments');
        if (lower.contains('transfer-encoding')) problems.add('chunked');
        if (lower.contains('expect:')) problems.add('expect');
        if (lower.contains('accept-encoding')) problems.add('gzip');
        if (cl != null && he >= 0 && text.length - (he + 4) != int.parse(cl)) problems.add('body split from headers');
        if (!head.startsWith('POST /beaver/command/') || !head.contains('HTTP/1.1')) problems.add('request line');
        if (problems.isNotEmpty) {
          sock.destroy();
          return;
        }
        if (mode == 'silent') return;
        if (mode == 'closeNoReply' ||
            (mode == 'picky2' && (lower.contains('user-agent') || lower.contains('connection:')))) {
          sock.destroy();
          return;
        }
        final cmd = RegExp(r'/beaver/command/(\w+)').firstMatch(head)!.group(1);
        final json = cmd == 'getDeviceInfo'
            ? mhiRealGetDeviceInfoBody
            : '{"command":"$cmd","apiVer":"1.0","timestamp":0,"apiVer","result":0,"contents": {"airconId":"e81656009c66","airconStat":"${mhiFakeModuleFrame(MhiStat()
                ..operation = true
                ..mode = 2
                ..presetTemp = 21, indoorRaw: 140, outdoorRaw: 100)}"}}';
        final reply = 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n$json';
        if (mode == 'slow') {
          for (var i = 0; i < reply.length; i += 40) {
            sock.write(reply.substring(i, i + 40 > reply.length ? reply.length : i + 40));
            await sock.flush();
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          return; // keep the connection open: completeness comes from the JSON itself
        }
        sock.write(reply);
        await sock.flush();
        await sock.close();
      }, onError: (_) {});
    });
  }

  Future<void> stop() => server.close();
}

class _RecordingClient extends http.BaseClient {
  _RecordingClient(this._inner);
  final http.Client _inner;
  final uris = <Uri>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    uris.add(request.url);
    return _inner.send(request);
  }
  @override
  void close() => _inner.close();
}

void main() {
  group('Daikin (mock adapter)', () {
    test('key=value parsing, name decoding', () {
      final m = daikinParse('ret=OK,pow=1,name=%4c%69%76%69%6e%67,stemp=22.5');
      expect(m['ret'], 'OK');
      expect(m['name'], 'Living');
      expect(m['stemp'], '22.5');
    });

    test('BRP069: detect, units, state, setpoint keeps the rest, mode uses per-mode setpoint, off', () async {
      final mock = MockDaikin();
      await mock.start();
      addTearDown(mock.stop);
      final b = DaikinBackend({'address': mock.address}, http.Client());
      final u = await b.units();
      expect(b.detected, 'brp069');
      expect(u.single.name, 'Olohuone');
      expect(u.single.meta['mac'], 'A1B2C3D4E5F6');
      final st = await b.state(u.single);
      expect(st.power, isTrue);
      expect(st.mode, 'heat');
      expect(st.target, 22.0);
      expect(st.current, 21.5);
      expect(st.outdoor, -3.0);
      expect(st.humidity, isNull); // '-' = no sensor
      expect(st.fan, 'auto');
      expect(st.action, 'heating');
      expect(st.extra['compressor_hz'], 34);

      await b.apply(u.single, st, HpChange(target: 23.3));
      expect(mock.sets.last['stemp'], '23.5');
      expect(mock.sets.last['mode'], '4');
      expect(mock.sets.last['f_rate'], 'A');
      await b.apply(u.single, st, HpChange(mode: 'cool'));
      expect(mock.sets.last['mode'], '3');
      expect(mock.sets.last['stemp'], '24.0'); // cool mode's own remembered setpoint
      await b.apply(u.single, st, HpChange(fan: '3'));
      expect(mock.sets.last['f_rate'], '5');
      await b.apply(u.single, st, HpChange(mode: 'off'));
      expect(mock.sets.last['pow'], '0');
      expect((await b.state(u.single)).shownMode, 'off');
    });

    test('Airbase (/skyfi) detected, own mode numbers and fan', () async {
      final mock = MockDaikin(airbase: true);
      await mock.start();
      addTearDown(mock.stop);
      final b = DaikinBackend({'address': mock.address}, http.Client());
      final u = await b.units();
      expect(b.detected, 'airbase');
      final st = await b.state(u.single);
      expect(st.mode, 'heat');
      expect(st.fan, 'low');
      await b.apply(u.single, st, HpChange(mode: 'cool', fan: 'auto'));
      expect(mock.sets.last['mode'], '2');
      expect(mock.sets.last['f_auto'], '1');
    });

    test('UDP discovery answers', () async {
      final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(sock.close);
      sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = sock.receive();
        if (d == null || String.fromCharCodes(d.data) != 'DAIKIN_UDP/common/basic_info') return;
        sock.send('ret=OK,type=aircon,name=%4b%65%69%74%74%69%c3%b6,mac=AABBCCDDEEFF'.codeUnits, d.address, d.port);
      });
      final found = await discoverDaikin(wait: const Duration(milliseconds: 600), target: '127.0.0.1', port: sock.port);
      expect(found, hasLength(1));
      expect(found.single.$1, '127.0.0.1');
      expect(found.single.$2, 'Keittiö');
      expect(found.single.$3, 'AABBCCDDEEFF');
    });
  });

  group('Mitsubishi Heavy WF-RAC (mock module)', () {
    test('CRC-16/CCITT-FALSE check value', () {
      expect(mhiCrc('123456789'.codeUnits), 0x29B1);
    });

    test('frame round trip: every mode / fan / setpoint', () {
      for (var mode = 0; mode < 5; mode++) {
        for (var fan = 0; fan < 5; fan++) {
          final s = MhiStat()
            ..operation = mode.isEven
            ..mode = mode
            ..airFlow = fan
            ..presetTemp = 18 + mode + fan * 0.5
            ..modelNrRaw = 1;
          final d = mhiDecode(mhiEncode(s));
          expect(d.operation, s.operation);
          expect(d.mode, mode);
          expect(d.airFlow, fan);
          expect(d.presetTemp, s.presetTemp);
        }
      }
    });

    test('module frame: temperatures from the thermistor tables', () {
      final s = MhiStat()
        ..operation = true
        ..mode = 1
        ..presetTemp = 24;
      final d = mhiDecode(mhiFakeModuleFrame(s, indoorRaw: 140, outdoorRaw: 100));
      expect(d.indoorTemp, mhiIndoorFromRaw(140));
      expect(d.outdoorTemp, mhiOutdoorFromRaw(100));
      expect(d.indoorTemp, inInclusiveRange(10, 35));
      expect(d.outdoorTemp, inInclusiveRange(-30, 40));
    });

    test('units, state and add only READ; the first set registers the stable id once (R784)', () async {
      final mock = MockMhi();
      await mock.start();
      addTearDown(mock.stop);
      // What the wizard stores now: no operatorId / deviceId at all.
      final b = MhiWfRacBackend({'address': '127.0.0.1', 'port': '${mock.server.port}'}, http.Client());
      final u = await b.units();
      expect(u.single.id, 'aa11bb22cc33');
      expect(mock.commands, isNot(contains('updateAccountInfo')), reason: 'adding / probing / testing never registers');
      expect(await b.test(), startsWith('OK'));
      final st = await b.state(u.single);
      expect(mock.commands, isNot(contains('updateAccountInfo')));
      expect(st.power, isTrue);
      expect(st.mode, 'heat');
      expect(st.target, 21);
      expect(st.current, mhiIndoorFromRaw(140));
      expect(st.outdoor, mhiOutdoorFromRaw(100));

      await b.apply(u.single, st, HpChange(target: 22.4, fan: 'high'));
      expect(mock.commands.where((c) => c == 'updateAccountInfo'), hasLength(1));
      expect(mock.stat.presetTemp, 22.5);
      expect(mock.stat.airFlow, 4);
      expect(mock.stat.mode, 2); // untouched
      final reg = mock.bodies.firstWhere((b) => b['command'] == 'updateAccountInfo');
      expect((reg['contents'] as Map)['airconId'], 'aa11bb22cc33');
      expect((reg['contents'] as Map)['accountId'], mhiOperatorIdFor('aa11bb22cc33'));
      await b.apply(u.single, st, HpChange(mode: 'cool'));
      expect(mock.stat.mode, 1);
      await b.apply(u.single, st, HpChange(mode: 'off'));
      expect(mock.stat.operation, isFalse);
      expect(mock.commands.where((c) => c == 'updateAccountInfo'), hasLength(1));
    });

    test('the operator id is stable: same on a second backend (PC vs bridge) and across retries', () async {
      final mock = MockMhi();
      await mock.start();
      addTearDown(mock.stop);
      final cfg = {'address': '127.0.0.1', 'port': '${mock.server.port}'};
      for (var i = 0; i < 6; i++) {
        // six fresh add attempts / fresh drivers, each writing
        final b = MhiWfRacBackend(Map.of(cfg), http.Client());
        final u = await b.units();
        await b.apply(u.single, await b.state(u.single), HpChange(target: 20.0 + i));
      }
      expect(mock.ids, {mhiOperatorIdFor('aa11bb22cc33')}, reason: 'one slot, however many tries');
      final setBodies = mock.bodies.where((b) => b['command'] == 'setAirconStat');
      expect({for (final b in setBodies) b['operatorId']}, {mhiOperatorIdFor('aa11bb22cc33')});
      expect({for (final b in setBodies) b['deviceId']}, {mhiDeviceIdFor('aa11bb22cc33')});
      expect(mhiOperatorIdFor('AA11BB22CC33'), mhiOperatorIdFor('aa11bb22cc33'));
      expect(mhiOperatorIdFor('aa11bb22cc33'), isNot(mhiOperatorIdFor('aa11bb22cc34')));
      expect(mhiOperatorIdFor('aa11bb22cc33').length, lessThanOrEqualTo(36));
      expect(mhiDeviceIdFor('aa11bb22cc33').length, lessThanOrEqualTo(36));
    });

    test('a stored (older, random) operatorId is kept – nothing re-registers under a new id', () async {
      final mock = MockMhi();
      await mock.start();
      addTearDown(mock.stop);
      final b = MhiWfRacBackend({
        'address': '127.0.0.1',
        'port': '${mock.server.port}',
        'operatorId': 'legacyoperator0123456789abcdef01',
        'deviceId': 'legacydev01234567',
      }, http.Client());
      final u = await b.units();
      await b.apply(u.single, await b.state(u.single), HpChange(target: 23));
      expect(mock.ids, {'legacyoperator0123456789abcdef01'});
    });

    test('full account table: the add still works (read-only); the first set explains how to free a slot', () async {
      final mock = MockMhi(phones: 4);
      await mock.start();
      addTearDown(mock.stop);
      final b = MhiWfRacBackend({'address': '127.0.0.1', 'port': '${mock.server.port}'}, http.Client());
      final u = await b.units();
      final st = await b.state(u.single);
      expect(st.target, 21, reason: 'reading needs no slot');
      expect(b.accountsInUse, 4);
      try {
        await b.apply(u.single, st, HpChange(target: 24));
        fail('expected the table-full error');
      } catch (e) {
        final m = e.toString();
        expect(m, contains('4/4'));
        expect(m, contains('Smart M-Air'));
        expect(m, contains('nollauspainiketta'));
        expect(m, contains('vähintään 3 sekuntia'));
      }
      expect(mock.stat.presetTemp, 21, reason: 'nothing was changed');
      expect(mock.ids, isEmpty);
    });

    test('releaseAccount deletes only Molaplan\'s own id, never a phone', () async {
      final mock = MockMhi(phones: 3);
      await mock.start();
      addTearDown(mock.stop);
      final b = MhiWfRacBackend({'address': '127.0.0.1', 'port': '${mock.server.port}'}, http.Client());
      final u = await b.units();
      await b.apply(u.single, await b.state(u.single), HpChange(target: 22));
      expect(mock.ids, hasLength(1));
      await b.state(u.single);
      expect(b.accountsInUse, 4);
      await b.releaseAccount();
      expect(mock.ids, isEmpty);
      await b.state(u.single);
      expect(b.accountsInUse, 3, reason: 'the three phones are still there');
      final del = mock.bodies.where((x) => x['command'] == 'deleteAccountInfo').toList();
      expect(del, hasLength(1));
      expect((del.single['contents'] as Map)['accountId'], mhiOperatorIdFor('aa11bb22cc33'));
      // releasing again: the unit says it does not know the id – surfaced, nothing else touched
      await expectLater(b.releaseAccount(), throwsA(isA<DriverException>()));
    });

    test('wizard connect(): several attempts register nothing and store the same derived ids', () async {
      final mock = MockMhi(phones: 4); // even a full table does not stop adding
      await mock.start();
      addTearDown(mock.stop);
      final p = heatPumpProviders.firstWhere((p) => p.brand == 'mhi');
      for (var i = 0; i < 6; i++) {
        final cand = Candidate(provider: p.id, address: '127.0.0.1:${mock.server.port}', id: 'x', name: 'x');
        final r = await p.connect(AddContext(driver: HeatPumpDriver.new), cand, const {});
        expect(r.connection.settings['operatorId'], mhiOperatorIdFor('aa11bb22cc33'), reason: 'derived from the unit, never random');
        expect(r.connection.settings['deviceId'], mhiDeviceIdFor('aa11bb22cc33'));
        expect(r.items, isNotEmpty);
      }
      expect(mock.commands, isNot(contains('updateAccountInfo')));
      expect(mock.commands, isNot(contains('deleteAccountInfo')));
      expect(mock.ids, isEmpty);
    });

    test('tolerates the real module\'s malformed getDeviceInfo JSON and a typical getAirconStat', () {
      final info = mhiParseJson(mhiRealGetDeviceInfoBody);
      expect(info['result'], 0);
      expect(info['command'], 'getDeviceInfo');
      final contents = info['contents'] as Map;
      expect(contents['airconId'], 'e81656009c66');
      expect(contents['macAddress'], 'e81656009c66');
      expect(contents['apMode'], 0);

      final stat = MhiStat()
        ..operation = true
        ..mode = 2
        ..presetTemp = 21;
      final frame = mhiFakeModuleFrame(stat, indoorRaw: 140, outdoorRaw: 100);
      // Same stray "apiVer" key the real getDeviceInfo used, in a getAirconStat body.
      final raw = '{"command":"getAirconStat","apiVer":"1.0","deviceId":"molaplan","operatorId":"molaplan","timestamp":0,"apiVer","result":0,"contents":{"airconId":"e81656009c66","airconStat":"$frame"}}';
      expect(() => jsonDecode(raw), throwsA(isA<FormatException>()));
      final parsed = mhiParseJson(raw);
      expect(parsed['result'], 0);
      final dec = mhiDecode('${(parsed['contents'] as Map)['airconStat']}');
      expect(dec.presetTemp, 21);
      expect(dec.indoorTemp, mhiIndoorFromRaw(140));
    });

    test('units/state/set use HTTP and accept the real malformed getDeviceInfo body', () async {
      final mock = MockMhi(malformedInfo: true);
      await mock.start();
      addTearDown(mock.stop);
      final rec = _RecordingClient(http.Client());
      addTearDown(rec.close);
      final b = MhiWfRacBackend({
        'address': '127.0.0.1',
        'port': '${mock.server.port}',
        'operatorId': 'molaplan',
        'deviceId': 'molaplan',
      }, rec);
      final u = await b.units();
      expect(u.single.id, 'e81656009c66');
      expect(u.single.meta['mac'], 'e81656009c66');
      final st = await b.state(u.single);
      expect(st.mode, 'heat');
      await b.apply(u.single, st, HpChange(target: 22));
      expect(mock.stat.presetTemp, 22);
      expect(mock.commands, containsAll(['getDeviceInfo', 'getAirconStat', 'setAirconStat']));
      expect(rec.uris, isEmpty, reason: 'MHI uses its own raw HTTP socket, never the http client / HTTPS');
    });

    test('set without prior units() still registers when the module returns result 2', () async {
      final mock = MockMhi();
      await mock.start();
      addTearDown(mock.stop);
      final b = MhiWfRacBackend({
        'address': '127.0.0.1',
        'port': '${mock.server.port}',
      }, http.Client());
      final unit = HpUnit(id: 'aa11bb22cc33', name: 'Mitsubishi Heavy');
      final st = await b.state(unit);
      expect(mock.registered, isFalse);
      await b.apply(unit, st, HpChange(mode: 'cool'));
      expect(mock.registered, isTrue);
      expect(mock.stat.mode, 1);
      expect(mock.commands.where((c) => c == 'updateAccountInfo'), hasLength(1));
    });

    group('raw HTTP transport against a picky embedded server (t372u)', () {
      Map<String, String> settings(int port) => {
        'address': '127.0.0.1',
        'port': '$port',
        'operatorId': 'molaplan',
        'deviceId': 'molaplan',
      };

      for (final mode in ['normal', 'slow', 'picky2']) {
        test('units, state and set work against the $mode server', () async {
          final srv = PickyMhi(mode: mode);
          await srv.start();
          addTearDown(srv.stop);
          final b = MhiWfRacBackend(settings(srv.port), http.Client());
          final u = await b.units();
          expect(u.single.id, 'e81656009c66');
          final st = await b.state(u.single);
          expect(st.mode, 'heat');
          expect(st.target, 21);
          await b.apply(u.single, st, HpChange(target: 22));
          expect(srv.problems, isEmpty, reason: srv.problems.join(', '));
          expect(srv.requests, isNotEmpty);
          // The exact PowerShell-like request: JSON body, explicit Content-Length, plain UTF-8.
          final first = srv.requests.first;
          expect(first, startsWith('POST /beaver/command/getDeviceInfo HTTP/1.1\r\nHost: 127.0.0.1:${srv.port}\r\n'));
          expect(first.toLowerCase(), contains('content-type: application/json\r\n'));
          expect(first.toLowerCase(), isNot(contains('charset')));
          final body = first.substring(first.indexOf('\r\n\r\n') + 4);
          expect(jsonDecode(body), containsPair('command', 'getDeviceInfo'));
        });
      }

      test('mhiRequestBytes: one buffer, Content-Length matches the UTF-8 body', () {
        final bytes = mhiRequestBytes('h', 51443, '/beaver/command/x', '{"a":"ä"}');
        final t = utf8.decode(bytes);
        expect(t, contains('Content-Length: 10\r\n'));
        expect(t.endsWith('\r\n\r\n{"a":"ä"}'), isTrue);
      });

      test('parser: Content-Length, chunked, no framing, bare JSON', () {
        List<int> b(String s) => utf8.encode(s);
        expect(mhiParseHttp(b('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}'))!.body, '{}');
        expect(mhiParseHttp(b('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n{}'), closed: false), isNull);
        expect(
          mhiParseHttp(b('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n'))!.body,
          '{}',
        );
        expect(mhiParseHttp(b('HTTP/1.0 200 OK\n\n{"a":"}"}'))!.body, '{"a":"}"}');
        expect(mhiParseHttp(b('{"a":1}'))!.status, 200);
        expect(mhiParseHttp(b('HTTP/1.1 200 OK\r\n\r\n{"a":'), closed: false), isNull);
      });

      test(
        'a module that takes the connection but never answers: not "unreachable", both variants in the details',
        () async {
          final srv = PickyMhi(mode: 'silent');
          await srv.start();
          addTearDown(srv.stop);
          try {
            await mhiPostCommand('127.0.0.1', srv.port, 'getDeviceInfo', {
              'command': 'getDeviceInfo',
            }, replyTimeout: const Duration(milliseconds: 300));
            fail('expected an error');
          } catch (e) {
            expect(e, isA<DeviceNoUsableReply>());
            final msg = e.toString();
            expect(msg, contains('full headers'));
            expect(msg, contains('minimal headers'));
            expect(msg, contains('sent '));
            expect(msg, isNot(contains('https')));
            expect(explain(e).problem, AddProblem.badResponse);
            expect(explain(Exception('remote: $msg')).problem, AddProblem.badResponse);
          }
          expect(srv.requests, hasLength(2));
        },
      );

      test('connection closed without a reply is reported with its trace (real HTTP error, no HTTPS)', () async {
        final srv = PickyMhi(mode: 'closeNoReply');
        await srv.start();
        addTearDown(srv.stop);
        final b = MhiWfRacBackend(settings(srv.port), http.Client());
        try {
          await b.units();
          fail('expected an error');
        } catch (e) {
          expect(e, isA<DeviceNoUsableReply>());
          expect(e.toString(), contains('peer closed'));
          expect(e.toString(), isNot(contains('https')));
          expect(explain(e).problem, AddProblem.badResponse);
        }
      });

      test('nothing listening: plain "not reached" error naming the http URL', () async {
        final tmp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = tmp.port;
        await tmp.close();
        final b = MhiWfRacBackend(settings(port), http.Client());
        try {
          await b.units();
          fail('expected an error');
        } catch (e) {
          expect(e.toString(), contains('http://127.0.0.1:$port/beaver/command/getDeviceInfo'));
          expect(explain(e).problem, AddProblem.unreachable);
        }
      });
    });

    test('a body that cannot be read is not reported as "device not reached"', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write('definitely not a beaver reply');
        await req.response.close();
      });
      final b = MhiWfRacBackend({
        'address': '127.0.0.1',
        'port': '${server.port}',
        'operatorId': 'molaplan',
        'deviceId': 'molaplan',
        'scheme': 'http',
      }, http.Client());
      try {
        await b.units();
        fail('expected a parse error');
      } catch (e) {
        expect(e, isA<DriverException>());
        final msg = e.toString();
        expect(msg, contains('vastasi'));
        expect(msg.toLowerCase(), isNot(contains('socketexception')));
        final err = explain(e);
        expect(err.problem, AddProblem.badResponse);
      }
    });
  });

  group('NIBE / Thermia Modbus TCP (simulator)', () {
    late ModbusSim sim;
    setUp(() async {
      sim = ModbusSim();
      await sim.start();
    });
    tearDown(() => sim.stop());

    test('NIBE S: sensors ×0.1, curve offset read/write (negative)', () async {
      sim.input[1] = 0xFFFF - 44; // −4.5 °C
      sim.input[5] = 352;
      sim.input[7] = 301;
      sim.input[8] = 498;
      sim.input[26] = 214;
      sim.holding[18] = 0xFFFF - 1199; // −120 DM
      sim.holding[30] = 2;
      final b = GshpModbusBackend({'address': '127.0.0.1', 'port': '${sim.port}', 'profile': 'nibe_s'}, http.Client());
      addTearDown(b.dispose);
      final u = await b.units();
      expect(u.single.kind, 'ground');
      final st = await b.state(u.single);
      expect(st.targetKind, 'offset');
      expect(st.target, 2);
      expect(st.outdoor, closeTo(-4.5, 0.01));
      expect(st.current, closeTo(21.4, 0.01)); // room sensor BT50
      expect(st.extra['supply'], closeTo(35.2, 0.01));
      expect(st.extra['hot_water'], closeTo(49.8, 0.01));
      expect(st.extra['degree_minutes'], closeTo(-120, 0.01));
      expect(st.action, 'heating');
      expect(st.modes, isEmpty); // no on/off over Modbus on NIBE
      await b.apply(u.single, st, HpChange(target: -3));
      expect(sim.holding[30], 0xFFFF - 2); // −3 as int16
      await expectLater(b.apply(u.single, st, HpChange(mode: 'off')), throwsA(anything));
    });

    test('Thermia Genesis: ×0.01 sensors, comfort setpoint, op mode on/off', () async {
      sim.input[13] = 250; // 2.50 °C
      sim.input[12] = 3120;
      sim.input[15] = 5010;
      sim.input[121] = 209;
      sim.holding[5] = 2050;
      sim.holding[0] = 3;
      final b = GshpModbusBackend({'address': '127.0.0.1', 'port': '${sim.port}', 'profile': 'thermia_genesis'}, http.Client());
      addTearDown(b.dispose);
      final u = await b.units();
      expect(u.single.name, 'Thermia');
      final st = await b.state(u.single);
      expect(st.targetKind, 'temp');
      expect(st.target, closeTo(20.5, 0.001));
      expect(st.outdoor, closeTo(2.5, 0.001));
      expect(st.current, closeTo(20.9, 0.001));
      expect(st.power, isTrue);
      expect(st.modes, ['off', 'auto']);
      await b.apply(u.single, st, HpChange(target: 21.3));
      expect(sim.holding[5], 2150);
      await b.apply(u.single, st, HpChange(mode: 'off'));
      expect(sim.holding[0], 1);
      await b.apply(u.single, st, HpChange(power: true));
      expect(sim.holding[0], 3);
    });

    test('imported register list (profile custom) drives the backend', () async {
      final regs = parseNibeCsv(_nibeSExport).where((r) => r.address < 200).toList(); // simulator has 200 registers
      sim.input[1] = 12; // 1.2 °C
      sim.holding[30] = 0xFFFF; // −1
      final b = GshpModbusBackend({
        'address': '127.0.0.1',
        'port': '${sim.port}',
        'profile': 'custom',
        'registers': [for (final r in regs) r.toJson()],
      }, http.Client());
      addTearDown(b.dispose);
      final st = await b.state((await b.units()).single);
      expect(st.outdoor, closeTo(1.2, 0.001));
      expect(st.target, -1);
      expect(st.targetKind, 'offset');
    });
  });

  group('NIBE register list import (CSV)', () {
    test('S-series export (; separated, title row, input/holding column)', () {
      final regs = parseNibeCsv(_nibeSExport);
      final by = {for (final r in regs) r.key: r};
      expect(by['outdoor']!.table, 'input');
      expect(by['outdoor']!.address, 1);
      expect(by['outdoor']!.scale, closeTo(0.1, 1e-9));
      expect(by['supply']!.address, 5);
      expect(by['offset']!.table, 'holding');
      expect(by['offset']!.writable, isTrue);
      expect(by['degree_minutes']!.type, 'int32');
      expect(by['degree_minutes']!.swap, isTrue);
      expect(regs.any((r) => r.key == 'r1234'), isTrue); // unknown register kept
    });

    test('F-series ModbusManager CSV (, separated, quoted, 4xxxx numbering)', () {
      final regs = parseNibeCsv(_nibeFExport);
      final by = {for (final r in regs) r.key: r};
      expect(by['outdoor']!.table, 'input');
      expect(by['outdoor']!.address, 4);
      expect(by['offset']!.table, 'holding');
      expect(by['offset']!.address, 7011);
      expect(by['offset']!.writable, isTrue);
      expect(by['room']!.address, 33);
    });

    test('not a register list → FormatException', () {
      expect(() => parseNibeCsv('hello;world\n1;2'), throwsFormatException);
    });
  });
}

// Shaped like the S-series USB export (menu 7.5.9); content is made up for the test.
const _nibeSExport = '''
Product: S1255-6 PC EM 3x400V
Database: 9711
Title;Info;ID;Unit;Size;Factor;Min;Max;Default;Mode;Register type
Current outd temp (BT1);;1;°C;s16;10;-400;800;0;R;MODBUS_INPUT_REGISTER
Supply line (BT2);;5;°C;s16;10;0;0;0;R;MODBUS_INPUT_REGISTER
Return line (BT3);;7;°C;s16;10;0;0;0;R;MODBUS_INPUT_REGISTER
Hot water top (BT7);;8;°C;s16;10;0;0;0;R;MODBUS_INPUT_REGISTER
Degree minutes;;11;DM;s32;10;-30000;30000;0;R/W;MODBUS_HOLDING_REGISTER
Heating offset climate system 1;;30;;s8;1;-10;10;0;R/W;MODBUS_HOLDING_REGISTER
Some other thing;;1234;;u16;1;0;0;0;R;MODBUS_INPUT_REGISTER
''';

// Shaped like a ModbusManager export for F-series + MODBUS 40.
const _nibeFExport = '''
ModbusManager 1.0.9.0
F1255
"Title","Info","ID","Unit","Size","Factor","Min","Max","Default","Mode"
"BT1 Outdoor Temperature","Current outdoor temperature",30004,"°C","s16","10","0","0","0","R"
"BT50 Room Temp S1","",30033,"°C","s16","10","0","0","0","R"
"Heat Offset S1","",47011,"","s8","1","-10","10","0","R/W"
''';
