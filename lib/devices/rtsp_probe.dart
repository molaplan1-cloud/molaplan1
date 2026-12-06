/// Checks an RTSP address and its login with one DESCRIBE (no video is decoded).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../drivers/digest_auth.dart';
import 'rtsp_auth.dart';

/// Returns the RTSP status code (200 = video available, 401 = login refused).
/// Throws a SocketException/TimeoutException when the camera does not answer.
Future<int> rtspDescribe(String url, {Duration timeout = const Duration(seconds: 5)}) async =>
    (await rtspDescribeDetail(url, timeout: timeout)).status;

/// One DESCRIBE answer: the status and what the server calls itself (no login inside).
class RtspReply {
  const RtspReply(
    this.status, {
    this.server = '',
    this.basicRetried = false,
    this.sdp = '',
    this.codec = '',
    this.scheme = '',
    this.realm = '',
    this.loginNote = '',
    this.reconnected = false,
    this.passwordMissing = false,
    this.loginGiven = false,
    this.offered = '',
    this.emailUser = false,
  });
  final int status;

  /// What the camera's 401 offered, e.g. `Basic (realm "x"), Digest (realm "x", algorithm MD5 (default), qop none)`.
  final String offered;

  /// The user name in the address looks like an e-mail address.
  final bool emailUser;

  /// How the answer was authenticated: 'digest', 'basic' or 'none' (no login was sent).
  final String scheme;

  /// Realm of a Digest challenge (the camera's own name for the account area, not a secret).
  final String realm;

  /// Secret-free line about the login that was in the address (see [RtspLogin.note]).
  final String loginNote;

  /// The camera closed the connection after the 401 and the login went on a new connection.
  final bool reconnected;

  /// The address had a user name but no password.
  final bool passwordMissing;

  /// The address carried a login (user name and/or password).
  final bool loginGiven;
  final String server;

  /// The first answer was neither 200 nor 401 although a login was given, so the request was
  /// repeated with the login sent up front (Basic) – some servers (Sonoff: 454) never send a
  /// challenge.
  final bool basicRetried;

  /// SDP body of a 200 answer (no login inside). Used to read the video codec.
  final String sdp;

  /// Video codec from the SDP (e.g. H.265, H.264). Empty when unknown.
  final String codec;
  @override
  String toString() =>
      'RTSP $status${server.isEmpty ? '' : ' ($server)'}'
      '${codec.isEmpty ? '' : ', codec $codec'}'
      '${basicRetried ? ', retried with login' : ''}';
}

/// Video codec label from an SDP body (e.g. H.265, H.264). Empty when unknown.
String sdpVideoCodec(String sdp) {
  if (sdp.trim().isEmpty) return '';
  final sections = sdp.split(RegExp(r'(?=^m=)', multiLine: true));
  String scan(String block) {
    final m = RegExp(r'^a=rtpmap:\d+\s+([A-Za-z0-9.\-]+)/', multiLine: true, caseSensitive: false).firstMatch(block);
    return m == null ? '' : sdpCodecLabel(m.group(1)!);
  }

  for (final s in sections) {
    if (s.toLowerCase().startsWith('m=video')) {
      final c = scan(s);
      if (c.isNotEmpty) return c;
    }
  }
  return scan(sdp);
}

/// Normalizes an SDP / player codec name to a short label (H.265, H.264, …).
String sdpCodecLabel(String name) {
  final k = name.toUpperCase().replaceAll(RegExp(r'[.\-]'), '');
  return switch (k) {
    'H265' || 'HEVC' || 'H265M' => 'H.265',
    'H264' || 'AVC1' || 'AVC' || 'H264M' => 'H.264',
    'JPEG' || 'MJPEG' => 'MJPEG',
    'MP4VES' || 'MPEG4' => 'MPEG-4',
    'VP8' => 'VP8',
    'VP9' => 'VP9',
    'AV1' => 'AV1',
    _ => name.toUpperCase(),
  };
}

/// Codec mentioned in libmpv / media_kit player logs (hevc_mediacodec, "Video … (h264 …)", …).
String codecFromPlayerLogs(Iterable<String> logs) {
  final t = logs.join('\n').toLowerCase();
  if (RegExp(r'hevc|\bh\.?265\b').hasMatch(t)) return 'H.265';
  if (RegExp(r'\bh\.?264\b|\bavc').hasMatch(t)) return 'H.264';
  return '';
}

/// The player reported that the video decoder did not open (often a failed hwdec that can still
/// fall back, or a codec this build cannot decode).
bool isRtspCodecError(String e) {
  final t = e.toLowerCase();
  return t.contains('could not open codec') || t.contains('no decoder') || t.contains('decoder not found');
}

