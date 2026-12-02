import 'log_pages.dart' show LogsPage;
import '../state/net_health.dart';
import 'add_sheet.dart';
import 'tile_grid.dart';
import 'browser_hidden_row.dart';
import '../state/browser_tile_hide.dart';
import 'tile_visuals.dart' show RoomBackdrop;
import 'tile_status.dart';
import 'web_info.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../dashboard/dash_style.dart';
import '../dashboard/kiosk.dart';
import 'dash_pages.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'account_nudge.dart';
import 'app_scope.dart';
import 'automation_pages.dart';
import 'reminder_pages.dart';
import 'smart_heating_pages.dart';
import 'connections_page.dart';
import 'home_header.dart';
import 'tile_widget.dart';
import 'remote_pages.dart';
import 'room_header.dart';
import 'update_ui.dart';
import 'sync_status.dart';

/// "Ohjausnäkymä": the everyday screen once something is set up. Only the tiles with their live
/// state and controls, grouped by room/dashboard, big enough for a wall tablet. Editing, settings
/// and adding devices sit behind one small gear menu, which can be locked (installer → customer).
class ControlView extends StatelessWidget {
  const ControlView({
    super.key,
    required this.onAddDevice,
    required this.onEdit,
    required this.onSettings,
    this.onAddPlace,
    this.onEnergy,
    this.only,
    this.drawer,
    this.roomNavigation,
  });

  /// t245u: show only this view (from the side menu); null = all views.
  final String? only;

