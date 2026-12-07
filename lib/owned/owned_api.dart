/// MPL-41 (R797–R803): Molaplan devices bought ready-made (e.g. the ILP heat pump controller) –
/// claim with the code on the label, list, rename and release for resale. Talks to the account
/// service; RLS lets a user see only their own devices.
library;

import '../account/supabase_api.dart';
import 'molaplan_product.dart';

/// The Molaplan device broker (MQTT over WebSocket); one URL per device: `<base><deviceId>`.
const mqttBrokerBase = 'wss://mqtt.molaplan.com/mqtt/';
const ntfyServer = 'https://ntfy.molaplan.com';

const claimAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

/// Pulls the 10-character claim code out of what the user typed or scanned: the code itself (any case,
/// spaces or dashes), the label's link `https://molaplan.com/app/?claim=…` or `molaplan://claim/…`.
String? parseClaimCode(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  final u = Uri.tryParse(s);
  if (u != null && (u.hasScheme || s.contains('claim='))) {
    final q = u.queryParameters['claim'] ?? Uri.splitQueryString(u.fragment.replaceFirst(RegExp(r'^.*\?'), ''))['claim'];
    if (q != null) {
      s = q;
    } else if (u.scheme == 'molaplan' && u.host == 'claim' && u.pathSegments.isNotEmpty) {
      s = u.pathSegments.first;
    } else if (u.hasScheme) {
      return null;
    }
  }
  final c = s.toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');
  if (c.length != 10) return null;
  for (final ch in c.split('')) {
    if (!claimAlphabet.contains(ch)) return null;
  }
  return c;
}

String prettyClaimCode(String code) =>
    code.length == 10 ? '${code.substring(0, 4)}-${code.substring(4, 8)}-${code.substring(8)}' : code;

class OwnedDevice {
  OwnedDevice({
    required this.id,
    required this.model,
    this.name = '',
    this.notifyTopic,
    this.claimedAt,
    this.fw,
    this.lastSeen,
  });
  final String id;
  final String model;
  final String name;
  final String? notifyTopic;
  final DateTime? claimedAt;
  final String? fw;
  final DateTime? lastSeen;

  /// "Molaplan-AB12" – the same as the device's setup network (SSID).
  String get shortName => 'Molaplan-${id.length >= 4 ? id.substring(id.length - 4).toUpperCase() : id}';
  /// Customer-chosen name, else "Molaplan ilmalämpöpumppu F692" (type-specific fallback).
  String get displayName => molaplanDisplayName(accountName: name, id: id, type: model);
  bool get isIlp => model == 'ilp';

  factory OwnedDevice.fromJson(Map<String, dynamic> j) => OwnedDevice(
    id: '${j['id']}',
    model: '${j['model'] ?? 'ilp'}',
    name: '${j['name'] ?? ''}',
    notifyTopic: j['notify_topic'] as String?,
    claimedAt: DateTime.tryParse('${j['claimed_at'] ?? ''}'),
    fw: j['fw'] as String?,
    lastSeen: DateTime.tryParse('${j['last_seen'] ?? ''}'),
  );
}

enum ClaimProblem { badCode, alreadyClaimed, rateLimited, notSignedIn, offline, server }

class ClaimResult {
  const ClaimResult.ok(this.id, {this.name = '', this.model = 'ilp'}) : problem = null;
  const ClaimResult.failed(this.problem) : id = '', name = '', model = '';
  final String id, name, model;
  final ClaimProblem? problem;
  bool get ok => problem == null;
}

/// Finnish / English text for a claim problem (generic, shown in the app).
(String, String) claimProblemText(ClaimProblem p) => switch (p) {
  ClaimProblem.badCode => (
    'Koodia ei tunnistettu. Tarkista lunastuskoodi laitteen tarrasta (10 merkkiä, esim. ABCD-EFGH-23).',
    'The code was not recognised. Check the claim code on the device label (10 characters, e.g. ABCD-EFGH-23).',
  ),
  ClaimProblem.alreadyClaimed => (
    'Laite on jo liitetty toiseen tiliin. Edellisen omistajan pitää ensin vapauttaa se Molaplanissa.',
    'This device is already linked to another account. The previous owner must release it in Molaplan first.',
  ),
  ClaimProblem.rateLimited => (
    'Liian monta yritystä. Odota 15 minuuttia ja yritä uudelleen.',
    'Too many attempts. Wait 15 minutes and try again.',
  ),
  ClaimProblem.notSignedIn => ('Kirjaudu ensin Molaplan-tiliin.', 'Sign in to your Molaplan account first.'),
  ClaimProblem.offline => ('Ei yhteyttä. Tarkista internetyhteys.', 'No connection. Check the internet connection.'),
  ClaimProblem.server => ('Palvelu ei vastannut. Yritä hetken päästä uudelleen.', 'The service did not answer. Try again shortly.'),
};

class OwnedDeviceApi {
  OwnedDeviceApi(this.api, this.session);
  final AccountApi api;
  final Future<Session> Function() session;

  static const _cols = 'id,model,name,notify_topic,claimed_at,fw,last_seen';

  Future<List<OwnedDevice>> list() async {
    final rows = await api.select(await session(), 'mp_devices?select=$_cols&order=claimed_at.asc');
    return [for (final r in rows) OwnedDevice.fromJson(r)];
  }

  Future<ClaimResult> claim(String code, {String name = ''}) async {
    final c = parseClaimCode(code);
    if (c == null) return const ClaimResult.failed(ClaimProblem.badCode);
    try {
      final r = await api.rpc(await session(), 'mp_claim_device', {'p_code': c, 'p_name': name.trim()});
      final m = r is Map ? Map<String, dynamic>.from(r) : const <String, dynamic>{};
      if (m['ok'] == true) {
        return ClaimResult.ok('${m['id']}', name: '${m['name'] ?? ''}', model: '${m['model'] ?? 'ilp'}');
      }
      return ClaimResult.failed(switch ('${m['error']}') {
        'bad_code' => ClaimProblem.badCode,
        'already_claimed' => ClaimProblem.alreadyClaimed,
        'rate_limited' => ClaimProblem.rateLimited,
        'not_signed_in' => ClaimProblem.notSignedIn,
        _ => ClaimProblem.server,
      });
    } on AccountError catch (e) {
      return ClaimResult.failed(switch (e.problem) {
        AccountProblem.offline || AccountProblem.secureConnection => ClaimProblem.offline,
        AccountProblem.sessionExpired => ClaimProblem.notSignedIn,
        AccountProblem.rateLimited => ClaimProblem.rateLimited,
        _ => ClaimProblem.server,
      });
    }
  }

  /// Ends the ownership. Returns the new one-time claim code for the next owner (shown once).
  Future<String?> release(String id) async {
    final r = await api.rpc(await session(), 'mp_release_device', {'p_id': id});
    final m = r is Map ? Map<String, dynamic>.from(r) : const <String, dynamic>{};
    return m['ok'] == true ? '${m['code']}' : null;
  }

  Future<void> rename(String id, String name) async {
    await api.patch(await session(), 'mp_devices?id=eq.$id', {'name': name.trim()});
  }

  /// Web Push subscription of this browser (installed web app) for fault / offline notifications.
  Future<void> addPushSubscription(String endpoint, String p256dh, String auth) async {
    await api.insert(await session(), 'mp_push_subs', {'endpoint': endpoint, 'p256dh': p256dh, 'auth': auth}, upsert: true);
  }
}
