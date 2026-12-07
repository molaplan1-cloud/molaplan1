import '../state/net_health.dart';
import '../state/tile_runtime.dart';
import '../owned/owned_store.dart';
import 'owned_pages.dart';
import '../core/plat.dart';

import '../dashboard/dash_style.dart';
import '../dashboard/kiosk.dart';
import 'dash_pages.dart';
import 'tile_grid.dart';
import 'browser_hidden_row.dart';
import '../state/browser_tile_hide.dart';
import 'tile_status.dart';
import 'control_view.dart';
import 'energy_pages.dart';
import 'automation_pages.dart';
import 'reminder_pages.dart';
import 'smart_heating_pages.dart';
import 'log_pages.dart' show LogsPage;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../state/remote_state.dart' show OwnBridge;
import 'account_nudge.dart';
import 'add_sheet.dart';
import 'app_scope.dart';
import 'place_status.dart';
import 'heating_view.dart';
import 'remote_pages.dart';
import 'connections_page.dart';
import 'onboarding_page.dart';
import 'settings_page.dart';
import 'edit_tile_drag.dart';
import 'tile_editor.dart';
import 'tile_card_options.dart' show showTileCardOptions;
import 'tile_look.dart';
import 'tile_visuals.dart' show RoomBackdrop;
import 'tile_widget.dart';
import 'update_ui.dart';
import 'windows_update_ui.dart' show showUpdateOutcome;

