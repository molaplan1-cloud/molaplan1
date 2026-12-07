/// "Etsi laitteet": the first thing on the add-device page. Scans the home network
/// (or the bridge's network through the relay when away) and offers one-tap adds.
library;

import '../core/plat.dart';

import 'package:material_ui/material_ui.dart';

import '../devices/find.dart';
import '../devices/registry.dart';
import '../devices/scanner.dart';
import '../models/models.dart';
import '../owned/molaplan_product.dart';
import '../owned/owned_store.dart';
import '../templates/device_templates.dart';
import 'add_device_wizard.dart';
import 'app_scope.dart';
import 'modbus_scan_page.dart';
import 'molaplan_tile.dart';
import 'template_gallery.dart';
import 'web_info.dart';

/// Scan function (test hook): returns hits and whether the bridge was asked.
typedef NetworkScanner = Future<(List<ScanHit>, bool viaBridge)> Function(BuildContext context);

/// Starts the scan when the page opens (off in widget tests: they tap the button).
bool autoNetworkScan = !Plat.isFlutterTest;

Future<(List<ScanHit>, bool)> defaultNetworkScan(BuildContext context, {String? bridgeHome}) async {
  final st = AppScope.read(context);
  final locals = await localIPv4s();
  // R772 (t368u): ask the bridge of the place the device is being added to (any bridge of the
  // account), not just the one this device happens to be paired to.
  final home = bridgeHome ?? st.remote.paired?.home;
  final router = st.remote.router;
  final canAsk = home != null && (st.remote.paired?.home == home || st.ownBridges.any((b) => b.home == home && b.grant != null));
  // Scan both networks when this installation is also hosting a bridge.
  final viaBridge = canAsk;
  final r = await Future.wait([
    if (locals.isNotEmpty) scanNetwork(locals: locals).catchError((_) => <ScanHit>[]),
    if (viaBridge) scanViaBridge(router, bridgeHome: home).catchError((_) => <ScanHit>[]),
  ]);
  return (mergeScanResults(r.expand((l) => l), sameNetwork: router.sameNetwork == true), viaBridge && locals.isEmpty);
}

/// t233u: this device's results and the bridge's are merged by IP only when this device is
/// verified to be on the bridge's own network; otherwise 192.168.1.10 here and 192.168.1.10 at
/// the bridge's site are different devices and stay apart.
List<ScanHit> mergeScanResults(Iterable<ScanHit> all, {required bool sameNetwork}) {
  final list = all.toList();
  // A "router" that is not on the scanning device's own LAN (e.g. a mobile router's carrier-side
  // gateway 10.x) is not a home device – older bridges still report it.
  String net(String ip) => ip.contains('.') ? ip.substring(0, ip.lastIndexOf('.')) : ip;
  for (final side in [true, false]) {
    final own = {for (final h in list) if (h.viaBridge == side && h.role == 'self') net(h.ip)};
    if (own.isNotEmpty) list.removeWhere((h) => h.viaBridge == side && h.role == 'router' && !own.contains(net(h.ip)));
  }
  final byKey = <String, ScanHit>{};
  for (final h in list) {
    final k = sameNetwork ? h.ip : '${h.viaBridge ? 'b' : 'l'}|${h.ip}';
    // Local results first: same IP from the bridge only adds details.
    byKey.containsKey(k) ? byKey[k]!.merge(h) : byKey[k] = h;
  }
  return byKey.values.toList()..sort((a, b) => (b.known ? 1 : 0) - (a.known ? 1 : 0));
}

String scanKindLabel(BuildContext context, ScanHit h) => switch (h.kind) {
  'shelly' => 'Shelly',
  'sonoff' => h.model.isEmpty ? 'Sonoff' : 'Sonoff (${h.model})',
  'tasmota' => tx(context, 'Tasmota-laite', 'Tasmota device'),
  'hue' => 'Philips Hue Bridge',
  'dirigera' => 'IKEA Dirigera',
  'esphome' => tx(context, 'ESPHome-laite', 'ESPHome device'),
  'homeassistant' => 'Home Assistant',
  'camera' => '${tx(context, 'Kamera', 'Camera')}${h.id.isEmpty || h.id == 'onvif' ? '' : ' (${_brand(h.id)})'}',
  'homekit' => tx(context, 'HomeKit-laite', 'HomeKit device'),
  'airthings' => 'Airthings',
  'molaplan' => (() {
    final p = molaplanProduct(h.model);
    return '${tx(context, p.nameFi, p.nameEn)} ${molaplanShortId(h.id)}';
  })(),
  _ => tx(context, 'Tuntematon laite', 'Unknown device'),
};

