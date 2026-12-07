/// Dashboard tile of a sold Molaplan device (R823, t399u): set / room temperature, mode, power,
/// fault badge and the debounced connection indicator; tap opens the full heat pump view.
/// The tile type comes from the firmware type through the registry in `owned/molaplan_product.dart`.
library;

import 'dart:async';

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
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
    final color = switch (kind) {
      'online' => Colors.green,
      'flapping' => Colors.orange,
      'offline' || 'notOwner' || 'noConnection' => cs.error,
      _ => Colors.grey,
    };
    final offline =
        kind == 'offline' || kind == 'noConnection' || kind == 'notOwner';
    final faults = s?.faults ?? const <String>[];
    final product = molaplanProduct(type);
    final mode = s == null ? null : ilpModeText(s.mode);
    final room = s?.room;
    return Card(
      key: ValueKey('molaplan-tile-$id'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.editing || id.isEmpty
            ? null
            : () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => molaplanViewFor(d)),
              ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Opacity(
            opacity: offline ? 0.6 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(product.icon, size: 20, color: cs.primary),
                    const SizedBox(width: 8),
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
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: color,
                      key: ValueKey('molaplan-badge-$kind'),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tx(context, fi, en),
                        key: const ValueKey('molaplan-tile-status'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      s == null ? '–' : '${s.setpoint.toStringAsFixed(1)} °C',
                      key: const ValueKey('molaplan-tile-set'),
                      style: theme.textTheme.headlineMedium,
                    ),
                    const SizedBox(width: 10),
                    if (room != null)
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            tx(
                              context,
                              'Huone ${room.toStringAsFixed(1)} °C',
                              'Room ${room.toStringAsFixed(1)} °C',
                            ),
                            key: const ValueKey('molaplan-tile-room'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (s != null)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          s.power
                              ? tx(context, mode!.$1, mode.$2)
                              : tx(context, 'Pois', 'Off'),
                          key: const ValueKey('molaplan-tile-mode'),
                        ),
                      ),
                    if (faults.isNotEmpty)
                      Chip(
                        key: const ValueKey('molaplan-tile-fault'),
                        visualDensity: VisualDensity.compact,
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
                          style: TextStyle(color: cs.onErrorContainer),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