  /// t245u: the main menu on narrow screens (the app bar shows the ☰ button).
  final Widget? drawer;
  final VoidCallback onAddDevice;
  final void Function(Dashboard d) onEdit;
  final VoidCallback onSettings;
  final VoidCallback? onAddPlace;
  final ValueChanged<String?>? onEnergy;
  final Widget? roomNavigation;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final all = st.config.dashboards.where((d) => d.tiles.isNotEmpty).toList();
    final placeId = only?.startsWith('place:') == true ? only!.substring(6) : null;
    final selectedDash = st.config.dashboards.where((d) => d.id == only).toList();
    final place = st.place(placeId ?? selectedDash.firstOrNull?.placeId);
    final groups = placeId != null
        ? all.where((d) => d.placeId == placeId).toList()
        : (only == null || selectedDash.isEmpty
              ? all
              : selectedDash.where((d) => d.tiles.isNotEmpty).toList());
    final single = groups.length == 1;
    final title = place == null
        ? (only == null
              ? tx(context, 'Kaikki paikat', 'All places')
              : (single ? groups.first.name : tx(context, 'Kaikki paikat', 'All places')))
        : selectedDash.isNotEmpty
            ? '${st.placeName(place)} · ${selectedDash.first.name}'
            : st.placeName(place);
    // t147u: never "Koti" in the app bar and again as the first section header.
    bool sameAsTitle(Dashboard d) =>
        d.name.trim().toLowerCase() == title.trim().toLowerCase();
    return ListenableBuilder(
      listenable: Kiosk.instance,
      builder: (context, _) {
        final kiosk = Kiosk.instance.active;
        final scaffold = _scaffold(context, st, groups, selectedDash, placeId, place, single, title, sameAsTitle, kiosk);
        if (!kiosk) return scaffold;
        return Stack(
          children: [
            Positioned.fill(child: scaffold),
            Positioned(
              top: 6,
              right: 6,
              child: SafeArea(
                child: Opacity(
                  opacity: 0.45,
                  child: IconButton.filledTonal(
                    key: const ValueKey('kiosk-exit'),
                    tooltip: tx(context, 'Poistu koko näytöstä', 'Leave full screen'),
                    icon: const Icon(Icons.fullscreen_exit),
                    onPressed: () => Kiosk.instance.set(false),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _scaffold(
    BuildContext context,
    AppState st,
    List<Dashboard> groups,
    List<Dashboard> selectedDash,
    String? placeId,
    PlaceConfig? place,
    bool single,
    String title,
    bool Function(Dashboard) sameAsTitle,
    bool kiosk,
  ) {
    return Scaffold(
      key: const ValueKey('control-view'),
      drawer: kiosk ? null : drawer,
      // R753 (t360u): on a phone the main actions sit under the thumb.
      bottomNavigationBar: !kiosk && !st.viewLocked && MediaQuery.sizeOf(context).width < 600
          ? _PhoneBar(
              hasMenu: drawer != null,
              onAdd: () => groups.isEmpty ? onAddDevice() : showAddSheet(context, dashboard: groups.first),
              onEdit: groups.isEmpty ? null : () => onEdit(groups.first),
              onLook: () => showDashBuilderSheet(context, dashboard: groups.isNotEmpty ? groups.first : null),
            )
          : null,
      appBar: kiosk ? null : AppBar(
        title: Text(title, key: const ValueKey('cv-title')),
        actions: [
          const RemoteStatusChip(),
          if (st.viewLocked)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Tooltip(
                message: tx(context, 'Näkymä on lukittu', 'The view is locked'),
                child: const Icon(Icons.lock_outline, size: 20),
              ),
            ),
          _menu(context, groups),
          const SizedBox(width: 8),
        ],
      ),
      // R598 (t329u): one add button only – the dashed Lisää tile after the last tile (no
      // floating button, no app-bar '+'); the gear menu keeps "Lisää laite".
      body: Column(
        children: [
          if (!kiosk) ...[
            ?roomNavigation,
            const UpdateBanner(),
            const SyncErrorBanner(),
            const OfflineBanner(),
            const AwayNoBridgeBanner(),
            const NoAccountBanner(),
            const WebNoticeBanner(),
          ],
          Expanded(
            child: groups.isEmpty && (placeId != null || selectedDash.isNotEmpty)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            placeId != null || place != null
                                ? Icons.meeting_room_outlined
                                : Icons.devices_other_outlined,
                            size: 48,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            placeId != null && !st.config.dashboards.any((d) => d.placeId == placeId)
                                ? tx(context, 'Tässä paikassa ei ole huoneita vielä.', 'This place has no rooms yet.')
                                : selectedDash.isNotEmpty
                                    ? tx(context, 'Tässä huoneessa ei ole laitteita vielä.', 'This room has no devices yet.')
                                    : tx(context, 'Tässä paikassa ei ole laitteita vielä.', 'There are no devices at this place yet.'),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            icon: const Icon(Icons.add),
                            label: Text(
                              placeId != null && !st.config.dashboards.any((d) => d.placeId == placeId)
                                  ? tx(context, 'Luo huone', 'Add a room')
                                  : tx(context, 'Lisää laite', 'Add device'),
                            ),
                            onPressed: placeId != null && !st.config.dashboards.any((d) => d.placeId == placeId)
                                ? () async {
                                    final name = await promptText(context, tx(context, 'Uusi huone', 'New room'));
                                    if (name != null && name.trim().isNotEmpty) {
                                      await st.addDashboard(name.trim(), placeId: placeId);
                                    }
                                  }
                                : onAddDevice,
                          ),
                          if (selectedDash.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: const ValueKey('empty-room-templates'),
                              icon: const Icon(Icons.auto_awesome_outlined),
                              label: Text(tx(context, 'Aloita valmiista pohjasta', 'Start from a template')),
                              onPressed: () => showDashGallery(context, target: selectedDash.first),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : ListenableBuilder(
              listenable: Listenable.merge([NetHealth.instance, browserHide]),
              builder: (context, _) => LayoutBuilder(
                builder: (context, box) {
                  final g = tileGridFor(
                    box.maxWidth,
                    AppScope.of(context).config.tileDensity,
                  );
                  final gap = g.gap;
                  final whole =
                      single &&
                      groups.isNotEmpty &&
                      groups.first.photoBackground;
                  final list = ListView(
                    padding: EdgeInsets.fromLTRB(gap, 6, gap, 32),
                    children: [
                      const HomeHeader(),
                      for (final d in groups)
                        if (d.photoBackground && !single)
                          // t172u: this room's picture behind its own tiles.
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 4),
                            child: RoomBackdrop(
                              dashboard: d,
                              radius: 16,
                              child: Padding(
                                padding: EdgeInsets.all(gap),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        4,
                                        4,
                                        4,
                                        10,
                                      ),
                                      child: Text(
                                        d.name,
                                        key: ValueKey('group-${d.id}'),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                    _tiles(context, d, groups, g, box.maxWidth, applyStyle: !single),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else ...[
                          if (d.headerImage != null && !d.photoBackground)
                            RoomHeader(dashboard: d)
                          else if (!single && !sameAsTitle(d))
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 14, 4, 10),
                              child: Text(
                                d.name,
                                key: ValueKey('group-${d.id}'),
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          _tiles(context, d, groups, g, box.maxWidth, applyStyle: !single),
                        ],
                    ],
                  );
                  // t172u "Koko näkymän tausta": the whole view behind its tiles.
                  final out = whole
                      ? RoomBackdrop(dashboard: groups.first, child: list)
                      : list;
                  // R744 (t358u): a single room's palette and background fill the whole view.
                  if (!single || groups.isEmpty) return out;
                  final style = AppScope.of(context).lookFor(groups.first);
                  if (style.isDefault) return out;
                  return DashStyled(
                    style: style,
                    child: whole ? out : DashBackdrop(style: style, child: out),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tiles(
    BuildContext context,
    Dashboard d,
    List<Dashboard> groups,
    TileGridMetrics appMetrics,
    double boxWidth, {
    bool applyStyle = true,
  }) {
    final st = AppScope.of(context);
    // R744 (t358u): the room's own look (palette, cards, placement) – empty = the app's.
    final style = st.lookFor(d);
    final g = dashMetrics(boxWidth, st.config.tileDensity, style);
    final grouped = {
      for (final group in d.tiles.where(isLayoutGroupCard)) ...layoutGroupChildren(group),
    };
    // Same tile id once per view (a stale order list must not draw a tile twice).
    // Distinct tiles with the same title on two dashboards are kept as they are.
    final seen = <String>{};
    final tiles = [
      for (final t in d.tiles)
        if (!grouped.contains(t.id) && seen.add(t.id)) t,
    ];
    final hidden = [
      for (final t in tiles)
        if (st.hideTileInBrowser(t)) t,
    ];
    if (hidden.isNotEmpty) browserHide.ensureTimer();
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: g.gap,
          runSpacing: g.gap,
          alignment: dashWrapAlignment(style.align),
          children: [
            for (final t in tiles)
              if ((!st.config.hideAwayTiles ||
                      awayLanConnection(st, t) == null) &&
                  !st.hideTileInBrowser(t))
                SizedBox(
                  width: g.widthOf(t.w2),
                  height: g.height(g.heightUnitsOf(t)),
                  child: TileWidget(
                    key: ValueKey('cv-${t.id}'),
                    tile: t,
                    dashboard: d,
                    control: true,
                  ),
                ),
            if (!st.viewLocked && d == groups.last)
              SizedBox(
                width: g.width(1),
                height: g.height(1),
                child: AddPlaceholderTile(
                  key: const ValueKey('add-placeholder'),
                  onTap: () => showAddSheet(context, dashboard: d),
                ),
              ),
          ],
        ),
        BrowserHiddenTilesRow(
          tiles: hidden,
          hasBridge: st.remote.relayPathLive,
          paired: st.remote.isPaired,
        ),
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
                          dashboard: d,
                          control: true,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    final placed = style.hasPlacement ? Center(child: SizedBox(width: g.rowWidth, child: column)) : column;
    return applyStyle && !style.isDefault
        ? DashStyled(
            style: style,
            child: style.backgroundColors() == null || d.photoBackground
                ? placed
                : DashBackdrop(
                    style: style,
                    radius: 16,
                    child: Padding(padding: EdgeInsets.symmetric(vertical: g.gap), child: placed),
                  ),
          )
        : placed;
  }

  String? _heatingHome(AppState st) {
    final selected = st.config.dashboards.where((d) => d.id == only).firstOrNull;
    final placeId = only?.startsWith('place:') == true
        ? only!.substring(6)
        : selected?.placeId;
    return st.place(placeId)?.bridgeHome;
  }

  String? _heatingPlace(AppState st) {
    final selected = st.config.dashboards.where((d) => d.id == only).firstOrNull;
    return only?.startsWith('place:') == true ? only!.substring(6) : selected?.placeId;
  }

  Widget _menu(BuildContext context, List<Dashboard> groups) {
    final st = AppScope.of(context);
    if (st.viewLocked) {
      return IconButton(
        key: const ValueKey('control-menu'),
        tooltip: tx(context, 'Avaa lukitus', 'Unlock'),
        icon: const Icon(Icons.settings_outlined),
        onPressed: () => unlockFlow(context),
      );
    }
    return PopupMenuButton<String>(
      key: const ValueKey('control-menu'),
      tooltip: tx(context, 'Valikko', 'Menu'),
      icon: const Icon(Icons.settings_outlined),
      onSelected: (v) async {
        switch (v) {
          case 'add':
            onAddDevice();
          case 'edit':
            if (groups.isNotEmpty) onEdit(groups.first);
          case 'energy':
            onEnergy?.call(_heatingPlace(st));
          case 'automations':
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AutomationsPage()),
            );
          case 'heating':
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => SmartHeatingPage(home: _heatingHome(st), placeId: _heatingPlace(st))),
            );
          case 'reminders':
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const RemindersPage()),
            );
          case 'logs':
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LogsPage()),
            );
          case 'room-photo':
            await showRoomPhotoSheet(context, st.config.dashboards);
          case 'connections':
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ConnectionsPage()),
            );
          case 'settings':
            onSettings();
          case 'place':
            onAddPlace?.call();
          case 'lock':
            await lockFlow(context);
          case 'look':
            await showDashBuilderSheet(context, dashboard: groups.isNotEmpty ? groups.first : null);
          case 'kiosk':
            await Kiosk.instance.set(true);
        }
      },
      itemBuilder: (c) => [
        PopupMenuItem(
          key: const ValueKey('home-add-device'),
          value: 'add',
          child: _item(
            const Icon(Icons.add),
            Text(tx(c, 'Lisää laite', 'Add device')),
          ),
        ),
        if (onAddPlace != null)
          PopupMenuItem(
            key: const ValueKey('home-add-place'),
            value: 'place',
            child: _item(
              const Icon(Icons.add_home_work_outlined),
              Text(tx(c, 'Lisää paikka', 'Add a place')),
            ),
          ),
        PopupMenuItem(
          key: const ValueKey('control-edit'),
          value: 'edit',
          child: _item(
            const Icon(Icons.edit_outlined),
              Text(tx(c, 'Muokkaa huonetta', 'Edit room')),
          ),
        ),
        PopupMenuItem(
          key: const ValueKey('control-look'),
          value: 'look',
          child: _item(
            const Icon(Icons.palette_outlined),
            Text(tx(c, 'Pohjat ja ulkoasu', 'Templates and look')),
          ),
        ),
        PopupMenuItem(
          key: const ValueKey('control-kiosk'),
          value: 'kiosk',
          child: _item(
            const Icon(Icons.fullscreen),
            Text(tx(c, 'Koko näyttö', 'Full screen')),
          ),
        ),
        PopupMenuItem(
          key: const ValueKey('control-room-photo'),
          value: 'room-photo',
          child: _item(
            const Icon(Icons.photo_outlined),
            Text(tx(c, 'Huoneen kuva', 'Room photo')),
          ),
        ),
        PopupMenuItem(
          key: const ValueKey('control-connections'),
          value: 'connections',
          child: _item(
            const Icon(Icons.device_hub),
            Text(tx(c, 'Yhteydet', 'Connections')),
          ),
        ),
        // t231u: grouped – the view, then the smart parts, then settings.
        const PopupMenuDivider(),
        if (onEnergy != null)
          PopupMenuItem(
            value: 'energy',
            child: _item(
              const Icon(Icons.bolt_outlined),
              Text(tx(c, 'Energia', 'Energy')),
            ),
          ),
        PopupMenuItem(
          key: const ValueKey('control-automations'),
          value: 'automations',
          child: _item(
            const Icon(Icons.auto_mode),
            Text(tx(c, 'Automaatiot', 'Automations')),
          ),
        ),
        // R194: its own section, separate from automations.
        PopupMenuItem(
          key: const ValueKey('control-heating'),
          value: 'heating',
          child: _item(
            const Icon(Icons.local_fire_department_outlined),
            Text(tx(c, 'Älykäs lämmitys', 'Smart heating')),
          ),
        ),
        PopupMenuItem(
          key: const ValueKey('control-reminders'),
          value: 'reminders',
          child: _item(
            const Icon(Icons.notifications_active_outlined),
            Text(
              tx(
                c,
                'Ilmoitukset ja muistutukset',
                'Notifications and reminders',
              ),
            ),
          ),
        ),
        // R487 (t312u): every user-built log and trend.
        PopupMenuItem(
          key: const ValueKey('control-logs'),
          value: 'logs',
          child: _item(
            const Icon(Icons.show_chart),
            Text(tx(c, 'Lokit ja trendit', 'Logs and trends')),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const ValueKey('control-settings'),
          value: 'settings',
          child: _item(
            const Icon(Icons.tune),
            Text(tx(c, 'Asetukset', 'Settings')),
          ),
        ),
        PopupMenuItem(
          key: const ValueKey('control-lock'),
          value: 'lock',
          child: _item(
            const Icon(Icons.lock_outline),
            Text(tx(c, 'Lukitse näkymä', 'Lock the view')),
          ),
        ),
      ],
    );
  }

  static Widget _item(Widget icon, Widget label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      icon,
      const SizedBox(width: 14),
      Flexible(child: label),
    ],
  );

  /// Lock with an optional PIN (e.g. an installer handing the tablet over to a customer).
  static Future<void> lockFlow(BuildContext context) async {
    final st = AppScope.read(context);
    final pin = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tx(c, 'Lukitse näkymä', 'Lock the view')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(
                c,
                'Laitteita voi edelleen ohjata, mutta muokkaus, asetukset ja laitteiden lisäys piilotetaan. Avaa lukitus rataskuvakkeesta.',
                'Devices can still be controlled, but editing, settings and adding devices are hidden. Unlock from the gear icon.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('lock-pin'),
              controller: pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(8),
              ],
              decoration: InputDecoration(
                labelText: tx(
                  c,
                  'PIN-koodi (valinnainen)',
                  'PIN code (optional)',
                ),
                helperText: tx(
                  c,
                  'Ilman PIN-koodia lukitus avataan yhdellä napautuksella.',
                  'Without a PIN one tap unlocks.',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tx(c, 'Peruuta', 'Cancel')),
          ),
          FilledButton.icon(
            key: const ValueKey('lock-confirm'),
            onPressed: () => Navigator.pop(c, true),
            icon: const Icon(Icons.lock_outline),
            label: Text(tx(c, 'Lukitse', 'Lock')),
          ),
        ],
      ),
    );
    if (ok == true) await st.lockView(pin: pin.text.trim());
  }

  static Future<void> unlockFlow(BuildContext context) async {
    final st = AppScope.read(context);
    if (!await st.lockHasPin) {
      if (!context.mounted) return;
      final ok = await confirmDialog(
        context,
        tx(context, 'Avaa lukitus?', 'Unlock?'),
        tx(
          context,
          'Muokkaus ja asetukset tulevat taas näkyviin.',
          'Editing and settings become visible again.',
        ),
        ok: tx(context, 'Avaa', 'Unlock'),
      );
      if (ok) await st.unlockView();
      return;
    }
    if (!context.mounted) return;
    final pin = TextEditingController();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tx(c, 'Avaa lukitus', 'Unlock')),
          content: TextField(
            key: const ValueKey('unlock-pin'),
            controller: pin,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: tx(c, 'PIN-koodi', 'PIN code'),
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tx(c, 'Peruuta', 'Cancel')),
            ),
            FilledButton(
              key: const ValueKey('unlock-confirm'),
              onPressed: () async {
                if (await st.unlockView(pin.text.trim())) {
                  if (c.mounted) Navigator.pop(c);
                } else {
                  set(() => error = tx(c, 'Väärä PIN-koodi', 'Wrong PIN code'));
                }
              },
              child: Text(tx(c, 'Avaa', 'Unlock')),
            ),
          ],
        ),
      ),
    );
  }
}

