/// A still picture (JPEG) from an RTSP stream (t331ua0): for cameras with no snapshot address, so
/// a preview works remotely and on the home bridge. Done where the stream can be reached – this
/// device or the home bridge: the app registers a media_kit grabber, anything else (the headless
/// bridge, a PC) uses `ffmpeg` when it is installed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/plat.dart';
import '../drivers/driver.dart';
import 'rtsp_auth.dart';
import 'rtsp_play.dart';
import 'rtsp_probe.dart' show rtspPreflight;

/// Grabs one JPEG from [playUrl]; returns null when this grabber cannot (try the next one).
typedef RtspStillGrabber = Future<Uint8List?> Function(String playUrl, Duration timeout);

/// A still could not be made; [status] is the RTSP status of the check (-1 = no answer, 0 = other).
class RtspStillException extends DriverException {
  RtspStillException(
    super.message, {
    this.status = 0,
    this.tech = const [],
    this.passwordMissing = false,
    this.noDecoder = false,
    this.cooldownSeconds = 0,
    this.emailUser = false,
    this.lockSuspect = false,
  });
  final int status;

  /// Secret-free technical lines of the check.
  final List<String> tech;

  /// The address had a user name but no password (the account's secrets did not reach this device).
  final bool passwordMissing;

  /// No video decoder (media_kit / ffmpeg) is available where the still was made.
  final bool noDecoder;

  /// > 0: the camera refused the login a moment ago and was not asked again (cameras lock an
  /// account after a few wrong tries); the seconds left of that pause.
  final int cooldownSeconds;

  /// The user name looks like an e-mail address (a cloud login, not a camera account).
  final bool emailUser;

  /// The camera has refused this login more than once: it may have locked the account for a while
  /// (Tapo-style cameras lock for roughly 30 minutes after repeated wrong logins).
  final bool lockSuspect;

  /// The error text that crosses the relay (the bridge sends `toString()`): the plain message first
  /// (older apps read just that), then one machine-readable line and the technical lines. Contains
  /// no login.
  String wireText(String bridgeVersion) => [
    message,
    '$wireMarker status=$status; bridge=$bridgeVersion${passwordMissing ? '; nopw=1' : ''}${noDecoder ? '; nodecoder=1' : ''}'
        '${cooldownSeconds > 0 ? '; cooldown=$cooldownSeconds' : ''}${emailUser ? '; email=1' : ''}${lockSuspect ? '; lock=1' : ''}',
    for (final t in tech) 'tech: $t',
  ].join('\n');

  static const wireMarker = 'molaplan-rtsp:';
}

/// The result of one login check ([RtspStill.check]); no secrets inside.
class RtspCheck {
  const RtspCheck({
    required this.status,
    this.codec = '',
    this.passwordMissing = false,
    this.emailUser = false,
    this.lockSuspect = false,
    this.error = '',
    this.tech = const [],
    this.bridge = '',
  });

  /// Version of the bridge that made the check ('' = this device / not reported).
  final String bridge;

  /// RTSP status; 200 = the login works, 401 = refused, -1 = the camera did not answer.
  final int status;
  final String codec;
  final bool passwordMissing, emailUser, lockSuspect;
  final String error;
  final List<String> tech;

  Map<String, dynamic> toJson(String bridgeVersion) => {
    'status': status,
    'codec': codec,
    'nopw': passwordMissing,
    'email': emailUser,
    'lock': lockSuspect,
    'error': error,
    'bridge': bridgeVersion,
    'tech': tech,
  };

  static RtspCheck fromJson(Map<dynamic, dynamic> j) => RtspCheck(
    status: (j['status'] as num?)?.toInt() ?? 0,
    codec: '${j['codec'] ?? ''}',
    passwordMissing: j['nopw'] == true,
    emailUser: j['email'] == true,
    lockSuspect: j['lock'] == true,
    error: '${j['error'] ?? ''}',
    bridge: '${j['bridge'] ?? ''}',
    tech: [for (final t in (j['tech'] as List? ?? const [])) '$t'],
  );
}