String _brand(String id) => switch (id) {
  'hikvision' => 'Hikvision',
  'dahua' => 'Dahua',
  'reolink' => 'Reolink',
  'tapo' => 'TP-Link Tapo',
  'ezviz' => 'Ezviz',
  _ => id,
};

String deviceTypeLabel(BuildContext context, String type) => switch (type) {
  'phone' => tx(context, 'Puhelin', 'Phone'),
  'tablet' => tx(context, 'Tabletti', 'Tablet'),
  'computer' => tx(context, 'Tietokone', 'Computer'),
  'printer' => tx(context, 'Tulostin', 'Printer'),
  'tv' => tx(context, 'TV / mediatoistin', 'TV / media player'),
  'speaker' => tx(context, 'Kaiutin', 'Speaker'),
  'router' => tx(context, 'Reititin', 'Router'),
  'nas' => tx(context, 'Verkkolevy', 'Network storage'),
  'camera' => tx(context, 'Kamera', 'Camera'),
  'server' => tx(context, 'Palvelin', 'Server'),
  'iot' => tx(context, 'Älylaite', 'Smart device'),
  _ => '',
};

IconData deviceTypeIcon(String type) => switch (type) {
  'phone' => Icons.smartphone,
  'tablet' => Icons.tablet_android,
  'computer' => Icons.computer,
  'printer' => Icons.print_outlined,
  'tv' => Icons.tv,
  'speaker' => Icons.speaker_outlined,
  'router' => Icons.router_outlined,
  'nas' => Icons.storage_outlined,
  'camera' => Icons.videocam_outlined,
  'server' => Icons.dns_outlined,
  'iot' => Icons.memory,
  _ => Icons.device_unknown_outlined,
};

/// The title of a line: own name > role > best name from the scan > type.
String scanTitle(BuildContext context, ScanHit h, Map<String, String> own) {
  final mine = own[h.nameKey] ?? own[h.ip];
  if (mine != null && mine.isNotEmpty) return mine;
  if (h.role == 'self') {
    final n = h.names['Tämä laite'] ?? h.model;
    return h.viaBridge
        ? tx(context, 'Kotisilta', 'Home bridge') + (n.isEmpty ? '' : ' ($n)')
        : tx(context, 'Tämä laite', 'This device') + (n.isEmpty ? '' : ' ($n)');
  }
  if (h.role == 'iphone') return tx(context, 'iPhonen hotspot', 'iPhone hotspot');
  if (h.role == 'android') return tx(context, 'Puhelimen hotspot', 'Phone hotspot');
  final best = h.bestName;
  if (h.role == 'router') {
    return tx(context, 'Reititin / hotspot', 'Router / hotspot') + (best.isEmpty ? '' : ' ($best)');
  }
  if (h.kind == 'molaplan') {
    // t400u: the customer's name – the account's for an owned device, else the one stored on the device.
    final owned = OwnedStore.instance.byId(h.id)?.name;
    final lbl = scanKindLabel(context, h);
    final n = molaplanDisplayName(accountName: owned, deviceName: h.names['Molaplan'], id: h.id, type: h.model);
    // The default fallback is in Finnish; show the localised label instead.
    return n == molaplanFallbackName(h.id, type: h.model) ? lbl : n;
  }
  if (h.known) return h.name.isNotEmpty ? h.name : scanKindLabel(context, h);
  if (best.isNotEmpty) return best;
  if (h.hint == 'ntfy_panel') return tx(context, 'Valvontapaneeli', 'Security panel');
  if (h.hint == 'esp') return tx(context, 'ESP32-laite', 'ESP32 device');
  final t = deviceTypeLabel(context, h.type);
  return t.isNotEmpty ? t : scanKindLabel(context, h);
}