/// R753 (t360u): the phone's bottom bar – menu, add a card, edit, templates and look.
class _PhoneBar extends StatelessWidget {
  const _PhoneBar({
    required this.hasMenu,
    required this.onAdd,
    required this.onEdit,
    required this.onLook,
  });
  final bool hasMenu;
  final VoidCallback onAdd;
  final VoidCallback? onEdit;
  final VoidCallback onLook;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget item(String key, IconData icon, String label, VoidCallback? onTap) =>
        Expanded(
          child: InkWell(
            key: ValueKey(key),
            onTap: onTap,
            child: SizedBox(
              height: 56,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 24,
                    color: onTap == null
                        ? cs.onSurface.withValues(alpha: 0.38)
                        : cs.onSurfaceVariant,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        );
    return Material(
      key: const ValueKey('phone-bar'),
      color: cs.surfaceContainer,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            if (hasMenu)
              Builder(
                builder: (c) => item(
                  'phone-bar-menu',
                  Icons.apps,
                  tx(c, 'Valikko', 'Menu'),
                  () => Scaffold.of(c).openDrawer(),
                ),
              ),
            item(
              'phone-bar-add',
              Icons.add_circle_outline,
              tx(context, 'Lisää', 'Add'),
              onAdd,
            ),
            item(
              'phone-bar-edit',
              Icons.tune,
              tx(context, 'Muokkaa', 'Edit'),
              onEdit,
            ),
            item(
              'phone-bar-look',
              Icons.palette_outlined,
              tx(context, 'Pohjat', 'Templates'),
              onLook,
            ),
          ],
        ),
      ),
    );
  }
}