/// User-facing copy when the camera's video codec cannot be played on this device.
(String fi, String en) rtspUnsupportedCodecCopy(String codec) {
  if (codec == 'H.265') {
    return (
      'Kameran videomuotoa (H.265) ei voi toistaa tällä laitteella – kokeile alivirtaa tai vaihda kameran asetuksista H.264',
      "This device cannot play the camera's video format (H.265) – try the sub-stream, or switch the camera to H.264 in its settings",
    );
  }
  if (codec.isNotEmpty) {
    return (
      'Kameran videomuotoa ($codec) ei voi toistaa tällä laitteella',
      "This device cannot play the camera's video format ($codec)",
    );
  }
  return (
    'Kameran videota ei voi toistaa tällä laitteella (dekooderi ei avautunut)',
    'This device cannot play the camera video (the decoder did not open)',
  );
}

/// Secret-free network line for technical details. Any RTSP status response proves that the
/// camera answered from this device's network, even if the stream URL or session was rejected.
String rtspNetworkNote({
  required bool bridgeConfigured,
  required bool awayFromBridge,
  required bool cameraAnsweredHere,
}) {
  final bridge = bridgeConfigured ? 'configured' : 'none';
  if (cameraAnsweredHere) {
    return "network: bridge $bridge, camera answered on this device's local network";
  }
  if (awayFromBridge) {
    return "network: bridge $bridge, this device is away from the camera's local network";
  }
  return 'network: bridge $bridge, camera network is local or not yet checked';
}

String _rtspUrlOf(Uri u) => u.toString().replaceFirst('rtsp://@', 'rtsp://');

/// Alternate RTSP addresses to try when the main stream's codec cannot be decoded: the official
/// sub-stream, and known aliases (some firmwares answer on `/av_stream0/sec` as well as the
/// documented `/av_stream/ch0`).
List<String> rtspCodecFallbacks(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return const [];
  final out = <String>[];
  void addUri(Uri n) {
    final s = _rtspUrlOf(n);
    if (s != url && !out.contains(s)) out.add(s);
  }

  void addPath(String path) => addUri(u.replace(path: path));

  const sonoffAlias = <String, List<String>>{
    '/av_stream0/sec': ['/av_stream/ch1', '/av_stream1/sec', '/av_stream/ch0'],
    '/av_stream1/sec': ['/av_stream/ch1', '/av_stream/ch0'],
    '/av_stream0': ['/av_stream/ch1', '/av_stream/ch0'],
    '/av_stream1': ['/av_stream/ch1'],
    '/av_stream/ch0': ['/av_stream/ch1'],
  };
  for (final p in sonoffAlias[u.path] ?? const <String>[]) {
    addPath(p);
  }
  final hik = RegExp(r'^(.*/Streaming/Channels/)(\d)01$').firstMatch(u.path);
  if (hik != null) addPath('${hik[1]}${hik[2]}02');
  if (u.path.endsWith('_main')) addPath(u.path.replaceFirst(RegExp(r'_main$'), '_sub'));
  if (u.path.endsWith('/stream1')) addPath(u.path.replaceFirst(RegExp(r'/stream1$'), '/stream2'));
  if (u.path.contains('/h264/ch1/main/')) addPath(u.path.replaceFirst('/h264/ch1/main/', '/h264/ch1/sub/'));
  if (u.query.contains('subtype=0')) {
    addUri(u.replace(query: u.query.replaceFirst('subtype=0', 'subtype=1')));
  }
  return out;
}

/// Play order: the main address, then a stored sub-stream (ONVIF profile 2 / settings), then
/// path aliases. Duplicates are dropped.
List<String> rtspPlayQueue(String main, {String? storedSub}) {
  final q = <String>[main];
  void add(String? u) {
    if (u != null && u.isNotEmpty && !q.contains(u)) q.add(u);
  }

  add(storedSub);
  for (final a in rtspCodecFallbacks(main)) {
    add(a);
  }
  return q;
}

/// One RTSP connection that answers DESCRIBE requests (a camera that closes the connection after
/// a 401 is reconnected by the caller).
class _RtspLink {
  _RtspLink(this.sock, this.lines);
  final Socket sock;
  final StreamIterator<String> lines;

