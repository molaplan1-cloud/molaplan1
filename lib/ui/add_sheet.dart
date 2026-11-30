/// One "+ Lisää" for everything (t129u): the FAB, the dashed '+' tile at the end of the grid and the
/// app-bar '+' (desktop) all open this sheet with two clear choices – a device (the wizard with the
/// network scan) or a service tile (price, weather, camera, gauge, ntfy/command).
library;


import 'package:material_ui/material_ui.dart';

import '../devices/registry.dart';
import '../models/models.dart';
import '../log/log_def.dart' show LogKind;
import '../templates/device_templates.dart';
import 'add_device_wizard.dart';
import 'app_scope.dart';
import 'automation_pages.dart';
import 'connections_page.dart';
import 'heating_view.dart';
import 'smart_heating_pages.dart';
import 'template_gallery.dart';
import 'tile_editor.dart';
import 'weather_tile.dart';
import 'energy_flow_tile.dart' show addEnergyFlowTile;
import 'log_pages.dart' show addDashboardLog;

Future<void> showAddSheet(BuildContext context, {Dashboard? dashboard}) async {
  final d = dashboard ?? AppScope.read(context).config.dashboards.first;
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tx(c, 'Mitä lisätään?', 'What do you want to add?'), style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 12),
            _Choice(
              key: const ValueKey('add-choice-device'),
              icon: Icons.devices_other,
              title: tx(c, 'Laite', 'Device'),
              desc: tx(
                c,
                'Shelly, Sonoff, Hue, kamera, lämpöpumppu… Etsii kotiverkosta automaattisesti.',
                'Shelly, Sonoff, Hue, camera, heat pump… Searches your home network automatically.',
              ),
              onTap: () => Navigator.pop(c, 'device'),
            ),
            const SizedBox(height: 10),
            _Choice(
              key: const ValueKey('add-choice-tile'),
              icon: Icons.dashboard_customize_outlined,
              title: tx(c, 'Ruutu', 'Tile'),
              desc: tx(
                c,
                'Sähkön hinta, sää, kamera, mittari, ilmoitus tai komento – ei vaadi uutta laitetta.',
                'Electricity price, weather, camera, gauge, notification or command – no new device needed.',
              ),
              onTap: () => Navigator.pop(c, 'tile'),
            ),
            const SizedBox(height: 10),
            _Choice(
              key: const ValueKey('add-choice-layout-group'),
              icon: Icons.dashboard_customize_outlined,
              title: tx(c, 'Ryhmitä laitteita', 'Group devices'),
              desc: tx(
                c,
                'Luo oma ruudukko, vaakapino tai pystypino ja valitse laitteet sen sisään. Muut näkymän laitteet eivät siirry.',
                'Create a grid, horizontal stack or vertical stack and choose the devices inside it. Other dashboard devices stay where they are.',
              ),
              onTap: () => Navigator.pop(c, 'layout-group'),
            ),
            const SizedBox(height: 10),
            _Choice(
              key: const ValueKey('add-choice-automation'),
              icon: Icons.auto_mode,
              title: tx(c, 'Luo automaatio', 'Create automation'),
              desc: tx(
                c,
                'Kun… jos… tee: valot auringonlaskussa, ilmoitus vuodosta, halvimmat tunnit, skriptit ja tilannekuvat.',
                'When… if… do: lights at sunset, a leak alert, the cheapest hours, scripts and scenes.',
              ),
              onTap: () => Navigator.pop(c, 'automation'),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || pick == null) return;
  if (pick == 'device') {
    await ConnectionsPage.addNew(context, dashboard: d);
  } else if (pick == 'automation') {
    await showAutomationStart(context, dashboard: d);
  } else if (pick == 'layout-group') {
    await showLayoutGroupSheet(context, d);
  } else {
    await showServiceTileSheet(context, d);
  }
}

