/// MPL-40: who runs a heating program. A program is run by the home bridge of the place its device
/// is in – never by a bridge in another place for a device that is only reachable on its own local
/// network. Cloud-reachable devices may run on any bridge. A program can also run in this app while it
/// is open (`app:<device id>`). Pure: AppState feeds it and the UI shows it.
library;

import '../models/models.dart';
import 'smart_heating.dart';

/// [HeatLoad.home] prefix for a program run by the app itself on one device while it is open.
const appRunnerPrefix = 'app:';

bool isAppRunner(String? home) => home != null && home.startsWith(appRunnerPrefix);

enum HeatRunnerKind {
  /// A home bridge (the place's own, or the only one when the place is not known).
  bridge,

  /// This app on one device, only while it is open.
  app,

  /// Nobody runs it: the device's place has no bridge and no other runner may reach it.
  none,
}

enum HeatRunnerProblem {
  none,

  /// The runner is a bridge assigned to another place and the device is only on its own LAN.
  otherPlace,

  /// The device's place has no home bridge (and the device is not reachable from anywhere).
  noBridgeInPlace,

  /// The runner reported that it cannot reach the device (time-out, no route, refused).
  unreachable,
}

class HeatRunnerChoice {
  const HeatRunnerChoice({
    required this.kind,
    this.home,
    this.runnerPlaceId,
    this.devicePlaceId,
    this.problem = HeatRunnerProblem.none,
    this.explicit = false,
    this.fallback = false,
    this.placeBridge,
  });

  final HeatRunnerKind kind;

  /// Bridge home id, an 'app:' runner id, or null (nobody).
  final String? home;

  /// The place the runner bridge is assigned to (null = not assigned / app / nobody).
  final String? runnerPlaceId;

  /// The place the program's device is in.
  final String? devicePlaceId;
  final HeatRunnerProblem problem;

  /// The program names its runner itself ([HeatLoad.home] set).
  final bool explicit;

  /// Chosen only because nothing better is known (this device's bridge, place unknown).
  final bool fallback;

  /// The device place's own bridge (null = the place has none).
  final String? placeBridge;

  bool get ok => problem == HeatRunnerProblem.none;

  /// The runner is in another place than the device (red warning).
  bool get elsewhere => problem == HeatRunnerProblem.otherPlace;
}

/// The place of a heating program's device: the program's own place, else the place of the room the
/// device tile (or the thermostat's first source tile) is in.
String? heatDevicePlace(AppConfig c, HeatLoad l) {
  if (l.placeId != null) return l.placeId;
  final tiles = <String>[
    ?l.tileId,
    if (l.thermostatId != null)
      for (final t in c.energy.thermostats.where((t) => t.id == l.thermostatId))
        for (final s in t.sources) s.tileId,
  ];
  for (final d in c.dashboards) {
    if (d.placeId == null) continue;
    if (d.tiles.any((t) => tiles.contains(t.id))) return d.placeId;
  }
  return null;
}

/// The connections a program controls and reads (device command, sensor excluded).
Set<String> heatDeviceConnections(AppConfig c, HeatLoad l) {
  final out = <String>{};
  final tiles = {
    for (final d in c.dashboards)
      for (final t in d.tiles) t.id: t,
  };
  void addTile(String? id) {
    final t = tiles[id];
    if (t == null) return;
    for (final s in [t.onCommand, t.offCommand, ...t.commands]) {
      if (s != null) out.add(s.connectionId);
    }
    if (t.connectionId != null) out.add(t.connectionId!);
  }

  addTile(l.tileId);
  if (l.thermostatId != null) {
    for (final t in c.energy.thermostats.where((t) => t.id == l.thermostatId)) {
      for (final s in t.sources) {
        addTile(s.tileId);
      }
    }
  }
  return out;
}

/// The places a bridge home is assigned to.
Set<String> placesOfBridgeHome(List<PlaceConfig> places, String home) => {
  for (final p in places)
    if (p.bridgeHome == home) p.id,
};