  static Future<_RtspLink> open(String host, int port, Duration timeout) async {
    final sock = await Socket.connect(host, port, timeout: timeout);
    return _RtspLink(sock, StreamIterator(sock.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter())));
  }

  /// Sends one DESCRIBE; throws [SocketException] ('RTSP: closed') when the server hung up.
  Future<(int, Map<String, String>, String)> describe(String uri, int cseq, String? auth, Duration timeout) async {
    sock.write(
      'DESCRIBE $uri RTSP/1.0\r\nCSeq: $cseq\r\nAccept: application/sdp\r\nUser-Agent: Molaplan\r\n'
      '${auth == null ? '' : 'Authorization: $auth\r\n'}\r\n',
    );
    await sock.flush();
    if (!await lines.moveNext().timeout(timeout)) throw const SocketException('RTSP: closed');
    final status = int.tryParse(lines.current.split(' ').elementAtOrNull(1) ?? '') ?? 0;
    final headers = <String, String>{};
    var length = 0;
    while (await lines.moveNext().timeout(timeout)) {
      final l = lines.current;
      if (l.isEmpty) break;
      final i = l.indexOf(':');
      if (i > 0) {
        final k = l.substring(0, i).trim().toLowerCase();
        final v = l.substring(i + 1).trim();
        headers[k] = headers.containsKey(k) ? '${headers[k]}, $v' : v;
        if (k == 'content-length') length = int.tryParse(v) ?? 0;
      }
    }
    final sdp = StringBuffer();
    var read = 0;
    while (read < length && await lines.moveNext().timeout(timeout)) {
      if (sdp.isNotEmpty) sdp.write('\r\n');
      sdp.write(lines.current);
      read += lines.current.length + 2;
    }
    return (status, headers, sdp.toString());
  }

  void close() => sock.destroy();
}

/// [rtspDescribe] with the server name. Answers a login challenge itself (MPL-39):
///  * `WWW-Authenticate: Digest` (MD5, MD5-sess, SHA-256, with or without `qop`) → a Digest answer
///    computed for this exact request address; a `stale=true` challenge is answered again with the
///    fresh nonce (that is not a wrong password);
///  * `Basic` → `Authorization: Basic`;
///  * no challenge at all although a login is given (Sonoff: 454) → the login is sent up front (Basic).
/// The login is read from the address and percent-decoded, so `@ : / % #` in a password work. A
/// camera that closes the connection after the 401 is reconnected. No login is sent at all when the
/// address has none, and a wrong password is tried once only (cameras lock the account after a few).
Future<RtspReply> rtspDescribeDetail(String url, {Duration timeout = const Duration(seconds: 5)}) async {
  final u = Uri.parse(url);
  final login = RtspLogin.of(u);
  final clean = rtspUrlNoLogin(url);
  final host = u.host;
  final port = u.hasPort ? u.port : 554;
  _RtspLink? link;
  var cseq = 0;
  var reconnected = false;

  Future<(int, Map<String, String>, String)> describe(String? auth) async {
    for (var attempt = 0;; attempt++) {
      final fresh = link == null;
      link ??= await _RtspLink.open(host, port, timeout);
      try {
        return await link!.describe(clean, ++cseq, auth, timeout);
      } on SocketException {
        link?.close();
        link = null;
        // A reused connection that the camera closed: once more on a new connection.
        if (fresh || attempt >= 1 || auth == null) rethrow;
        reconnected = true;
      }
    }
  }

  try {
    var (status, headers, sdp) = await describe(null);
    final hasLogin = !login.isEmpty && !login.passwordMissing;
    var retried = false;
    var scheme = 'none';
    var realm = '';
    final offered = rtspOfferedNote(headers['www-authenticate']);
    if (status == 401 && hasLogin) {
      final wa = headers['www-authenticate'] ?? '';
      final ch = DigestChallenge.parse(wa);
      if (ch != null) {
        scheme = 'digest';
        realm = ch.realm;
        var cur = ch;
        for (var round = 0; round < 2; round++) {
          (status, headers, sdp) = await describe(
            digestAuthorization(ch: cur, username: login.user, password: login.password, method: 'DESCRIBE', uri: clean),
          );
          final again = DigestChallenge.parse(headers['www-authenticate']);
          if (status == 401 && again != null && (again.params['stale'] ?? '').toLowerCase() == 'true') {
            cur = again; // only the nonce had expired
            continue;
          }
          break;
        }
      } else {
        scheme = 'basic';
        (status, headers, sdp) = await describe(login.basicHeaderValue);
      }
    } else if (status != 200 && status != 401 && status != 404 && hasLogin) {
      // No challenge at all (e.g. Sonoff answers "454 Session Not Found" to a request without a
      // login): send the login up front.
      retried = true;
      scheme = 'basic';
      try {
        final (s2, h2, b2) = await describe(login.basicHeaderValue);
        if (s2 == 200 || s2 == 401) {
          status = s2;
          headers = h2;
          sdp = b2;
        }
      } catch (_) {
        // The server closed the connection on the second request: keep the first answer.
      }
    }
    final body = status == 200 ? sdp : '';
    return RtspReply(
      status,
      server: headers['server'] ?? '',
      basicRetried: retried,
      sdp: body,
      codec: sdpVideoCodec(body),
      scheme: scheme,
      realm: realm,
      loginNote: (!login.isEmpty || status == 401) ? login.note : '',
      reconnected: reconnected,
      passwordMissing: login.passwordMissing,
      loginGiven: !login.isEmpty,
      offered: offered,
      emailUser: login.userLooksLikeEmail,
    );
  } finally {
    link?.close();
  }
}