IconData scanIcon(String kind, [String model = '']) => switch (kind) {
  'molaplan' => molaplanProduct(model).icon,
  'camera' => Icons.videocam_outlined,
  'hue' => Icons.lightbulb_outline,
  'dirigera' => Icons.hub_outlined,
  'homeassistant' => Icons.home_outlined,
  'homekit' => Icons.devices_other,
  'airthings' => Icons.sensors,
  'unknown' || 'http' => Icons.device_unknown_outlined,
  _ => Icons.power_outlined,
};

class NetworkScanCard extends StatefulWidget {
  const NetworkScanCard({super.key, this.dashboard, this.onAdded, this.scanner});
  final Dashboard? dashboard;
  final void Function(bool viaWizard)? onAdded;
  final NetworkScanner? scanner;

  @override
  State<NetworkScanCard> createState() => _NetworkScanCardState();
}

class _NetworkScanCardState extends State<NetworkScanCard> {
  bool scanning = false;
  bool scanned = false;
  bool remote = false;
  List<ScanHit> hits = [];
  final open = <String>{};

  @override
  void initState() {
    super.initState();
    if (autoNetworkScan && !_webWithoutBridge) WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  /// R250: a browser cannot scan the network itself – only the home bridge can.
  bool get _webWithoutBridge {
    if (!Plat.isWeb || widget.scanner != null) return false;
    final st = AppScope.read(context);
    final home = st.bridgeForRoom(widget.dashboard);
    return !st.remote.isPaired && !(home != null && st.ownBridges.any((b) => b.home == home && b.grant != null));
  }

  Future<void> _scan() async {
    if (scanning || !mounted) return;
    setState(() => scanning = true);
    var r = (<ScanHit>[], false);
    try {
      final home = AppScope.read(context).bridgeForRoom(widget.dashboard);
      r = await (widget.scanner ?? ((c) => defaultNetworkScan(c, bridgeHome: home)))(context);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      scanning = false;
      scanned = true;
      hits = r.$1;
      remote = r.$2;
    });
  }