Future<void> showLayoutGroupSheet(BuildContext context, Dashboard dashboard) async {
  final card = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(tx(c, 'Millaisen ryhmän luot?', 'Choose a group layout'), style: Theme.of(c).textTheme.titleMedium),
          ),
          for (final (id, titleFi, titleEn, descFi, descEn, icon) in [
            ('entities', 'Entiteetit', 'Entities', 'Näytä useita laitteita tiiviinä tilalistana.', 'Show several devices in a compact state list.', Icons.list_alt_outlined),
            ('entity_filter', 'Entiteettisuodatin', 'Entity filter', 'Näytä valitut laitteet vain niiden tilan mukaan.', 'Show selected devices only when their state matches.', Icons.filter_alt_outlined),
            ('grid', 'Ruudukko', 'Grid', 'Laitteet omiin ruutuihin vierekkäin.', 'Devices in their own cells.', Icons.grid_view_outlined),
            ('horizontal_stack', 'Vaakapino', 'Horizontal stack', 'Laitteet vierekkäin yhdellä rivillä.', 'Devices side by side in one row.', Icons.view_week_outlined),
            ('vertical_stack', 'Pystypino', 'Vertical stack', 'Laitteet allekkain samassa sarakkeessa.', 'Devices stacked in one column.', Icons.view_agenda_outlined),
          ])
            ListTile(
              key: ValueKey('add-group-$id'),
              leading: Icon(icon),
              title: Text(tx(c, titleFi, titleEn)),
              subtitle: Text(tx(c, descFi, descEn)),
              onTap: () => Navigator.pop(c, id),
            ),
        ],
      ),
    ),
  );
  if (card == null || !context.mounted) return;
  final title = switch (card) {
    'entities' => tx(context, 'Entiteetit', 'Entities'),
    'entity_filter' => tx(context, 'Entiteettisuodatin', 'Entity filter'),
    'horizontal_stack' => tx(context, 'Vaakapino', 'Horizontal stack'),
    'vertical_stack' => tx(context, 'Pystypino', 'Vertical stack'),
    _ => tx(context, 'Ruudukko', 'Grid'),
  };
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => TileEditor(
        dashboard: dashboard,
        isNew: true,
        initial: TileConfig(
          type: TileType.value,
          title: title,
          read: {'card': card, 'children': <String>[]},
          colSpan: 2,
          rowSpan: card == 'grid' || card == 'entities' ? 2 : 1,
        ),
      ),
    ),
  );
}

class _ServiceTile {
  const _ServiceTile(this.id, this.icon, this.color, this.fi, this.en, this.descFi, this.descEn, {this.group = 'service'});
  final String id;
  final IconData icon;
  final Color color;
  final String fi, en, descFi, descEn;
  final String group;
}

