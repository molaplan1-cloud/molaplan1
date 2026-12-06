/// MPL-34: "Missä olen", where each place's home bridge is, devices grouped by how they are reached
/// right now, and moving devices to another place. Generic wording only.
library;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../state/place_locator.dart';
import 'app_scope.dart';
import 'tile_route_badge.dart';

/// "Olet nyt: `<paikka>` (lähiverkko)" / "Et ole minkään paikan lähiverkossa" / …
String whereAmIText(BuildContext context, AppState st) {
  final w = st.whereAmI;
  final p = w.place;
  if (p != null) return tx(context, 'Olet nyt: ${st.placeName(p)} (lähiverkko)', 'You are at: ${st.placeName(p)} (local network)');
  return switch (w.reason) {
    LocateReason.web => tx(context, 'Selain ohjaa kaikkia paikkoja etänä', 'The browser controls every place remotely'),
    LocateReason.ambiguous => tx(context, 'Sijainti ei varma – useampi paikka näyttää samalta verkolta', 'Location unsure – several places look like the same network'),
    LocateReason.checking => tx(context, 'Tarkistetaan, missä verkossa olet…', 'Checking which network you are on…'),
    _ => tx(context, 'Et ole minkään paikan lähiverkossa', 'You are not on any place’s local network'),
  };
}

/// "Kotisilta `<nimi>` – tässä verkossa" / "– toisessa paikassa" / "Ei kotisiltaa".
/// [inline] = lower-case start for use inside a summary line.
String bridgeWhereText(BuildContext context, AppState st, PlaceConfig p, {bool inline = false}) {
  final name = st.placeBridgeName(p)?.trim() ?? '';
  final String label;
  if (inline) {
    label = name.isEmpty ? tx(context, 'kotisilta', 'home bridge') : tx(context, 'kotisilta $name', 'home bridge $name');
  } else {
    label = name.isEmpty ? tx(context, 'Kotisilta', 'Home bridge') : tx(context, 'Kotisilta $name', 'Home bridge $name');
  }
  return switch (st.bridgeWhere(p)) {
    BridgeWhere.none => inline ? tx(context, 'ei kotisiltaa', 'no home bridge') : tx(context, 'Ei kotisiltaa', 'No home bridge'),
    BridgeWhere.here => '$label – ${tx(context, 'tässä verkossa', 'on this network')}',
    BridgeWhere.elsewhere => '$label – ${tx(context, 'toisessa paikassa', 'in another place')}',
    BridgeWhere.unknown => '$label – ${tx(context, 'sijainti ei tiedossa', 'location unknown')}',
  };
}

/// Per place: how many of its devices are in each route group (only non-empty groups).
String routeCountsText(BuildContext context, AppState st, PlaceConfig p) {
  final counts = <RouteGroup, int>{};
  for (final c in st.connectionsInPlace(p.id)) {
    final g = routeGroupFor(st, c);
    counts[g] = (counts[g] ?? 0) + 1;
  }
  final parts = [
    if ((counts[RouteGroup.lan] ?? 0) > 0) '${counts[RouteGroup.lan]} ${tx(context, 'lähiverkossa', 'local')}',
    if ((counts[RouteGroup.bridge] ?? 0) > 0) '${counts[RouteGroup.bridge]} ${tx(context, 'kotisillan kautta', 'via bridge')}',
    if ((counts[RouteGroup.cloud] ?? 0) > 0) '${counts[RouteGroup.cloud]} ${tx(context, 'pilvessä', 'cloud')}',
    if ((counts[RouteGroup.none] ?? 0) > 0) '${counts[RouteGroup.none]} ${tx(context, 'ei yhteyttä', 'no connection')}',
  ];
  return parts.join(' · ');
}

