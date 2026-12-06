// MPL-39 / R787 – camera video through a home bridge: RTSP Digest and Basic login against a mock RTSP
// server (401 challenge, then success), percent-encoded passwords, the refused-login pause, the routing
// decision (direct or bridge) and the plain error texts. Real loopback sockets, no real camera.
import 'dart:async';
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
import 'package:molaplan/remote/e2e.dart';
import 'package:molaplan/remote/executor.dart';
import 'package:molaplan/remote/protocol.dart';
import 'package:molaplan/remote/remote_client.dart';
import 'package:molaplan/remote/router.dart';
import 'package:molaplan/state/place_locator.dart';
import 'package:molaplan/version.dart';

// A made-up password with every character that breaks a naive address: @ : / % # ? space " and é.
const kPw = 'p@ss:w/rd%41#?x "q"é';
const kUser = 'camuser';
const sdp = 'v=0\r\ns=Tapo\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\n';

String _md5(String s) => c.md5.convert(utf8.encode(s)).toString();

/// A camera that asks for a login like a Tapo / Hikvision / Dahua does.
class AuthCam {
  AuthCam._(this.server, this.mode, this.user, this.password, this.closeAfter401, this.staleFirst);
  final ServerSocket server;

  /// digest | digest-qop | digest-sess | basic | merged (Basic and Digest offered) | none
  final String mode;
  final String user, password;
  final bool closeAfter401;

  /// The first Digest answer gets "401 stale=true" with a fresh nonce.
  final bool staleFirst;
  var connections = 0;
  var requests = 0;
  var authenticated = 0; // requests that carried an Authorization header
  var wrongLogins = 0;
  final uris = <String>[];
  var _nonceN = 0;
  var _staleDone = false;
  int get port => server.port;