const _serviceTiles = [
  _ServiceTile(
    'entity', Icons.sensors_outlined, Color(0xFF8FA8C7),
    'Entiteetti / sensori', 'Entity / sensor',
    'Näytä laitteen tila, lämpötila, teho tai muu mittaus.',
    'Show a device state, temperature, power or another measurement.',
    group: 'device',
  ),
  _ServiceTile(
    'toggle', Icons.toggle_on_outlined, Color(0xFF65AFA5),
    'Kytkin / valo', 'Switch / light',
    'Ohjaa laitteen virtaa tai valoa.', 'Control a device switch or light.',
    group: 'device',
  ),
  _ServiceTile(
    'button', Icons.touch_app_outlined, Color(0xFF65AFA5),
    'Painike', 'Button',
    'Suorita komento, tilanne tai automaatio.', 'Run a command, scene or automation.',
    group: 'device',
  ),
  _ServiceTile(
    'slider', Icons.tune, Color(0xFF65AFA5),
    'Liukusäädin', 'Slider',
    'Säädä laitteen arvoa, kuten lämpötilaa tai puhallusta.',
    'Adjust a device value such as temperature or fan speed.',
    group: 'device',
  ),
  _ServiceTile(
    'thermostat', Icons.thermostat_outlined, Color(0xFFE0703C),
    'Termostaatti', 'Thermostat',
    'Näytä lämpötila ja säädä lämmityksen asetusarvoa.',
    'Show the temperature and adjust the heating setpoint.',
    group: 'device',
  ),
  _ServiceTile(
    'price',
    Icons.bolt,
    Color(0xFFC2A15A),
    'Sähkön hinta',
    'Electricity price',
    'Pörssihinta nyt ja tunneittain, halvimmat tunnit.',
    'Spot price now and hourly, the cheapest hours.',
  ),
  // R590 (t328u)
  _ServiceTile(
    'energyflow',
    Icons.hub_outlined,
    Color(0xFF2EB8A6),
    'Energiavirta',
    'Energy flow',
    'Verkko, aurinkosähkö, akku, auton lataus ja laitteet: mihin sähkö virtaa nyt.',
    'Grid, solar, battery, EV charging and devices: where the power flows right now.',
  ),
  _ServiceTile(
    'weather',
    Icons.wb_sunny_outlined,
    Color(0xFF7FA8D8),
    'Sää',
    'Weather',
    'Lämpötila, sade ja tuuli kotisi sijainnista.',
    'Temperature, rain and wind at your home.',
  ),
  _ServiceTile(
    'heating',
    Icons.local_fire_department_outlined,
    Color(0xFFE0703C),
    'Älykäs lämmitys',
    'Smart heating',
    'Lämmitys päällä vai pois, miksi, lämpötila ja hinta yhdellä silmäyksellä.',
    'Heating on or off, why, the temperature and the price at a glance.',
  ),
  _ServiceTile(
    'camera',
    Icons.videocam_outlined,
    Color(0xFF8E9AAF),
    'Kamera',
    'Camera',
    'Valvontakamera (ONVIF/RTSP) tai ESP32-CAM.',
    'Security camera (ONVIF/RTSP) or ESP32-CAM.',
  ),
  _ServiceTile(
    'gauge',
    Icons.speed,
    Color(0xFF5E9E7C),
    'Mittari',
    'Gauge',
    'Teho, lämpötila tai muu lukema mittarina ja trendinä.',
    'Power, temperature or another reading as a gauge and trend.',
  ),
  _ServiceTile(
    'ntfy',
    Icons.notifications_active_outlined,
    Color(0xFFBF6F68),
    'Ilmoitus tai komento',
    'Notification or command',
    'ntfy-ilmoitus puhelimeen tai oma HTTP-komento.',
    'ntfy push to a phone or your own HTTP command.',
  ),
  _ServiceTile(
    'ntfy_device',
    Icons.settings_remote_outlined,
    Color(0xFF26A69A),
    'ntfy-komentolaite',
    'ntfy command device',
    'Laite, jota ohjataan ntfy-viesteillä (esim. valvontapaneeli): kytkimet, tila ja PIN.',
    'A device controlled with ntfy messages (e.g. a security panel): switches, state and PIN.',
  ),
  _ServiceTile(
    'activity', Icons.list_alt_outlined, Color(0xFF8FA8C7),
    'Aktiviteetti', 'Activity',
    'Luo tapahtumaloki valitun laitteen tilan muutoksista.',
    'Create an event log for changes to a selected device.',
  ),
  _ServiceTile(
    'history_graph', Icons.show_chart, Color(0xFF5E9E7C),
    'Historiakuvaaja', 'History graph',
    'Luo valitun mittauksen trendikuvaaja ja lisää se näkymään.',
    'Create a trend chart for a selected measurement and add it to the dashboard.',
  ),
  _ServiceTile(
    'heading',
    Icons.title,
    Color(0xFF8FA8C7),
    'Otsikko',
    'Heading',
    'Lisää huoneeseen selkeä otsikko tai ohjeteksti.',
    'Add a clear heading or instruction to the room.',
    group: 'content',
  ),
  _ServiceTile(
    'markdown',
    Icons.notes,
    Color(0xFF8FA8C7),
    'Teksti',
    'Text',
    'Näytä oma teksti ja yksinkertainen Markdown-muotoilu.',
    'Show your own text with simple Markdown formatting.',
    group: 'content',
  ),
  _ServiceTile(
    'image',
    Icons.image_outlined,
    Color(0xFF8FA8C7),
    'Kuva',
    'Picture',
    'Näytä URL-osoitteesta ladattu kuva ja halutessasi avaa linkki kuvaa napauttamalla.',
    'Show an image from a URL, optionally opening a link when tapped.',
    group: 'content',
  ),
  _ServiceTile(
    'iframe',
    Icons.web_outlined,
    Color(0xFF8FA8C7),
    'iFrame',
    'iFrame',
    'Upota verkkosivu tähän näkymään. Mobiili- ja työpöytäsovelluksessa sivu avataan selaimessa.',
    'Embed a web page in this dashboard. On mobile and desktop, open it in a browser.',
    group: 'content',
  ),
  _ServiceTile(
    'calendar',
    Icons.calendar_month_outlined,
    Color(0xFF8FA8C7),
    'Kalenteri',
    'Calendar',
    'Näytä tähän korttiin lisätyt tapahtumat. HA-kalentereita ei vielä tuoda automaattisesti.',
    'Show events added to this card. Home Assistant calendars are not imported yet.',
    group: 'content',
  ),
  _ServiceTile(
    'map',
    Icons.map_outlined,
    Color(0xFF8FA8C7),
    'Kartta',
    'Map',
    'Näytä valitun sijainnin kartta OpenStreetMapista.',
    'Show a map of the selected location from OpenStreetMap.',
    group: 'content',
  ),
  _ServiceTile(
    'date',
    Icons.calendar_today_outlined,
    Color(0xFF8FA8C7),
    'Päiväys',
    'Date',
    'Näytä tämän päivän päivämäärä.',
    'Show today’s date.',
    group: 'content',
  ),
  _ServiceTile(
    'clock',
    Icons.schedule,
    Color(0xFF8FA8C7),
    'Kello',
    'Clock',
    'Näytä kellonaika huoneen näytöllä.',
    'Show the current time on the room dashboard.',
    group: 'content',
  ),
  _ServiceTile(
    'task_list',
    Icons.checklist_outlined,
    Color(0xFF8FA8C7),
    'Tehtävälista',
    'Task list',
    'Lisää muokattava lista, jonka tehtäviä voi merkitä valmiiksi.',
    'Add an editable list with tasks you can mark complete.',
    group: 'content',
  ),
  _ServiceTile(
    'entities', Icons.list_alt_outlined, Color(0xFF8FA8C7),
    'Entiteetit', 'Entities',
    'Näytä valitut laitteet ja niiden tilat tiiviinä listana.', 'Show selected devices and their states in a compact list.',
    group: 'layout',
  ),
  _ServiceTile(
    'entity_filter', Icons.filter_alt_outlined, Color(0xFF8FA8C7),
    'Entiteettisuodatin', 'Entity filter',
    'Näytä vain valitut laitteet, joiden tila on päällä tai pois.', 'Show only selected devices whose state is on or off.',
    group: 'layout',
  ),
  _ServiceTile(
    'horizontal_stack', Icons.view_week_outlined, Color(0xFF8FA8C7),
    'Vaakapino', 'Horizontal stack',
    'Ryhmitä valitsemasi kortit samaan riviin.', 'Group selected cards in one row.',
    group: 'layout',
  ),
  _ServiceTile(
    'vertical_stack', Icons.view_agenda_outlined, Color(0xFF8FA8C7),
    'Pystypino', 'Vertical stack',
    'Ryhmitä valitsemasi kortit samaan sarakkeeseen.', 'Group selected cards in one column.',
    group: 'layout',
  ),
  _ServiceTile(
    'grid', Icons.grid_view_outlined, Color(0xFF8FA8C7),
    'Ruudukko', 'Grid',
    'Ryhmitä valitsemasi kortit omaan ruudukkoon.', 'Group selected cards in a grid.',
    group: 'layout',
  ),
  _ServiceTile(
    'conditional', Icons.filter_alt_outlined, Color(0xFF8FA8C7),
    'Ehdollinen', 'Conditional',
    'Näytä valitut kortit vain, kun laitteen tila täsmää.', 'Show selected cards only when a device state matches.',
    group: 'layout',
  ),
];