/// Who runs [load]. [cloud]: every device of the program can be reached from anywhere (internet
/// address, manufacturer cloud). [myHome]: the bridge this device is or is paired to (the old default
/// runner). [runnerCantReach]: the runner's last status said it cannot reach the device.
HeatRunnerChoice chooseHeatRunner({
  required HeatLoad load,
  required String? devicePlaceId,
  required List<PlaceConfig> places,
  required bool cloud,
  String? myHome,
  bool runnerCantReach = false,
}) {
  final devicePlace = places.where((p) => p.id == devicePlaceId).firstOrNull;
  final placeBridge = (devicePlace?.bridgeHome?.isNotEmpty ?? false) ? devicePlace!.bridgeHome : null;
  String? placeOf(String home) {
    final ids = placesOfBridgeHome(places, home);
    if (devicePlaceId != null && ids.contains(devicePlaceId)) return devicePlaceId;
    return ids.firstOrNull;
  }

  bool assignedElsewhere(String home) {
    final ids = placesOfBridgeHome(places, home);
    return devicePlaceId != null && devicePlace != null && ids.isNotEmpty && !ids.contains(devicePlaceId);
  }

  HeatRunnerChoice bridge(String home, {required bool explicit, bool fallback = false}) {
    var problem = HeatRunnerProblem.none;
    if (!cloud && assignedElsewhere(home)) {
      problem = HeatRunnerProblem.otherPlace;
    } else if (!cloud && runnerCantReach) {
      problem = HeatRunnerProblem.unreachable;
    }
    return HeatRunnerChoice(
      kind: HeatRunnerKind.bridge,
      home: home,
      runnerPlaceId: placeOf(home),
      devicePlaceId: devicePlaceId,
      problem: problem,
      explicit: explicit,
      fallback: fallback,
      placeBridge: placeBridge,
    );
  }

  final own = load.home;
  if (isAppRunner(own)) {
    return HeatRunnerChoice(
      kind: HeatRunnerKind.app,
      home: own,
      devicePlaceId: devicePlaceId,
      explicit: true,
      placeBridge: placeBridge,
      problem: runnerCantReach && !cloud ? HeatRunnerProblem.unreachable : HeatRunnerProblem.none,
    );
  }
  if (own != null && own.isNotEmpty) return bridge(own, explicit: true);
  if (placeBridge != null) return bridge(placeBridge, explicit: false);
  if (myHome != null && myHome.isNotEmpty) {
    // A bridge known to serve another place never takes a LAN-only device of this place.
    if (!cloud && assignedElsewhere(myHome)) {
      return HeatRunnerChoice(
        kind: HeatRunnerKind.none,
        devicePlaceId: devicePlaceId,
        problem: HeatRunnerProblem.noBridgeInPlace,
      );
    }
    return bridge(myHome, explicit: false, fallback: true);
  }
  return HeatRunnerChoice(
    kind: HeatRunnerKind.none,
    devicePlaceId: devicePlaceId,
    problem: HeatRunnerProblem.noBridgeInPlace,
  );
}

/// MPL-40 item 4: programs bound to a bridge of another place while their LAN-only device's place
/// has its own bridge are moved to that bridge. Returns the ids of the moved programs. Programs whose
/// place has no bridge are left alone (the UI flags them with one-tap fixes).
List<String> migrateHeatRunners(
  SmartHeatingConfig sh, {
  required List<PlaceConfig> places,
  required String? Function(HeatLoad l) devicePlaceOf,
  required bool Function(HeatLoad l) cloudOf,
}) {
  final moved = <String>[];
  for (final l in sh.loads) {
    final h = l.home;
    if (h == null || isAppRunner(h)) continue;
    final choice = chooseHeatRunner(load: l, devicePlaceId: devicePlaceOf(l), places: places, cloud: cloudOf(l));
    final target = choice.placeBridge;
    if (choice.elsewhere && target != null && target != h) {
      l.home = target;
      moved.add(l.id);
    }
  }
  return moved;
}

// ------------------------------------------------------------------ notices (MPL-40 item 6)

/// How long a heating notice stays in the list.
const heatNoticeMaxAge = Duration(days: 7);