  static Future<AuthCam> start(
    String mode, {
    String user = kUser,
    String password = kPw,
    bool closeAfter401 = false,
    bool staleFirst = false,
  }) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final cam = AuthCam._(s, mode, user, password, closeAfter401, staleFirst);
    s.listen(cam._on);
    return cam;
  }

  String _nonce() => 'nonce${_nonceN}abcdef';

  String _challenge({bool stale = false}) {
    final digest = switch (mode) {
      'digest-qop' => 'Digest realm="TP-LINK IP-Camera", qop="auth", nonce="${_nonce()}"${stale ? ', stale=TRUE' : ''}',
      'digest-sess' =>
        'Digest realm="TP-LINK IP-Camera", qop="auth", algorithm=MD5-sess, nonce="${_nonce()}"',
      _ => 'Digest realm="TP-LINK IP-Camera", nonce="${_nonce()}"${stale ? ', stale=TRUE' : ''}',
    };
    return switch (mode) {
      'basic' => 'WWW-Authenticate: Basic realm="cam"\r\n',
      'merged' => 'WWW-Authenticate: Basic realm="other"\r\nWWW-Authenticate: $digest\r\n',
      _ => 'WWW-Authenticate: $digest\r\n',
    };
  }

  /// null = fine, 'stale' = right login but old nonce, anything else = wrong.
  String? _check(String method, String uri, String auth) {
    if (auth.toLowerCase().startsWith('basic ')) {
      if (mode != 'basic' && mode != 'merged') return 'basic not offered';
      return utf8.decode(base64Decode(auth.substring(6))) == '$user:$password' ? null : 'wrong basic';
    }
    final ch = DigestChallenge.parse(auth)!.params; // reuse the parser: the header has the same shape
    if (ch['username'] != user) return 'user';
    if (ch['uri'] != uri) return 'uri ${ch['uri']} != $uri';
    final alg = (ch['algorithm'] ?? 'MD5').toUpperCase();
    var ha1 = _md5('$user:${ch['realm']}:$password');
    if (alg == 'MD5-SESS') ha1 = _md5('$ha1:${ch['nonce']}:${ch['cnonce']}');
    final ha2 = _md5('$method:$uri');
    final want = ch.containsKey('qop')
        ? _md5('$ha1:${ch['nonce']}:${ch['nc']}:${ch['cnonce']}:${ch['qop']}:$ha2')
        : _md5('$ha1:${ch['nonce']}:$ha2');
    if (want != ch['response']) return 'response';
    if (ch['nonce'] != _nonce()) return 'stale';
    return null;
  }

  void _on(Socket sock) {
    connections++;
    var buf = '';
    var closed = false;
    sock.listen((d) {
      buf += latin1.decode(d);
      while (!closed && buf.contains('\r\n\r\n')) {
        final i = buf.indexOf('\r\n\r\n');
        final head = buf.substring(0, i);
        buf = buf.substring(i + 4);
        requests++;
        final lines = head.split('\r\n');
        final parts = lines.first.split(' ');
        final method = parts[0], uri = parts[1];
        uris.add(uri);
        final cseq = lines.firstWhere((l) => l.toLowerCase().startsWith('cseq:')).split(':').last.trim();
        final auth = lines.where((l) => l.toLowerCase().startsWith('authorization:')).firstOrNull;
        String? verdict;
        var forceStale = false;
        if (mode != 'none') {
          if (auth != null && staleFirst && !_staleDone) {
            _staleDone = true;
            _nonceN++;
            forceStale = true;
            authenticated++;
            verdict = 'stale';
          } else if (auth == null) {
            verdict = 'none';
          } else {
            authenticated++;
            verdict = _check(method, uri, auth.substring(auth.indexOf(':') + 1).trim());
            if (verdict != null && verdict != 'stale') wrongLogins++;
          }
        }
        String reply;
        if (verdict == null) {
          reply =
              'RTSP/1.0 200 OK\r\nCSeq: $cseq\r\nServer: Tapo-RTSP\r\nContent-Type: application/sdp\r\n'
              'Content-Length: ${sdp.length}\r\n\r\n$sdp';
        } else if (forceStale) {
          reply = 'RTSP/1.0 401 Unauthorized\r\nCSeq: $cseq\r\n${_challenge(stale: true)}\r\n';
        } else {
          reply = 'RTSP/1.0 401 Unauthorized\r\nCSeq: $cseq\r\n${_challenge()}\r\n';
        }
        sock.add(latin1.encode(reply));
        if (closeAfter401 && verdict != null) {
          closed = true;
          sock.close();
        }
      }
    }, onError: (_) {});
  }

  String url({String? user, String? password}) =>
      rtspUrlWithLogin('rtsp://127.0.0.1:$port/stream2', user ?? this.user, password ?? this.password);

  Future<void> close() => server.close();
}