IconData _roomIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('keitti') || n.contains('kitchen')) return Icons.kitchen_outlined;
  if (n.contains('olohuon') || n.contains('living')) return Icons.weekend_outlined;
  if (n.contains('makuuhuon') || n.contains('bedroom')) return Icons.bed_outlined;
  if (n.contains('kylpy') || n.contains('pesu') || n.contains('bath')) return Icons.bathtub_outlined;
  if (n.contains('sauna')) return Icons.hot_tub_outlined;
  if (n.contains('piha') || n.contains('yard')) return Icons.yard_outlined;
  if (n.contains('autotall') || n.contains('garage')) return Icons.garage_outlined;
  if (n.contains('varasto') || n.contains('store')) return Icons.inventory_2_outlined;
  if (n.contains('työ') || n.contains('office')) return Icons.work_outline;
  return Icons.meeting_room_outlined;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  String? _dashId;
  bool _editing = false;
  bool _navCollapsed = false;
  bool _pickedGallery = false;
  bool _pickedCardLibrary = false;
  Timer? _hourly;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    dashOpenRequest.addListener(_openRequested);
    Kiosk.instance.addListener(_kioskChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final st = AppScope.read(context);
      if (st.loaded) unawaited(ensureHeatingTile(st)); // R613
      // MPL-41: bought devices (their notification topics) and a claim link from the label QR.
      if (st.account.signedIn) unawaited(OwnedStore.instance.refresh(st));
      if (pendingClaimCode != null) {
        openPendingClaim(context, st);
        return;
      }
      if (st.loaded &&
          !st.config.onboardingDone &&
          st.config.connections.isEmpty) {
        // On the web the intro already offered guest use / sign-in.
        if (accountNudges && !st.account.signedIn && !Plat.isWeb) {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const WelcomePage()),
          );
          if (!mounted) return;
        }
        // Signed in to an account that already has a setup: no device guide needed.
        if (!st.hasTiles) {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OnboardingPage()),
          );
        }
      }
      if (mounted && st.loaded) {
        unawaited(showUpdateOutcome(context)); // R710: what an update that just ran did (Windows)
        unawaited(startupUpdateCheck(context));
        unawaited(st.account.syncNow(quiet: true));
      }
    });
    // A tablet/PC that stays open for days still notices new versions (the check itself
    // runs at most once per UpdateState.interval and retries soon when offline).
    _hourly = Timer.periodic(const Duration(minutes: 20), (_) {
      if (mounted) unawaited(startupUpdateCheck(context));
      if (mounted) _checkHomeNet();
    });
  }

  /// R748 (t358u): a template or an imported/copied room was created – open it.
  void _openRequested() {
    final id = dashOpenRequest.value;
    if (id == null || !mounted) return;
    dashOpenRequest.value = null;
    final st = AppScope.read(context);
    final d = st.config.dashboards.where((x) => x.id == id).firstOrNull;
    if (d == null) return;
    setState(() {
      _dashId = d.id;
      _viewFilter = d.id;
      _editing = false;
    });
  }

  void _kioskChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.paused) {
      // Keep the measurement history (trends, last values for offline).
      unawaited(AppScope.read(context).saveHistory());
      // R768 (t364u): an iPhone suspends the page within seconds – push unsynced changes right away.
      unawaited(AppScope.read(context).account.syncNow(quiet: true));
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    // Home Wi-Fi or away? (LAN tiles grey out / come back – t131u.)
    unawaited(NetHealth.instance.check(force: true));
    final st = AppScope.read(context);
    unawaited(startupUpdateCheck(context));
    unawaited(st.account.syncNow(quiet: true));
    _checkHomeNet();
  }

  /// t232u: moved to another network (resume / every 20 min)? Re-check 'Kotona'.
  void _checkHomeNet() {
    final r = AppScope.read(context).remote;
    if (r.autoNetworkCheck && r.isPaired) unawaited(r.checkHomeNetwork());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    dashOpenRequest.removeListener(_openRequested);
    Kiosk.instance.removeListener(_kioskChanged);
    _hourly?.cancel();
    super.dispose();
  }

  Dashboard _current() {
    final ds = AppScope.of(context).config.dashboards;
    return ds.firstWhere((d) => d.id == _dashId, orElse: () => ds.first);
  }

  Future<void> _chooseDashboardLayout(Dashboard dashboard) async {
    final st = AppScope.read(context);
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tx(context, 'Asettelu ja pohjat', 'Layout and presets')),
        children: [
          SimpleDialogOption(
            key: const ValueKey('dashboard-templates'),
            onPressed: () => Navigator.pop(context, 'templates'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_outlined, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx(context, 'Pohjat ja ulkoasu', 'Templates and look')),
                        const SizedBox(height: 4),
                        Text(
                          tx(context, 'Valmiit pohjat esikatselulla, värit, korttien tyyli ja koko näyttö.',
                              'Templates with live previews, colours, card style and full screen.'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
            child: Text(
              tx(context, 'Valmiit pohjat', 'Ready-made layouts'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          SimpleDialogOption(
            key: const ValueKey('dashboard-recommended-layout'),
            onPressed: () => Navigator.pop(context, 'recommended'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.auto_awesome_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx(context, 'Suositeltu asettelu', 'Recommended layout')),
                        const SizedBox(height: 4),
                        Text(
                          tx(
                            context,
                            'Sovita korttien koot sisältöön. Kortit ja niiden järjestys säilyvät.',
                            'Fit card sizes to their content. Cards and their order stay the same.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            key: const ValueKey('dashboard-compact-layout'),
            onPressed: () => Navigator.pop(context, 'compact'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.dashboard_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx(context, 'Tiivis ohjauspaneeli', 'Compact control panel')),
                        const SizedBox(height: 4),
                        Text(
                          tx(
                            context,
                            'Pienemmät ohjaimet, tärkeät mittaukset ja graafit leveämpinä.',
                            'Smaller controls with important measurements and charts kept wide.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            key: const ValueKey('dashboard-showcase-layout'),
            onPressed: () => Navigator.pop(context, 'showcase'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.view_quilt_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx(context, 'Esittelynäkymä', 'Showcase dashboard')),
                        const SizedBox(height: 4),
                        Text(
                          tx(
                            context,
                            'Suurikokoiset sää-, kamera-, energia- ja graafikortit.',
                            'Large weather, camera, energy and chart cards.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
            child: Text(
              tx(context, 'Korttien asettelu', 'Card arrangement'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          RadioGroup<String>(
            groupValue: dashboard.layout,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in const [
                  ('grid', Icons.grid_view_rounded),
                  ('horizontal', Icons.view_week_outlined),
                  ('vertical', Icons.view_agenda_outlined),
                ])
                  RadioListTile<String>(
                    value: option.$1,
                    secondary: Icon(option.$2),
                    title: Text(switch (option.$1) {
                      'horizontal' => tx(context, 'Vaakapino', 'Horizontal stack'),
                      'vertical' => tx(context, 'Pystypino', 'Vertical stack'),
                      _ => tx(context, 'Ruudukko', 'Grid'),
                    }),
                    subtitle: Text(switch (option.$1) {
                      'horizontal' => tx(
                        context,
                        'Kortit vierekkäin. Voit selata riviä sivusuunnassa.',
                        'Cards side by side. Scroll the row horizontally.',
                      ),
                      'vertical' => tx(
                        context,
                        'Yksi kortti rivillä. Helppo lukea puhelimella ja tabletilla.',
                        'One card per row. Easy to read on phones and tablets.',
                      ),
                      _ => tx(
                        context,
                        'Kortit asettuvat näytön leveyden mukaan riveihin.',
                        'Cards flow into rows to fit the screen.',
                      ),
                    }),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selected == 'templates') {
      if (mounted) await showDashBuilderSheet(context, dashboard: dashboard);
      return;
    }
    if (selected == 'recommended' ||
        selected == 'compact' ||
        selected == 'showcase') {
      final tileLayout = switch (selected) {
        'compact' => compactTileLayout,
        'showcase' => showcaseTileLayout,
        _ => recommendedTileLayout,
      };
      await st.setDashboardLayout(
        dashboard,
        'grid',
        tileUpdates: [
          for (final tile in dashboard.tiles) tileLayout(tile),
        ],
      );
      if (mounted) {
        showSnack(
          context,
          tx(
            context,
            'Asettelu käytössä. Voit järjestää ja muuttaa kortteja tässä näkymässä.',
            'Layout applied. You can move and resize cards in this view.',
          ),
          kind: SnackKind.success,
        );
      }
    } else if (selected != null) {
      await st.setDashboardLayout(dashboard, selected);
    }
  }

  Future<void> _addRoom(String placeId) async {
    final st = AppScope.read(context);
    final name = await promptText(
      context,
      tx(context, 'Lisää huone', 'Add room'),
      hint: tx(context, 'esim. Olohuone tai keittiö', 'e.g. Living room or kitchen'),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final d = await st.addDashboard(name.trim(), placeId: placeId);
    setState(() {
      _dashId = d.id;
      _viewFilter = d.id;
      _editing = false;
    });
  }

  Future<void> _addPlace() async {
    final st = AppScope.read(context);
    final name = await promptText(
      context,
      tx(context, 'Uusi paikka', 'New place'),
      hint: tx(context, 'esim. Koti, Mökki tai Varasto', 'e.g. Home, Cottage or Warehouse'),
    );
    if (name == null || name.trim().isEmpty) return;
    final p = await st.addPlace(name.trim());
    if (!mounted) return;
    setState(() => _viewFilter = 'place:${p.id}');
  }

  Future<void> _renamePlace(PlaceConfig p) async {
    final name = await promptText(
      context,
      tx(context, 'Nimeä paikka', 'Rename place'),
      initial: p.name,
      hint: tx(context, 'esim. Koti, Mökki tai Varasto', 'e.g. Home, Cottage or Warehouse'),
    );
    if (!mounted || name == null || name.trim().isEmpty) return;
    await AppScope.read(context).renamePlace(p, name);
    if (!mounted) return;
    showSnack(context, tx(context, 'Paikan nimi on nyt: ${name.trim()}', 'The place is now called: ${name.trim()}'));
  }

  Future<void> _renamePlaceBridge(PlaceConfig p) async {
    final st = AppScope.read(context);
    final home = p.bridgeHome;
    if (home == null) return;
    final bridge = st.ownBridges.where((b) => b.home == home).firstOrNull;
    if (bridge == null) {
      showSnack(context, tx(context, 'Kotisiltaa ei löydy tililtä.', 'This home bridge is not on the account.'));
      return;
    }
    final name = await promptText(
      context,
      tx(context, 'Nimeä kotisilta', 'Rename home bridge'),
      hint: tx(context, 'esim. Varaston kotisilta', 'e.g. Warehouse bridge'),
      initial: bridge.name,
      note: tx(
        context,
        'Tämä vaihtaa vain kotisillan nimen. Paikan "${p.name}" nimen vaihdat valikosta: Nimeä paikka.',
        'This only changes the home bridge\'s name. To rename the place "${p.name}", use the menu: Rename place.',
      ),
    );
    if (!mounted || name == null || name.trim().isEmpty) return;
    await st.renameBridge(bridge, name);
    if (!mounted) return;
    showSnack(context, tx(context, 'Kotisillan nimi on nyt: ${name.trim()}', 'The home bridge is now called: ${name.trim()}'));
  }

  Future<void> _unlinkPlaceBridge(PlaceConfig p) async {
    final unlink = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx(context, 'Irrota kotisilta?', 'Unlink home bridge?')),
        content: Text(tx(
          context,
          'Paikka, huoneet ja laitteet säilyvät. Etäohjaus tämän kotisillan kautta poistuu tältä paikalta.',
          'The place, rooms and devices will remain. Remote control through this home bridge will be disconnected from this place.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tx(context, 'Peruuta', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tx(context, 'Irrota', 'Unlink'))),
        ],
      ),
    );
    if (unlink == true && mounted) await AppScope.read(context).unlinkPlaceBridge(p);
  }

  Future<void> _linkPlaceBridge(PlaceConfig p) async {
    final st = AppScope.read(context);
    final bridges = st.ownBridges;
    if (bridges.isEmpty) {
      showSnack(context, tx(context, 'Tälle tilille ei ole vielä kotisiltoja.', 'There are no home bridges on this account yet.'));
      return;
    }
    final home = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx(context, 'Valitse tämän paikan kotisilta', 'Choose this place’s home bridge')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final bridge in bridges)
                Builder(builder: (context) {
                  final linkedPlace = st.config.places
                      .where((x) => x.bridgeHome == bridge.home && x.id != p.id)
                      .firstOrNull;
                  return ListTile(
                    key: ValueKey('link-bridge-${bridge.home}'),
                    leading: Icon(bridge.self ? Icons.computer : Icons.router_outlined),
                    title: Text(bridge.name),
                    subtitle: Text([
                      if (bridge.known?['model'] is String && (bridge.known!['model'] as String).isNotEmpty)
                        bridge.known!['model'] as String,
                      if (linkedPlace != null)
                        '${tx(context, 'Nykyinen paikka', 'Current place')}: ${linkedPlace.name}',
                    ].join(' · ')),
                    onTap: () => Navigator.pop(context, bridge.home),
                  );
                }),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tx(context, 'Peruuta', 'Cancel'))) ],
      ),
    );
    if (home == null || !mounted) return;
    if (p.bridgeHome != null && p.bridgeHome != home) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tx(context, 'Vaihda paikan kotisilta?', 'Change this place’s home bridge?')),
          content: Text(tx(
            context,
            'Valittu kotisilta liitetään tähän paikkaan. Nykyinen kotisilta irrotetaan, mutta huoneet ja laitteet säilyvät.',
            'The selected bridge will be assigned here. The current bridge will be unlinked; rooms and devices will remain.',
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tx(context, 'Peruuta', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tx(context, 'Vaihda', 'Change'))),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    final oldPlace = st.config.places.where((x) => x.bridgeHome == home && x.id != p.id).firstOrNull;
    if (oldPlace != null) {
      final move = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tx(context, 'Vaihda kotisillan paikka?', 'Move the home bridge?')),
          content: Text(tx(
            context,
            'Kotisilta liitetään tähän paikkaan. Vanhan paikan huoneet ja laitteet säilyvät.',
            'The home bridge will be linked here. The old place’s rooms and devices will remain.',
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tx(context, 'Peruuta', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tx(context, 'Vaihda paikka', 'Move bridge'))),
          ],
        ),
      );
      if (move != true || !mounted) return;
    }
    await st.linkPlaceBridge(p, home);
  }

  Future<void> _deletePlace(PlaceConfig p) async {
    final st = AppScope.read(context);
    final views = st.config.dashboards.where((d) => d.placeId == p.id).toList();
    if (views.any((d) => d.tiles.isNotEmpty)) {
      showSnack(context, tx(context, 'Poista ensin paikan laitteet tai siirrä ne toiseen paikkaan.', 'Remove or move this place’s devices first.'));
      return;
    }
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx(context, 'Poista paikka?', 'Delete place?')),
        content: Text(tx(
          context,
          p.bridgeHome == null
              ? 'Paikka ja sen tyhjät huoneet poistetaan. Yhteydet ja muiden paikkojen laitteet säilyvät.'
              : 'Paikka ja sen tyhjät huoneet poistetaan. Kotisilta jää tilille ilman paikkaa; muiden paikkojen laitteet säilyvät.',
          p.bridgeHome == null
              ? 'This place and its empty rooms will be removed. Connections and devices at other places will remain.'
              : 'This place and its empty rooms will be removed. The bridge stays on the account without a place; devices at other places remain.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tx(context, 'Peruuta', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tx(context, 'Poista', 'Delete'))),
        ],
      ),
    );
    if (remove == true && mounted) {
      final removed = await AppScope.read(context).removeEmptyPlace(p);
      if (!removed && mounted) {
        showSnack(context, tx(context, 'Paikkaan on lisätty laitteita. Siirrä tai poista ne ensin.', 'This place has devices. Move or remove them first.'));
      } else if (mounted && _viewFilter == 'place:${p.id}') {
        setState(() => _viewFilter = null);
      }
    }
  }

  Future<void> _addDevice() async {
    final st = AppScope.read(context);
    final filter = _viewFilter;
    PlaceConfig? place;
    Dashboard? d;
    if (filter?.startsWith('place:') == true) {
      final placeId = filter!.substring(6);
      place = st.place(placeId);
    } else if (filter != null) {
      d = st.config.dashboards.where((x) => x.id == filter).firstOrNull;
      place = st.place(d?.placeId);
    } else {
      if (st.config.places.length > 1) {
        place = await showDialog<PlaceConfig>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tx(context, 'Mihin paikkaan lisätään?', 'Where should the device be added?')),
            content: SizedBox(
              width: 420,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in st.config.places)
                    ListTile(
                      key: ValueKey('add-device-place-${p.id}'),
                      leading: const Icon(Icons.home_work_outlined),
                      title: Text(p.name),
                    subtitle: Text(() {
                      if (p.bridgeHome == null) return tx(context, 'Ei kotisiltaa', 'No home bridge');
                      final bridge = st.ownBridges.where((b) => b.home == p.bridgeHome).firstOrNull;
                      if (bridge == null) return tx(context, 'Kotisilta yhdistetty tähän paikkaan', 'Home bridge linked to this place');
                      final model = bridge.known?['model'];
                      return '${tx(context, 'Kotisilta', 'Home bridge')}: ${bridge.name}'
                          '${model is String && model.isNotEmpty ? ' · $model' : ''}';
                    }()),
                      onTap: () => Navigator.pop(context, p),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: Text(tx(context, 'Peruuta', 'Cancel'))),
            ],
          ),
        );
        if (place == null || !mounted) return;
      } else {
        place = st.config.places.firstOrNull;
      }
    }

    // A room tab is a precise destination. The all-rooms/all-places views are not: ask when
    // there is a choice, and never silently put the new device in the first room.
    if (d == null && place != null) {
      final rooms = st.config.dashboards.where((x) => x.placeId == place!.id).toList();
      if (rooms.length == 1) {
        d = rooms.single;
      } else if (rooms.length > 1) {
        d = await showDialog<Dashboard>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tx(context, 'Mihin huoneeseen lisätään?', 'Which room should contain the device?')),
            content: SizedBox(
              width: 420,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final room in rooms)
                    ListTile(
                      key: ValueKey('add-device-room-${room.id}'),
                      leading: const Icon(Icons.meeting_room_outlined),
                      title: Text(room.name),
                      onTap: () => Navigator.pop(context, room),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: Text(tx(context, 'Peruuta', 'Cancel'))),
            ],
          ),
        );
        if (d == null || !mounted) return;
      }
      if (d == null) {
        final name = await promptText(
          context,
          tx(context, 'Lisää huone', 'Add room'),
          hint: tx(context, 'esim. Olohuone tai keittiö', 'e.g. Living room or kitchen'),
        );
        if (name == null || name.trim().isEmpty || !mounted) return;
        d = await st.addDashboard(name.trim(), placeId: place.id);
      }
    }
    d ??= _current();
    if (!mounted) return;
    await ConnectionsPage.addNew(context, dashboard: d);
  }

  Future<void> _renameDashboard(Dashboard d) async {
    final st = AppScope.read(context);
    final name = await promptText(
      context,
      tx(context, 'Nimeä huone', 'Rename room'),
      initial: d.name,
    );
    if (name != null && name.trim().isNotEmpty && mounted) {
      await st.renameDashboard(d, name.trim());
    }
  }

  Future<void> _editRoom() async {
    final st = AppScope.read(context);
    final selected = _viewFilter == null || _viewFilter!.startsWith('place:')
        ? null
        : st.config.dashboards.where((d) => d.id == _viewFilter).firstOrNull;
    Dashboard? room = selected;
    if (room == null) {
      final placeId = _viewFilter?.startsWith('place:') == true
          ? _viewFilter!.substring(6)
          : _current().placeId;
      final rooms = st.config.dashboards
          .where((d) => placeId == null || d.placeId == placeId)
          .toList();
      if (rooms.isEmpty) {
        showSnack(context, tx(context, 'Lisää ensin huone tähän paikkaan.', 'Add a room to this place first.'));
        return;
      }
      if (rooms.length == 1) {
        room = rooms.first;
      } else {
        room = await showDialog<Dashboard>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tx(context, 'Valitse muokattava huone', 'Choose a room to edit')),
            content: SizedBox(
              width: 420,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final candidate in rooms)
                    ListTile(
                      leading: Icon(_roomIcon(candidate.name)),
                      title: Text(candidate.name),
                      onTap: () => Navigator.pop(context, candidate),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tx(context, 'Peruuta', 'Cancel')),
              ),
            ],
          ),
        );
      }
    }
    final selectedRoom = room;
    if (selectedRoom == null || !mounted) return;
    setState(() {
      _dashId = selectedRoom.id;
      _viewFilter = selectedRoom.id;
      _editing = true;
    });
  }

  Future<void> _deleteDashboard(Dashboard d) async {
    final st = AppScope.read(context);
    final ok = await confirmDialog(
      context,
      tx(context, 'Poistetaanko huone?', 'Delete room?'),
      tx(
        context,
        '"${d.name}" ja sen ${d.tiles.length} ruutua poistetaan.',
        '"${d.name}" and its ${d.tiles.length} tiles will be deleted.',
      ),
      ok: tx(context, 'Poista', 'Delete'),
    );
    if (!ok || !mounted) return;
    final index = st.config.dashboards.indexOf(d);
    await st.deleteDashboard(d);
    setState(() {
      _dashId = null;
      _viewFilter = d.placeId == null ? null : 'place:${d.placeId}';
    });
    if (!mounted) return;
    showUndo(
      context,
      tx(
        context,
        'Huone "${d.name}" poistettu',
        'Room "${d.name}" deleted',
      ),
      () async {
        await st.restoreDashboard(d, index);
        if (mounted) {
          setState(() {
            _dashId = d.id;
            _viewFilter = d.id;
          });
        }
      },
    );
  }

  Widget? _roomNavigation(AppState st) {
    if (_viewFilter == null) return null;
    final selected = st.config.dashboards.where((d) => d.id == _viewFilter).firstOrNull;
    final placeId = _viewFilter?.startsWith('place:') == true
        ? _viewFilter!.substring(6)
        : selected?.placeId ?? _current().placeId;
    if (placeId == null) return null;
    final rooms = st.config.dashboards.where((d) => d.placeId == placeId).toList();
    final selectedRoom = rooms.where((d) => d.id == _viewFilter).firstOrNull;
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      key: ValueKey('room-navigation-$placeId'),
      height: 60,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 8, right: 12, top: 8, bottom: 8),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Tooltip(
                    message: tx(context, 'Kaikki huoneet', 'All rooms'),
                    child: ChoiceChip(
                    key: ValueKey('room-tab-all-$placeId'),
                    label: const Icon(Icons.grid_view_rounded, size: 18),
                    selected: _viewFilter == 'place:$placeId',
                    onSelected: (_) {
                      setState(() {
                        _viewFilter = 'place:$placeId';
                        _dashId = rooms.firstOrNull?.id ?? _dashId;
                      });
                    },
                    ),
                  ),
                ),
                for (final room in rooms)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Tooltip(
                      message: room.name,
                      child: ChoiceChip(
                          key: ValueKey('room-tab-${room.id}'),
                          label: Icon(_roomIcon(room.name), size: 18),
                          selected: _viewFilter == room.id,
                          onSelected: (_) => setState(() {
                            _dashId = room.id;
                            _viewFilter = room.id;
                          }),
                      ),
                    ),
                  ),
                if (selectedRoom != null)
                  PopupMenuButton<String>(
                    key: ValueKey('room-tab-menu-${selectedRoom.id}'),
                    tooltip: tx(context, 'Huoneen asetukset', 'Room options'),
                    onSelected: (action) {
                      if (action == 'rename') _renameDashboard(selectedRoom);
                      if (action == 'delete') _deleteDashboard(selectedRoom);
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'rename', child: Text(tx(context, 'Nimeä huone', 'Rename room'))),
                      PopupMenuItem(value: 'delete', child: Text(tx(context, 'Poista huone', 'Delete room'))),
                    ],
                  ),
                IconButton(
                  key: ValueKey('room-tab-add-$placeId'),
                  tooltip: tx(context, 'Lisää huone', 'Add room'),
                  onPressed: () => _addRoom(placeId),
                  icon: Icon(Icons.add, color: cs.primary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addTile(Dashboard d) async {
    if (!AppScope.read(context).config.advanced) {
      await showAddSheet(context, dashboard: d);
      return;
    }
    final type = await showModalBottomSheet<TileType>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                tx(context, 'Lisää sisältöä näkymään', 'Add to this dashboard'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(tx(context, 'Uusi laite valmiilla ruuduilla', 'New device with ready tiles')),
              subtitle: Text(tx(context, 'Hae lähiverkosta tai lisää yhteys.', 'Find devices on your network or add a connection.')),
              onTap: () {
                _pickedGallery = true;
                Navigator.pop(c);
              },
              trailing: const Icon(Icons.chevron_right),
            ),
            ListTile(
              key: const ValueKey('add-card-library'),
              leading: const Icon(Icons.dashboard_customize_outlined),
              title: Text(tx(context, 'Lisää kortti tai palvelu…', 'Add a card or service…')),
              subtitle: Text(tx(context, 'Otsikko, teksti, päiväys, kello, sää, sähköhinta ja muut kortit.', 'Heading, text, date, clock, weather, electricity price and other cards.')),
              onTap: () {
                _pickedCardLibrary = true;
                Navigator.pop(c);
              },
              trailing: const Icon(Icons.chevron_right),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(tx(context, 'Laitteen kortti', 'Device card'), style: Theme.of(context).textTheme.labelLarge),
            ),
            for (final t in TileType.values.where((x) => x != TileType.thermostat))
              ListTile(
                leading: Icon(tileTypeIcon(t)),
                title: Text(tileTypeLabel(context, t)),
                subtitle: Text(tileTypeHelp(context, t)),
                onTap: () => Navigator.pop(c, t),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (_pickedGallery) {
      _pickedGallery = false;
      await ConnectionsPage.addNew(context, dashboard: d);
      return;
    }
    if (_pickedCardLibrary) {
      _pickedCardLibrary = false;
      await showServiceTileSheet(context, d);
      return;
    }
    if (type == null) return;
    final tile = TileConfig(
      type: type,
      colSpan: type == TileType.camera ? 2 : (type == TileType.slider ? 2 : 1),
      rowSpan: type == TileType.camera ? 2 : 1,
    );
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TileEditor(dashboard: d, initial: tile, isNew: true)),
    );
  }

  Future<void> _openSettings() async {
    final r = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
    if (r == 'example' && mounted) {
      setState(
        () => _dashId = AppScope.read(context).config.dashboards.last.id,
      );
    }
  }

  String? _selectedPlaceId(AppState st) {
    if (_viewFilter?.startsWith('place:') == true) return _viewFilter!.substring(6);
    return st.config.dashboards.where((d) => d.id == _viewFilter).firstOrNull?.placeId;
  }

  Future<void> _openFeature(String feature, AppState st) async {
    switch (feature) {
      case 'energy':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => EnergyPage(placeId: _selectedPlaceId(st))));
      case 'automations':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const AutomationsPage()));
      case 'heating':
        final placeId = _selectedPlaceId(st);
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => SmartHeatingPage(
              home: st.place(placeId)?.bridgeHome,
              placeId: placeId,
            ),
          ),
        );
      case 'reminders':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const RemindersPage()));
      case 'logs':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const LogsPage()));
    }
  }

  /// t245u: in the normal (control) view the side menu shows one view or all of them.
  String? _viewFilter;
  bool _startApplied = false;
  bool _lookPrompted = false;

  Widget _nav(
    BuildContext context, {
    required bool drawer,
    bool control = false,
    bool compact = false,
  }) {
    final st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final cur = _current();
    final totalRooms = st.config.dashboards.where((d) => d.placeId != null).length;
    final totalTiles = st.config.dashboards.fold<int>(0, (sum, d) => sum + d.tiles.length);
    List<Dashboard> placeRooms(PlaceConfig p) =>
        st.config.dashboards.where((d) => d.placeId == p.id).toList();
    List<TileConfig> placeDeviceTiles(PlaceConfig p) => [
      for (final d in placeRooms(p))
        for (final t in d.tiles)
          if (t.connectionId != null && !isLayoutGroupCard(t) && t.read['card'] == null) t,
    ];
    String deviceKey(TileConfig tile) {
      final registryId = tile.read['deviceId'] ?? tile.read['device_id'] ?? tile.read['physicalDeviceId'];
      return '${tile.connectionId}:${registryId is String && registryId.isNotEmpty ? registryId : tile.id}';
    }
    int placeDeviceCount(PlaceConfig p) => placeDeviceTiles(p).map(deviceKey).toSet().length;
    final totalDevices = st.config.places.fold<int>(
      0,
      (sum, place) => sum + placeDeviceCount(place),
    );
    // R771 (t368u): a place line and a bridge line are different things: "Paikka: huoneet · laitteet ·
    // kotisilta" and "Silta → paikka".
    String placeSummary(PlaceConfig p) {
      // MPL-34: the bridge line says where the bridge is; devices are counted by live route.
      final bridgeText = bridgeWhereText(context, st, p, inline: true);
      final routes = routeCountsText(context, st, p);
      // A saved bridgeHome on a device is only the fallback for when the LAN is unreachable.
      // The place line names the assigned home bridge; it must not say devices are "through
      // the bridge" just because that fallback is configured.
      return '${st.placeName(p)}: '
          '${placeRooms(p).length} ${tx(context, 'huonetta', 'rooms')} · '
          '${placeDeviceCount(p)} ${tx(context, 'laitetta', 'devices')} · '
          '$bridgeText'
          '${routes.isEmpty ? '' : '\n  $routes'}';
    }
    String bridgeSummary(OwnBridge b) {
      final places = st.placesOfBridge(b.home);
      return '${b.name} → ${places.isEmpty ? tx(context, 'ei paikkaa', 'no place') : places.map(st.placeName).join(', ')}';
    }
    void close() {
      if (drawer) Navigator.pop(context);
    }
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 10 : 20, 18, compact ? 4 : 8, 12),
            child: Row(
              children: [
                Container(
                  width: compact ? 28 : 34,
                  height: compact ? 28 : 34,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.dashboard_customize_outlined,
                    color: cs.onPrimary,
                    size: 20,
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Molaplan',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (!drawer)
                  IconButton(
                    key: const ValueKey('nav-collapse-toggle'),
                    tooltip: compact ? tx(context, 'Avaa sivuvalikko', 'Expand sidebar') : tx(context, 'Kutista sivuvalikko', 'Collapse sidebar'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _navCollapsed = !compact),
                    icon: Icon(compact ? Icons.chevron_right : Icons.chevron_left),
                  ),
              ],
            ),
          ),
          if (!compact)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: WhereAmIBanner(dense: true),
            ),
          if (!compact) Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Text(
              tx(context, 'PAIKAT', 'PLACES'),
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                ListTile(
                  key: const ValueKey('nav-all-views'),
                  selected: _viewFilter == null,
                  selectedTileColor: cs.secondaryContainer.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  leading: const Icon(Icons.home_outlined),
                  title: compact ? null : Text(tx(context, 'Kaikki paikat', 'All places')),
                  onTap: () {
                    setState(() => _viewFilter = null);
                    close();
                  },
                ),
                for (final p in st.config.places) ...[
                  Tooltip(
                    message: st.placeName(p),
                    child: ListTile(
                      key: ValueKey('nav-place-${p.id}'),
                      selected: _viewFilter == 'place:${p.id}' ||
                          st.config.dashboards.any((d) => d.id == _viewFilter && d.placeId == p.id) ||
                          (!control && _viewFilter == null && cur.placeId == p.id),
                      selectedTileColor: cs.secondaryContainer.withValues(alpha: 0.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      leading: const Icon(Icons.home_work_outlined),
                      title: compact ? null : Text(st.placeName(p), overflow: TextOverflow.ellipsis),
                      subtitle: compact
                          ? null
                          : Text(
                              [
                                if (st.currentPlace?.id == p.id) tx(context, 'Olet täällä', 'You are here'),
                                if (p.bridgeHome != null) bridgeWhereText(context, st, p),
                              ].join(' · '),
                              key: ValueKey('place-bridge-${p.id}'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                      trailing: compact ? null : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey('nav-place-rename-${p.id}'),
                            tooltip: tx(context, 'Nimeä paikka', 'Rename place'),
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            icon: const Icon(Icons.drive_file_rename_outline),
                            onPressed: () => _renamePlace(p),
                          ),
                          PopupMenuButton<String>(
                      key: ValueKey('nav-place-menu-${p.id}'),
                      tooltip: tx(context, 'Valikko', 'Menu'),
                      onSelected: (v) {
                        if (v == 'status') {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => PlaceStatusPage(placeId: p.id)),
                          );
                        }
                        if (v == 'add-devices') {
                          setState(() => _viewFilter = 'place:${p.id}');
                          _addDevice();
                        }
                        if (v == 'rename') _renamePlace(p);
                        if (v == 'rename-bridge') _renamePlaceBridge(p);
                        if (v == 'link') _linkPlaceBridge(p);
                        if (v == 'unlink') _unlinkPlaceBridge(p);
                        if (v == 'delete') _deletePlace(p);
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          key: ValueKey('place-status-${p.id}'),
                          value: 'status',
                          child: Text(tx(context, 'Paikan tila ja laitteet…', 'Place status and devices…')),
                        ),
                        PopupMenuItem(
                          key: ValueKey('add-devices-place-${p.id}'),
                          value: 'add-devices',
                          child: Text(tx(context, 'Lisää laitteita tähän paikkaan', 'Add devices to this place')),
                        ),
                        PopupMenuItem(value: 'rename', child: Text(tx(context, 'Nimeä paikka', 'Rename place'))),
                        if (p.bridgeHome != null)
                          PopupMenuItem(
                            key: ValueKey('rename-place-bridge-${p.id}'),
                            value: 'rename-bridge',
                            child: Text(tx(context, 'Nimeä kotisilta (vain sillan nimi)', 'Rename home bridge (bridge name only)')),
                          ),
                        PopupMenuItem(
                          value: 'link',
                          child: Text(tx(
                            context,
                            p.bridgeHome == null ? 'Liitä kotisilta tähän paikkaan' : 'Vaihda tämän paikan kotisilta',
                            p.bridgeHome == null ? 'Link a home bridge here' : 'Change this place’s home bridge',
                          )),
                        ),
                        if (p.bridgeHome != null)
                          PopupMenuItem(value: 'unlink', child: Text(tx(context, 'Irrota kotisilta', 'Unlink home bridge'))),
                        PopupMenuItem(value: 'delete', child: Text(tx(context, 'Poista tyhjä paikka', 'Delete empty place'))),
                      ],
                      ),
                        ],
                      ),
                      onTap: () {
                        final first = st.config.dashboards.where((d) => d.placeId == p.id).firstOrNull;
                        setState(() {
                          _dashId = first?.id;
                          _viewFilter = 'place:${p.id}';
                        });
                        close();
                      },
                    ),
                  ),
                ],
                if (!compact) const Divider(height: 24),
                if (!compact) Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tx(context, 'YHTEENVETO', 'SUMMARY'), style: Theme.of(context).textTheme.labelSmall),
                      const SizedBox(height: 8),
                      Text(
                        '${tx(context, 'Paikkoja', 'Places')}: ${st.config.places.length} · '
                        '${tx(context, 'Huoneita', 'Rooms')}: $totalRooms\n'
                        '${tx(context, 'Laitteita', 'Devices')}: $totalDevices · '
                        '${tx(context, 'Kortteja', 'Cards')}: $totalTiles\n\n'
                        '${st.config.places.map(placeSummary).join('\n')}',
                        key: const ValueKey('summary-places'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '${tx(context, 'KOTISILLAT', 'HOME BRIDGES')}: ${st.ownBridges.length}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        st.ownBridges.isEmpty
                            ? tx(context, 'Ei kotisiltoja. Kotisilta on laite, joka ohjaa kodin laitteita etänä – se ei ole paikka.', 'No home bridges. A home bridge is a device that controls your home remotely – it is not a place.')
                            : st.ownBridges.map(bridgeSummary).join('\n'),
                        key: const ValueKey('summary-bridges'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (!compact) const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    if (!st.loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    // R757 (t361u): once, after an update, offer to choose a look (cards and devices stay).
    if (!_lookPrompted && lookPromptEnabled && st.shouldOfferLookPrompt) {
      _lookPrompted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await st.setLookPromptDone();
        if (!context.mounted) return;
        await showLookPrompt(context);
      });
    }
    // R749 (t358u): this device opens its chosen start room first.
    if (!_startApplied) {
      _startApplied = true;
      final sv = st.config.startView;
      if (sv != null && st.config.dashboards.any((d) => d.id == sv)) {
        _dashId = sv;
        _viewFilter = sv;
      }
    }
    // After setup: the clean control view (tiles only). Editing is one tap away in its gear menu.
    if (!_editing && st.hasTiles) {
      // t245u: the main menu is always there in normal use – a side menu on wide screens, the
      // ☰ button otherwise (a locked kiosk view keeps it hidden). Editing only edits tiles.
      final wideCv = MediaQuery.sizeOf(context).width >= 900;
      final showNav = !st.viewLocked && !Kiosk.instance.active;
      final cv = ControlView(
        only: _viewFilter,
        drawer: showNav && !wideCv
            ? Drawer(child: _nav(context, drawer: true, control: true))
            : null,
        onAddDevice: _addDevice,
        onAddPlace: _addPlace,
        roomNavigation: _roomNavigation(st),
        onEdit: (d) => setState(() {
          _dashId = d.id;
          _viewFilter = d.id;
          _editing = true;
        }),
        onSettings: _openSettings,
        onEnergy: st.config.energy.meters.isEmpty
            ? null
            : (placeId) => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => EnergyPage(placeId: placeId)),
              ),
      );
      if (!showNav || !wideCv) return cv;
      final cs0 = Theme.of(context).colorScheme;
      return Row(
        children: [
          SizedBox(
            key: const ValueKey('side-nav'),
                    width: _navCollapsed ? 96 : 260,
            child: Material(
              color: cs0.surfaceContainerLowest,
              child: _nav(context, drawer: false, control: true, compact: _navCollapsed),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: cv),
        ],
      );
    }
    final selectedPlaceId = _viewFilter?.startsWith('place:') == true
        ? _viewFilter!.substring(6)
        : null;
    final selectedPlace = st.place(selectedPlaceId);
    if (selectedPlace != null &&
        !st.config.dashboards.any((d) => d.placeId == selectedPlace.id)) {
      final wide = MediaQuery.sizeOf(context).width >= 900;
      final cs = Theme.of(context).colorScheme;
      final empty = Scaffold(
        drawer: wide ? null : Drawer(child: _nav(context, drawer: true)),
        appBar: AppBar(
          title: Text(st.placeName(selectedPlace)),
          actions: [
            if (_editing)
              FilledButton.icon(
                onPressed: () => setState(() => _editing = false),
                icon: const Icon(Icons.check),
                label: Text(tx(context, 'Valmis', 'Done')),
              )
            else
              PopupMenuButton<String>(
                key: const ValueKey('home-settings-menu-empty-place'),
                tooltip: tx(context, 'Valikko', 'Menu'),
                icon: const Icon(Icons.settings_outlined),
                onSelected: (action) {
                  if (action == 'place') _addPlace();
                  if (action == 'connections') Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectionsPage()));
                  if (action == 'settings') _openSettings();
                  if (const {'energy', 'automations', 'heating', 'reminders', 'logs'}.contains(action)) {
                    unawaited(_openFeature(action, st));
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(value: 'place', child: Text(tx(context, 'Lisää paikka', 'Add a place'))),
                  PopupMenuItem(value: 'connections', child: Text(tx(context, 'Yhteydet', 'Connections'))),
                  if (st.config.energy.meters.isNotEmpty)
                    PopupMenuItem(value: 'energy', child: Text(tx(context, 'Energia', 'Energy'))),
                  PopupMenuItem(value: 'automations', child: Text(tx(context, 'Automaatiot', 'Automations'))),
                  PopupMenuItem(value: 'heating', child: Text(tx(context, 'Älykäs lämmitys', 'Smart heating'))),
                  PopupMenuItem(value: 'reminders', child: Text(tx(context, 'Ilmoitukset ja muistutukset', 'Notifications and reminders'))),
                  PopupMenuItem(value: 'logs', child: Text(tx(context, 'Lokit ja trendit', 'Logs and trends'))),
                  PopupMenuItem(value: 'settings', child: Text(tx(context, 'Asetukset', 'Settings'))),
                ],
              ),
            const SizedBox(width: 12),
          ],
        ),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tx(context, 'Tässä kohteessa ei ole huoneita.', 'This place has no rooms yet.')),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _addRoom(selectedPlace.id),
                icon: const Icon(Icons.add),
                label: Text(tx(context, 'Lisää huone', 'Add room')),
              ),
            ],
          ),
        ),
      );
      if (!wide) return empty;
      return Row(
        children: [
          SizedBox(
            width: _navCollapsed ? 96 : 260,
            child: Material(
              color: cs.surfaceContainerLowest,
              child: _nav(context, drawer: false, compact: _navCollapsed),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: empty),
        ],
      );
    }
    final d = _current();
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final cs = Theme.of(context).colorScheme;
    final roomNavigation = _roomNavigation(st);

    final body = Column(
      children: [
        ?roomNavigation,
        const UpdateBanner(),
        const OfflineBanner(),
        const AwayNoBridgeBanner(),
        const NoAccountBanner(),
        Expanded(
          child: _DashboardGrid(
            dashboard: d,
            editing: _editing,
            onAddTile: () => _addTile(d),
            onStartEditing: () => setState(() => _editing = true),
          ),
        ),
      ],
    );

    final scaffold = Scaffold(
      drawer: wide ? null : Drawer(child: _nav(context, drawer: true)),
      appBar: AppBar(
        title: Text(st.place(d.placeId)?.name ?? d.name),
        actions: [
          if (!_editing) const RemoteStatusChip(),
          if (_editing) ...[
            IconButton(
              key: const ValueKey('dashboard-layout'),
              tooltip: tx(context, 'Asettelu ja pohjat', 'Layout and presets'),
              icon: Icon(switch (d.layout) {
                'horizontal' => Icons.view_week_outlined,
                'vertical' => Icons.view_agenda_outlined,
                _ => Icons.grid_view_rounded,
              }),
              onPressed: () => _chooseDashboardLayout(d),
            ),
            IconButton(
              tooltip: tx(context, 'Nimeä', 'Rename'),
              icon: const Icon(Icons.drive_file_rename_outline),
              onPressed: () => _renameDashboard(d),
            ),
            IconButton(
              tooltip: tx(context, 'Poista huone', 'Delete room'),
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _deleteDashboard(d),
            ),
            const SizedBox(width: 4),
            // R753 (t360u): a phone has no room for the icon next to the word.
            if (MediaQuery.sizeOf(context).width < 400)
              FilledButton(
                key: const ValueKey('edit-done'),
                style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: () => setState(() => _editing = false),
                child: Text(tx(context, 'Valmis', 'Done')),
              )
            else
              FilledButton.icon(
                onPressed: () => setState(() => _editing = false),
                icon: const Icon(Icons.check),
                label: Text(tx(context, 'Valmis', 'Done')),
              ),
          ],
          PopupMenuButton<String>(
            key: const ValueKey('home-settings-menu'),
            tooltip: tx(context, 'Valikko', 'Menu'),
            icon: const Icon(Icons.settings_outlined),
            onSelected: (action) {
              if (action == 'place') _addPlace();
              if (action == 'connections') Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectionsPage()));
              if (action == 'settings') _openSettings();
              if (action == 'edit') _editRoom();
              if (const {'energy', 'automations', 'heating', 'reminders', 'logs'}.contains(action)) {
                unawaited(_openFeature(action, st));
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'place', child: Text(tx(context, 'Lisää paikka', 'Add a place'))),
              PopupMenuItem(value: 'connections', child: Text(tx(context, 'Yhteydet', 'Connections'))),
              if (st.config.energy.meters.isNotEmpty)
                PopupMenuItem(value: 'energy', child: Text(tx(context, 'Energia', 'Energy'))),
              PopupMenuItem(value: 'automations', child: Text(tx(context, 'Automaatiot', 'Automations'))),
              PopupMenuItem(value: 'heating', child: Text(tx(context, 'Älykäs lämmitys', 'Smart heating'))),
              PopupMenuItem(value: 'reminders', child: Text(tx(context, 'Ilmoitukset ja muistutukset', 'Notifications and reminders'))),
              PopupMenuItem(value: 'logs', child: Text(tx(context, 'Lokit ja trendit', 'Logs and trends'))),
              if (!_editing)
                PopupMenuItem(value: 'edit', child: Text(tx(context, 'Muokkaa huonetta', 'Edit room'))),
              PopupMenuItem(value: 'settings', child: Text(tx(context, 'Asetukset', 'Settings'))),
            ],
          ),
          const SizedBox(width: 12),
        ],
      ),
      // R598 (t329u): no floating "Lisää" – the dashed Lisää tile at the end of the grid is the
      // one add button (in edit mode too).
      body: body,
    );

    if (!wide) return scaffold;
    return Row(
      children: [
        SizedBox(
          width: _navCollapsed ? 96 : 260,
          child: Material(
            color: cs.surfaceContainerLowest,
            child: _nav(context, drawer: false, compact: _navCollapsed),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: scaffold),
      ],
    );
  }
}