Future<void> showServiceTileSheet(BuildContext context, Dashboard d) async {
  final id = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tx(c, 'Lisää kortti näkymään', 'Add a card to the dashboard'), style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 12),
            for (final group in ['device', 'service', 'content', 'layout']) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
                child: Text(
                  tx(context, switch (group) {
                    'device' => 'Laitteet ja ohjaus',
                    'content' => 'Teksti ja perustiedot',
                    'layout' => 'Korttien ryhmittely',
                    _ => 'Palvelut ja erikoiskortit',
                  }, switch (group) {
                    'device' => 'Devices and controls',
                    'content' => 'Text and basic information',
                    'layout' => 'Group cards',
                    _ => 'Services and special cards',
                  }),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              LayoutBuilder(
                builder: (c, box) {
                  final cols = box.maxWidth >= 560 ? 3 : 2;
                  final w = (box.maxWidth - 10 * (cols - 1)) / cols;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final s in _serviceTiles.where((s) => s.group == group))
                        SizedBox(
                          width: w,
                          child: _Preview(key: ValueKey('add-tile-${s.id}'), s: s, onTap: () => Navigator.pop(c, s.id)),
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || id == null) return;
  Future<void> template(String tid) async {
    final t = deviceTemplates.where((t) => t.id == tid).firstOrNull;
    if (t == null) return;
    await openTemplateSetup(context, t, dashboard: d);
  }

  switch (id) {
    case 'entity':
    case 'toggle':
    case 'button':
    case 'slider':
    case 'thermostat':
      final type = switch (id) {
        'toggle' => TileType.toggle,
        'button' => TileType.button,
        'slider' => TileType.slider,
        'thermostat' => TileType.thermostat,
        _ => TileType.value,
      };
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => TileEditor(
            dashboard: d,
            isNew: true,
            initial: TileConfig(
              type: type,
              title: tx(context, switch (id) {
                'entity' => 'Entiteetti / sensori',
                'toggle' => 'Kytkin / valo',
                'button' => 'Painike',
                'thermostat' => 'Termostaatti',
                _ => 'Liukusäädin',
              }, switch (id) {
                'entity' => 'Entity / sensor',
                'toggle' => 'Switch / light',
                'button' => 'Button',
                'thermostat' => 'Thermostat',
                _ => 'Slider',
              }),
              colSpan: id == 'slider' || id == 'thermostat' ? 2 : 1,
              rowSpan: id == 'thermostat' ? 2 : 1,
            ),
          ),
        ),
      );
    case 'heading':
    case 'markdown':
    case 'image':
    case 'iframe':
    case 'calendar':
    case 'map':
    case 'date':
    case 'clock':
    case 'task_list':
    case 'horizontal_stack':
    case 'vertical_stack':
    case 'grid':
    case 'entities':
    case 'entity_filter':
    case 'conditional':
      final labels = {
        'heading': tx(context, 'Otsikko', 'Heading'),
        'markdown': tx(context, 'Teksti', 'Text'),
        'image': tx(context, 'Kuva', 'Picture'),
        'iframe': 'iFrame',
        'calendar': tx(context, 'Kalenteri', 'Calendar'),
        'map': tx(context, 'Kartta', 'Map'),
        'date': tx(context, 'Päiväys', 'Date'),
        'clock': tx(context, 'Kello', 'Clock'),
        'task_list': tx(context, 'Tehtävälista', 'Task list'),
        'horizontal_stack': tx(context, 'Vaakapino', 'Horizontal stack'),
        'vertical_stack': tx(context, 'Pystypino', 'Vertical stack'),
        'grid': tx(context, 'Ruudukko', 'Grid'),
        'entities': tx(context, 'Entiteetit', 'Entities'),
        'entity_filter': tx(context, 'Entiteettisuodatin', 'Entity filter'),
        'conditional': tx(context, 'Ehdollinen', 'Conditional'),
      };
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => TileEditor(
            dashboard: d,
            isNew: true,
            initial: TileConfig(
              type: TileType.value,
              title: labels[id]!,
              read: {
                'card': id,
                if (id == 'image') 'imageUrl': '',
                if (id == 'iframe') 'url': '',
                if (id == 'map') ...{'latitude': '', 'longitude': ''},
                if (id == 'calendar') 'events': <Map<String, dynamic>>[],
                if (id == 'task_list') 'tasks': <Map<String, dynamic>>[],
                if (id.endsWith('_stack') || id == 'grid' || id == 'entities' || id == 'entity_filter' || id == 'conditional') 'children': <String>[],
                if (id == 'entity_filter') 'stateFilter': 'all',
              },
              colSpan: id == 'markdown' || id == 'image' || id == 'iframe' || id == 'map' || id == 'calendar' || id == 'heading' || id == 'task_list' || id.endsWith('_stack') || id == 'grid' || id == 'entities' || id == 'entity_filter' || id == 'conditional' ? 2 : 1,
              rowSpan: id == 'markdown' || id == 'image' || id == 'iframe' || id == 'map' || id == 'calendar' || id == 'task_list' || id.endsWith('_stack') || id == 'grid' || id == 'entities' || id == 'entity_filter' || id == 'conditional' ? 2 : 1,
            ),
          ),
        ),
      );
    case 'price':
      await template('electricity_price');
    case 'weather':
      await addWeatherTile(context, d);
    case 'heating':
      final st = AppScope.read(context);
      if (st.smartHeating == null) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const SmartHeatingPage()));
      } else {
        await addHeatingTile(st, d: d);
      }
    case 'energyflow':
      await addEnergyFlowTile(context, d);
    case 'camera':
      final p = providerById('camera_onvif');
      if (p != null) {
        await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => AddDeviceWizard(provider: p, dashboard: d),
          ),
        );
      }
    case 'gauge':
      final st = AppScope.read(context);
      final conn = st.config.connections.where((c) => c.type != 'price').firstOrNull;
      if (conn == null) {
        // Nothing to measure yet: a device first.
        await ConnectionsPage.addNew(context, dashboard: d);
        return;
      }
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => TileEditor(
            dashboard: d,
            isNew: true,
            initial: TileConfig(
              type: TileType.value,
              title: tx(context, 'Mittari', 'Gauge'),
              icon: 'speed',
              connectionId: conn.id,
              unit: 'W',
              display: 'gauge_trend',
            ),
          ),
        ),
      );
    case 'ntfy':
      await template('ntfy');
    case 'ntfy_device':
      await template('ntfy_device');
    case 'activity':
      await addDashboardLog(context, d, kind: LogKind.events);
    case 'history_graph':
      await addDashboardLog(context, d, kind: LogKind.trend);
  }
}

