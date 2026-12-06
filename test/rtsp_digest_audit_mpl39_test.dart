// MPL-39 follow-up – audit of the RTSP Digest login against known answers: the RFC 2617 example, a
// value worked out separately with Python for a Tapo-style challenge (no qop, no algorithm, a user
// name that is an e-mail address, a password full of special characters – all made up), and a
// replay of a recorded Tapo 401 (two separate WWW-Authenticate headers). Also: the escalating pause
// after refused logins, the single login check, the secret-free diagnostics lines and the hints.
// Loopback sockets only – no real camera, no real login.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/devices/rtsp_auth.dart';
import 'package:molaplan/devices/rtsp_probe.dart';
import 'package:molaplan/devices/rtsp_route.dart';
import 'package:molaplan/devices/rtsp_still.dart';
import 'package:molaplan/drivers/camera_driver.dart';
import 'package:molaplan/drivers/digest_auth.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/remote/executor.dart';
import 'package:molaplan/remote/protocol.dart';
import 'package:molaplan/version.dart';

// Made up for this test only.
const tUser = 'someone@example.com';
const tPw = 'p@ss:w/ord%41!';
const realm = 'TP-Link IP-Camera';
const nonce = '0123456789abcdef0123456789abcdef';
const sdp = 'v=0\r\ns=Tapo\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\n';

/// What a Tapo C-series camera sends (recorded shape): CSeq, a Date header, then two separate
/// WWW-Authenticate headers – Basic first, Digest second, no qop / algorithm / opaque.
String tapo401(String cseq) =>
    'RTSP/1.0 401 Unauthorized\r\n'
    'CSeq: $cseq\r\n'
    'Date: Sun, Dec 06 2026 10:11:12 GMT\r\n'
    'WWW-Authenticate: Basic realm="$realm"\r\n'
    'WWW-Authenticate: Digest realm="$realm", nonce="$nonce"\r\n'
    '\r\n';

String md5(String s) => c.md5.convert(utf8.encode(s)).toString();

/// A camera that answers [challenge] to anything without a login, and checks a Digest answer
/// written out here from the RFC formula (not by the code under test).
class Cam {
  Cam._(this.server, this.user, this.password, this.alwaysRefuse);
  final ServerSocket server;
  final String user, password;
  final bool alwaysRefuse;
  final requests = <Map<String, String>>[]; // method, uri, cseq, authorization, user-agent
  var connections = 0;
  int get port => server.port;

  static Future<Cam> start({String user = tUser, String password = tPw, bool alwaysRefuse = false}) async {
    final cam = Cam._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), user, password, alwaysRefuse);
    cam.server.listen(cam._on);
    return cam;
  }

  void _on(Socket sock) {
    connections++;
    var buf = '';
    sock.listen((d) {
      buf += latin1.decode(d);
      while (buf.contains('\r\n\r\n')) {
        final i = buf.indexOf('\r\n\r\n');
        final lines = buf.substring(0, i).split('\r\n');
        buf = buf.substring(i + 4);
        String h(String n) => lines
            .where((l) => l.toLowerCase().startsWith('${n.toLowerCase()}:'))
            .map((l) => l.substring(l.indexOf(':') + 1).trim())
            .firstOrNull ?? '';
        final p = lines.first.split(' ');
        final req = {'method': p[0], 'uri': p[1], 'cseq': h('cseq'), 'authorization': h('authorization'), 'user-agent': h('user-agent')};
        requests.add(req);
        var ok = false;
        final a = req['authorization']!;
        if (!alwaysRefuse && a.toLowerCase().startsWith('digest ')) {
          final f = DigestChallenge.parse(a)!.params;
          final ha1 = md5('$user:$realm:$password');
          final ha2 = md5('${p[0]}:${p[1]}');
          ok = f['username'] == user &&
              f['uri'] == p[1] &&
              f['nonce'] == nonce &&
              f['response'] == md5('$ha1:$nonce:$ha2');
        }
        sock.add(latin1.encode(ok ? 'RTSP/1.0 200 OK\r\nCSeq: ${req['cseq']}\r\nContent-Type: application/sdp\r\nContent-Length: ${sdp.length}\r\n\r\n$sdp' : tapo401(req['cseq']!)));
      }
    }, onError: (_) {});
  }

  String url({String? user, String? password}) => rtspUrlWithLogin('rtsp://127.0.0.1:$port/stream2', user ?? this.user, password ?? this.password);
  Future<void> close() => server.close();
}

