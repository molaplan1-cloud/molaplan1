import 'package:material_ui/material_ui.dart';

import '../devices/provider.dart';
import '../models/models.dart';
import '../remote/router.dart';
import '../state/app_state.dart';
import '../state/place_locator.dart';
import 'app_scope.dart';

/// The path this connection last used, or a cloud inference for internet services that never go
/// through the router. Null until a call has finished – a saved `bridgeHome` alone is not enough
/// to show the bridge badge.
LiveRoute? liveRouteFor(AppState st, ConnectionConfig? c) {
  if (c == null) return null;
  final last = st.remote.router.lastRoute(c.id);
  // A "direct" call to an internet address (a cloud API) is the cloud, not this LAN.
  if (last == LiveRoute.lan && isCloudAddressed(c)) return LiveRoute.cloud;
  if (last != null) return last;
  if (c.type == 'weather') return LiveRoute.cloud;
  if (RemoteRouter.internetOnlyTypes.contains(c.type)) {
    // On the web some internet services still go through the home bridge; wait for a live call.
    if (st.remote.router.remoteOnly && !RemoteRouter.webInternetTypes.contains(c.type)) {
      return null;
    }
    return LiveRoute.cloud;
  }
  return null;
}

/// The connection talks to a public internet address (a cloud API), not a home-network one.
bool isCloudAddressed(ConnectionConfig c) {
  final host = settingsTalkHost(c.settings);
  return host.isNotEmpty && !hostLooksLikeLan(host) && host != '127.0.0.1' && host != 'localhost';
}

/// MPL-34: the list group of a connection – "Lähiverkossa", "Kotisillan … kautta (etänä)",
/// "Pilvi" or "Ei yhteyttä" (nothing answered yet counts as no connection).
RouteGroup routeGroupFor(AppState st, ConnectionConfig c) => switch (liveRouteFor(st, c)) {
  LiveRoute.lan => RouteGroup.lan,
  LiveRoute.bridge => RouteGroup.bridge,
  LiveRoute.cloud => RouteGroup.cloud,
  LiveRoute.none || null => RouteGroup.none,
};

String routeGroupLabel(BuildContext context, RouteGroup g, {String? bridgeName}) {
  switch (g) {
    case RouteGroup.lan:
      return tx(context, 'Lähiverkossa', 'On the local network');
    case RouteGroup.bridge:
      final n = bridgeName?.trim() ?? '';
      return n.isEmpty
          ? tx(context, 'Kotisillan kautta (etänä)', 'Via the home bridge (remote)')
          : tx(context, 'Kotisillan $n kautta (etänä)', 'Via the $n home bridge (remote)');
    case RouteGroup.cloud:
      return tx(context, 'Pilvi', 'Cloud');
    case RouteGroup.none:
      return tx(context, 'Ei yhteyttä', 'No connection');
  }
}

/// Name of the bridge the last (or configured fallback) route would use.
String? liveRouteBridgeName(AppState st, ConnectionConfig? c) {
  if (c == null) return null;
  final stored = c.settings['bridgeHome'];
  final home =
      st.remote.router.lastRouteBridgeHome(c.id) ??
      (stored is String && stored.isNotEmpty ? stored : null) ??
      st.remote.paired?.home;
  if (home == null || home.isEmpty) return st.remote.paired?.name;
  return st.ownBridges.where((b) => b.home == home).firstOrNull?.name ?? st.remote.paired?.name;
}

String liveRouteMessage(BuildContext context, LiveRoute route, {String? bridgeName}) {
  switch (route) {
    case LiveRoute.lan:
      return tx(context, 'Suora yhteys (lähiverkko)', 'Direct connection (local network)');
    case LiveRoute.bridge:
      final name = bridgeName?.trim() ?? '';
      return name.isEmpty
          ? tx(context, 'Kotisillan kautta', 'Via the home bridge')
          : tx(context, 'Kotisillan $name kautta', 'Via the $name home bridge');
    case LiveRoute.cloud:
      return tx(context, 'Pilvi', 'Cloud');
    case LiveRoute.none:
      return tx(context, 'Ei yhteyttä', 'No connection');
  }
}

/// Corner badge (and tooltip) for the live route of a tile or connection. [LiveRoute.none] draws
/// nothing on a tile (its error icon already says it); lists use [iconOnly].
class TileRouteBadge extends StatelessWidget {
  const TileRouteBadge({
    super.key,
    required this.route,
    this.bridgeName,
    this.compact = false,
    this.iconOnly = false,
  });

  final LiveRoute route;
  final String? bridgeName;
  final bool compact;
  final bool iconOnly;

  IconData get icon => switch (route) {
    LiveRoute.lan => Icons.lan_outlined,
    LiveRoute.bridge => Icons.router_outlined,
    LiveRoute.cloud => Icons.cloud_outlined,
    LiveRoute.none => Icons.link_off,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final message = liveRouteMessage(context, route, bridgeName: bridgeName);
    final Widget child;
    if (route == LiveRoute.bridge && !compact && !iconOnly) {
      child = Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(10)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: cs.onSecondaryContainer),
            const SizedBox(width: 3),
            Text(tx(context, 'Kotisilta', 'Bridge'), style: TextStyle(fontSize: 11, color: cs.onSecondaryContainer)),
          ],
        ),
      );
    } else {
      final color = route == LiveRoute.bridge ? cs.primary : cs.onSurfaceVariant;
      child = Icon(icon, size: 16, color: color);
    }
    return Tooltip(message: message, child: child);
  }
}