class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.icon, required this.title, required this.desc, required this.onTap});
  final IconData icon;
  final String title, desc;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: cs.primaryContainer,
                child: Icon(icon, size: 28, color: cs.onPrimaryContainer),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(desc, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small mock of the tile with its icon and a hint of what it shows.
class _Preview extends StatelessWidget {
  const _Preview({super.key, required this.s, required this.onTap});
  final _ServiceTile s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fi = AppScope.of(context).lang == 'fi';
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 44,
                child: CustomPaint(painter: _PreviewPainter(s.id, s.color, cs), child: const SizedBox.expand()),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(s.icon, size: 18, color: s.color),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      tx(context, s.fi, s.en),
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                fi ? s.descFi : tx(context, s.descFi, s.descEn),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.id, this.color, this.cs);
  final String id;
  final Color color;
  final ColorScheme cs;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color.withValues(alpha: 0.85);
    switch (id) {
      case 'price':
        const v = [0.3, 0.25, 0.4, 0.7, 0.9, 0.6, 0.45, 0.35, 0.5, 0.8, 0.65, 0.4];
        final w = size.width / v.length;
        for (var i = 0; i < v.length; i++) {
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              Rect.fromLTWH(i * w + 1, size.height * (1 - v[i]), w - 2, size.height * v[i]),
              topLeft: const Radius.circular(2),
              topRight: const Radius.circular(2),
            ),
            p,
          );
        }
      case 'gauge':
        final r = Rect.fromCircle(center: Offset(size.width / 2, size.height), radius: size.height * 0.9);
        final bg = Paint()
          ..color = cs.onSurfaceVariant.withValues(alpha: 0.2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(r, 3.3, 2.8, false, bg);
        canvas.drawArc(r, 3.3, 1.8, false, bg..color = color);
      case 'energyflow':
        final r = size.height * 0.2;
        final pts = [
          Offset(size.width * 0.18, size.height * 0.5),
          Offset(size.width * 0.5, size.height * 0.22),
          Offset(size.width * 0.82, size.height * 0.5),
          Offset(size.width * 0.5, size.height * 0.78),
        ];
        final line = Paint()
          ..color = color.withValues(alpha: 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        canvas.drawLine(pts[0], pts[2], line);
        canvas.drawLine(pts[1], pts[3], line);
        for (final pt in pts) {
          canvas.drawCircle(pt, r, Paint()..color = cs.surface);
          canvas.drawCircle(pt, r, line);
        }
        canvas.drawCircle(Offset(size.width * 0.34, size.height * 0.5), 3, p);
      case 'weather':
        final path = Path()..moveTo(0, size.height * 0.7);
        for (var x = 0.0; x <= size.width; x += 4) {
          path.lineTo(x, size.height * (0.55 - 0.25 * (x / size.width - 0.5) * (x / size.width - 0.5) * 4 + 0.1));
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        canvas.drawCircle(Offset(size.width * 0.82, size.height * 0.3), 8, p);
      default:
        canvas.drawRRect(
          RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8)),
          Paint()..color = color.withValues(alpha: 0.18),
        );
    }
  }

  @override
  bool shouldRepaint(_PreviewPainter o) => o.id != id;
}

/// Dashed '+' placeholder at the end of the grid.
class AddPlaceholderTile extends StatelessWidget {
  const AddPlaceholderTile({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: tx(context, 'Lisää', 'Add'),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: CustomPaint(
          painter: _Dashed(cs.onSurfaceVariant.withValues(alpha: 0.45)),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add, size: 30, color: cs.onSurfaceVariant),
                const SizedBox(height: 2),
                Text(tx(context, 'Lisää', 'Add'), style: TextStyle(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Dashed extends CustomPainter {
  _Dashed(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(1), const Radius.circular(20)));
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 12) {
        canvas.drawPath(m.extractPath(d, d + 6), p);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashed o) => o.color != color;
}