/// Prominent "Missä olen" line (sidebar, place status page).
class WhereAmIBanner extends StatelessWidget {
  const WhereAmIBanner({super.key, this.dense = false});
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final here = st.whereAmI.place != null;
    return Container(
      key: const ValueKey('where-am-i'),
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 6 : 10),
      decoration: BoxDecoration(
        color: here ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(here ? Icons.my_location : Icons.location_searching, size: 18, color: here ? cs.onPrimaryContainer : cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              whereAmIText(context, st),
              key: const ValueKey('where-am-i-text'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: here ? cs.onPrimaryContainer : cs.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Siirrä toiseen paikkaan…": picks a place (and a room when it has several) and moves [ids].
/// Returns true when something moved.
Future<bool> showMoveToPlaceDialog(BuildContext context, Set<String> ids, {String? fromPlaceId}) async {
  final st = AppScope.read(context);
  final current = {for (final id in ids) ...st.placesOfConnection(id).map((p) => p.id)};
  final places = st.config.places.where((p) => fromPlaceId == null || p.id != fromPlaceId).toList();
  if (places.isEmpty || (places.length == 1 && current.length == 1 && current.contains(places.single.id))) {
    showSnack(context, tx(context, 'Lisää ensin toinen paikka.', 'Add another place first.'));
    return false;
  }
  final target = await showDialog<PlaceConfig>(
    context: context,
    builder: (dialog) => SimpleDialog(
      key: const ValueKey('move-place-dialog'),
      title: Text(tx(context, 'Siirrä toiseen paikkaan', 'Move to another place')),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            tx(
              context,
              'Laite ja sen kortit siirtyvät. Etäyhteys käyttää sen jälkeen uuden paikan kotisiltaa (jos sillä on sellainen).',
              'The device and its cards move. Remote access then uses the new place’s home bridge (if it has one).',
            ),
            style: Theme.of(dialog).textTheme.bodySmall,
          ),
        ),
        for (final p in places)
          SimpleDialogOption(
            key: ValueKey('move-place-${p.id}'),
            onPressed: () => Navigator.pop(dialog, p),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(current.length == 1 && current.contains(p.id) ? Icons.check : Icons.home_work_outlined),
              title: Text(st.placeName(p)),
              subtitle: Text(bridgeWhereText(context, st, p)),
            ),
          ),
      ],
    ),
  );
  if (target == null || !context.mounted) return false;
  final rooms = st.config.dashboards.where((d) => d.placeId == target.id).toList();
  Dashboard? room;
  if (rooms.length > 1) {
    room = await showDialog<Dashboard>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(tx(context, 'Mihin huoneeseen?', 'Which room?')),
        children: [
          for (final r in rooms)
            SimpleDialogOption(
              key: ValueKey('move-place-room-${r.id}'),
              onPressed: () => Navigator.pop(dialog, r),
              child: Text(r.name),
            ),
        ],
      ),
    );
    if (room == null || !context.mounted) return false;
  }
  final n = await st.moveConnectionsToPlace(ids, target, room: room);
  if (context.mounted) {
    showSnack(
      context,
      tx(context, 'Siirretty paikkaan ${st.placeName(target)} ($n korttia)', 'Moved to ${st.placeName(target)} ($n cards)'),
    );
  }
  return true;
}