/// The result of checking an RTSP address before the video is opened (t331ua0).
class RtspPreflight {
  const RtspPreflight(
    this.status, {
    this.server = '',
    this.upFront = false,
    this.error = '',
    this.tech = const [],
    this.codec = '',
    this.passwordMissing = false,
    this.loginGiven = false,
    this.scheme = '',
    this.emailUser = false,
    this.offered = '',
  });

  /// The user name looks like an e-mail address (see [RtspLogin.userLooksLikeEmail]).
  final bool emailUser;

  /// What the camera's 401 offered (secret-free).
  final String offered;

  /// The address had a user name but no password (see [RtspLogin.passwordMissing]).
  final bool passwordMissing;
  final bool loginGiven;
  final String scheme;

  /// RTSP status of the DESCRIBE; -1 = the camera did not answer (see [error]).
  final int status;
  final String server;

  /// The camera answered 200 only when the login was sent up front (it sends no challenge).
  final bool upFront;
  final String error;
  final List<String> tech;

  /// Video codec from the DESCRIBE SDP (empty when unknown or the camera did not answer 200).
  final String codec;
  bool get ok => status == 200;
  bool get unreachable => status == -1;
  bool get needsLoginUpFront => upFront && status == 200;
}

/// [rtspDescribeDetail] that never throws and writes secret-free technical lines.
Future<RtspPreflight> rtspPreflight(
  String url, {
  Duration timeout = const Duration(seconds: 4),
  Future<RtspReply> Function(String url, {Duration timeout})? describe,
}) async {
  final u = Uri.tryParse(url);
  final shown = u == null ? '?' : '${u.host}:${u.hasPort ? u.port : 554}${u.path}';
  try {
    final r = await (describe ?? rtspDescribeDetail)(url, timeout: timeout);
    return RtspPreflight(
      r.status,
      server: r.server,
      upFront: r.basicRetried && r.status == 200,
      codec: r.codec,
      passwordMissing: r.passwordMissing,
      loginGiven: r.loginGiven,
      scheme: r.scheme,
      emailUser: r.emailUser,
      offered: r.offered,
      tech: [
        'RTSP DESCRIBE $shown: ${r.status}${r.server.isEmpty ? '' : ' (${r.server})'}'
            '${r.codec.isEmpty ? '' : ', codec ${r.codec}'}'
            '${r.basicRetried ? ', login sent up front' : ''}',
        if (r.offered.isNotEmpty)
          'camera offered: ${r.offered}; used: ${r.scheme == 'none' || r.scheme.isEmpty
              ? 'none (no login sent)'
              : r.scheme == 'digest'
              ? 'Digest'
              : 'Basic'}',
        if (r.loginNote.isNotEmpty)
          '${r.loginNote}${r.scheme == 'none' || r.scheme.isEmpty ? '' : ', answered with ${r.scheme == 'digest' ? 'Digest' : 'Basic'}'}'
              '${r.realm.isEmpty ? '' : ' (realm "${r.realm}")'}'
              '${r.reconnected ? ', reconnected after the 401' : ''}',
      ],
    );
  } on TimeoutException {
    return RtspPreflight(-1, error: 'timeout', tech: ['RTSP DESCRIBE $shown: no answer within ${timeout.inSeconds} s']);
  } on SocketException catch (e) {
    final why = e.osError?.message.isNotEmpty == true ? e.osError!.message : e.message;
    return RtspPreflight(-1, error: why, tech: ['RTSP DESCRIBE $shown: $why']);
  } catch (e) {
    return RtspPreflight(-1, error: '${e.runtimeType}', tech: ['RTSP DESCRIBE $shown: ${e.runtimeType}']);
  }
}
