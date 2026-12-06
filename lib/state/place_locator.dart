/// MPL-34 "Missä olen": which place's local network this device is on right now, from a network
/// fingerprint saved per place (private /24 prefixes, default gateway, Wi-Fi name) and from which
/// places' devices answer on this device's own LAN. Pure (tested); AppState feeds it.
library;

import '../models/models.dart';

/// /24 prefix of a private IPv4 ("192.168.8.20" → "192.168.8"), or null.
String? privateNetOf(String ip) {
  final p = ip.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((x) => x == null)) return null;
  final a = p[0]!, b = p[1]!;
  final private = a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
  return private ? '${p[0]}.${p[1]}.${p[2]}' : null;
}

/// Why [LocatedPlace.place] was chosen (shown under "Edistyneet").
enum LocateReason {
  /// Devices of this place answer on this device's own LAN.
  devices,

  /// Wi-Fi name and/or gateway match the place's saved network.
  fingerprint,

  /// Only the subnet matched (no other place shares it).
  subnet,

  /// This device is the place's home bridge.
  selfBridge,

  /// Not on any place's LAN.
  none,

  /// Two or more places look the same (e.g. both use 192.168.1.x and no device answered yet).
  ambiguous,

  /// The web app cannot see the local network.
  web,

  /// This device's network addresses are not known yet.
  checking,
}

class LocatedPlace {
  const LocatedPlace(this.place, this.reason);
  final PlaceConfig? place;
  final LocateReason reason;
}

/// [nets]: this device's own private /24 prefixes (empty = mobile data / no Wi-Fi).
/// [lanLive]: per place id, how many of its devices last answered directly on this device's LAN.
/// [selfBridgeHome]: the home id when this device itself runs a home bridge.
LocatedPlace locatePlace({
  required List<PlaceConfig> places,
  required List<String> nets,
  String? gateway,
  String? ssid,
  Map<String, int> lanLive = const {},
  String? selfBridgeHome,
  bool web = false,
}) {
  if (web) return const LocatedPlace(null, LocateReason.web);
  if (selfBridgeHome != null) {
    final p = places.where((p) => p.bridgeHome == selfBridgeHome).firstOrNull;
    if (p != null) return LocatedPlace(p, LocateReason.selfBridge);
  }
  if (nets.isEmpty) return const LocatedPlace(null, LocateReason.none);
  final scores = <PlaceConfig, int>{};
  final reasons = <PlaceConfig, LocateReason>{};
  for (final p in places) {
    var s = 0;
    var why = LocateReason.none;
    final live = lanLive[p.id] ?? 0;
    if (live > 0) {
      s += 100 + live;
      why = LocateReason.devices;
    }
    final subnet = p.lanNets.any(nets.contains);
    if (ssid != null && p.lanSsid != null && ssid == p.lanSsid && (subnet || p.lanNets.isEmpty)) {
      s += 20;
      if (why == LocateReason.none) why = LocateReason.fingerprint;
    }
    if (gateway != null && p.lanGateway != null && gateway == p.lanGateway && subnet) {
      s += 10;
      if (why == LocateReason.none) why = LocateReason.fingerprint;
    }
    // A saved Wi-Fi name that differs means another network with the same addresses.
    final otherSsid = ssid != null && p.lanSsid != null && ssid != p.lanSsid;
    if (subnet && !otherSsid) {
      s += 1;
      if (why == LocateReason.none) why = LocateReason.subnet;
    }
    if (s > 0) {
      scores[p] = s;
      reasons[p] = why;
    }
  }
  if (scores.isEmpty) return const LocatedPlace(null, LocateReason.none);
  final ranked = scores.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  if (ranked.length > 1 && ranked[0].value == ranked[1].value) {
    return const LocatedPlace(null, LocateReason.ambiguous);
  }
  return LocatedPlace(ranked.first.key, reasons[ranked.first.key]!);
}

/// Where a place's home bridge is, seen from this device.
enum BridgeWhere {
  /// The place has no home bridge.
  none,

  /// On this device's network (or this device is the bridge).
  here,

  /// In another place / another network: devices behind it are remote-controlled.
  elsewhere,

  /// Not known yet (e.g. the network check has not run).
  unknown,
}

/// How a device was last reached, grouped for lists.
enum RouteGroup { lan, bridge, cloud, none }