  Future<Dashboard?> _targetRoom(ScanHit hit) async {
    final st = AppScope.read(context);
    PlaceConfig? place;
    if (hit.viaBridge && hit.bridgeHome != null) {
      place = st.config.places.where((p) => p.bridgeHome == hit.bridgeHome).firstOrNull;
    }
    final selected = widget.dashboard;
    final selectedPlace = st.place(selected?.placeId);
    // The scan can return both networks at once while the bridge is reachable.
    // In that case `remote` is false, but a local hit still must not silently
    // land in the selected place if that place belongs to a different bridge.
    final foundAtAnotherSite = !hit.viaBridge &&
        st.remote.router.sameNetwork != true &&
        selectedPlace?.bridgeHome != null &&
        selectedPlace?.bridgeHome == st.remote.paired?.home;
    if (place == null && selected != null && !foundAtAnotherSite) return selected;
    if (place == null && st.config.places.length == 1) place = st.config.places.single;
    if (place == null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tx(c, 'Mihin paikkaan lisätään?', 'Where should it be added?')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final p in st.config.places)
                  ListTile(
                    leading: const Icon(Icons.home_work_outlined),
                    title: Text(p.name),
                    subtitle: Text(p.bridgeHome == null ? tx(c, 'Ei kotisiltaa', 'No home bridge') : tx(c, 'Kotisilta liitetty', 'Home bridge linked')),
                    onTap: () => Navigator.pop(c, p.id),
                  ),
                ListTile(
                  leading: const Icon(Icons.add_home_outlined),
                  title: Text(tx(c, 'Luo uusi paikka', 'Create a place')),
                  onTap: () => Navigator.pop(c, '__new_place__'),
                ),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tx(c, 'Peruuta', 'Cancel'))) ],
        ),
      );
      if (!mounted || choice == null) return null;
      if (choice == '__new_place__') {
        final name = await promptText(context, tx(context, 'Uusi paikka', 'New place'), hint: tx(context, 'esim. Koti, Mökki tai Varasto', 'e.g. Home, Cottage or Warehouse'));
        if (name == null || name.trim().isEmpty || !mounted) return null;
        place = await st.addPlace(name.trim());
        if (!mounted) return null;
      } else {
        place = st.place(choice);
      }
    }
    if (place == null) return null;

    final rooms = st.config.dashboards.where((d) => d.placeId == place!.id).toList();
    if (rooms.length == 1) return rooms.single;
    String? roomId;
    if (rooms.length > 1) {
      roomId = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tx(c, 'Mihin huoneeseen?', 'Which room?')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final room in rooms)
                  ListTile(leading: const Icon(Icons.meeting_room_outlined), title: Text(room.name), onTap: () => Navigator.pop(c, room.id)),
                ListTile(leading: const Icon(Icons.add), title: Text(tx(c, 'Luo uusi huone', 'Create a room')), onTap: () => Navigator.pop(c, '__new_room__')),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(tx(c, 'Peruuta', 'Cancel'))) ],
        ),
      );
      if (roomId == null || !mounted) return null;
      if (roomId != '__new_room__') return rooms.where((r) => r.id == roomId).firstOrNull;
    }
    if (!mounted) return null;
    final name = await promptText(context, tx(context, 'Lisää huone', 'Add room'), hint: tx(context, 'esim. Olohuone tai keittiö', 'e.g. Living room or kitchen'));
    if (name == null || name.trim().isEmpty || !mounted) return null;
    return st.addDashboard(name.trim(), placeId: place.id);
  }

  Future<void> _add(ScanHit h) async {
    final flow = h.addFlow;
    if (flow == null) return;
    if (flow.$1 == 'molaplan') return _addMolaplan(h, flow.$2);
    final dashboard = await _targetRoom(h);
    if (dashboard == null || !mounted) return;
    Widget? page;
    if (flow.$1 == 'provider') {
      final p = providerById(flow.$2) ?? providerById('camera_onvif');
      if (p == null) return;
      page = AddDeviceWizard(provider: p, dashboard: dashboard, initial: h.candidate(p.id));
    } else {
      final t = deviceTemplates.where((t) => t.id == flow.$2).firstOrNull;
      if (t == null) return;
      // Cloud-only devices (Airthings) have no address to fill.
      final initial = t.id == 'airthings' ? const <String, dynamic>{} : {'address': h.address, if (h.name.isNotEmpty) 'name': h.name};
      if (t.id == 'homeassistant') {
        final ok = await openTemplateSetup(context, t, dashboard: dashboard, initialValues: initial);
        if (ok == true) widget.onAdded?.call(false);
        return;
      }
      page = TemplateSetupPage(
        template: t,
        dashboard: dashboard,
        initialValues: initial,
      );
    }
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => page!));
    if (ok == true) widget.onAdded?.call(flow.$1 == 'provider');
  }

  /// t399u: a Molaplan device from the LAN list → (sign in +) claim if needed → the tile for its firmware type.
  Future<void> _addMolaplan(ScanHit h, String type) async {
    final st = AppScope.read(context);
    final dev = await ensureOwnedMolaplanDevice(context, id: h.id, type: type);
    if (dev == null || !mounted) return;
    final dashboard = await _targetRoom(h);
    if (dashboard == null || !mounted) return;
    final added = await addMolaplanTileFor(st, dashboard, dev);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(added
          ? tx(context, 'Kortti lisätty: ${dev.displayName}', 'Card added: ${dev.displayName}')
          : tx(context, 'Kortti on jo tässä näkymässä.', 'The card is already on this dashboard.')),
    ));
    if (added) widget.onAdded?.call(false);
  }

  Future<void> _addNtfy(ScanHit h) async {
    final dashboard = await _targetRoom(h);
    if (dashboard == null || !mounted) return;
    final t = deviceTemplates.where((t) => t.id == 'ntfy_device').firstOrNull;
    if (t == null) return;
    final best = scanTitle(context, h, AppScope.read(context).config.scanNames);
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TemplateSetupPage(template: t, dashboard: dashboard, initialValues: {...ntfyKvPanelPreset, 'preset': 'kv_panel', 'name': best}),
      ),
    );
    if (ok == true) widget.onAdded?.call(false);
  }

  Widget _details(BuildContext context, ScanHit h, bool adv) {
    final title = scanTitle(context, h, AppScope.read(context).config.scanNames);
    final type = deviceTypeLabel(context, h.type);
    final parts = <String>[
      if (h.known && h.name.isNotEmpty && h.name != scanKindLabel(context, h)) scanKindLabel(context, h),
      if (!h.known && type.isNotEmpty && type != title && h.role.isEmpty) type,
      if (!h.known && h.maker.isNotEmpty && !title.contains(h.maker))
        h.maker
      else if (!h.known && h.maker.isEmpty && h.vendor != null)
        h.vendor!,
      if (!h.known && h.model.isNotEmpty && !title.contains(h.model) && h.role != 'self') h.model,
      if (h.known && h.addFlow == null) tx(context, 'ei vielä ohjattavissa', 'not controllable yet'),
      if (h.kind == 'airthings')
        tx(context, 'Airthings: lisää pilven tai Bluetoothin kautta', 'Airthings: add via the cloud or Bluetooth'),
      if (!h.known || adv) h.known ? h.address : h.ip,
      if (h.viaBridge) tx(context, 'kotisillan kautta', 'via home bridge'),
      if (h.hint == 'ntfy_panel')
        tx(context, 'ohjataan ntfy-viesteillä', 'controlled with ntfy messages')
      else if (h.hint == 'esp')
        tx(context, 'jos tämä on valvontapaneeli, lisää se ntfy-komentolaitteena', 'if this is a security panel, add it as an ntfy command device'),
    ];
    return Text(parts.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis);
  }

  /// Advanced: where each name came from, ports, MAC.
  Widget _sources(BuildContext context, ScanHit h) {
    final small = Theme.of(context).textTheme.bodySmall;
    final rows = <(String, String)>[
      for (final e in h.names.entries) (e.key, e.value),
      if (h.model.isNotEmpty) (tx(context, 'Malli', 'Model'), h.model),
      if (h.mac != null) ('MAC', '${h.mac}${h.vendor == null ? '' : ' (${h.vendor})'}'),
      if (h.ports.isNotEmpty) (tx(context, 'Portit', 'Ports'), (h.ports.toList()..sort()).join(', ')),
      if (h.services.isNotEmpty) ('DNS-SD', h.services.map((s) => s.replaceAll('._tcp', '')).join(', ')),
      (tx(context, 'Lähteet', 'Sources'), h.via.join(' + ')),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final r in rows) Text('${r.$1}: ${r.$2}', key: ValueKey('scan-src-${h.ip}-${r.$1}'), style: small),
        ],
      ),
    );
  }

  Future<void> _rename(ScanHit h) async {
    final st = AppScope.read(context);
    final ctl = TextEditingController(text: st.config.scanNames[h.nameKey] ?? h.bestName);
    final v = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tx(c, 'Nimeä laite', 'Name the device')),
        content: TextField(
          key: const ValueKey('scan-rename-field'),
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(
            helperText: tx(c, 'Nimi muistetaan tällä laitteella.', 'Remembered on this device.'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tx(c, 'Peruuta', 'Cancel'))),
          FilledButton(
            key: const ValueKey('scan-rename-ok'),
            onPressed: () => Navigator.pop(c, ctl.text),
            child: Text(tx(c, 'Tallenna', 'Save')),
          ),
        ],
      ),
    );
    if (v != null) await st.setScanName(h.nameKey, v);
  }

  Widget _tile(BuildContext context, ScanHit h, bool adv, {bool addable = true}) {
    final own = AppScope.of(context).config.scanNames;
    final unknown = !h.known;
    final ntfy = addable && unknown && h.hint.isNotEmpty;
    final line = ListTile(
      key: ValueKey('scan-hit-${h.ip}'),
      leading: Icon(
        h.known ? scanIcon(h.kind, h.model) : deviceTypeIcon(h.role == 'self' ? h.type : (h.role.isEmpty ? h.type : 'router')),
      ),
      title: Text(scanTitle(context, h, own), key: ValueKey('scan-title-${h.ip}')),
      subtitle: _details(context, h, adv),
      trailing: addable && h.addFlow != null
          ? FilledButton.tonal(
              key: ValueKey('scan-add-${h.ip}'),
              onPressed: () => _add(h),
              child: Text(tx(context, 'Lisää laite', 'Add device')),
            )
          : ntfy
          // t233u: an ESP32 panel (e.g. 'kamera valvonta') is controlled over ntfy, not by IP.
          ? TextButton(
              key: ValueKey('scan-ntfy-${h.ip}'),
              onPressed: () => _addNtfy(h),
              child: Text(tx(context, 'Lisää komentolaitteena', 'Add as command device')),
            )
          : (unknown && h.role != 'self'
                ? IconButton(
                    key: ValueKey('scan-rename-${h.ip}'),
                    tooltip: tx(context, 'Nimeä', 'Rename'),
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    onPressed: () => _rename(h),
                  )
                : null),
      onTap: addable && h.addFlow != null
          ? () => _add(h)
          : (adv ? () => setState(() => open.contains(h.ip) ? open.remove(h.ip) : open.add(h.ip)) : null),
    );
    if (!adv) return line;
    return Column(
      key: ValueKey('scan-more-${h.ip}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [line, if (open.contains(h.ip)) _sources(context, h)],
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    if (_webWithoutBridge) {
      return Card(
        key: const ValueKey('scan-web-app-only'),
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: ListTile(
          leading: const Icon(Icons.devices_other),
          title: Text(tx(context, 'Laitehaku toimii selaimessa vain kotisillan kautta', 'In the browser, device search works only through a home bridge')),
          subtitle: Text(tx(context, 'Voit silti lisätä pilvi- ja ntfy-laitteita alta.', 'You can still add cloud and ntfy devices below.')),
          onTap: () => showWebLimitsDialog(context),
        ),
      );
    }
    final adv = st.config.advanced;
    final known = hits.where((h) => h.known).toList();
    final unknown = hits.where((h) => !h.known).toList();
    final addableCount = hits.where((h) => h.addFlow != null || (!h.known && h.hint.isNotEmpty)).length;
    final theme = Theme.of(context);
    // t233u: paired with a home elsewhere -> 'Tämä verkko' and '<home> (<bridge>) – kotisillan kautta'.
    int order(ScanHit h) => h.role == 'self' ? 0 : (h.known ? 1 : (h.hint.isNotEmpty ? 2 : 3));
    final local = hits.where((h) => !h.viaBridge).toList()..sort((a, b) => order(a) - order(b));
    final bridged = hits.where((h) => h.viaBridge).toList()..sort((a, b) => order(a) - order(b));
    final split = bridged.isNotEmpty && st.remote.router.sameNetwork != true;
    final bridgeModel = bridged.where((h) => h.role == 'self').map((h) => h.names['Tämä laite'] ?? h.model).firstOrNull ?? '';
    final homeLabel =
        '${st.ownBridges.where((b) => b.home == bridged.firstOrNull?.bridgeHome).firstOrNull?.name ?? st.remote.paired?.name ?? tx(context, 'Koti', 'Home')}${bridgeModel.isEmpty ? '' : ' ($bridgeModel)'} – ${tx(context, 'kotisillan kautta', 'via the home bridge')}';
    return Card(
      key: const ValueKey('network-scan'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: Icon(Icons.radar, color: theme.colorScheme.primary),
              title: Text(tx(context, 'Etsi laitteet', 'Find devices'), style: theme.textTheme.titleMedium),
              subtitle: Text(
                scanning
                    ? tx(context, 'Etsitään kotiverkosta…', 'Searching your home network…')
                    : !scanned
                    ? tx(
                        context,
                        'Home Assistantia ei tarvita. Molaplan etsii suoraan tämän lähiverkon laitteita.',
                        'Home Assistant is not required. Molaplan searches for devices directly on this local network.',
                      )
                    : known.isEmpty && addableCount == 0
                    ? tx(
                        context,
                        'Tunnettuja laitteita ei löytynyt. Valitse merkki alta.',
                        'No known devices found. Pick the brand below.',
                      )
                    : known.isEmpty
                    ? tx(
                        context,
                        'Löytyi $addableCount lisättävää laitetta. Valitse laite, niin Molaplan hakee sen kortit.',
                        'Found $addableCount devices that can be added. Choose one and Molaplan will find its cards.',
                      )
                    : tx(context, 'Löytyi ${known.length} tunnettua laitetta; $addableCount voi lisätä. Valitse laite, niin Molaplan hakee sen kortit.', 'Found ${known.length} recognised devices; $addableCount can be added. Choose one and Molaplan will find its cards.'),
              ),
              trailing: scanning
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : TextButton(
                      key: const ValueKey('scan-start'),
                      onPressed: _scan,
                      child: Text(
                        scanned ? tx(context, 'Etsi uudelleen', 'Search again') : tx(context, 'Etsi', 'Search'),
                      ),
                    ),
            ),
            if (scanning) const LinearProgressIndicator(),
            if (addableCount > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  tx(
                    context,
                    'Valitse Lisää laite. Seuraavaksi valitset paikan ja huoneen sekä laitteesta tuotavat ohjaukset ja mittaukset. Jos tarvitaan tunnus, hyväksyntä, parituskoodi tai portti, Molaplan pyytää sitä ja näyttää ohjeet.',
                    'Choose Add device. Next, choose a place and room, then the controls and readings to add. If credentials, approval, a pairing code or a port are needed, Molaplan will ask and show instructions.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('scan-modbus'),
                  onPressed: () async {
                    final f = await showModbusScan(context);
                    if (f == null || !context.mounted) return;
                    final t = deviceTemplates.firstWhere((x) => x.id == 'modbus_iv');
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TemplateSetupPage(
                          template: t,
                          initialValues: {
                            'address': f.ip,
                            'port': f.port,
                            'unitId': f.unit,
                            if (f.rtu) 'framing': 'rtu',
                            if (f.identity.isNotEmpty) 'name': f.identity,
                            'profile': ?f.profile,
                            if (f.busy) '_haBusy': true,
                          },
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.settings_input_component_outlined),
                  label: Text(tx(context, 'Skannaa Modbus', 'Scan Modbus')),
                ),
              ),
            ),
            if (remote)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  tx(
                    context,
                    'Et ole kotona: kotisilta etsi laitteet kotiverkosta.',
                    'You are away: the home bridge searched your home network.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (split) ...[
              for (final g in [(false, local), (true, bridged)])
                if (g.$2.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      g.$1 ? homeLabel : tx(context, 'Tämä verkko', 'This network'),
                      key: ValueKey(g.$1 ? 'scan-group-bridge' : 'scan-group-local'),
                      style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
                    ),
                  ),
                  if (!g.$1)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        tx(
                          context,
                          'Nämä löytyivät tämän laitteen lähiverkosta. Valitse niille oma paikka; niitä ei lisätä etäkotisillan paikkaan.',
                          'These were found on this device’s local network. Choose their place; they will not be added to the remote bridge’s place.',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  for (final h in g.$2) _tile(context, h, adv, addable: true),
                ],
            ] else ...[
            for (final h in known) _tile(context, h, adv),
            if (unknown.isNotEmpty)
              ExpansionTile(
                key: const ValueKey('scan-unknown'),
                leading: const Icon(Icons.device_unknown_outlined),
                title: Text(
                  tx(
                    context,
                    'Muut laitteet verkossa (${unknown.length})',
                    'Other devices on the network (${unknown.length})',
                  ),
                ),
                subtitle: Text(
                  tx(
                    context,
                    'Näitä laitteita ei vielä voi lisätä suoraan. Valitse laitteen merkki alta, jos se puuttuu listasta. iPhone näkyy nimellä vain hereillä ollessaan.',
                    'These devices cannot be added directly yet. Choose the brand below if it is missing from the list. iPhones show their name only while awake.',
                  ),
                ),
                children: [for (final h in unknown) _tile(context, h, adv)],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