class RtspStill {
  /// Grabbers added by the app (the video player). Tried first, then [ffmpegGrabber].
  static final grabbers = <RtspStillGrabber>[];

  /// Test hook: replaces ffmpeg.
  static RtspStillGrabber? ffmpegOverride;

  /// Test hook: the clock of the pause after a refused login.
  static DateTime Function() clock = DateTime.now;

  /// How long a camera is left alone after it refused the login of an address: the first refusal
  /// 2 minutes, the second 10, every later one 30 (about as long as a camera that locked the account
  /// stays locked – asking sooner only prolongs it).
  static List<Duration> authPauses = const [
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(minutes: 30),
  ];

  /// How long a picture is shared by several requests for the same address (the home bridge serves
  /// every phone and PC that looks at the camera).
  static Duration shareFor = const Duration(milliseconds: 1500);

  // Keyed by a hash of the address (it holds the login; the map never leaves this process).
  static final _refused = <int, DateTime>{};
  /// Refusals in a row per camera account (host, port, user name – not the password): the lock a
  /// camera sets is on the account, whatever wrong password was tried.
  static final _refusals = <String, int>{};
  static String _acct(String url) {
    final u = Uri.tryParse(url);
    return '${u?.host}:${u != null && u.hasPort ? u.port : 554}|${RtspLogin.of(url).user}';
  }

  static final _inflight = <int, Future<Uint8List>>{};
  static final _recent = <int, (DateTime, Uint8List)>{};

  /// Forgets the pause and the shared pictures (tests; a changed login is a new address anyway).
  static void reset() {
    _refused.clear();
    _refusals.clear();
    _inflight.clear();
    _recent.clear();
  }