class _DashboardGrid extends StatefulWidget {
  const _DashboardGrid({
    required this.dashboard,
    required this.editing,
    required this.onAddTile,
    required this.onStartEditing,
  });
  final Dashboard dashboard;
  final bool editing;
  final VoidCallback onAddTile;
  final VoidCallback onStartEditing;

  @override
  State<_DashboardGrid> createState() => _DashboardGridState();
}

class _DashboardGridState extends State<_DashboardGrid> {
  /// While dragging: the live order (tile ids) – the other tiles reflow as you move.
  List<String>? _order;
  String? _dragging;

  /// While resizing: (tile id, cols, rows) preview.
  (String, int, int)? _resize;

  Dashboard get dashboard => widget.dashboard;

  bool _conditionCardIsVisible(TileConfig card, Dashboard targetDashboard) {
    final sourceId = card.read['conditionTile'];
    if (sourceId is! String) return false;
    final source = targetDashboard.tiles.where((tile) => tile.id == sourceId).firstOrNull;
    return conditionalCardMatches(
      card,
      TileRuntime.valueSignal(sourceId).value,
      onValue: source?.onValue,
    );
  }

  void _hover(String target) {
    final id = _dragging;
    if (id == null || id == target) return;
    final o = _order ?? [for (final t in dashboard.tiles) t.id];
    final from = o.indexOf(id), to = o.indexOf(target);
    if (from < 0 || to < 0) return;
    setState(() {
      o.removeAt(from);
      o.insert(to, id);
      _order = o;
    });
  }

