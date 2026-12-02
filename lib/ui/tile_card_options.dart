import 'package:material_ui/material_ui.dart';

import '../devices/climate.dart' show climateSetCommand, isClimateTile;
import '../models/models.dart';
import '../state/measure_history.dart' show isMeasureTile;
import '../state/auto_driver.dart' show autoConnId;
import 'app_scope.dart';
import 'tile_editor.dart' show TileEditor;
import 'tile_grid.dart' show halfLabel;
import 'tile_visuals.dart' show hasBrightness, isMeterTile;
import 'measure_view.dart' show resolvedDisplay;

Map<String, dynamic> _heatPumpReading(TileConfig tile, String key) => {
  'hp': 'value',
  'key': key,
  if (tile.read['unit'] != null) 'unit': tile.read['unit'],
  if (tile.read['meta'] is Map) 'meta': Map<String, dynamic>.from(tile.read['meta'] as Map),
};

/// Quick card appearance and grouping actions launched from the tile itself.
Future<void> showTileCardOptions(BuildContext context, TileConfig tile, Dashboard dashboard) async {
  final st = AppScope.read(context);
  final isClimate = isClimateTile(tile);
  final isMeasurement = isMeasureTile(tile) && !isClimate && tile.read['card'] == null;
  final isDimmable = tile.type == TileType.toggle && hasBrightness(tile);
  final existingGroup = dashboard.tiles.where(
    (candidate) => isLayoutGroupCard(candidate) && layoutGroupChildren(candidate).contains(tile.id),
  ).firstOrNull;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tile.title, style: Theme.of(sheet).textTheme.titleLarge),
            ListTile(
              dense: true,
              leading: const Icon(Icons.edit_outlined),
              title: Text(tx(sheet, 'Muokkaa tätä korttia', 'Edit this card')),
              subtitle: Text(tx(sheet, 'Tila, kuvakkeet ja muut kortin asetukset.', 'State, icons and other card settings.')),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => TileEditor(dashboard: dashboard, initial: tile)),
                );
              },
            ),
            // R745 (t358u): one-tap size – S / M / L / XL.
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
              child: Row(
                children: [
                  Text(tx(sheet, 'Koko', 'Size'), style: Theme.of(sheet).textTheme.labelLarge),
                  const SizedBox(width: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (label, w2, h2) in const [
                        ('S', 2, 2),
                        ('M', 4, 2),
                        ('L', 4, 4),
                        ('XL', fullWidthW2, 6),
                      ])
                        ChoiceChip(
                          key: ValueKey('tile-size-$label'),
                          label: Text(label),
                          selected: tile.w2 == w2 && tile.h2 == h2,
                          onSelected: (_) async {
                            Navigator.pop(sheet);
                            await st.upsertTile(dashboard, tile.copy()
                              ..w2 = w2
                              ..h2 = h2);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (st.config.advanced)
              ListTile(
                key: ValueKey('tile-placement-${tile.id}'),
                dense: true,
                leading: const Icon(Icons.aspect_ratio_outlined),
                title: Text(tx(sheet, 'Koko ja sijoittelu', 'Size and placement')),
                subtitle: Text(tx(
                  sheet,
                  'Valitse leveys ja korkeus. Paikkaa muutetaan vetämällä korttia.',
                  'Choose the width and height. Drag the card to move it.',
                )),
                onTap: () => _editTilePlacement(context, tile, dashboard),
              ),
            if (isMeasurement) ...[
              const SizedBox(height: 8),
              Text(tx(sheet, 'Valitse, miten tämä mittaus näytetään.', 'Choose how to display this measurement.')),
              const SizedBox(height: 8),
              for (final (value, label, icon) in <(String, String, IconData)>[
                ('value', tx(sheet, 'Lukema', 'Number'), Icons.pin_outlined),
                ('gauge', tx(sheet, 'Mittari', 'Gauge'), Icons.speed),
                ('trend', tx(sheet, 'Trendi', 'Trend'), Icons.show_chart),
                ('gauge_trend', tx(sheet, 'Mittari ja trendi', 'Gauge and trend'), Icons.query_stats),
                ('ring', tx(sheet, 'Rengas', 'Ring'), Icons.donut_large),
                ('bignum', tx(sheet, 'Iso luku', 'Big number'), Icons.format_size),
              ])
                ListTile(
                  dense: true,
                  leading: Icon(icon),
                  title: Text(label),
                  trailing: resolvedDisplay(tile, isMeterTile(tile)) == value ? const Icon(Icons.check) : null,
                  onTap: () async {
                    Navigator.pop(sheet);
                    await st.upsertTile(dashboard, tile.copy()..display = value);
                  },
                ),
            ],
            if (tile.type == TileType.toggle) ...[
              const Divider(),
              Text(tx(sheet, 'Lisää toinen kortti tälle laitteelle', 'Add another card for this device'),
                  style: Theme.of(sheet).textTheme.titleSmall),
              ListTile(
                dense: true,
                leading: const Icon(Icons.label_outline),
                title: Text(tx(sheet, 'Tilatieto', 'State text')),
                subtitle: Text(tx(sheet, 'Näyttää laitteen tilan tekstinä ja kuvakkeena.', 'Shows the device state as text and an icon.')),
                onTap: () async {
                  Navigator.pop(sheet);
                  await st.upsertTile(dashboard, TileConfig(
                    type: TileType.value,
                    title: '${tile.title} · ${tx(context, 'tila', 'state')}',
                    icon: tile.icon,
                    connectionId: tile.connectionId,
                    read: Map<String, dynamic>.from(tile.read),
                    pollSeconds: tile.pollSeconds,
                    valueMap: tile.valueMap,
                    onValue: tile.onValue,
                    sensor: tile.sensor,
                  ));
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.touch_app_outlined),
                title: Text(tx(sheet, 'Painike (vaihda tilaa)', 'Button (toggle state)')),
                subtitle: Text(tx(sheet, 'Lisää erillinen painike, joka ohjaa tätä laitetta.', 'Adds a separate button that controls this device.')),
                onTap: () async {
                  Navigator.pop(sheet);
                  final control = TileConfig(
                    type: TileType.button,
                    title: '${tile.title} · ${tx(context, 'painike', 'button')}',
                    icon: tile.icon,
                    read: {'kind': 'tile', 'tileId': tile.id, 'op': 'toggle'},
                    commands: [
                      CommandStep(connectionId: autoConnId, spec: {'kind': 'tile', 'tileId': tile.id, 'op': 'toggle'}),
                    ],
                  );
                  await st.upsertTile(dashboard, control);
                },
              ),
              if (isDimmable)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.tune),
                  title: Text(tx(sheet, 'Himmennyksen liukusäädin', 'Brightness slider')),
                  subtitle: Text(tx(sheet, 'Lisää erillisen 0–100 % säätimen.', 'Adds a separate 0–100% control.')),
                  onTap: () async {
                    Navigator.pop(sheet);
                    await st.upsertTile(dashboard, TileConfig(
                      type: TileType.slider,
                      title: '${tile.title} · ${tx(context, 'kirkkaus', 'brightness')}',
                      icon: 'lightbulb',
                      colSpan: 2,
                      connectionId: tile.connectionId,
                      read: {
                        ...tile.read,
                        'attribute': 'brightness',
                        'scale': 100 / 255,
                        'zeroWhenOff': true,
                      },
                      pollSeconds: tile.pollSeconds,
                      unit: '%',
                      decimals: 0,
                      min: 0,
                      max: 100,
                      step: 1,
                      onCommand: tile.onCommand,
                      offCommand: tile.offCommand,
                      commands: [for (final c in tile.commands) CommandStep.fromJson(c.toJson())],
                    ));
                  },
                ),
            ],
            if (isClimate) ...[
              const Divider(),
              Text(tx(sheet, 'Lisää lämpötilakortti', 'Add a temperature card'), style: Theme.of(sheet).textTheme.titleSmall),
              for (final (display, label, icon) in <(String, String, IconData)>[
                ('value', tx(sheet, 'Lämpötila numerona', 'Temperature as a number'), Icons.pin_outlined),
                ('gauge', tx(sheet, 'Lämpötila mittarina', 'Temperature gauge'), Icons.speed),
                ('trend', tx(sheet, 'Lämpötilan trendi', 'Temperature trend'), Icons.show_chart),
              ])
                ListTile(
                  dense: true,
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () async {
                    Navigator.pop(sheet);
                    final entity = tile.read['entityId'];
                    final source = entity is String
                        ? <String, dynamic>{'entityId': entity, 'attribute': 'current_temperature'}
                        : tile.read['hp'] == true
                        ? _heatPumpReading(tile, 'current')
                        : tile.read['temp'] is Map
                        ? Map<String, dynamic>.from(tile.read['temp'] as Map)
                        : tile.read;
                    await st.upsertTile(dashboard, TileConfig(
                      type: TileType.value,
                      title: '${tile.title} · ${tx(context, 'lämpötila', 'temperature')}',
                      icon: 'thermostat',
                      connectionId: tile.connectionId,
                      read: source,
                      pollSeconds: tile.pollSeconds,
                      unit: '°C',
                      decimals: 1,
                      display: display,
                    ));
                  },
                ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.tune),
                title: Text(tx(sheet, 'Asetusarvon liukusäädin', 'Setpoint slider')),
                subtitle: Text(tx(sheet, 'Lisää erillisen säätimen termostaatin tavoitelämpötilalle.', 'Adds a separate control for the thermostat target temperature.')),
                onTap: () async {
                  Navigator.pop(sheet);
                  final entity = tile.read['entityId'];
                  final read = entity is String
                      ? <String, dynamic>{'entityId': entity, 'attribute': 'temperature'}
                      : tile.read['hp'] == true
                      ? _heatPumpReading(tile, 'target')
                      : tile.read['target'] is Map
                      ? Map<String, dynamic>.from(tile.read['target'] as Map)
                      : tile.read;
                  await st.upsertTile(dashboard, TileConfig(
                    type: TileType.slider,
                    title: '${tile.title} · ${tx(context, 'asetusarvo', 'setpoint')}',
                    icon: 'thermostat',
                    colSpan: 2,
                    connectionId: tile.connectionId,
                    read: read,
                    pollSeconds: tile.pollSeconds,
                    unit: '°C',
                    min: tile.min,
                    max: tile.max,
                    step: tile.step,
                    commands: [climateSetCommand(tile, tile.min)],
                  ));
                },
              ),
            ],
            const Divider(),
            if (existingGroup != null)
              ListTile(
                dense: true,
                leading: const Icon(Icons.edit_outlined),
                title: Text(tx(sheet, 'Muokkaa nykyistä ryhmää', 'Edit current group')),
                subtitle: Text(existingGroup.title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(sheet);
                  Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => TileEditor(dashboard: dashboard, initial: existingGroup)),
                  );
                },
              )
            else ...[
              Text(tx(sheet, 'Ryhmitä tämä laatta', 'Group this tile'), style: Theme.of(sheet).textTheme.titleSmall),
              Text(tx(sheet, 'Voit lisätä ryhmään muita saman näkymän laitteita.', 'You can add other devices from this view to the group.')),
              const SizedBox(height: 6),
              for (final (card, label, icon) in <(String, String, IconData)>[
                ('entities', tx(sheet, 'Entiteetit', 'Entities'), Icons.list_alt_outlined),
                ('entity_filter', tx(sheet, 'Entiteettisuodatin', 'Entity filter'), Icons.filter_alt_outlined),
                ('vertical_stack', tx(sheet, 'Pystypino', 'Vertical stack'), Icons.view_agenda_outlined),
                ('horizontal_stack', tx(sheet, 'Vaakapino', 'Horizontal stack'), Icons.view_week_outlined),
                ('grid', tx(sheet, 'Ruudukko', 'Grid'), Icons.grid_view_rounded),
              ])
                ListTile(
                  dense: true,
                  leading: Icon(icon),
                  title: Text(label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    Navigator.pop(sheet);
                    final group = TileConfig(
                      type: TileType.value,
                      title: label,
                      colSpan: 2,
                      read: {'card': card, 'children': <String>[tile.id]},
                    );
                    await st.upsertTile(dashboard, group);
                    if (!context.mounted) return;
                    await Navigator.push<void>(
                      context,
                      MaterialPageRoute(builder: (_) => TileEditor(dashboard: dashboard, initial: group)),
                    );
                  },
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

Future<void> _editTilePlacement(
  BuildContext context,
  TileConfig tile,
  Dashboard dashboard,
) async {
  var width = tile.w2;
  var height = tile.h2;
  final language = AppScope.read(context).lang;
  final widthOptions = <int>{
    1,
    2,
    3,
    4,
    6,
    8,
    fullWidthW2,
    tile.w2,
  }.toList()
    ..sort((a, b) {
      if (a == b) return 0;
      if (a == fullWidthW2) return 1;
      if (b == fullWidthW2) return -1;
      return a.compareTo(b);
    });
  final heightOptions = <int>{
    1,
    2,
    3,
    4,
    6,
    8,
    10,
    maxH2,
    tile.h2,
  }.toList()
    ..sort();

  final selected = await showDialog<(int, int)>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(tx(context, 'Koko ja sijoittelu', 'Size and placement')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tx(context, 'Leveys', 'Width')),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final option in widthOptions)
                    ChoiceChip(
                      key: ValueKey('tile-width-$option'),
                      label: Text(halfLabel(option, language)),
                      selected: width == option,
                      onSelected: (_) => setDialogState(() => width = option),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text(tx(context, 'Korkeus', 'Height')),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final option in heightOptions)
                    ChoiceChip(
                      key: ValueKey('tile-height-$option'),
                      label: Text(halfLabel(option, language)),
                      selected: height == option,
                      onSelected: (_) => setDialogState(() => height = option),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tx(context, 'Peruuta', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('tile-placement-save'),
            onPressed: () => Navigator.pop(dialogContext, (width, height)),
            child: Text(tx(context, 'Tallenna', 'Save')),
          ),
        ],
      ),
    ),
  );
  if (selected == null || !context.mounted) return;
  await AppScope.read(context).upsertTile(
    dashboard,
    tile.copy()
      ..w2 = selected.$1
      ..h2 = selected.$2,
  );
}