/// The notices worth showing: newer than [clearedAt] and [heatNoticeMaxAge], one per kind + device +
/// text (the newest), none for devices that have since recovered ([recovered]: load ids whose
/// latest status has no error) or no longer have a program ([loadIds], null = do not check), and only
/// those of [onlyLoads] when given (a place's page).
List<HeatingNotice> visibleHeatNotices(
  Iterable<HeatingNotice> all, {
  required DateTime now,
  DateTime? clearedAt,
  Set<String> recovered = const {},
  Set<String>? loadIds,
  Set<String>? onlyLoads,
}) {
  final seen = <String>{};
  final out = <HeatingNotice>[];
  final sorted = [...all]..sort((a, b) => b.at.compareTo(a.at));
  for (final n in sorted) {
    if (now.difference(n.at) > heatNoticeMaxAge) continue;
    if (clearedAt != null && !n.at.isAfter(clearedAt)) continue;
    final id = n.loadId;
    if (id != null && loadIds != null && !loadIds.contains(id)) continue;
    if (onlyLoads != null && (id == null || !onlyLoads.contains(id))) {
      // Place pages show the place's own programs' notices only (site-wide ones on the main page).
      continue;
    }
    if (id != null && recovered.contains(id) && const {'error', 'sensor_lost'}.contains(n.kind)) continue;
    if (!seen.add('${n.kind}|${id ?? ''}|${n.fi}')) continue;
    out.add(n);
  }
  return out;
}

// ------------------------------------------------------------------ default sensor (MPL-40 item 5)

/// A heat pump that reports its own room temperature: the climate tile of the same connection (and
/// unit) as the program's device tile. Returns that tile id, or null.
String? heatPumpRoomSensor(AppConfig c, HeatLoad l) {
  if (l.tileId == null) return null;
  final all = [for (final d in c.dashboards) ...d.tiles];
  final dev = all.where((t) => t.id == l.tileId).firstOrNull;
  if (dev == null) return null;
  final conns = {
    ?dev.connectionId,
    for (final s in [dev.onCommand, dev.offCommand, ...dev.commands])
      if (s != null) s.connectionId,
  };
  String? unitOf(TileConfig t) {
    final u = t.read['unit'];
    if (u != null) return '$u';
    for (final s in [t.onCommand, t.offCommand, ...t.commands]) {
      final v = s?.spec['unit'];
      if (v != null) return '$v';
    }
    return null;
  }

  final unit = unitOf(dev);
  for (final t in all) {
    if (t.id == dev.id || t.connectionId == null || !conns.contains(t.connectionId)) continue;
    if (t.read['kind'] != 'climate' || t.read['hp'] != true) continue;
    if (unit != null && unitOf(t) != null && unitOf(t) != unit) continue;
    return t.id;
  }
  return null;
}

/// The read spec a sensor tile is read with by the program runner. A heat pump's climate tile is read
/// as its indoor temperature ('current'), which every heat-pump driver reports as a number.
Map<String, dynamic> heatSensorReadSpec(TileConfig t) {
  final r = t.read;
  if (r['kind'] == 'climate' && r['hp'] == true) {
    return {
      'hp': 'value',
      'key': 'current',
      if (r['unit'] != null) 'unit': r['unit'],
      if (r['meta'] != null) 'meta': r['meta'],
    };
  }
  return r;
}

/// MPL-40 option c: the manufacturer cloud Molaplan can use instead of the device's own LAN
/// address (null = none known for this device type). A device added through the cloud can be run
/// by any bridge.
String? heatCloudOption(ConnectionConfig c) {
  if (c.type == 'shelly_cloud' || c.type == 'tuya') return null; // already in the cloud
  final s = c.settings;
  final looksShelly =
      c.name.toLowerCase().contains('shelly') ||
      s.keys.any((k) => k.toLowerCase().startsWith('shelly')) ||
      '${s['model'] ?? ''}'.toUpperCase().startsWith('SH');
  if (c.type == 'http' && looksShelly) return 'Shelly Cloud';
  return null;
}
