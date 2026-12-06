/// MPL-39: camera video through a home bridge – the routing decision (direct or bridge first), the
/// parsing of what a bridge answers when it could not make the picture, and the plain Finnish /
/// English texts for it. Pure and tested; the UI feeds it.
library;

import '../remote/route_blame.dart' show compareVersions;
import '../state/place_locator.dart' show BridgeWhere;

/// First bridge version that can make RTSP still pictures at all (t331ua0).
const rtspBridgeMinVersion = '0.20.16';

/// First bridge version that sends back its own version with an RTSP failure, answers a login
/// challenge as described in [rtspDescribeDetail] and leaves a camera alone after a refused login.
const rtspBridgeCurrentVersion = '0.20.73';

enum CameraRtspRoute { direct, bridge }

class CameraRouteDecision {
  const CameraRouteDecision(this.route, this.reason);
  final CameraRtspRoute route;

  /// Secret-free line for "Tekniset tiedot".
  final String reason;
  bool get viaBridge => route == CameraRtspRoute.bridge;
}

/// Where the camera's video is fetched from. When this device is known to be away from the
/// camera's site, the direct RTSP attempt is skipped altogether (it only costs time – and can
/// reach an unrelated device that uses the same private address in the place this device is in).
///
/// [hasBridgeRoute] – the camera has a home bridge to ask. [awayByNetwork] – the camera's private
/// address is not in this device's network at all. [bridgeWhere] – where the camera's home bridge
/// is, seen from here (the v0.20.72 place locator). [locatedPlaceId] – the place this device is in
/// now (null = none or not known); [cameraPlaceIds] – the places the camera belongs to.
CameraRouteDecision decideCameraRoute({
  required bool hasBridgeRoute,
  required bool awayByNetwork,
  required BridgeWhere bridgeWhere,
  String? locatedPlaceId,
  Set<String> cameraPlaceIds = const {},
  bool unreachableRecently = false,
  bool rtspSupported = true,
}) {
  if (!hasBridgeRoute) {
    return const CameraRouteDecision(CameraRtspRoute.direct, 'route: direct (the camera has no home bridge)');
  }
  if (bridgeWhere == BridgeWhere.here) {
    return const CameraRouteDecision(CameraRtspRoute.direct, "route: direct (the camera's home bridge is on this network)");
  }
  if (awayByNetwork) {
    return const CameraRouteDecision(
      CameraRtspRoute.bridge,
      "route: through the home bridge (the camera's address is not on this device's network)",
    );
  }
  if (locatedPlaceId != null && cameraPlaceIds.isNotEmpty && !cameraPlaceIds.contains(locatedPlaceId)) {
    return const CameraRouteDecision(
      CameraRtspRoute.bridge,
      "route: through the home bridge (this device is in another place than the camera's)",
    );
  }
  if (bridgeWhere == BridgeWhere.elsewhere) {
    return const CameraRouteDecision(
      CameraRtspRoute.bridge,
      "route: through the home bridge (the camera's home bridge is in another place)",
    );
  }
  if (unreachableRecently) {
    return const CameraRouteDecision(
      CameraRtspRoute.bridge,
      'route: through the home bridge (the camera did not answer from this device a moment ago)',
    );
  }
  if (!rtspSupported) {
    return const CameraRouteDecision(CameraRtspRoute.bridge, 'route: through the home bridge (no video player on this platform)');
  }
  return const CameraRouteDecision(CameraRtspRoute.direct, 'route: direct first, the home bridge if the camera does not answer');
}

/// What a home bridge answered when it could not make a still picture from the camera's stream.
class RtspBridgeFailure {
  const RtspBridgeFailure({
    required this.status,
    this.bridgeVersion = '',
    this.passwordMissing = false,
    this.noDecoder = false,
    this.cooldownSeconds = 0,
    this.tech = const [],
  });

  /// RTSP status of the bridge's check: 401 login refused, 404 no such address, -1 camera did not
  /// answer the bridge, 0 anything else.
  final int status;

  /// Version the bridge reported with this answer; '' when it did not (a bridge older than v0.20.73).
  final String bridgeVersion;

  /// The request had a user name but no password (the account secrets did not reach the bridge).
  final bool passwordMissing;

  /// The bridge computer has no video decoder (no media_kit, no ffmpeg).
  final bool noDecoder;

  /// > 0: the bridge did not ask the camera again yet after a refused login.
  final int cooldownSeconds;

  /// Secret-free technical lines from the bridge.
  final List<String> tech;

  bool get login => status == 401;

  /// Reads a bridge's error; null when [error] is not an RTSP still failure.
  static RtspBridgeFailure? parse(Object error) {
    final text = error.toString();
    if (!text.contains('RTSP still:')) return null;
    final lines = text.split('\n');
    var status = 0;
    var version = '';
    var nopw = false, nodec = false;
    var cooldown = 0;
    var marked = false;
    final tech = <String>[];
    for (final l in lines) {
      if (l.startsWith('molaplan-rtsp:')) {
        marked = true;
        for (final kv in l.substring('molaplan-rtsp:'.length).split(';')) {
          final i = kv.indexOf('=');
          if (i < 0) continue;
          final k = kv.substring(0, i).trim(), v = kv.substring(i + 1).trim();
          switch (k) {
            case 'status':
              status = int.tryParse(v) ?? 0;
            case 'bridge':
              version = v;
            case 'nopw':
              nopw = v == '1';
            case 'nodecoder':
              nodec = v == '1';
            case 'cooldown':
              cooldown = int.tryParse(v) ?? 0;
          }
        }
      } else if (l.startsWith('tech: ')) {
        tech.add(l.substring(6));
      }
    }
    if (!marked) {
      // A bridge from before v0.20.73: only the plain first line.
      final m = RegExp(r'\(RTSP (\d{3})\)').firstMatch(text);
      if (m != null) status = int.parse(m[1]!);
      if (text.contains('the camera does not answer')) status = -1;
      nodec = text.contains('no video decoder available');
    }
    return RtspBridgeFailure(
      status: status,
      bridgeVersion: version,
      passwordMissing: nopw,
      noDecoder: nodec,
      cooldownSeconds: cooldown,
      tech: tech,
    );
  }
}