  /// [grab], shared: requests for the same address that arrive while one is running – or within
  /// [shareFor] after it – get that picture instead of opening another RTSP session.
  static Future<Uint8List> grabShared(String url, {Duration timeout = const Duration(seconds: 20)}) {
    final k = url.hashCode;
    final now = clock();
    final r = _recent[k];
    if (r != null && now.difference(r.$1) < shareFor) return Future.value(r.$2);
    final running = _inflight[k];
    if (running != null) return running;
    final f = grab(url, timeout: timeout).then((b) {
      _recent[k] = (clock(), b);
      return b;
    });
    _inflight[k] = f;
    // ignore: unawaited_futures
    f.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      _inflight.remove(k);
    });
    return f;
  }

  static Future<Uint8List> grab(String url, {Duration timeout = const Duration(seconds: 20)}) async {
    if (Plat.isWeb) throw DriverException('RTSP still: a browser cannot reach the camera');
    final key = url.hashCode;
    final acct = _acct(url);
    final since = _refused[key];
    if (since != null) {
      final n = _refusals[acct] ?? 1;
      final left =
          authPauses[(n - 1).clamp(0, authPauses.length - 1)] -
          clock().difference(since);
      if (left > Duration.zero) {
        final login = RtspLogin.of(url);
        throw RtspStillException(
          'RTSP still: the camera refused the login (RTSP 401)',
          status: 401,
          passwordMissing: login.passwordMissing,
          cooldownSeconds: left.inSeconds + 1,
          emailUser: login.userLooksLikeEmail,
          lockSuspect: n >= 2,
          tech: [
            'RTSP DESCRIBE ${_shown(url)}: not asked again for ${left.inSeconds + 1} s – the camera refused this login a moment ago, and cameras lock an account after a few wrong tries',
            login.note,
          ],
        );
      }
      _refused.remove(key);
    }
    final t = await rtspPlayTarget(url);
    try {
      final p = t.preflight;
      if (p.unreachable) {
        throw RtspStillException('RTSP still: the camera does not answer (${p.error})', status: -1, tech: t.tech);
      }
      if (p.status == 401) {
        var n = 0;
        if (p.loginGiven && !p.passwordMissing) {
          _refused[key] = clock();
          n = _refusals[acct] = (_refusals[acct] ?? 0) + 1;
        }
        throw RtspStillException(
          p.passwordMissing || !p.loginGiven
              ? 'RTSP still: no camera password is stored for this camera (RTSP 401)'
              : 'RTSP still: the camera refused the login (RTSP 401)',
          status: 401,
          passwordMissing: p.passwordMissing || !p.loginGiven,
          emailUser: p.emailUser,
          lockSuspect: n >= 2,
          tech: t.tech,
        );
      }
      if (p.status == 404) {
        throw RtspStillException(
          'RTSP still: the camera does not know this video address (RTSP 404)',
          status: 404,
          tech: t.tech,
        );
      }
      _refusals.remove(acct);
      final why = <String>[];
      for (final g in [...grabbers, ffmpegOverride ?? ffmpegGrabber]) {
        try {
          final b = await g(t.playUrl, timeout);
          if (b != null && b.isNotEmpty) return b;
        } catch (e) {
          why.add(_clean('$e'));
        }
      }
      throw RtspStillException(
        'RTSP still: no picture could be made from the stream'
        '${why.isEmpty ? ' (no video decoder available: install ffmpeg on the home bridge computer or use the Molaplan app as the home bridge)' : ' (${why.join('; ')})'}',
        noDecoder: why.isEmpty,
        tech: [...t.tech, for (final w in why) 'decoder: $w'],
      );
    } finally {
      await t.close();
    }
  }

  /// One DESCRIBE for "Testaa kameran tunnukset": never throws, ignores the pause (the user asked
  /// for exactly this one try) but counts a refusal like any other.
  static Future<RtspCheck> check(
    String url, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final key = url.hashCode;
    final acct = _acct(url);
    final login = RtspLogin.of(url);
    final pre = await rtspPreflight(url, timeout: timeout);
    var refusals = _refusals[acct] ?? 0;
    if (pre.status == 401 && pre.loginGiven && !pre.passwordMissing) {
      _refused[key] = clock();
      refusals = _refusals[acct] = refusals + 1;
    } else if (pre.status == 200) {
      _refusals.remove(acct);
      _refused.remove(key);
      refusals = 0;
    }
    return RtspCheck(
      status: pre.status,
      codec: pre.codec,
      passwordMissing:
          pre.passwordMissing || (pre.status == 401 && !pre.loginGiven),
      emailUser: login.userLooksLikeEmail,
      lockSuspect: pre.status == 401 && refusals >= 2,
      error: pre.error,
      tech: pre.tech,
    );
  }

  static String _shown(String url) {
    final u = Uri.tryParse(url);
    return u == null ? '?' : '${u.host}:${u.hasPort ? u.port : 554}${u.path}';
  }

  /// `ffmpeg` on the PATH: one frame as JPEG on stdout.
  static Future<Uint8List?> ffmpegGrabber(String playUrl, Duration timeout) async {
    Process p;
    try {
      p = await Process.start('ffmpeg', [
        '-v', 'error', '-nostdin', '-rtsp_transport', 'tcp', '-i', playUrl,
        '-frames:v', '1', '-q:v', '5', '-f', 'image2pipe', '-vcodec', 'mjpeg', 'pipe:1', //
      ]);
    } on ProcessException {
      return null; // not installed
    }
    final out = BytesBuilder(copy: false);
    final err = StringBuffer();
    p.stdout.listen(out.add);
    p.stderr.transform(utf8.decoder).listen(err.write);
    final code = await p.exitCode.timeout(
      timeout,
      onTimeout: () {
        p.kill();
        return -1;
      },
    );
    if (code != 0 || out.length == 0) throw 'ffmpeg exit $code ${_clean(err.toString()).trim()}';
    return out.takeBytes();
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'rtsp://[^@\s/]*@'), 'rtsp://');
}