class _Bridge extends RemoteClient {
  _Bridge(this.handler)
    : super(
        PairedHome(
          relay: 'http://127.0.0.1:9',
          home: 'a' * 32,
          dev: '1' * 16,
          seed: b64(List.filled(32, 1)),
          bridgePub: b64(List.filled(32, 2)),
          token: 't',
          name: 'Kaukainen',
        ),
      );
  final FutureOr<Object?> Function(String op, Map<String, dynamic>? spec) handler;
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
    return handler(op, spec);
  }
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

  group('the login in an RTSP address', () {
    test('every awkward character in a password survives encoding and decoding', () {
      final u = rtspUrlWithLogin('rtsp://192.168.1.35:554/stream2', kUser, kPw);
      expect(Uri.parse(u).host, '192.168.1.35'); // the password did not leak into the host
      final l = RtspLogin.of(u);
      expect(l.user, kUser);
      expect(l.password, kPw);
      expect(rtspUrlNoLogin(u), 'rtsp://192.168.1.35:554/stream2');
    });

    test('cameraRtspUrl (what the bridge builds from the synced account) encodes the same way', () {
      final u = cameraRtspUrl({
        'baseUrl': 'http://192.168.1.35',
        'rtsp': 'rtsp://{{host}}:554/stream1',
        'rtspSub': 'rtsp://{{host}}:554/stream2',
        'username': kUser,
        'password': kPw,
      }, sub: true)!;
      final l = RtspLogin.of(u);
      expect((l.user, l.password), (kUser, kPw));
      expect(Uri.parse(u).path, '/stream2');
    });

    test('notes never hold the login; a missing password is recognised', () {
      expect(RtspLogin.of('rtsp://$kUser:$kPw@h/x'.replaceAll(kPw, Uri.encodeComponent(kPw))).note, isNot(contains(kUser)));
      expect(RtspLogin.of('rtsp://admin@h/x').passwordMissing, isTrue);
      expect(RtspLogin.of('rtsp://h/x').isEmpty, isTrue);
      expect(RtspLogin.of('rtsp://u:100%@h/x').password, '100%'); // malformed percent sequence kept as typed
    });
  });

  group('RTSP login: 401 challenge, then success', () {
    for (final mode in ['digest', 'digest-qop', 'digest-sess', 'basic', 'merged']) {
      test('$mode with a password full of special characters', () async {
        final cam = await AuthCam.start(mode);
        addTearDown(cam.close);
        final r = await rtspDescribeDetail(cam.url());
        expect(r.status, 200, reason: 'wrong logins seen: ${cam.wrongLogins}, uris: ${cam.uris}');
        expect(r.scheme, mode == 'basic' ? 'basic' : 'digest');
        expect(r.codec, 'H.264');
        expect(cam.wrongLogins, 0);
        // the request address never carries the login (Digest is computed for this exact address)
        expect(cam.uris.every((u) => !u.contains('@') && !u.contains(kUser)), isTrue, reason: '${cam.uris}');
      });
    }

    test('a camera that hangs up after the 401 gets the answer on a new connection', () async {
      final cam = await AuthCam.start('digest', closeAfter401: true);
      addTearDown(cam.close);
      final r = await rtspDescribeDetail(cam.url());
      expect(r.status, 200);
      expect(r.reconnected, isTrue);
      expect(cam.connections, 2);
    });

    test('a stale nonce is answered with the fresh one – that is not a wrong password', () async {
      final cam = await AuthCam.start('digest-qop', staleFirst: true);
      addTearDown(cam.close);
      final r = await rtspDescribeDetail(cam.url());
      expect(r.status, 200);
      expect(cam.authenticated, 2);
    });

    test('a wrong password is tried ONCE (no Basic second try, no repeats): cameras lock the account', () async {
      final cam = await AuthCam.start('merged');
      addTearDown(cam.close);
      final r = await rtspDescribeDetail(cam.url(password: 'wrong'));
      expect(r.status, 401);
      expect(cam.authenticated, 1);
    });

    test('the technical lines hold neither the user name nor the password', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      final pre = await rtspPreflight(cam.url());
      final text = pre.tech.join('\n');
      expect(text, contains('Digest'));
      expect(text, contains('TP-LINK IP-Camera'));
      expect(text, isNot(contains(kUser)));
      expect(text, isNot(contains('p@ss')));
      expect(text, isNot(contains(Uri.encodeComponent(kPw))));
    });
  });

  group('a still picture: refused login, pause, missing password', () {
    test('401 says so, names no ffmpeg, and the camera is left alone for a while', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      var now = DateTime(2026, 12, 6, 12);
      RtspStill.clock = () => now;
      final bad = cam.url(password: 'wrong');
      RtspStillException? first;
      try {
        await RtspStill.grab(bad);
      } on RtspStillException catch (e) {
        first = e;
      }
      expect(first!.status, 401);
      expect(first.message, contains('refused the login'));
      expect(first.message, isNot(contains('ffmpeg')));
      expect(first.cooldownSeconds, 0);
      final requestsAfterFirst = cam.requests;
      // five more tries within the pause never reach the camera
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(seconds: 3));
        final e = await RtspStill.grab(bad).then<Object?>((_) => null, onError: (Object e) => e);
        expect(e, isA<RtspStillException>());
        expect((e! as RtspStillException).status, 401);
        expect((e as RtspStillException).cooldownSeconds, greaterThan(0));
      }
      expect(cam.requests, requestsAfterFirst);
      // the pause ends: the camera is asked again
      now = now.add(const Duration(minutes: 3));
      await RtspStill.grab(bad).then<Object?>((_) => null, onError: (Object e) => e);
      expect(cam.requests, greaterThan(requestsAfterFirst));
      // a corrected password is a different address: no waiting
      expect(await RtspStill.grab(cam.url()), jpeg);
    });

    test('a user name with no password says the password is missing (not "refused")', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      final e = await RtspStill.grab('rtsp://$kUser@127.0.0.1:${cam.port}/stream2').then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      expect(e, isA<RtspStillException>());
      final x = e! as RtspStillException;
      expect(x.status, 401);
      expect(x.passwordMissing, isTrue);
      expect(x.message, contains('no camera password'));
      expect(cam.authenticated, 0); // nothing was sent that could count as a wrong try
    });

    test('no decoder is the only case that is flagged as such', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      RtspStill.ffmpegOverride = (_, _) async => null;
      final e = await RtspStill.grab(cam.url()).then<Object?>((_) => null, onError: (Object e) => e);
      expect((e! as RtspStillException).noDecoder, isTrue);
    });

    test('requests for one address share a single RTSP session', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      final all = await Future.wait([for (var i = 0; i < 4; i++) RtspStill.grabShared(cam.url())]);
      expect(all.every((b) => b.length == jpeg.length), isTrue);
      expect(cam.connections, 1);
      await RtspStill.grabShared(cam.url()); // within the sharing window: still the same picture
      expect(cam.connections, 1);
    });
  });

  group('the bridge: the login arrives with the connection, the failure names the bridge', () {
    ConnectionConfig tapo(AuthCam cam, {String password = kPw}) => ConnectionConfig(
      name: 'Piha',
      type: 'camera',
      settings: {
        'baseUrl': 'http://127.0.0.1',
        'username': kUser,
        'auth': 'digest',
        'rtsp': 'rtsp://{{host}}:${cam.port}/stream1',
        'rtspSub': 'rtsp://{{host}}:${cam.port}/stream2',
      },
      secrets: {if (password.isNotEmpty) 'password': password},
    );

    Future<Map<String, dynamic>> snap(RemoteExecutor ex, ConnectionConfig conn) => ex.run({
      'id': 'r1',
      'op': 'snapshot',
      'conn': conn.toJson(includeSecrets: true),
      'spec': {'mode': 'rtsp', 'stream': 0},
    });

    test('a Digest camera with a special-character password: the bridge makes the picture', () async {
      final cam = await AuthCam.start('digest-qop');
      addTearDown(cam.close);
      String? played;
      RtspStill.ffmpegOverride = (u, _) async {
        played = u;
        return jpeg;
      };
      final ex = RemoteExecutor(create: (cfg) => CameraDriver(cfg));
      addTearDown(ex.dispose);
      final r = await snap(ex, tapo(cam));
      expect(r['ok'], isTrue, reason: '$r');
      expect(RtspLogin.of(played!).password, kPw); // what a player is given decodes to the real password
    });

    test('a refused login: the answer names the bridge version, carries the status and no login', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      final ex = RemoteExecutor(create: (cfg) => CameraDriver(cfg));
      addTearDown(ex.dispose);
      final r = await snap(ex, tapo(cam, password: 'wrong'));
      expect(r['ok'], isFalse);
      final text = r['e'] as String;
      expect(text, startsWith('RTSP still: the camera refused the login (RTSP 401)'));
      expect(text, contains('bridge=$appVersion'));
      for (final secret in ['wrong', kUser, kPw, Uri.encodeComponent(kPw)]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      final f = RtspBridgeFailure.parse(RemoteDeviceError(text))!;
      expect(f.status, 401);
      expect(f.bridgeVersion, appVersion);
      expect(f.passwordMissing, isFalse);
      expect(f.tech.join('\n'), contains('RTSP DESCRIBE 127.0.0.1:${cam.port}/stream2: 401'));
    });

    test('an account whose password never reached the bridge: "password missing", nothing sent to the camera', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      final ex = RemoteExecutor(create: (cfg) => CameraDriver(cfg));
      addTearDown(ex.dispose);
      final r = await snap(ex, tapo(cam, password: ''));
      final f = RtspBridgeFailure.parse(RemoteDeviceError(r['e'] as String))!;
      expect(f.status, 401);
      expect(f.passwordMissing, isTrue);
      expect(cam.authenticated, 0);
    });

    test('a bridge older than v0.20.73 sends the plain line only: status is still read from it', () {
      final f = RtspBridgeFailure.parse(
        RemoteDeviceError('RTSP still: the camera refused the login (RTSP 401)'),
      )!;
      expect(f.status, 401);
      expect(f.bridgeVersion, '');
      expect(RtspBridgeFailure.parse(RemoteDeviceError('RTSP still: the camera does not answer (timeout)'))!.status, -1);
      expect(RtspBridgeFailure.parse(RemoteDeviceError('Camera: HTTP 500')), isNull);
    });
  });

  group('R787 the routing decision', () {
    CameraRouteDecision d({
      bool bridge = true,
      bool awayNet = false,
      BridgeWhere where = BridgeWhere.unknown,
      String? here,
      Set<String> cam = const {'a'},
      bool unreachable = false,
      bool rtsp = true,
    }) => decideCameraRoute(
      hasBridgeRoute: bridge,
      awayByNetwork: awayNet,
      bridgeWhere: where,
      locatedPlaceId: here,
      cameraPlaceIds: cam,
      unreachableRecently: unreachable,
      rtspSupported: rtsp,
    );

    test('this device is in another place than the camera: bridge, no direct attempt', () {
      final x = d(here: 'b', where: BridgeWhere.unknown);
      expect(x.viaBridge, isTrue);
      expect(x.reason, contains('another place'));
    });

    test("the camera's home bridge is in another place: bridge", () {
      expect(d(where: BridgeWhere.elsewhere).viaBridge, isTrue);
    });

    test('the same private addresses in two places do not fool it: located elsewhere beats an equal subnet', () {
      // awayByNetwork is false (192.168.1.x here as well) – the located place still says "away".
      expect(d(awayNet: false, here: 'b', where: BridgeWhere.elsewhere).viaBridge, isTrue);
    });

    test('the camera address is not on this network: bridge', () {
      expect(d(awayNet: true).viaBridge, isTrue);
    });

    test('in the camera place, or its bridge on this network: direct first', () {
      expect(d(here: 'a').viaBridge, isFalse);
      expect(d(where: BridgeWhere.here, awayNet: true).viaBridge, isFalse);
      expect(d().viaBridge, isFalse); // nothing known yet: as before, direct first
    });

    test('no bridge: direct is all there is', () {
      expect(d(bridge: false, here: 'b', where: BridgeWhere.elsewhere).viaBridge, isFalse);
    });

    test('did not answer a moment ago, or no video player on this platform: bridge', () {
      expect(d(unreachable: true).viaBridge, isTrue);
      expect(d(rtsp: false).viaBridge, isTrue);
    });
  });

  group('R787 the driver goes straight to the bridge when away', () {
    test('viaBridge: no direct attempt (the local camera never sees a connection); bridge makes the pictures', () async {
      final cam = await AuthCam.start('digest');
      addTearDown(cam.close);
      final bridge = _Bridge((op, spec) => jpeg);
      final router = RemoteRouter()..client = bridge;
      final conn = ConnectionConfig(
        name: 'Piha',
        type: 'camera',
        settings: {
          'baseUrl': 'http://127.0.0.1',
          'username': kUser,
          'rtsp': 'rtsp://{{host}}:${cam.port}/stream1',
          'rtspSub': 'rtsp://{{host}}:${cam.port}/stream2',
        },
        secrets: {'password': kPw},
      );
      final d = router.wrap(conn) as RoutedCameraDriver;
      final got = await d.rtspStills(viaBridge: true).first;
      expect(got, jpeg);
      expect(bridge.calls, ['snapshot']);
      expect(cam.connections, 0);
    });

    test('a refused login is reported once and the polling stops', () async {
      final bridge = _Bridge((op, spec) => throw RemoteDeviceError(
        'RTSP still: the camera refused the login (RTSP 401)\nmolaplan-rtsp: status=401; bridge=$appVersion\ntech: RTSP DESCRIBE x: 401',
      ));
      final router = RemoteRouter()
        ..client = bridge
        ..remoteCameraSeconds = 1;
      final conn = ConnectionConfig(
        name: 'Piha',
        type: 'camera',
        settings: {'baseUrl': 'http://127.0.0.1', 'username': kUser, 'rtsp': 'rtsp://{{host}}:9/stream1'},
        secrets: {'password': 'x'},
      );
      final d = router.wrap(conn) as RoutedCameraDriver;
      final errors = <Object>[];
      final sub = d.rtspStills(viaBridge: true).listen((_) {}, onError: errors.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(errors, hasLength(1));
      expect(RtspBridgeFailure.parse(errors.single)!.login, isTrue);
      expect(bridge.calls, ['snapshot']);
    });
  });

  group('R787 plain texts', () {
    test('401: the exact Finnish sentence, the bridge and its version, no ffmpeg hint', () {
      final (fi, en) = rtspBridgeFailureText(
        const RtspBridgeFailure(status: 401, bridgeVersion: '0.20.73'),
        host: '192.168.1.35',
        bridgeName: 'Kaukainen',
        version: '0.20.73',
      );
      expect(fi, contains('Kamera hylkäsi tunnukset – tarkista käyttäjätunnus ja salasana (kameratili)'));
      expect(fi, contains('Kotisilta "Kaukainen" (v0.20.73)'));
      expect(fi, isNot(contains('ffmpeg')));
      expect(fi, isNot(contains('Päivitä kotisilta')));
      expect(en, isNot(contains('ffmpeg')));
    });

    test('an old bridge: "Päivitä kotisilta" and its version is shown', () {
      final (fi, _) = rtspBridgeFailureText(
        const RtspBridgeFailure(status: 401),
        host: 'h',
        bridgeName: 'Vanha',
        version: '0.20.70',
      );
      expect(fi, contains('Päivitä kotisilta'));
      expect(fi, contains('v0.20.70'));
      final (fiNone, _) = rtspBridgeFailureText(const RtspBridgeFailure(status: 0), host: 'h', version: '');
      expect(fiNone, contains('Päivitä kotisilta'));
      expect(fiNone, contains('alle v0.20.67'));
      final (fiTooOld, _) = rtspBridgeTooOldText(bridgeName: 'Vanha', version: '0.20.10');
      expect(fiTooOld, contains('päivitä kotisilta'));
      expect(bridgeOlderThan('0.20.10', rtspBridgeMinVersion), isTrue);
      expect(bridgeOlderThan('0.20.16', rtspBridgeMinVersion), isFalse);
      expect(bridgeOlderThan(null, rtspBridgeMinVersion), isFalse);
    });

    test('ffmpeg is mentioned only when the bridge really has no decoder', () {
      const other = RtspBridgeFailure(status: 0, bridgeVersion: '0.20.73');
      expect(rtspBridgeFailureText(other, host: 'h', version: '0.20.73').$1, isNot(contains('ffmpeg')));
      const dec = RtspBridgeFailure(status: 0, noDecoder: true, bridgeVersion: '0.20.73');
      expect(rtspBridgeFailureText(dec, host: 'h', version: '0.20.73').$1, contains('ffmpeg'));
    });

    test('password missing, cooldown, unreachable and 404 each have their own sentence', () {
      String t(RtspBridgeFailure f) => rtspBridgeFailureText(f, host: '192.168.1.35', version: '0.20.73').$1;
      expect(t(const RtspBridgeFailure(status: 401, passwordMissing: true)), contains('salasana puuttuu'));
      expect(t(const RtspBridgeFailure(status: 401, cooldownSeconds: 90)), contains('90 sekuntiin'));
      expect(t(const RtspBridgeFailure(status: -1)), contains('ei saa yhteyttä kameraan (192.168.1.35)'));
      expect(t(const RtspBridgeFailure(status: 404)), contains('RTSP 404'));
    });
  });
}
