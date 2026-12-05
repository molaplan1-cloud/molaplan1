// R780 (t371): deletion marks ("tombstones") for the synced setup. The three-way merge (merge3.dart)
// keeps an item that was deleted on one device when the other device changed it in the meantime
// (renamed, a new IP written by the driver, a field an app update added …), and an old copy on a
// second device then brings the deleted device back and uploads it again. A deleted device,
// card, room or place now leaves a mark {kind:id → time}; the mark travels with the synced config and
// wins over any copy of the item, on every device, until it is pruned (after [tombstoneTtl]).
//
// Keys: 'c:' connection (device), 't:' tile (card), 'd:' dashboard (room), 'p:' place.
// Adding the item again (same id: undo, a template, "copy the home's views") removes its mark.
import 'dart:convert';

const tombstoneField = 'deleted';
const tombstoneTtl = Duration(days: 120);
const tombstoneMax = 2000;

/// Parses the mark map of a config (JSON object of key → ms since epoch); anything else is empty.
Map<String, int> parseTombstones(Object? v) {
  if (v is! Map) return {};
  final out = <String, int>{};
  for (final e in v.entries) {
    final t = e.value;
    if (t is num) out['${e.key}'] = t.toInt();
  }
  return out;
}

/// Drops marks older than [tombstoneTtl] and keeps at most [tombstoneMax] (the newest).
Map<String, int> pruneTombstones(Map<String, int> m, {int? now}) {
  final t = now ?? DateTime.now().millisecondsSinceEpoch;
  final min = t - tombstoneTtl.inMilliseconds;
  final live = m.entries.where((e) => e.value >= min).toList();
  if (live.length > tombstoneMax) {
    live.sort((a, b) => b.value.compareTo(a.value));
    live.removeRange(tombstoneMax, live.length);
  }
  return {for (final e in live) e.key: e.value};
}

/// Both sets of marks; for a key in both the later time.
Map<String, int> unionTombstones(Map<String, int> a, Map<String, int> b) {
  final out = {...a};
  for (final e in b.entries) {
    final have = out[e.key];
    if (have == null || e.value > have) out[e.key] = e.value;
  }
  return out;
}

class TombstoneResult {
  TombstoneResult(this.config, this.removed);
  final Map<String, dynamic> config;

  /// How many items were taken out because they carry a mark.
  final int removed;
}

/// [cfg] (a synced config as JSON) without the connections, cards, rooms and places that carry a mark
/// in [marks] (default: the config's own `deleted`). [cfg] itself is not changed.
TombstoneResult applyTombstones(Map<String, dynamic> cfg, {Map<String, int>? marks}) {
  final m = marks ?? parseTombstones(cfg[tombstoneField]);
  if (m.isEmpty) return TombstoneResult(cfg, 0);
  var removed = 0;
  List<Object?>? filter(Object? list, String kind) {
    if (list is! List) return null;
    final out = <Object?>[];
    for (final e in list) {
      if (e is Map && e['id'] is String && m.containsKey('$kind:${e['id']}')) {
        removed++;
        continue;
      }
      out.add(e);
    }
    return out;
  }

  final out = Map<String, dynamic>.from(cfg);
  final conns = filter(cfg['connections'], 'c');
  if (conns != null) out['connections'] = conns;
  final places = filter(cfg['places'], 'p');
  if (places != null) out['places'] = places;
  final rooms = filter(cfg['dashboards'], 'd');
  if (rooms != null) {
    out['dashboards'] = [
      for (final d in rooms)
        if (d is Map && d['tiles'] is List)
          {...Map<String, dynamic>.from(d), 'tiles': filter(d['tiles'], 't')}
        else
          d,
    ];
  }
  if (m.isNotEmpty) out[tombstoneField] = m;
  return TombstoneResult(out, removed);
}

/// The marks of a config as they would be written (for comparing).
String tombstoneFingerprint(Map<String, int> m) => jsonEncode(Map.fromEntries(m.entries.toList()..sort((a, b) => a.key.compareTo(b.key))));
