/// Dashboard tile of a sold Molaplan device (R823, t399u): set / room temperature, mode, power,
/// fault badge and the debounced connection indicator; tap opens the full heat pump view.
/// The tile type comes from the firmware type through the registry in `owned/molaplan_product.dart`.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../owned/ilp_link.dart';
import '../owned/ilp_model.dart';
import '../owned/molaplan_product.dart';
import '../owned/owned_api.dart';
import '../owned/owned_store.dart';
import '../state/app_state.dart' show AppState;
import 'account_page.dart';
import 'app_scope.dart';
import 'ilp_controls.dart';
import 'owned_pages.dart';

/// Opens the right view for a Molaplan tile of [type] (today only `ilp`).
Widget molaplanViewFor(OwnedDevice d) => IlpPage(device: d);

class MolaplanTile extends StatefulWidget {
  const MolaplanTile({
    super.key,
    required this.tile,
    this.editing = false,
    this.controller,
  });
  final TileConfig tile;
  final bool editing;

  /// Tests: a controller with a fake transport.
  final IlpController? controller;

  @override
  State<MolaplanTile> createState() => _MolaplanTileState();
}

class _MolaplanTileState extends State<MolaplanTile> {
  IlpController? c;
  final store = OwnedStore.instance;

  String get id => molaplanTileDeviceId(widget.tile) ?? '';
  String get type => '${widget.tile.read['type'] ?? 'ilp'}';

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    if (widget.controller != null) {
      c = widget.controller;
      c!.addListener(_changed);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  void _start() {
    if (!mounted || c != null || id.isEmpty) return;
    final st = AppScope.read(context);
    final ctl = IlpController(
      id: id,
      lastSeen: store.byId(id)?.lastSeen,
      token: () async {
        if (!st.account.signedIn) return null;
        try {
          return (await st.account.freshSession()).access;
        } catch (_) {
          return null;
        }
      },
    );
    c = ctl..addListener(_changed);
    unawaited(ctl.start());
    setState(() {});
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    c?.removeListener(_changed);
    if (widget.controller == null) c?.dispose();
    super.dispose();
  }

  OwnedDevice get _device =>
      store.byId(id) ??
      OwnedDevice(id: id, model: type, name: widget.tile.title);

  bool get _online {
    final ctl = c;
    return ctl != null &&
        ctl.state == IlpLinkState.connected &&
        !ctl.deviceSettledOffline &&
        ctl.deviceOnline != null &&
        ctl.status != null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ctl = c;
    final s = ctl?.status;
    final d = _device;
    final title = molaplanDisplayName(
      accountName: d.name,
      deviceName: s?.name,
      id: id,
      type: type,
    );
    var (fi, en, kind) =
        ctl?.linkBadge ??
        ('Yhdistetään palvelimeen', 'Connecting to the service', 'connecting');
    final badge = switch (kind) {
      'online' => Colors.green,
      'flapping' => Colors.orange,
      'offline' || 'notOwner' || 'noConnection' => cs.error,
      _ => Colors.grey,
    };
    final offline =
        kind == 'offline' || kind == 'noConnection' || kind == 'notOwner';
    final faults = s?.faults ?? const <String>[];
    final product = molaplanProduct(type);
    final on = s?.power ?? false;
    final accent = on ? ilpModeColor(s!.mode) : cs.onSurfaceVariant;
    final enabled = _online && !widget.editing;
    final tint = Color.alphaBlend(
      accent.withValues(
        alpha: on ? (dark ? 0.20 : 0.13) : (dark ? 0.06 : 0.04),
      ),
      cs.surfaceContainerHigh,
    );
    final mode = s == null ? null : ilpModeText(s.mode);
    final modeLabel = s == null
        ? ''
        : (on ? tx(context, mode!.$1, mode.$2) : tx(context, 'Pois', 'Off'));

    return Card(
      key: ValueKey('molaplan-tile-$id'),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: tint,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: accent.withValues(alpha: on ? 0.35 : 0.15)),
      ),
      child: Opacity(
        opacity: offline ? 0.6 : 1,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth.isFinite ? box.maxWidth : 320.0;
            final h = box.maxHeight.isFinite ? box.maxHeight : 420.0;
            const pad = 10.0, gap = 5.0;
            var avail = h - 2 * pad;
            // Rows by priority: the header and the set temperature always, the rest as the card gets taller.
            const headerH = 40.0,
                plainH = 56.0,
                modeH = 36.0,
                fanH = 30.0,
                infoH = 18.0,
                faultH = 28.0;
            var used = headerH + plainH + gap;
            bool take(double need) {
              if (used + need + gap <= avail) {
                used += need + gap;
                return true;
              }
              return false;
            }

            final showFault = faults.isNotEmpty && take(faultH);
            final showMode = s != null && take(modeH);
            final merged = w >= 290;
            final showFan = s != null && take(fanH);
            final vOpts = s == null ? const <String>[] : ilpVaneOptions(s);
            final hOpts = s == null ? const <String>[] : ilpHVaneOptions(s);
            final hasLouver = vOpts.isNotEmpty || hOpts.isNotEmpty;
            final showLouver = hasLouver && showFan && (merged || take(fanH));
            final showInfo = s != null && take(infoH);
            // Spare room: the arc gauge instead of the plain temperature row.
            final gauge = math.min(
              w - 2 * pad - 2 * 44 - 8,
              avail - (used - plainH) - gap,
            );
            final useArc = s != null && gauge >= 110;
            final arcSize = useArc ? math.min(gauge, 168.0) : 0.0;

            final setText = s == null ? '–' : '${ilpTemp(s.setpoint)} °C';
            final roomText = s?.room == null
                ? null
                : tx(
                    context,
                    'Huone: ${ilpTemp(s!.room!)} °C',
                    'Room: ${ilpTemp(s.room!)} °C',
                  );
            final setWidget = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    setText,
                    key: const ValueKey('molaplan-tile-set'),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: on ? accent : cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (roomText != null)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      roomText,
                      key: const ValueKey('molaplan-tile-room'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            );
            final minus = IlpRoundButton(
              key: const ValueKey('molaplan-tile-minus'),
              icon: Icons.remove,
              tooltip: tx(context, 'Viileämmäksi', 'Cooler'),
              color: accent,
              onPressed: enabled && s != null && s.setpoint > 16
                  ? () => ctl!.setSetpoint(s.setpoint - 0.5)
                  : null,
            );
            final plus = IlpRoundButton(
              key: const ValueKey('molaplan-tile-plus'),
              icon: Icons.add,
              tooltip: tx(context, 'Lämpimämmäksi', 'Warmer'),
              color: accent,
              onPressed: enabled && s != null && s.setpoint < 31
                  ? () => ctl!.setSetpoint(s.setpoint + 0.5)
                  : null,
            );

            String n1(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
            final info = <(IconData, String)>[
              if (s?.outdoor != null)
                (Icons.thermostat, '${n1(s!.outdoor!)} °C'),
              if (s?.compressorHz != null)
                (Icons.speed, '${s!.compressorHz!.round()} Hz'),
              if (s?.running != null)
                (
                  Icons.power_settings_new,
                  s!.running!
                      ? tx(context, 'Käy', 'Running')
                      : tx(context, 'Seis', 'Idle'),
                ),
              if (s?.defrost == true)
                (Icons.ac_unit, tx(context, 'Sulatus', 'Defrost')),
              if (ctl?.lastUpdate != null)
                (Icons.schedule, _hhmm(ctl!.lastUpdate!)),
            ];

            return Padding(
              padding: const EdgeInsets.all(pad),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  SizedBox(
                    height: headerH,
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            key: const ValueKey('molaplan-tile-open'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: widget.editing || id.isEmpty
                                ? null
                                : () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => molaplanViewFor(d),
                                    ),
                                  ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  children: [
                                    Icon(product.icon, size: 16, color: accent),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.circle,
                                      size: 8,
                                      color: badge,
                                      key: ValueKey('molaplan-badge-$kind'),
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        tx(context, fi, en),
                                        key: const ValueKey(
                                          'molaplan-tile-status',
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    if (modeLabel.isNotEmpty) ...[
                                      Text(
                                        w >= 230 ? '  ·  ' : ' ',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      Flexible(
                                        child: Text(
                                          modeLabel,
                                          key: const ValueKey(
                                            'molaplan-tile-mode',
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: accent,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IlpRoundButton(
                          key: const ValueKey('molaplan-tile-power'),
                          icon: Icons.power_settings_new,
                          tooltip: on
                              ? tx(context, 'Sammuta', 'Turn off')
                              : tx(context, 'Käynnistä', 'Turn on'),
                          color: on ? accent : cs.onSurfaceVariant,
                          onPressed: enabled ? () => ctl!.setPower(!on) : null,
                        ),
                      ],
                    ),
                  ),
                  if (useArc)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        minus,
                        const SizedBox(width: 4),
                        IlpGauge(
                          setpoint: s.setpoint,
                          color: accent,
                          size: arcSize,
                          stroke: 8,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: setWidget,
                          ),
                        ),
                        const SizedBox(width: 4),
                        plus,
                      ],
                    )
                  else
                    SizedBox(
                      height: plainH,
                      child: Row(
                        children: [
                          minus,
                          Expanded(child: Center(child: setWidget)),
                          plus,
                        ],
                      ),
                    ),
                  if (showFault)
                    SizedBox(
                      height: faultH,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Chip(
                          key: const ValueKey('molaplan-tile-fault'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          backgroundColor: cs.errorContainer,
                          avatar: Icon(
                            Icons.warning_amber,
                            size: 16,
                            color: cs.onErrorContainer,
                          ),
                          label: Text(
                            faults.length == 1
                                ? tx(
                                    context,
                                    ilpFaultText(faults.first).$1,
                                    ilpFaultText(faults.first).$2,
                                  )
                                : tx(
                                    context,
                                    '${faults.length} vikaa',
                                    '${faults.length} faults',
                                  ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onErrorContainer,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (showMode)
                    IlpModeBar(
                      mode: s.mode,
                      power: on,
                      enabled: enabled,
                      onMode: ctl!.setMode,
                      height: modeH,
                    ),
                  if (showFan)
                    SizedBox(
                      height: fanH,
                      child: Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: IlpFanBar(
                              fan: s.fan,
                              enabled: enabled,
                              onFan: ctl!.setFan,
                              color: accent,
                              height: fanH,
                            ),
                          ),
                          if (showLouver && merged) ...[
                            if (vOpts.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                flex: 3,
                                child: IlpVaneMenu(
                                  horizontal: false,
                                  value: s.vane,
                                  options: vOpts,
                                  enabled: enabled,
                                  onSelected: ctl.setVane,
                                  height: fanH,
                                ),
                              ),
                            ],
                            if (hOpts.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                flex: 3,
                                child: IlpVaneMenu(
                                  horizontal: true,
                                  value: s.hvane,
                                  options: hOpts,
                                  enabled: enabled,
                                  onSelected: ctl.setHVane,
                                  height: fanH,
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  if (showLouver && !merged)
                    SizedBox(
                      height: fanH,
                      child: Row(
                        children: [
                          if (vOpts.isNotEmpty)
                            Expanded(
                              child: IlpVaneMenu(
                                horizontal: false,
                                value: s.vane,
                                options: vOpts,
                                enabled: enabled,
                                onSelected: ctl!.setVane,
                                height: fanH,
                              ),
                            ),
                          if (vOpts.isNotEmpty && hOpts.isNotEmpty)
                            const SizedBox(width: 6),
                          if (hOpts.isNotEmpty)
                            Expanded(
                              child: IlpVaneMenu(
                                horizontal: true,
                                value: s.hvane,
                                options: hOpts,
                                enabled: enabled,
                                onSelected: ctl!.setHVane,
                                height: fanH,
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (showInfo && info.isNotEmpty)
                    SizedBox(
                      height: infoH,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          key: const ValueKey('molaplan-tile-info'),
                          children: [
                            for (final e in info) ...[
                              Icon(e.$1, size: 12, color: cs.onSurfaceVariant),
                              const SizedBox(width: 3),
                              Text(
                                e.$2,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Makes sure the device [id] belongs to the signed-in account: signs in if needed, then asks for the
/// claim code (typed / QR) when it is not yet claimed. Returns the owned device, or null (cancelled,
/// or owned by another account – the claim page shows "Laite kuuluu toiselle tilille").
Future<OwnedDevice?> ensureOwnedMolaplanDevice(
  BuildContext context, {
  String? id,
  String type = 'ilp',
}) async {
  final st = AppScope.read(context);
  if (!st.account.signedIn) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AccountPage(startWithCode: true)),
    );
    if (!context.mounted || !st.account.signedIn) return null;
  }
  await OwnedStore.instance.refresh(st);
  if (!context.mounted) return null;
  if (id != null) {
    final have = OwnedStore.instance.byId(id);
    if (have != null) return have;
  }
  return Navigator.push<OwnedDevice>(
    context,
    MaterialPageRoute(
      builder: (_) => ClaimDevicePage(returnDevice: true, expectId: id),
    ),
  );
}

/// Adds the tile for [device] to [dashboard] (once). Returns false when it was there already.
Future<bool> addMolaplanTileFor(
  AppState st,
  Dashboard dashboard,
  OwnedDevice device,
) async {
  if (dashboard.tiles.any((t) => molaplanTileDeviceId(t) == device.id)) {
    return false;
  }
  await st.upsertTile(
    dashboard,
    molaplanTileFor(
      id: device.id,
      type: device.model,
      accountName: device.name,
    ),
  );
  return true;
}

/// Tile picker entry: pick an owned device (claim one first if none), add its tile.
Future<bool> addMolaplanTile(BuildContext context, Dashboard dashboard) async {
  final st = AppScope.read(context);
  if (!st.account.signedIn) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AccountPage(startWithCode: true)),
    );
    if (!context.mounted || !st.account.signedIn) return false;
  }
  await OwnedStore.instance.refresh(st);
  if (!context.mounted) return false;
  var list = OwnedStore.instance.devices
      .where((d) => molaplanProducts.containsKey(d.model))
      .toList();
  OwnedDevice? pick;
  if (list.isEmpty) {
    pick = await ensureOwnedMolaplanDevice(context);
  } else if (list.length == 1) {
    pick = list.single;
  } else {
    pick = await showDialog<OwnedDevice>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tx(ctx, 'Valitse laite', 'Choose a device')),
        children: [
          for (final d in list)
            SimpleDialogOption(
              key: ValueKey('molaplan-pick-${d.id}'),
              onPressed: () => Navigator.pop(ctx, d),
              child: Text(d.displayName),
            ),
        ],
      ),
    );
  }
  if (pick == null || !context.mounted) return false;
  final added = await addMolaplanTileFor(st, dashboard, pick);
  if (!added && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tx(
            context,
            'Kortti on jo tässä näkymässä.',
            'The card is already on this dashboard.',
          ),
        ),
      ),
    );
  }
  return added;
}
