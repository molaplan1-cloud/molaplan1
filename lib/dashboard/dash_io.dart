/// R748 (t358u): copying, exporting and importing dashboards as JSON. Never contains passwords,
/// tokens or other connection secrets – only the cards (which refer to connections by id) and
/// the look.
library;

import 'dart:convert';

import '../models/models.dart';
import '../state/app_state.dart';
import 'dash_style.dart';

/// Copies of [tiles] with fresh ids; group children and conditions follow the new ids.
List<TileConfig> cloneTiles(List<TileConfig> tiles) {
  final map = {for (final t in tiles) t.id: newId()};
  return [
    for (final t in tiles)
      () {
        final c = t.copy();
        c.id = map[t.id]!;
        c.feed = null;
        c.lastAlarm = null;
        if (isLayoutGroupCard(c)) {
          c.read = {
            ...c.read,
            'children': [for (final id in layoutGroupChildren(c)) map[id] ?? id],
          };
        }
        final cond = c.read['conditionTile'];
        if (cond is String && map.containsKey(cond)) c.read = {...c.read, 'conditionTile': map[cond]};
        return c;
      }(),
  ];
}

const _kindDashboard = 'molaplan-dashboard';
const _kindStyle = 'molaplan-style';

/// The look only (portable between accounts) or the whole dashboard.
String exportDashboardJson(Dashboard d, {bool withCards = false}) {
  final j = <String, dynamic>{
    'kind': withCards ? _kindDashboard : _kindStyle,
    'formatVersion': 1,
    if (withCards) 'name': d.name,
    'style': dashStyleOf(d).toJson(),
    if (withCards) 'tiles': [for (final t in cloneTiles(d.tiles)) t.toJson()],
  };
  return const JsonEncoder.withIndent('  ').convert(j);
}

/// Result of an import: the error text (Finnish/English via [fi]/[en]) or null when it worked.
class DashImport {
  DashImport.ok(this.created) : error = null;
  DashImport.fail(this.error) : created = null;
  final Dashboard? created;
  final (String, String)? error;
  bool get ok => error == null;
}

Future<DashImport> importDashboardJson(AppState st, String text, Dashboard target) async {
  final Object? j;
  try {
    j = jsonDecode(text);
  } catch (_) {
    return DashImport.fail(('Teksti ei ole kelvollista JSONia.', 'The text is not valid JSON.'));
  }
  if (j is! Map) return DashImport.fail(('Odotin JSON-objektia.', 'Expected a JSON object.'));
  final styleJson = j['style'] is Map ? Map<String, dynamic>.from(j['style'] as Map) : (j['kind'] == null ? Map<String, dynamic>.from(j) : null);
  if (j['kind'] == _kindDashboard && j['tiles'] is List) {
    final tiles = cloneTiles([
      for (final e in j['tiles'] as List)
        if (e is Map) TileConfig.fromJson(Map<String, dynamic>.from(e)),
    ]);
    final d = await st.addDashboardWith(
      '${j['name'] ?? target.name}',
      placeId: target.placeId,
      style: DashStyle.fromJson(styleJson).toJson(),
      tiles: tiles,
    );
    return DashImport.ok(d);
  }
  if (styleJson == null) return DashImport.fail(('Tästä ei löytynyt ulkoasua.', 'No look found in this.'));
  await st.setDashboardStyle(target, DashStyle.fromJson(styleJson).toJson());
  return DashImport.ok(null);
}

/// A copy of [d] ("… (kopio)") right after it.
Future<Dashboard> duplicateDashboard(AppState st, Dashboard d, String suffix) {
  final i = st.config.dashboards.indexOf(d);
  return st.addDashboardWith(
    '${d.name} $suffix',
    placeId: d.placeId,
    style: Map<String, dynamic>.from(d.style),
    tiles: cloneTiles(d.tiles),
    index: i < 0 ? null : i + 1,
  );
}