  Future<void> _commitDrag() async {
    final id = _dragging, o = _order;
    setState(() {
      _dragging = null;
      _order = null;
    });
    if (id == null || o == null) return;
    final st = AppScope.read(context);
    final from = dashboard.tiles.indexWhere((t) => t.id == id);
    await st.moveTile(dashboard, from, o.indexOf(id));
  }

  Future<void> _commitResize() async {
    final r = _resize;
    setState(() => _resize = null);
    if (r == null) return;
    final t = dashboard.tiles.where((t) => t.id == r.$1).firstOrNull;
    if (t == null || (t.w2 == r.$2 && t.h2 == r.$3)) return;
    final c = t.copy()
      ..w2 = r.$2
      ..h2 = r.$3;
    await AppScope.read(context).upsertTile(dashboard, c);
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    if (dashboard.tiles.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.dashboard_customize_outlined,
                size: 56,
                color: cs.primary,
              ),
              const SizedBox(height: 16),
              Text(
                tx(context, 'Tyhjä näkymä', 'Empty dashboard'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                tx(
                  context,
                  'Täällä näkyvät laitteidesi ruudut: lämpötilat, kytkimet, kamerat ja pikakomennot. Aloita lisäämällä laite.',
                  'Your device tiles appear here: temperatures, switches, cameras and shortcuts. Start by adding a device.',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: 320,
                height: 64,
                child: FilledButton.icon(
                  key: const ValueKey('empty-add-tile'),
                  onPressed: () {
                    widget.onStartEditing();
                    widget.onAddTile();
                  },
                  icon: const Icon(Icons.add, size: 28),
                  label: Text(
                    tx(context, 'Lisää laite tai kortti', 'Add a device or card'),
                    style: const TextStyle(fontSize: 18),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        NetHealth.instance,
        browserHide,
        for (final card in dashboard.tiles.where(isConditionalCard))
          if (card.read['conditionTile'] is String)
            TileRuntime.valueSignal(card.read['conditionTile'] as String),
      ]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          // R744 (t358u): the room's own palette, cards and placement also while editing.
          final style = AppScope.of(context).lookFor(dashboard);
          final g = dashMetrics(
            box.maxWidth,
            AppScope.of(context).config.tileDensity,
            style,
          );
          final groupedIds = {
            for (final group in dashboard.tiles.where(isLayoutGroupCard))
              ...layoutGroupChildren(group),
          };
          final conditionHiddenIds = {
            for (final card in dashboard.tiles.where(isConditionalCard))
              if (!widget.editing && !_conditionCardIsVisible(card, dashboard))
                card.id,
          };
          final byId = {
            for (final t in dashboard.tiles.where((t) => !groupedIds.contains(t.id) && !conditionHiddenIds.contains(t.id)))
              t.id: t,
          };
          final rawIds = _order ?? [for (final t in dashboard.tiles) t.id];
          final seenIds = <String>{};
          final ids = [
            for (final id in rawIds)
              if (seenIds.add(id)) id,
          ];
          final hidden = [
            for (final id in ids)
              if (byId[id] != null &&
                  !widget.editing &&
                  st.hideTileInBrowser(byId[id]!))
                byId[id]!,
          ];
          if (hidden.isNotEmpty) browserHide.ensureTimer();
          // t172u: "Koko näkymän tausta" also while editing.
          final backdrop = RoomBackdrop(
            dashboard: dashboard,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(g.gap, 4, g.gap, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (style.hasPlacement)
                    Center(child: SizedBox(width: g.rowWidth, child: _dashboardTiles(context, st, g, ids, byId, style)))
                  else
                    _dashboardTiles(context, st, g, ids, byId, style),
                  if (!widget.editing)
                    BrowserHiddenTilesRow(
                      tiles: hidden,
                      hasBridge: st.remote.relayPathLive,
                      paired: st.remote.isPaired,
                    ),
                  // Keep hidden tiles mounted so their runtime keeps polling and they reappear
                  // as soon as they answer (R622). No layout gap: they are offstage.
                  if (hidden.isNotEmpty)
                    Offstage(
                      child: ExcludeSemantics(
                        child: IgnorePointer(
                          child: Column(
                            children: [
                              for (final t in hidden)
                                SizedBox(
                                  width: 400,
                                  height: 240,
                                  child: TileWidget(
                                    key: ValueKey('hidden-live-${t.id}'),
                                    tile: t,
                                    dashboard: dashboard,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
          if (style.isDefault) return backdrop;
          return DashStyled(
            style: style,
            child: dashboard.photoBackground ? backdrop : DashBackdrop(style: style, child: backdrop),
          );
        },
      ),
    );
  }

  Widget _dashboardTiles(
    BuildContext context,
    AppState st,
    TileGridMetrics g,
    List<String> ids,
    Map<String, TileConfig> byId,
    DashStyle style,
  ) {
    final tiles = [
      for (final id in ids)
        if (byId[id] != null &&
            (widget.editing ||
                !st.config.hideAwayTiles ||
                awayLanConnection(st, byId[id]!) == null) &&
            (widget.editing || !st.hideTileInBrowser(byId[id]!)))
          _sized(context, byId[id]!, g, layout: dashboard.layout),
    ];
    final add = SizedBox(
      width: g.width(1),
      height: g.height(1),
      child: AddPlaceholderTile(
        key: const ValueKey('add-placeholder'),
        onTap: widget.editing && st.config.advanced
            ? widget.onAddTile
            : () => showAddSheet(context, dashboard: dashboard),
      ),
    );
    final stackHeight2 = [
      2,
      for (final id in ids)
        if (byId[id] != null) byId[id]!.h2,
    ].reduce((a, b) => a > b ? a : b);
    return switch (dashboard.layout) {
      'horizontal' => SizedBox(
        height: g.height(stackHeight2 / 2),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final tile in tiles) ...[
                tile,
                SizedBox(width: g.gap),
              ],
              add,
            ],
          ),
        ),
      ),
      'vertical' => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tile in tiles) ...[
            tile,
            SizedBox(height: g.gap),
          ],
          add,
        ],
      ),
      _ => Wrap(
        spacing: g.gap,
        runSpacing: g.gap,
        alignment: dashWrapAlignment(style.align),
        children: [...tiles, add],
      ),
    };
  }

  Widget _sized(
    BuildContext context,
    TileConfig t,
    TileGridMetrics g, {
    required String layout,
  }) {
    final r = _resize != null && _resize!.$1 == t.id ? _resize : null;
    final w = switch (layout) {
      'vertical' => g.rowWidth,
      'horizontal' => t.fullWidth ? g.width(2) : g.widthOf(r?.$2 ?? t.w2),
      _ => g.widthOf(r?.$2 ?? t.w2),
    };
    final h = g.height(r?.$3 != null ? r!.$3 / 2 : g.heightUnitsOf(t));
    final tile = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: w,
      height: h,
      child: TileWidget(
        key: ValueKey(t.id),
        tile: t,
        dashboard: dashboard,
        editing: widget.editing,
      ),
    );
    if (!widget.editing) return tile;
    return _EditableTile(
      key: ValueKey('edit-${t.id}'),
      dashboard: dashboard,
      tile: t,
      width: w,
      height: h,
      dragging: _dragging == t.id,
      onDragStart: () => setState(() {
        _dragging = t.id;
        _order = [for (final x in dashboard.tiles) x.id];
      }),
      onHover: () => _hover(t.id),
      onDragEnd: _commitDrag,
      onResize: (dx, dy) {
        // t144u: snap to HALF grid units: 0,5–4 wide (as the grid allows) and tall.
        final (nc, nr) = snapResize(g, t, dx, dy);
        if (_resize?.$2 != nc || _resize?.$3 != nr) {
          setState(() => _resize = (t.id, nc, nr));
        }
      },
      onResizeEnd: _commitResize,
      resizable: layout == 'grid',
      child: tile,
    );
  }
}

class _EditableTile extends StatefulWidget {
  const _EditableTile({
    super.key,
    required this.dashboard,
    required this.tile,
    required this.width,
    required this.height,
    required this.dragging,
    required this.onDragStart,
    required this.onHover,
    required this.onDragEnd,
    required this.onResize,
    required this.onResizeEnd,
    required this.resizable,
    required this.child,
  });
  final Dashboard dashboard;
  final TileConfig tile;
  final double width;
  final double height;
  final bool dragging;
  final VoidCallback onDragStart;
  final VoidCallback onHover;
  final VoidCallback onDragEnd;
  final void Function(double dx, double dy) onResize;
  final VoidCallback onResizeEnd;
  final bool resizable;
  final Widget child;

  @override
  State<_EditableTile> createState() => _EditableTileState();
}

class _EditableTileState extends State<_EditableTile> {
  Offset _drag = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = widget.tile;
    final d = widget.dashboard;
    // R753 (t360u): on a phone one big "⋯" button (40 px) opens the card's actions instead of
    // four 25 px buttons.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final overlay = Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => TileEditor(dashboard: d, initial: t.copy()),
                ),
              ),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: cs.primary.withValues(alpha: 0.7),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 3,
          top: 3,
          child: narrow
              ? _bigMini(context, Icons.more_horiz, () => _showActions(context, d, t), key: 'tile-actions-${t.id}')
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _moveMenu(context, d, t),
                    if (!isLayoutGroupCard(t))
                      Tooltip(
                        message: tx(context, 'Kortin asetukset', 'Card options'),
                        child: _mini(
                          context,
                          Icons.dashboard_customize_outlined,
                          () => showTileCardOptions(context, t, d),
                          key: 'tile-card-options-${t.id}',
                        ),
                      ),
                    _mini(
                      context,
                      Icons.palette_outlined,
                      () => showTileLook(context, t),
                      key: 'tile-look-${t.id}',
                    ),
                    _mini(context, Icons.delete_outline, () => _delete(context, d, t), key: 'tile-delete-${t.id}'),
                  ],
                ),
        ),
      ],
    );

    final feedback = Material(
      color: Colors.transparent,
      child: Opacity(
        opacity: 0.85,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: widget.child,
        ),
      ),
    );
    // Mouse/trackpad: press-and-drag. Touch: long-press, so the view can still scroll.
    Widget drag(Widget child) => MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: EditTileDraggable<String>(
        data: t.id,
        feedback: feedback,
        onDragStarted: widget.onDragStart,
        onDragEnd: (_) => widget.onDragEnd(),
        childWhenDragging: Opacity(opacity: 0.25, child: overlay),
        child: child,
      ),
    );

    // Corner handle: drag to resize (snaps to grid units).
    final handle = Positioned(
      right: 0,
      bottom: 0,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeDownRight,
        child: GestureDetector(
          key: ValueKey('tile-resize-${t.id}'),
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _drag = Offset.zero,
          onPanUpdate: (e) {
            _drag += e.delta;
            widget.onResize(_drag.dx, _drag.dy);
          },
          onPanEnd: (_) => widget.onResizeEnd(),
          onPanCancel: widget.onResizeEnd,
          child: SizedBox(
            width: narrow ? 48 : 34,
            height: narrow ? 48 : 34,
            child: Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: CustomPaint(
                  size: const Size(14, 14),
                  painter: _CornerPainter(cs.primary),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return DragTarget<String>(
      onWillAcceptWithDetails: (e) {
        if (e.data != t.id) widget.onHover();
        return e.data != t.id;
      },
      onAcceptWithDetails: (_) {},
      builder: (context, cand, _) {
        final hovering = cand.isNotEmpty;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            drag(overlay),
            if (widget.resizable) handle,
            if (hovering)
              Positioned.fill(
                key: ValueKey('tile-drop-${t.id}'),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: cs.primary, width: 3),
                      color: cs.primary.withValues(alpha: 0.12),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _delete(BuildContext context, Dashboard d, TileConfig t) async {
    final st = AppScope.read(context);
    final index = d.tiles.indexWhere((x) => x.id == t.id);
    final ok = await confirmDialog(
      context,
      tx(context, 'Poistetaanko ruutu?', 'Delete tile?'),
      t.title,
      ok: tx(context, 'Poista', 'Delete'),
    );
    if (!ok) return;
    await st.deleteTile(d, t.id);
    if (context.mounted) {
      showUndo(
        context,
        tx(
          context,
          'Ruutu "${t.title}" poistettu',
          'Tile "${t.title}" deleted',
        ),
        () => st.restoreTile(d, t, index),
      );
    }
  }

  /// A 40 px touch target.
  Widget _bigMini(
    BuildContext context,
    IconData icon,
    VoidCallback onTap, {
    String? key,
  }) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHighest
        .withValues(alpha: 0.92),
    shape: const CircleBorder(),
    elevation: 1,
    child: InkWell(
      key: key == null ? null : ValueKey(key),
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 22)),
    ),
  );

  /// R753 (t360u): the card's actions for a finger: order, size, settings, look, delete.
  Future<void> _showActions(
    BuildContext context,
    Dashboard d,
    TileConfig t,
  ) async {
    final st = AppScope.read(context);
    final index = d.tiles.indexWhere((x) => x.id == t.id);
    final last = d.tiles.length - 1;
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                t.title.isEmpty ? tx(c, 'Kortti', 'Card') : t.title,
                style: Theme.of(c).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (label, w2, h2) in const [
                    ('S', 2, 2),
                    ('M', 4, 2),
                    ('L', 4, 4),
                    ('XL', fullWidthW2, 6),
                  ])
                    ChoiceChip(
                      key: ValueKey('tile-act-size-$label'),
                      label: Text(label),
                      selected: t.w2 == w2 && t.h2 == h2,
                      onSelected: (_) => Navigator.pop(c, 'size:$w2:$h2'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            ListTile(
              key: const ValueKey('tile-act-up'),
              leading: const Icon(Icons.arrow_upward),
              title: Text(tx(c, 'Siirrä ylös', 'Move up')),
              enabled: index > 0,
              onTap: () => Navigator.pop(c, 'up'),
            ),
            ListTile(
              key: const ValueKey('tile-act-down'),
              leading: const Icon(Icons.arrow_downward),
              title: Text(tx(c, 'Siirrä alas', 'Move down')),
              enabled: index >= 0 && index < last,
              onTap: () => Navigator.pop(c, 'down'),
            ),
            if (!isLayoutGroupCard(t))
              ListTile(
                key: const ValueKey('tile-act-options'),
                leading: const Icon(Icons.dashboard_customize_outlined),
                title: Text(tx(c, 'Kortin asetukset', 'Card options')),
                onTap: () => Navigator.pop(c, 'options'),
              ),
            ListTile(
              key: const ValueKey('tile-act-look'),
              leading: const Icon(Icons.palette_outlined),
              title: Text(tx(c, 'Kortin ulkoasu', 'Card look')),
              onTap: () => Navigator.pop(c, 'look'),
            ),
            ListTile(
              key: const ValueKey('tile-act-delete'),
              leading: const Icon(Icons.delete_outline),
              title: Text(tx(c, 'Poista kortti', 'Delete card')),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || pick == null) return;
    if (pick.startsWith('size:')) {
      final parts = pick.split(':');
      await st.upsertTile(
        d,
        t.copy()
          ..w2 = int.parse(parts[1])
          ..h2 = int.parse(parts[2]),
      );
      return;
    }
    switch (pick) {
      case 'up':
        await st.moveTile(d, index, index - 1);
      case 'down':
        await st.moveTile(d, index, index + 1);
      case 'options':
        await showTileCardOptions(context, t, d);
      case 'look':
        await showTileLook(context, t);
      case 'delete':
        await _delete(context, d, t);
    }
  }

  /// Accessible fallback when drag-and-drop is unavailable or hard to use.
  Widget _moveMenu(BuildContext context, Dashboard d, TileConfig t) {
    final index = d.tiles.indexWhere((x) => x.id == t.id);
    final last = d.tiles.length - 1;
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.92),
        shape: const CircleBorder(),
        elevation: 1,
        child: PopupMenuButton<int>(
          key: ValueKey('tile-move-${t.id}'),
          tooltip: tx(context, 'Siirrä', 'Move'),
          padding: EdgeInsets.zero,
          iconSize: 15,
          splashRadius: 16,
          constraints: const BoxConstraints(minWidth: 25, minHeight: 25),
          icon: const Icon(Icons.swap_horiz, size: 15),
          onSelected: (delta) {
            final from = d.tiles.indexWhere((x) => x.id == t.id);
            if (from < 0) return;
            AppScope.read(context).moveTile(d, from, from + delta);
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              key: ValueKey('tile-move-left-${t.id}'),
              value: -1,
              enabled: index > 0,
              child: Text(tx(context, 'Siirrä vasemmalle', 'Move left')),
            ),
            PopupMenuItem(
              key: ValueKey('tile-move-right-${t.id}'),
              value: 1,
              enabled: index >= 0 && index < last,
              child: Text(tx(context, 'Siirrä oikealle', 'Move right')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mini(
    BuildContext context,
    IconData icon,
    VoidCallback onTap, {
    String? key,
  }) => Padding(
    padding: const EdgeInsets.only(left: 2),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest
          .withValues(alpha: 0.92),
      shape: const CircleBorder(),
      elevation: 1,
      child: InkWell(
        key: key == null ? null : ValueKey(key),
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 15),
        ),
      ),
    ),
  );
}

class _CornerPainter extends CustomPainter {
  _CornerPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (final f in const [0.35, 0.7, 1.0]) {
      canvas.drawLine(
        Offset(size.width * (1 - f), size.height),
        Offset(size.width, size.height * (1 - f)),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_CornerPainter o) => o.color != color;
}

/// t144u / t169u: corner-drag result in half-units (w2, h2): 0,5–4 wide, snapping to "Koko leveys"
/// ([fullWidthW2]) when dragged past 4 units or to the row's edge; 0,5–6 tall.
(int, int) snapResize(TileGridMetrics g, TileConfig t, double dx, double dy) {
  final unitW = g.cell + g.gap, unitH = g.cellH + g.gap;
  final raw = ((g.widthOf(t.w2) + dx + g.gap) / unitW * 2).round();
  final nc = raw > 8 || raw >= g.cols * 2 ? fullWidthW2 : raw.clamp(1, 8);
  final nr = ((g.height(t.hUnits) + dy + g.gap) / unitH * 2)
      .round()
      .clamp(1, maxH2)
      .toInt();
  return (nc, nr);
}