/// "Kotisilta "Nimi" (v0.20.73)" – which bridge made the attempt. [version] null = could not be
/// asked, '' = the bridge reports no version (older than v0.20.67).
String bridgeLabel({required bool fi, String name = '', String? version}) {
  final v = version == null
      ? (fi ? 'versio tuntematon' : 'version unknown')
      : version.isEmpty
      ? (fi ? 'vanha versio, alle v0.20.67' : 'old version, below v0.20.67')
      : 'v$version';
  final n = name.trim().isEmpty ? '' : ' "${name.trim()}"';
  return '${fi ? 'Kotisilta' : 'Home bridge'}$n ($v)';
}

/// True when [version] (see [bridgeLabel]) is older than [min]; unknown (null) counts as not older.
bool bridgeOlderThan(String? version, String min) {
  if (version == null) return false;
  if (version.isEmpty) return true;
  return compareVersions(version, min) < 0;
}

/// The plain explanation of a bridge's RTSP failure, (fi, en). [version] is the version the bridge
/// reported with the answer, or – for an older bridge – the one asked with `ping` afterwards.
/// The "install ffmpeg" hint appears only when the bridge really has no decoder.
(String fi, String en) rtspBridgeFailureText(
  RtspBridgeFailure f, {
  required String host,
  String bridgeName = '',
  String? version,
}) {
  final fiB = bridgeLabel(fi: true, name: bridgeName, version: version);
  final enB = bridgeLabel(fi: false, name: bridgeName, version: version);
  final old = bridgeOlderThan(version, rtspBridgeCurrentVersion);
  final fiOld = old ? ' Päivitä kotisilta (v$rtspBridgeCurrentVersion tai uudempi).' : '';
  final enOld = old ? ' Update the home bridge (v$rtspBridgeCurrentVersion or newer).' : '';
  if (f.status == 401) {
    if (f.passwordMissing) {
      return (
        'Kameran salasana puuttuu. Kirjoita kameratilin käyttäjätunnus ja salasana kameran asetuksiin uudelleen. ($fiB yritti.)$fiOld',
        'The camera password is missing. Enter the camera account username and password in the camera settings again. ($enB tried.)$enOld',
      );
    }
    final pause = f.cooldownSeconds > 0;
    return (
      'Kamera hylkäsi tunnukset – tarkista käyttäjätunnus ja salasana (kameratili). ($fiB yritti.)'
          '${pause ? ' Kameraa ei kysytä uudelleen ${f.cooldownSeconds} sekuntiin, ettei kameratili lukitu.' : ''}$fiOld',
      'The camera refused the login – check the username and password (the camera account). ($enB tried.)'
          '${pause ? ' The camera is not asked again for ${f.cooldownSeconds} seconds so the camera account does not lock.' : ''}$enOld',
    );
  }
  if (f.status == -1) {
    return (
      '$fiB ei saa yhteyttä kameraan ($host). Tarkista, että kamera on päällä ja samassa verkossa kuin kotisilta.$fiOld',
      '$enB cannot reach the camera ($host). Check that the camera is on and on the same network as the home bridge.$enOld',
    );
  }
  if (f.status == 404) {
    return (
      'Kamera ei tunne videon osoitetta (RTSP 404). Lisää kamera uudelleen tai kirjoita RTSP-osoite käsin. ($fiB yritti.)$fiOld',
      'The camera does not know this video address (RTSP 404). Add the camera again or type the RTSP address by hand. ($enB tried.)$enOld',
    );
  }
  if (f.noDecoder) {
    return (
      '$fiB ei osaa purkaa videota. Asenna ffmpeg kotisillan tietokoneelle tai käytä Molaplan-sovellusta kotisiltana.$fiOld',
      '$enB cannot decode video. Install ffmpeg on the home bridge computer, or use the Molaplan app as the home bridge.$enOld',
    );
  }
  return (
    'Kuvaa ei saatu tehtyä videovirrasta. ($fiB yritti.) Katso tekniset tiedot.$fiOld',
    'A picture could not be made from the video stream. ($enB tried.) See the technical details.$enOld',
  );
}

/// An old bridge that cannot make RTSP pictures at all answered with something that is not an RTSP
/// failure (older than v0.20.16, or unknown): "update the bridge".
(String fi, String en) rtspBridgeTooOldText({String bridgeName = '', String? version}) => (
  '${bridgeLabel(fi: true, name: bridgeName, version: version)} on liian vanha kameran videolle – päivitä kotisilta (v$rtspBridgeCurrentVersion tai uudempi).',
  '${bridgeLabel(fi: false, name: bridgeName, version: version)} is too old for camera video – update the home bridge (v$rtspBridgeCurrentVersion or newer).',
);