/// "Paikan tila": where you are, the place's home bridge, its devices grouped by live route and,
/// under "Edistyneet", the saved network that tells this place apart.
class PlaceStatusPage extends StatelessWidget {
  const PlaceStatusPage({super.key, required this.placeId});
  final String placeId;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final p = st.place(placeId);
    if (p == null) return Scaffold(appBar: AppBar());
    final conns = st.connectionsInPlace(p.id);
    final groups = <RouteGroup, List<ConnectionConfig>>{};
    for (final c in conns) {
      (groups[routeGroupFor(st, c)] ??= []).add(c);
    }
    final theme = Theme.of(context);
    final w = st.whereAmI;
    final reason = switch (w.reason) {
      LocateReason.devices => tx(context, 'paikan laitteet vastaavat suoraan', 'the place’s devices answer directly'),
      LocateReason.fingerprint => tx(context, 'tallennettu verkko (reititin) täsmää', 'saved network (router) matches'),
      LocateReason.subnet => tx(context, 'osoitealue täsmää', 'address range matches'),
      LocateReason.selfBridge => tx(context, 'tämä laite on paikan kotisilta', 'this device is the place’s home bridge'),
      LocateReason.ambiguous => tx(context, 'useampi paikka täsmää', 'several places match'),
      LocateReason.web => tx(context, 'selain ei näe lähiverkkoa', 'the browser cannot see the local network'),
      LocateReason.none => tx(context, 'mikään tallennettu verkko ei täsmää', 'no saved network matches'),
      LocateReason.checking => tx(context, 'verkkoa tarkistetaan', 'checking the network'),
    };
    return Scaffold(
      appBar: AppBar(title: Text(st.placeName(p))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          const WhereAmIBanner(),
          const SizedBox(height: 12),
          ListTile(
            key: ValueKey('place-status-bridge-${p.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.router_outlined),
            title: Text(bridgeWhereText(context, st, p)),
            subtitle: Text(_bridgeHelp(context, st, p)),
          ),
          if (conns.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(tx(context, 'Tässä paikassa ei ole vielä laitteita.', 'No devices in this place yet.')),
            ),
          for (final g in RouteGroup.values)
            if (groups[g]?.isNotEmpty ?? false) ...[
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 4),
                child: Text(
                  routeGroupLabel(context, g, bridgeName: st.placeBridgeName(p)),
                  key: ValueKey('place-group-${p.id}-${g.name}'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              for (final c in groups[g]!)
                ListTile(
                  key: ValueKey('place-device-${c.id}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: switch (liveRouteFor(st, c)) {
                    final r? => TileRouteBadge(route: r, bridgeName: liveRouteBridgeName(st, c), iconOnly: true),
                    null => const Icon(Icons.link_off, size: 16),
                  },
                  title: Text(c.name),
                  trailing: IconButton(
                    key: ValueKey('place-device-move-${c.id}'),
                    tooltip: tx(context, 'Siirrä toiseen paikkaan…', 'Move to another place…'),
                    icon: const Icon(Icons.drive_file_move_outlined),
                    onPressed: () => showMoveToPlaceDialog(context, {c.id}, fromPlaceId: p.id),
                  ),
                ),
            ],
          const SizedBox(height: 16),
          ExpansionTile(
            key: ValueKey('place-advanced-${p.id}'),
            tilePadding: EdgeInsets.zero,
            title: Text(tx(context, 'Edistyneet', 'Advanced')),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${tx(context, 'Tunnistus', 'Detection')}: $reason', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              Text(
                '${tx(context, 'Paikan tallennettu verkko', 'Place’s saved network')}: '
                '${p.lanNets.isEmpty ? '–' : p.lanNets.map((n) => '$n.x').join(', ')}'
                '${p.lanGateway == null ? '' : ' · ${tx(context, 'reititin', 'router')} ${p.lanGateway}'}'
                '${p.lanSsid == null ? '' : ' · Wi-Fi ${p.lanSsid}'}',
                key: ValueKey('place-net-${p.id}'),
                style: theme.textTheme.bodySmall,
              ),
              Text(
                '${tx(context, 'Tämän laitteen verkko', 'This device’s network')}: '
                '${st.myLanNets.isEmpty ? '–' : st.myLanNets.map((n) => '$n.x').join(', ')}'
                '${st.myGateway == null ? '' : ' · ${tx(context, 'reititin', 'router')} ${st.myGateway}'}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              Text(
                tx(
                  context,
                  'Paikka oppii verkkonsa itse, kun sen laite vastaa suoraan. Voit myös merkitä nykyisen verkon tälle paikalle.',
                  'A place learns its network when one of its devices answers directly. You can also mark the current network for this place.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    key: ValueKey('place-remember-net-${p.id}'),
                    onPressed: st.myLanNets.isEmpty ? null : () => st.rememberPlaceNetwork(p),
                    child: Text(tx(context, 'Olen nyt tässä paikassa – muista verkko', 'I am at this place now – remember network')),
                  ),
                  TextButton(
                    key: ValueKey('place-forget-net-${p.id}'),
                    onPressed: p.hasLanFingerprint ? () => st.forgetPlaceNetwork(p) : null,
                    child: Text(tx(context, 'Unohda tallennettu verkko', 'Forget saved network')),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _bridgeHelp(BuildContext context, AppState st, PlaceConfig p) => switch (st.bridgeWhere(p)) {
    BridgeWhere.none => tx(context, 'Laitteita ohjataan, kun olet paikan lähiverkossa (tai pilven kautta).', 'Devices are controlled on the place’s local network (or via the cloud).'),
    BridgeWhere.here => tx(context, 'Olet samassa verkossa: laitteita ohjataan suoraan, silta on vain varalla.', 'You are on the same network: devices are controlled directly, the bridge is only a fallback.'),
    BridgeWhere.elsewhere => tx(context, 'Tämän paikan laitteet ohjataan etänä kotisillan kautta.', 'This place’s devices are controlled remotely via the home bridge.'),
    BridgeWhere.unknown => tx(context, 'Selviää, kun laite vastaa.', 'Known once a device answers.'),
  };
}