void main() {
  final jpeg = Uint8List.fromList([0xff, 0xd8, 1, 2, 3, 0xff, 0xd9]);
  setUp(() {
    RtspStill.reset();
    RtspStill.clock = DateTime.now;
    RtspStill.ffmpegOverride = (_, _) async => jpeg;
    RtspStill.grabbers.clear();
  });
  tearDown(() {
    RtspStill.ffmpegOverride = null;
    RtspStill.clock = DateTime.now;
  });

  group('Digest answers against known values', () {
    test('RFC 2617 section 3.5 example (qop=auth): response 6629fae4…', () {
      final ch = DigestChallenge.parse(
        'Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41"',
      )!;
      final h = digestAuthorization(
        ch: ch,
        username: 'Mufasa',
        password: 'Circle Of Life',
        method: 'GET',
        uri: '/dir/index.html',
        cnonce: '0a4f113b',
      );
      expect(h, contains('response="6629fae49393a05397450978507c4ef1"'));
      expect(h, contains('nc=00000001'));
      expect(h, contains('cnonce="0a4f113b"'));
      expect(h, contains('qop=auth'));
    });

    test('Tapo-style challenge (no qop, no algorithm): e-mail user name raw, uri without the login, Python value', () {
      final ch = DigestChallenge.parse('Digest realm="$realm", nonce="$nonce"')!;
      final h = digestAuthorization(
        ch: ch,
        username: tUser,
        password: tPw,
        method: 'DESCRIBE',
        uri: 'rtsp://192.168.1.35:554/stream2',
      );
      // worked out separately: md5(md5(user:realm:pw):nonce:md5(DESCRIBE:uri))
      expect(h, contains('response="eb02de026d5677d78d21745397048e42"'));
      expect(h, contains('username="$tUser"')); // the @ is raw in the header (never %40)
      expect(h, contains('realm="$realm"'));
      expect(h, contains('nonce="$nonce"'));
      expect(h, contains('uri="rtsp://192.168.1.35:554/stream2"'));
      for (final no in ['qop=', 'nc=', 'cnonce=', 'algorithm=', 'opaque=']) {
        expect(h, isNot(contains(no)), reason: 'a no-qop challenge gets a no-qop answer ($no)');
      }
    });
  });

  group('the address and the stored login', () {
    test('an e-mail user name and a special password are encoded once and decode back unchanged', () {
      final s = {'baseUrl': 'http://192.168.1.35', 'username': tUser, 'password': tPw, 'rtspSub': 'rtsp://{{host}}:554/stream2'};
      final url = cameraRtspUrl(s, sub: true)!;
      expect(url, 'rtsp://someone%40example.com:p%40ss%3Aw%2Ford%2541!@192.168.1.35:554/stream2');
      final l = RtspLogin.of(url);
      expect(l.user, tUser);
      expect(l.password, tPw); // "%41" in the password is still "%41" – no double encoding
      expect(rtspUrlNoLogin(url), 'rtsp://192.168.1.35:554/stream2');
      // already stored percent-encoded text is a different password: it is not "fixed" silently
      expect(RtspLogin.of(cameraRtspUrl({...s, 'password': 'p%40ss'}, sub: true)!).password, 'p%40ss');
    });

    test('the note tells lengths and the e-mail look, never the user name or the password', () {
      final n = RtspLogin.of(rtspUrlWithLogin('rtsp://h:554/x', tUser, tPw)).note;
      expect(n, contains('user name 19 characters'));
      expect(n, contains('looks like an e-mail address'));
      expect(n, contains('password 14 characters'));
      for (final secret in [tUser, tPw, 'example', 'p@ss']) {
        expect(n, isNot(contains(secret)));
      }
      expect(RtspLogin.of(rtspUrlWithLogin('rtsp://h:554/x', 'admin1', 'abcdefgh')).note, isNot(contains('e-mail')));
    });
  });

  group('replay of a recorded Tapo 401', () {
    test('Digest is chosen over Basic, the answer matches the formula, the connection and CSeq go on', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      final r = await rtspDescribeDetail(cam.url());
      expect(r.status, 200);
      expect(r.scheme, 'digest');
      expect(cam.requests.length, 2);
      expect(cam.connections, 1); // the same connection after the 401
      expect(cam.requests[0]['authorization'], '');
      expect(cam.requests[0]['cseq'], '1');
      expect(cam.requests[1]['cseq'], '2');
      final a = cam.requests[1]['authorization']!;
      expect(a.toLowerCase(), startsWith('digest '));
      expect(a.toLowerCase(), isNot(contains('basic')));
      final uri = 'rtsp://127.0.0.1:${cam.port}/stream2';
      expect(cam.requests[1]['uri'], uri); // no credentials in the request line
      final f = DigestChallenge.parse(a)!.params;
      expect(f['username'], tUser);
      expect(f['uri'], uri);
      expect(f['realm'], realm);
      expect(f['response'], md5('${md5('$tUser:$realm:$tPw')}:$nonce:${md5('DESCRIBE:$uri')}'));
      expect(cam.requests.every((q) => q['user-agent']!.isNotEmpty), isTrue);
    });

    test('the offer is written down without secrets: both schemes, realm, algorithm default, qop none', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      final p = await rtspPreflight(cam.url());
      expect(p.status, 200);
      final t = p.tech.join('\n');
      expect(t, contains('camera offered: Basic (realm "$realm"), Digest (realm "$realm", algorithm MD5 (default), qop none); used: Digest'));
      expect(t, contains('login: user name 19 characters (looks like an e-mail address), password 14 characters'));
      expect(t, isNot(contains(tPw)));
      expect(t, isNot(contains(tUser)));
    });

    test('offered note: one merged header, qop, algorithm, stale', () {
      expect(rtspOfferedNote(null), '');
      expect(
        rtspOfferedNote('Digest realm="r", nonce="n", qop="auth", algorithm=SHA-256, stale=true, Basic realm="r"'),
        'Digest (realm "r", algorithm SHA-256, qop auth, stale), Basic (realm "r")',
      );
      expect(rtspOfferedNote('Basic realm="x y"'), 'Basic (realm "x y")');
    });

    test('a wrong password: one try only, 401, no second wrong try on this connection', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      final r = await rtspDescribeDetail(cam.url(password: 'nope'));
      expect(r.status, 401);
      expect(cam.requests.where((q) => q['authorization']!.isNotEmpty).length, 1);
    });
  });

  group('refused logins: an escalating pause (2 → 10 → 30 min), then a lock suspicion', () {
    test('what the camera sees, and what the bridge says', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      var now = DateTime(2026, 12, 6, 12);
      RtspStill.clock = () => now;
      final bad = cam.url(password: 'wrong');
      Future<RtspStillException> tryOnce() async =>
          (await RtspStill.grab(bad).then<Object?>((_) => null, onError: (Object e) => e))! as RtspStillException;
      int authTries() => cam.requests.where((q) => q['authorization']!.isNotEmpty).length;

      final e1 = await tryOnce();
      expect(e1.status, 401);
      expect(e1.lockSuspect, isFalse); // one refusal can be a typo
      expect(authTries(), 1);
      now = now.add(const Duration(minutes: 1));
      expect((await tryOnce()).cooldownSeconds, inInclusiveRange(1, 61));
      expect(authTries(), 1); // paused: the camera is not asked
      now = now.add(const Duration(minutes: 1, seconds: 1)); // 2 min 1 s after the first refusal
      final e2 = await tryOnce();
      expect(authTries(), 2);
      expect(e2.lockSuspect, isTrue);
      expect(e2.wireText('0.20.74'), contains('lock=1'));
      now = now.add(const Duration(minutes: 9));
      expect((await tryOnce()).cooldownSeconds, greaterThan(0)); // second pause is 10 min
      expect(authTries(), 2);
      now = now.add(const Duration(minutes: 1, seconds: 1));
      await tryOnce();
      expect(authTries(), 3);
      now = now.add(const Duration(minutes: 29));
      final e4 = await tryOnce(); // from the third refusal on: 30 min
      expect(authTries(), 3);
      expect(e4.cooldownSeconds, greaterThan(0));
      now = now.add(const Duration(minutes: 1, seconds: 1));
      await tryOnce();
      expect(authTries(), 4);
      final f = RtspBridgeFailure.parse(RemoteDeviceError(e2.wireText('0.20.74')))!;
      expect(f.lockSuspect, isTrue);
      expect(f.emailUser, isTrue); // the made-up user name is an e-mail address
    });

    test('a working login clears the count', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      var now = DateTime(2026, 12, 6, 12);
      RtspStill.clock = () => now;
      await RtspStill.grab(cam.url(password: 'wrong')).then<Object?>((_) => null, onError: (Object e) => e);
      expect(await RtspStill.grab(cam.url()), jpeg);
      now = now.add(const Duration(hours: 1));
      final e = await RtspStill.grab(cam.url(password: 'wrong')).then<Object?>((_) => null, onError: (Object e) => e);
      expect((e! as RtspStillException).lockSuspect, isFalse);
    });
  });

  group('Testaa kameran tunnukset: one DESCRIBE', () {
    test('works: 200, a single login try, the pause is cleared', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      final r = await RtspStill.check(cam.url());
      expect(r.status, 200);
      expect(r.codec, 'H.264');
      expect(cam.requests.where((q) => q['authorization']!.isNotEmpty).length, 1);
    });

    test('refused: 401 with the e-mail flag; asking again is not blocked but is counted as a lock suspicion', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      final bad = cam.url(password: 'wrong');
      final a = await RtspStill.check(bad);
      expect(a.status, 401);
      expect(a.emailUser, isTrue);
      expect(a.lockSuspect, isFalse);
      final b = await RtspStill.check(bad);
      expect(b.lockSuspect, isTrue);
      expect(cam.requests.where((q) => q['authorization']!.isNotEmpty).length, 2);
      final json = b.toJson('0.20.74');
      expect(RtspCheck.fromJson(json).lockSuspect, isTrue);
      expect(jsonEncode(json), isNot(contains('wrong')));
      expect(jsonEncode(json), isNot(contains(tUser)));
    });

    test('a camera that does not answer: -1; a password that is missing: nothing is sent', () async {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      expect((await RtspStill.check(rtspUrlWithLogin('rtsp://127.0.0.1:$port/s', 'u', 'p'), timeout: const Duration(seconds: 1))).status, -1);
      final cam = await Cam.start();
      addTearDown(cam.close);
      final r = await RtspStill.check('rtsp://${Uri.encodeComponent(tUser)}@127.0.0.1:${cam.port}/stream2');
      expect(r.status, 401);
      expect(r.passwordMissing, isTrue);
      expect(cam.requests.where((q) => q['authorization']!.isNotEmpty), isEmpty);
    });
  });

  group('the bridge makes the check', () {
    test('snapshot op with check: a small summary, no picture, the bridge version, no login in it', () async {
      final cam = await Cam.start();
      addTearDown(cam.close);
      final conn = ConnectionConfig(
        name: 'Piha',
        type: 'camera',
        settings: {
          'baseUrl': 'http://127.0.0.1',
          'username': tUser,
          'rtspSub': 'rtsp://{{host}}:${cam.port}/stream2',
        },
        secrets: {'password': 'wrong'},
      );
      final ex = RemoteExecutor(create: (cfg) => CameraDriver(cfg));
      addTearDown(ex.dispose);
      final r = await ex.run({
        'id': 'r1',
        'op': 'snapshot',
        'conn': conn.toJson(includeSecrets: true),
        'spec': {'mode': 'rtsp', 'check': true},
      });
      expect(r['ok'], isTrue, reason: '$r');
      final v = r['v'] as Map;
      expect(v['status'], 401);
      expect(v['bridge'], appVersion);
      expect(v['email'], true);
      final all = jsonEncode(r);
      for (final secret in ['wrong', tUser, tPw]) {
        expect(all, isNot(contains(secret)), reason: secret);
      }
      expect(cam.requests.where((q) => q['authorization']!.isNotEmpty).length, 1);
    });
  });

  group('plain texts', () {
    test('hints: e-mail and lock, Finnish and English, only on a refused login', () {
      final (fi, en) = rtspLoginHints(emailUser: true, lockSuspect: true);
      expect(fi, contains('Käyttäjätunnus näyttää sähköpostilta'));
      expect(fi, contains('Kameratili'));
      expect(fi, contains('odota noin 30 min'));
      expect(en, contains('looks like an e-mail address'));
      expect(en, contains('wait about 30 min'));
      expect(rtspLoginHints(), ('', ''));
      final t = rtspBridgeFailureText(
        const RtspBridgeFailure(status: 401, bridgeVersion: '0.20.74', emailUser: true, lockSuspect: true),
        host: 'h',
        bridgeName: 'Vrasto',
        version: '0.20.74',
      );
      expect(t.$1, contains('Kamera hylkäsi tunnukset'));
      expect(t.$1, contains('Kotisilta "Vrasto" (v0.20.74)'));
      expect(t.$1, contains('sähköpostilta'));
      expect(t.$1, contains('lukinnut tilin'));
      final no404 = rtspBridgeFailureText(const RtspBridgeFailure(status: 404, emailUser: true, lockSuspect: true), host: 'h');
      expect(no404.$1, isNot(contains('sähköpostilta')));
    });

    test('the check text: works / refused, this device or the bridge', () {
      final ok = cameraLoginTestText(const RtspBridgeFailure(status: 200), host: '192.168.1.35', codec: 'H264');
      expect(ok.ok, isTrue);
      expect(ok.fi, startsWith('Tunnukset kelpaavat'));
      expect(ok.fi, contains('Tämä laite kysyi'));
      final viaBridge = cameraLoginTestText(
        const RtspBridgeFailure(status: 401, bridgeVersion: '0.20.74'),
        host: '192.168.1.35',
        local: false,
        bridgeName: 'Vrasto',
        version: '0.20.74',
      );
      expect(viaBridge.ok, isFalse);
      expect(viaBridge.fi, contains('Kotisilta "Vrasto" (v0.20.74) yritti'));
      final here = cameraLoginTestText(const RtspBridgeFailure(status: -1), host: '192.168.1.35');
      expect(here.fi, contains('Tämä laite ei saa yhteyttä kameraan'));
      expect(here.fi, isNot(contains('kotisilta')));
    });
  });
}
