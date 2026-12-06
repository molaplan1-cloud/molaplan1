/// MPL-39: how an RTSP login is carried – read from an `rtsp://user:pass@host/…` address, put into
/// one, and described without ever printing it.
library;

import 'dart:convert';

import '../drivers/digest_auth.dart';

/// The login inside an RTSP address (percent-decoded). Both parts are empty when there is none.
/// Never throws: a malformed percent sequence in the password is kept as typed.
class RtspLogin {
  const RtspLogin(this.user, this.password, {this.hasColon = true});
  final String user, password;

  /// The address had `user:password@` (an empty password after the colon is then deliberate) rather
  /// than `user@`.
  final bool hasColon;

  /// No user name and no password.
  bool get isEmpty => user.isEmpty && password.isEmpty;

  /// A user name and no password at all (`user@host`) – a camera account has both; this is what an
  /// account whose secrets did not reach this device looks like. Nothing is sent to the camera then:
  /// a login that cannot be right would only count towards locking the account. (`user:@host` is a
  /// deliberately empty password and is tried.)
  bool get passwordMissing => user.isNotEmpty && password.isEmpty && !hasColon;

  /// `Basic base64(user:pass)`.
  String get basicHeaderValue => 'Basic ${_b64(user, password)}';

  /// The user name looks like an e-mail address (a cloud-account login, not a camera account).
  bool get userLooksLikeEmail => RegExp(r'^[^@\s]+@[^@\s]+$').hasMatch(user);

  /// Secret-free description for "Tekniset tiedot": the lengths only, never the user name or the
  /// password themselves.
  String get note => isEmpty
      ? 'login: none in the address'
      : passwordMissing
      ? 'login: user name ${user.runes.length} characters, no password stored on the device that made the request'
      : 'login: user name ${user.runes.length} characters${userLooksLikeEmail ? ' (looks like an e-mail address)' : ''}, '
            'password ${password.runes.length} characters';

  static String _b64(String u, String p) => base64Encode(utf8.encode('$u:$p'));

  /// Reads the login of [url] (a string or a [Uri]).
  static RtspLogin of(Object url) {
    final u = url is Uri ? url : Uri.tryParse('$url');
    final info = u?.userInfo ?? '';
    if (info.isEmpty) return const RtspLogin('', '');
    final i = info.indexOf(':');
    final rawUser = i < 0 ? info : info.substring(0, i);
    final rawPw = i < 0 ? '' : info.substring(i + 1);
    return RtspLogin(_decode(rawUser), _decode(rawPw), hasColon: i >= 0);
  }

  static String _decode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }
}

/// [url] with [user]/[password] percent-encoded into its user info (replacing any there).
/// `:`, `@`, `/`, `%`, `?`, `#`, spaces and non-ASCII characters in a password all survive a
/// round trip through [RtspLogin.of].
String rtspUrlWithLogin(String url, String user, String password) {
  final u = Uri.parse(url);
  final bare = u.replace(userInfo: '').toString().replaceFirst('rtsp://@', 'rtsp://');
  if (user.isEmpty && password.isEmpty) return bare;
  final info = password.isEmpty && user.isNotEmpty
      ? Uri.encodeComponent(user)
      : '${Uri.encodeComponent(user)}:${Uri.encodeComponent(password)}';
  return bare.replaceFirst('rtsp://', 'rtsp://$info@');
}

/// [url] without its login, for logs and the technical details.
String rtspUrlNoLogin(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return url.replaceAll(RegExp(r'rtsp://[^@\s/]*@'), 'rtsp://');
  return u.replace(userInfo: '').toString().replaceFirst('rtsp://@', 'rtsp://');
}

/// What a camera's `WWW-Authenticate` header(s) offer, without anything secret:
/// `Basic (realm "X"), Digest (realm "X", algorithm MD5 (default), qop none)`. Empty when nothing
/// is offered.
String rtspOfferedNote(String? header) {
  if (header == null || header.trim().isEmpty) return '';
  final parts = <String>[];
  final starts = RegExp(
    r'(?:^|,\s*)(Basic|Digest|Negotiate|Bearer|NTLM)\s',
    caseSensitive: false,
  ).allMatches(header).toList();
  for (var i = 0; i < starts.length; i++) {
    final scheme = starts[i].group(1)!;
    final from = starts[i].end;
    final to = i + 1 < starts.length ? starts[i + 1].start : header.length;
    final seg = header.substring(from, to);
    final realm = RegExp(
      r'realm\s*=\s*"([^"]*)"',
      caseSensitive: false,
    ).firstMatch(seg)?.group(1);
    final realmText = realm == null ? '' : 'realm "$realm"';
    if (scheme.toLowerCase() == 'digest') {
      final ch = DigestChallenge.parse('Digest $seg');
      final alg = ch?.params['algorithm'];
      final qop = ch?.params['qop'];
      parts.add(
        'Digest (${[realmText, 'algorithm ${alg ?? 'MD5 (default)'}', 'qop ${qop == null || qop.isEmpty ? 'none' : qop}', if ((ch?.params['stale'] ?? '').toLowerCase() == 'true') 'stale'].where((x) => x.isNotEmpty).join(', ')})',
      );
    } else {
      parts.add(
        '${scheme[0].toUpperCase()}${scheme.substring(1).toLowerCase()}${realmText.isEmpty ? '' : ' ($realmText)'}',
      );
    }
  }
  return parts.join(', ');
}
