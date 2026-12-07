/// Sold Molaplan devices: firmware type → how the app names them, discovers them on the LAN,
/// and which dashboard tile they get. New firmware types register here (R819 / t399u, t400u).
library;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';

/// One firmware / product type (today: `ilp`).
class MolaplanProduct {
  const MolaplanProduct({
    required this.type,
    required this.nameFi,
    required this.nameEn,
    required this.icon,
  });

  /// Firmware `type` / account `model` (e.g. `ilp`).
  final String type;
  final String nameFi;
  final String nameEn;
  final IconData icon;
}

const molaplanProducts = <String, MolaplanProduct>{
  'ilp': MolaplanProduct(
    type: 'ilp',
    nameFi: 'Molaplan ilmalämpöpumppu',
    nameEn: 'Molaplan heat pump',
    icon: Icons.ac_unit,
  ),
};

MolaplanProduct molaplanProduct(String? type) =>
    molaplanProducts[type == null || type.isEmpty ? 'ilp' : type] ??
    molaplanProducts['ilp']!;

/// Last 4 hex of a 16-char device id, upper case (F692).
String molaplanShortId(String id) {
  final s = id.trim();
  if (s.length >= 4) return s.substring(s.length - 4).toUpperCase();
  return s.toUpperCase();
}

/// Fallback when the customer has not chosen a name: "Molaplan ilmalämpöpumppu F692".
String molaplanFallbackName(String id, {String type = 'ilp'}) {
  final p = molaplanProduct(type);
  return '${p.nameFi} ${molaplanShortId(id)}';
}

/// Account name first, then the name stored on the device, then the type+short fallback.
String molaplanDisplayName({
  String? accountName,
  String? deviceName,
  required String id,
  String type = 'ilp',
}) {
  final a = accountName?.trim() ?? '';
  if (a.isNotEmpty) return a;
  final d = deviceName?.trim() ?? '';
  if (d.isNotEmpty) return d;
  return molaplanFallbackName(id, type: type);
}

bool looksMolaplanHost(String? s) {
  if (s == null) return false;
  final t = s.trim().toLowerCase();
  final host = t.split('.').first;
  return host.startsWith('molaplan-') && host.length >= 10;
}

/// Public `/api/info` or mDNS TXT of a Molaplan device (no secrets).
class MolaplanLanInfo {
  const MolaplanLanInfo({
    required this.type,
    required this.fw,
    required this.id,
    this.board = '',
    this.name = '',
    this.short = '',
  });

  final String type, fw, id, board, name, short;

  String get shortId =>
      (short.isNotEmpty ? short : molaplanShortId(id)).toUpperCase();

  static MolaplanLanInfo? tryParse(Object? j) {
    if (j is! Map) return null;
    final m = Map<String, dynamic>.from(j);
    final type = '${m['type'] ?? ''}'.trim();
    final id = '${m['id'] ?? ''}'.trim();
    // Require the Molaplan type (or a registered product) and some id.
    if (type.isEmpty || id.isEmpty) return null;
    if (!molaplanProducts.containsKey(type) && type != 'ilp') return null;
    return MolaplanLanInfo(
      type: type,
      fw: '${m['fw'] ?? ''}',
      id: id,
      board: '${m['board'] ?? ''}',
      name: '${m['name'] ?? ''}',
      short: '${m['short'] ?? ''}',
    );
  }

  static MolaplanLanInfo? fromTxt(Map<String, String> txt) {
    if (txt.isEmpty) return null;
    final type = (txt['type'] ?? '').trim();
    final id = (txt['id'] ?? '').trim();
    if (type.isEmpty || id.isEmpty) return null;
    return tryParse({
      'type': type,
      'id': id,
      'fw': txt['fw'] ?? '',
      'board': txt['board'] ?? '',
      'name': txt['name'] ?? '',
    });
  }
}

/// Dashboard tile for an owned Molaplan device of [type].
TileConfig molaplanTileFor({
  required String id,
  String type = 'ilp',
  String accountName = '',
  String deviceName = '',
}) {
  return TileConfig(
    type: TileType.value,
    title: molaplanDisplayName(
      accountName: accountName,
      deviceName: deviceName,
      id: id,
      type: type,
    ),
    icon: 'ac_unit',
    colSpan: 2,
    rowSpan: 3,
    read: {
      'card': 'molaplan',
      'type': type.isEmpty ? 'ilp' : type,
      'deviceId': id,
    },
  );
}

bool isMolaplanTile(TileConfig t) => t.read['card'] == 'molaplan';

String? molaplanTileDeviceId(TileConfig t) =>
    isMolaplanTile(t) ? '${t.read['deviceId'] ?? ''}' : null;
