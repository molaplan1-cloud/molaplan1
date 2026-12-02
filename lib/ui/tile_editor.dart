import 'price_trend.dart' show priceWindowChoices;
import '../core/capabilities.dart';
import 'tile_visuals.dart';
import 'measure_view.dart';
import 'measure_colors.dart';
import 'tile_grid.dart';
import '../l10n/l10n.dart';
import '../state/measure_history.dart';

import 'package:material_ui/material_ui.dart' hide Threshold;

import '../drivers/registry.dart';
import '../state/auto_driver.dart' show autoConnId;
import '../models/models.dart';
import '../models/color_ranges.dart';
import 'color_ranges_editor.dart';
import 'energy_flow_tile.dart' show EnergyFlowEditor;
import '../energy/energy_flow.dart';
import 'app_scope.dart';
import 'browser_hidden_row.dart';
import 'automation_pages.dart' show pickTiles;
import 'error_box.dart';
import 'connections_page.dart';
import 'add_sheet.dart' show showServiceTileSheet;
import 'icons.dart';
import 'spec_form.dart';

String tileTypeLabel(BuildContext context, TileType t) => switch (t) {
  TileType.value => tx(context, 'Tila / arvo', 'Value'),
  TileType.toggle => tx(context, 'Kytkin', 'Toggle'),
  TileType.button => tx(context, 'Painike / pikakomento', 'Button / shortcut'),
  TileType.slider => tx(
    context,
    'Liukusäädin / asetusarvo',
    'Slider / setpoint',
  ),
  TileType.camera => tx(context, 'Kamera', 'Camera'),
  TileType.thermostat => tx(context, 'Termostaatti', 'Thermostat'),
};

String tileTypeHelp(BuildContext context, TileType t) => switch (t) {
  TileType.value => tx(
    context,
    'Näyttää lukeman, esim. lämpötilan tai tehon.',
    'Shows a reading, e.g. temperature.',
  ),
  TileType.toggle => tx(
    context,
    'Päälle/pois, esim. valo tai hälytys.',
    'On/off, e.g. a light or alarm.',
  ),
  TileType.button => tx(
    context,
    'Yksi painallus tekee yhden tai monta asiaa.',
    'One tap does one or many things.',
  ),
  TileType.slider => tx(
    context,
    'Säädä arvoa, esim. lämpötilaa tai puhallinta.',
    'Adjust a value, e.g. temperature.',
  ),
  TileType.camera => tx(
    context,
    'Näyttää kameran kuvan.',
    'Shows a camera image.',
  ),
  TileType.thermostat => tx(
    context,
    'Pitää lämpötilan halutussa arvossa.',
    'Keeps the temperature at the set value.',
  ),
};

IconData tileTypeIcon(TileType t) => switch (t) {
  TileType.value => Icons.sensors,
  TileType.toggle => Icons.toggle_on_outlined,
  TileType.button => Icons.touch_app_outlined,
  TileType.slider => Icons.tune,
  TileType.camera => Icons.videocam_outlined,
  TileType.thermostat => Icons.thermostat,
};

class TileEditor extends StatefulWidget {
  const TileEditor({
    super.key,
    required this.dashboard,
    required this.initial,
    this.isNew = false,
    this.returnSavedResult = false,
  });
  final Dashboard dashboard;
  final TileConfig initial;
  final bool isNew;
  final bool returnSavedResult;

  @override
  State<TileEditor> createState() => _TileEditorState();
}

class _TileEditorState extends State<TileEditor> {
  late TileConfig t = widget.initial;

  bool _isIrSummary(BuildContext context) {
    final c = AppScope.read(context).config.connections
        .where((c) => c.id == t.connectionId)
        .firstOrNull;
    return c?.type == 'ir' &&
        '${t.read['field'] ?? 'summary'}' == 'summary' &&
        t.type == TileType.value;
  }

  String? _roomSensorName(BuildContext context) {
    final id = t.read['roomTile'];
    if (id == null) return null;
    for (final d in AppScope.read(context).config.dashboards) {
      for (final x in d.tiles) {
        if (x.id == id) return x.title;
      }
    }
    return null;
  }

  late final _title = TextEditingController(text: t.title);
  String? _browserShow;
  late final _unit = TextEditingController(text: t.unit);
  late final _valueMap = TextEditingController(text: t.valueMap);
  late final _onValue = TextEditingController(text: t.onValue);
  late final _cardContent = TextEditingController(text: '${t.read['content'] ?? ''}');
  late final _imageUrl = TextEditingController(text: '${t.read['imageUrl'] ?? ''}');
  late final _imageLink = TextEditingController(text: '${t.read['linkUrl'] ?? ''}');
  late final _imageAlt = TextEditingController(text: '${t.read['alt'] ?? ''}');
  late final _webUrl = TextEditingController(text: '${t.read['url'] ?? ''}');
  late final _mapLatitude = TextEditingController(text: '${t.read['latitude'] ?? ''}');
  late final _mapLongitude = TextEditingController(text: '${t.read['longitude'] ?? ''}');
  late final _calendarEvents = TextEditingController(
    text: (t.read['events'] as List? ?? const []).whereType<Map>().map((event) =>
      '${event['date'] ?? ''} | ${event['title'] ?? ''}'
    ).join('\n'),
  );
  late final _conditionValue = TextEditingController(text: '${t.read['conditionValue'] ?? ''}');
  late final List<Map<String, dynamic>> _tasks = [
    for (final item in (t.read['tasks'] as List? ?? const []))
      if (item is Map)
        <String, dynamic>{
          'id': '${item['id'] ?? 'task-${DateTime.now().microsecondsSinceEpoch}'}',
          'text': '${item['text'] ?? ''}',
          'done': item['done'] == true,
        },
  ];
  int _readKey = 0;

  /// t164u: Edistyneet › "Raaka yhdistelmä" – any tile type on any connection, with a warning.
  late bool _raw = t.read['raw'] == true;

  /// t318u: colour-range editor validity (saving is blocked while a limit is invalid) and a
  /// generation bumped when the thresholds are replaced from outside (presets, colour mode).
  bool _rangesValid = true;
  int _rangesGen = 0;
  String? _testResult;
  Object? _testError;

  String? get _contentCard => t.read['card'] is String ? t.read['card'] as String : null;
  late final List<String> _cardChildren = layoutGroupChildren(t);
  late String? _conditionTile = t.read['conditionTile'] as String?;
  late String _conditionOp = t.read['conditionOp'] is String ? t.read['conditionOp'] as String : 'on';
  late bool _clockDate = t.read['showDate'] != false;
  late bool _clockSeconds = t.read['seconds'] == true;
  late bool _clockGreeting = t.read['greeting'] == true;
  late String _entityStateFilter = t.read['stateFilter'] is String ? t.read['stateFilter'] as String : 'all';
  bool get _hasRead => t.type != TileType.button && _contentCard == null;

  Set<String> _tilesHiddenInsideConditionalGroups() => {
    for (final group in AppScope.read(context).config.dashboards.expand((d) => d.tiles))
      if (group.id != t.id && isConditionalCard(group)) ...layoutGroupChildren(group),
  };

  bool _canUseAsConditionSource(TileConfig tile) =>
      tile.id != t.id &&
      !_cardChildren.contains(tile.id) &&
      !_tilesHiddenInsideConditionalGroups().contains(tile.id) &&
      tileHasRuntimeState(tile);

  Future<void> _addDeviceToLayoutGroup() async {
    final before = widget.dashboard.tiles.map((x) => x.id).toSet();
    final added = await ConnectionsPage.addNew(context, dashboard: widget.dashboard);
    if (!mounted) return;
    if (added != true) return;
    final occupied = <String>{
      for (final group in AppScope.read(context).config.dashboards
          .where((d) => d.placeId == widget.dashboard.placeId)
          .expand((d) => d.tiles))
        if (group.id != t.id && isLayoutGroupCard(group)) ...layoutGroupChildren(group),
    };
    final newTiles = widget.dashboard.tiles.where((x) =>
      !before.contains(x.id) && !isLayoutGroupCard(x) && !occupied.contains(x.id)
    ).toList();
    if (newTiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(context, 'Uusia laiteruutuja ei löytynyt tästä huoneesta.', 'No new device tiles were found in this room.'))),
      );
      return;
    }
    setState(() => _cardChildren.addAll(newTiles.map((x) => x.id)));
    await _persistGroupChildren();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tx(context, '${newTiles.length} laiteruutua lisätty ryhmään.', '${newTiles.length} device tiles added to the group.'))),
    );
  }

  Future<void> _addCardToLayoutGroup() async {
    final newIds = await showServiceTileSheet(context, widget.dashboard, insideGroup: true);
    if (!mounted || newIds.isEmpty) return;
    setState(() => _cardChildren.addAll(newIds.where((id) => !_cardChildren.contains(id))));
    await _persistGroupChildren();
  }

  Future<void> _persistGroupChildren() async {
    final current = widget.dashboard.tiles.where((tile) => tile.id == t.id).firstOrNull;
    if (current == null || !isLayoutGroupCard(current)) return;
    final count = _cardChildren.length;
    final updated = current.copy()
      ..read = {...current.read, 'children': List<String>.of(_cardChildren)}
      ..rowSpan = switch (_contentCard) {
        'vertical_stack' || 'conditional' || 'entities' || 'entity_filter' => count.clamp(1, 6).toInt(),
        'grid' => ((count + 1) ~/ 2).clamp(1, 6).toInt(),
        'horizontal_stack' => 1,
        _ => current.rowSpan,
      };
    await AppScope.read(context).upsertTile(widget.dashboard, updated);
  }

  Future<void> _addSubgroupToLayoutGroup() async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(tx(sheet, 'Lisää ryhmä tähän korttiin', 'Add a group inside this card'))),
            for (final (id, fi, en, icon) in <(String, String, String, IconData)>[
              ('grid', 'Ruudukko', 'Grid', Icons.grid_view_rounded),
              ('vertical_stack', 'Pystypino', 'Vertical stack', Icons.view_agenda_outlined),
              ('horizontal_stack', 'Vaakapino', 'Horizontal stack', Icons.view_week_outlined),
              ('entities', 'Entiteettilista', 'Entity list', Icons.list_alt_outlined),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(tx(sheet, fi, en)),
                subtitle: Text(tx(sheet, 'Valitse laitteet tähän ryhmään seuraavaksi.', 'Choose devices for this group next.')),
                onTap: () => Navigator.pop(sheet, id),
              ),
          ],
        ),
      ),
    );
    if (kind == null || !mounted) return;
    final title = switch (kind) {
      'vertical_stack' => tx(context, 'Pystypino', 'Vertical stack'),
      'horizontal_stack' => tx(context, 'Vaakapino', 'Horizontal stack'),
      'entities' => tx(context, 'Entiteettilista', 'Entity list'),
      _ => tx(context, 'Ruudukko', 'Grid'),
    };
    final group = TileConfig(
      type: TileType.value,
      title: title,
      colSpan: 2,
      rowSpan: 1,
      read: {'card': kind, 'children': <String>[]},
    );
    final st = AppScope.read(context);
    final beforeTileIds = widget.dashboard.tiles.map((tile) => tile.id).toSet();
    await st.upsertTile(widget.dashboard, group);
    if (!mounted) return;
    // Open the new group immediately so it is clear where to add the cards. Leaving an empty
    // group attached to the parent was confusing and made the nested layout appear broken.
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => TileEditor(
          dashboard: widget.dashboard,
          initial: group.copy(),
          returnSavedResult: true,
        ),
      ),
    );
    if (!mounted) return;
    final savedGroup = widget.dashboard.tiles.where((tile) => tile.id == group.id).firstOrNull;
    if (saved != true || savedGroup == null || layoutGroupChildren(savedGroup).isEmpty) {
      final addedIds = widget.dashboard.tiles
          .where((tile) => !beforeTileIds.contains(tile.id) && tile.id != group.id)
          .map((tile) => tile.id)
          .toList();
      for (final id in addedIds) {
        await st.deleteTile(widget.dashboard, id);
      }
      await st.deleteTile(widget.dashboard, group.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(context, 'Ryhmän muutokset hylättiin.', 'Group changes were discarded.'))),
      );
      return;
    }
    setState(() => _cardChildren.add(group.id));
    // Commit the new subgroup link now. Otherwise backing out of the parent editor after
    // creating the child would leave a perfectly valid subgroup orphaned in the room.
    await _persistGroupChildren();
  }

  Future<void> _editSubgroup(TileConfig group) async {
    final original = group.copy();
    final beforeTileIds = widget.dashboard.tiles.map((tile) => tile.id).toSet();
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => TileEditor(
          dashboard: widget.dashboard,
          initial: group.copy(),
          returnSavedResult: true,
        ),
      ),
    );
    if (!mounted) return;
    if (saved != true) {
      final st = AppScope.read(context);
      final addedIds = widget.dashboard.tiles
          .where((tile) => !beforeTileIds.contains(tile.id))
          .map((tile) => tile.id)
          .toList();
      for (final id in addedIds) {
        await st.deleteTile(widget.dashboard, id);
      }
      await st.upsertTile(widget.dashboard, original);
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    bool isWebUrl(String value) {
      final uri = Uri.tryParse(value.trim());
      return uri != null &&
          uri.hasScheme &&
          const {'http', 'https'}.contains(uri.scheme.toLowerCase()) &&
          uri.host.isNotEmpty;
    }

    if (_contentCard == 'image' &&
        ((_imageUrl.text.trim().isNotEmpty && !isWebUrl(_imageUrl.text)) ||
            (_imageLink.text.trim().isNotEmpty && !isWebUrl(_imageLink.text)))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(context, 'Tarkista kuvan ja linkin verkko-osoitteet.', 'Check the image and link web addresses.'))),
      );
      return;
    }
    if (_contentCard == 'iframe' && !isWebUrl(_webUrl.text)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(context, 'Anna iFrame-kortille kelvollinen http- tai https-osoite.', 'Enter a valid http or https address for the iFrame card.'))),
      );
      return;
    }
    if (_contentCard == 'map') {
      final lat = double.tryParse(_mapLatitude.text.trim().replaceAll(',', '.'));
      final lon = double.tryParse(_mapLongitude.text.trim().replaceAll(',', '.'));
      if (lat == null || lon == null || lat < -90 || lat > 90 || lon < -180 || lon > 180) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(context, 'Anna kelvollinen leveys- ja pituusaste (leveys −90…90, pituus −180…180).', 'Enter valid latitude and longitude (latitude −90…90, longitude −180…180).'))),
        );
        return;
      }
    }
    if (_contentCard == 'calendar' && _calendarEvents.text.trim().isNotEmpty) {
      final invalid = _calendarEvents.text.split('\n').any((line) {
        if (line.trim().isEmpty) return false;
        final parts = line.split('|');
        return parts.length < 2 || DateTime.tryParse(parts.first.trim()) == null || parts.last.trim().isEmpty;
      });
      if (invalid) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx(context, 'Kirjoita jokainen tapahtuma muodossa VVVV-KK-PP | tapahtuman nimi.', 'Enter each event as YYYY-MM-DD | event name.'))),
        );
        return;
      }
    }
    if (isLayoutGroupCard(t) && _cardChildren.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(context, 'Valitse tähän korttiin vähintään yksi laite tai ruutu.', 'Choose at least one device or tile for this card.'))),
      );
      return;
    }
    final conditionSourceExists = widget.dashboard.tiles.any((x) =>
      x.id == _conditionTile && _canUseAsConditionSource(x)
    );
    if (isConditionalCard(t) &&
        (!conditionSourceExists || (_conditionOp == 'equals' && _conditionValue.text.trim().isEmpty))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx(context, 'Valitse ehdon laite ja tila.', 'Choose a device and state for the condition.'))),
      );
      return;
    }
    if (!_rangesValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tx(
              context,
              'Korjaa värialueiden rajat ennen tallennusta.',
              'Fix the colour range limits before saving.',
            ),
          ),
        ),
      );
      return;
    }
    // t318u (R521): ranges sorted and duplicate limits removed on save.
    t.thresholds = ColorRanges.fromThresholds(t.thresholds)
        .normalized()
        .toThresholds();
    t.title = _title.text.trim().isEmpty
        ? (_contentCard == null ? tileTypeLabel(context, t.type) : switch (_contentCard) {
            'heading' => tx(context, 'Otsikko', 'Heading'),
            'markdown' => tx(context, 'Teksti', 'Text'),
            'image' => tx(context, 'Kuva', 'Picture'),
            'iframe' => 'iFrame',
            'calendar' => tx(context, 'Kalenteri', 'Calendar'),
            'map' => tx(context, 'Kartta', 'Map'),
            'date' => tx(context, 'Päiväys', 'Date'),
            'clock' => tx(context, 'Kello', 'Clock'),
            'bigclock' => tx(context, 'Iso kello', 'Big clock'),
            'status_row' => tx(context, 'Tilarivi', 'Status row'),
            'quick_buttons' => tx(context, 'Pikapainikkeet', 'Quick buttons'),
            'task_list' => tx(context, 'Tehtävälista', 'Task list'),
            'horizontal_stack' => tx(context, 'Vaakapino', 'Horizontal stack'),
            'vertical_stack' => tx(context, 'Pystypino', 'Vertical stack'),
            'grid' => tx(context, 'Ruudukko', 'Grid'),
            'entities' => tx(context, 'Entiteetit', 'Entities'),
            'entity_filter' => tx(context, 'Entiteettisuodatin', 'Entity filter'),
            'conditional' => tx(context, 'Ehdollinen', 'Conditional'),
            _ => tx(context, 'Ruutu', 'Tile'),
          })
        : _title.text.trim();
    t.unit = _unit.text.trim();
    t.valueMap = _valueMap.text.trim();
    t.onValue = _onValue.text.trim();
    if (_contentCard != null) {
      t.connectionId = null;
      t.read = {
        'card': _contentCard,
        if (_contentCard == 'markdown') 'content': _cardContent.text,
        if (_contentCard == 'task_list')
          'tasks': [
            for (final task in _tasks)
              if ('${task['text'] ?? ''}'.trim().isNotEmpty)
                <String, dynamic>{...task, 'text': '${task['text']}'.trim()},
          ],
        if (_contentCard == 'image') ...{
          'imageUrl': _imageUrl.text.trim(),
          if (_imageLink.text.trim().isNotEmpty) 'linkUrl': _imageLink.text.trim(),
          if (_imageAlt.text.trim().isNotEmpty) 'alt': _imageAlt.text.trim(),
        },
        if (_contentCard == 'iframe') 'url': _webUrl.text.trim(),
        if (_contentCard == 'map') ...{
          'latitude': double.parse(_mapLatitude.text.trim().replaceAll(',', '.')),
          'longitude': double.parse(_mapLongitude.text.trim().replaceAll(',', '.')),
        },
        if (_contentCard == 'calendar') 'events': [
          for (final line in _calendarEvents.text.split('\n'))
            if (line.trim().isNotEmpty)
              <String, dynamic>{
                'date': line.split('|').first.trim(),
                'title': line.split('|').skip(1).join('|').trim(),
              },
        ],
        if (isLayoutGroupCard(t)) 'children': _cardChildren,
        if (_contentCard == 'entity_filter') 'stateFilter': _entityStateFilter,
        if (t.read['bare'] == true) 'bare': true,
        if (_contentCard == 'bigclock') ...{
          'showDate': _clockDate,
          'seconds': _clockSeconds,
          'greeting': _clockGreeting,
        },
        if (isConditionalCard(t)) ...{
          'conditionTile': _conditionTile,
          'conditionOp': _conditionOp,
          if (_conditionOp == 'equals') 'conditionValue': _conditionValue.text.trim(),
        },
      };
      if (isLayoutGroupCard(t)) {
        final count = _cardChildren.length;
        switch (_contentCard) {
          case 'vertical_stack':
          case 'conditional':
            t.rowSpan = count.clamp(1, 6).toInt();
          case 'grid':
            t.rowSpan = ((count + 1) ~/ 2).clamp(1, 6).toInt();
          case 'entities':
            // Dense state rows still need room for each child's icon, label and current value.
            t.rowSpan = count.clamp(1, 6).toInt();
          case 'entity_filter':
            t.rowSpan = count.clamp(1, 6).toInt();
          case 'horizontal_stack':
          case 'quick_buttons':
            t.rowSpan = 1;
          case 'status_row':
            t.rowSpan = 2;
        }
      }
    } else if (!_hasRead) {
      t.connectionId = null;
      // t173u: a button keeps what it runs (script / scene / controlled tile).
      final k = t.read['kind'];
      t.read = k == 'script' || k == 'scene' || k == 'tile' ? t.read : {};
    } else if (_raw) {
      t.read['raw'] = true;
    } else {
      t.read.remove('raw');
    }
    final st = AppScope.read(context);
    await st.upsertTile(widget.dashboard, t);
    if (_browserShow != null) {
      await st.setTileBrowserVisibility(t.id, _browserShow!);
    }
    if (mounted) Navigator.pop(context, widget.returnSavedResult ? true : null);
  }

  Future<void> _testRead() async {
    final d = AppScope.read(context).driverFor(t.connectionId);
    if (d == null) return;
    setState(() {
      _testResult = '…';
      _testError = null;
    });
    try {
      final v = await d.read(t.read);
      setState(
        () => _testResult = v is List<int>
            ? 'OK (${v.length} B)'
            : '${tx(context, 'Luettu arvo', 'Value read')}: $v',
      );
    } catch (e) {
      setState(() {
        _testResult = null;
        _testError = e;
      });
    }
  }

  List<ConnectionConfig> _conns({required bool camera}) {
    final st = AppScope.of(context);
    return st.config.connections
        .where((c) => (c.type == 'camera') == camera)
        // t164u: only connections that can carry this tile type (e.g. no price for a switch).
        .where(
          (c) =>
              _raw ||
              camera ||
              connectionCapabilities(c).allows(t.type) ||
              c.id == t.connectionId,
        )
        .toList();
  }

  /// t173u: connections a button's own command can use – anything that can be controlled
  /// (switches, sliders, actions), not only the ones that 'allow' a button tile.
  List<ConnectionConfig> _cmdConns() {
    final st = AppScope.of(context);
    return st.config.connections.where((c) {
      if (c.type == 'camera') return false;
      if (_raw) return true;
      final k = connectionCapabilities(c);
      return k.allows(TileType.button) ||
          k.allows(TileType.toggle) ||
          k.allows(TileType.slider);
    }).toList();
  }

  /// t173u: what a button does – 'script' | 'scene' | 'control' (another tile) | 'custom'.
  late String _buttonMode = switch (t.read['kind']) {
    'script' => 'script',
    'scene' => 'scene',
    'tile' => 'control',
    _ => t.commands.isNotEmpty ? 'custom' : 'script',
  };

  void _setRun(String kind, String id, String title) {
    final c = CommandStep(
      connectionId: autoConnId,
      spec: {'kind': kind, '${kind}Id': id},
    );
    t
      ..connectionId = null
      ..read = {'kind': kind, '${kind}Id': id}
      ..commands = [c];
    if (_title.text.trim().isEmpty) _title.text = title;
  }

  void _setControl(String tileId, String op) {
    t
      ..connectionId = null
      ..read = {'kind': 'tile', 'tileId': tileId, 'op': op}
      ..commands = [
        CommandStep(
          connectionId: autoConnId,
          spec: {'kind': 'tile', 'tileId': tileId, 'op': op},
        ),
      ];
  }

  List<Widget> _buttonAction(BuildContext context, TextTheme text) {
    final st = AppScope.of(context);
    final a = st.automations.settings;
    // Only tiles that can be switched (capability: an on / off command).
    final controls = [
      for (final d in st.config.dashboards)
        for (final x in d.tiles)
          if (x.id != t.id &&
              x.type == TileType.toggle &&
              x.onCommand != null &&
              x.connectionId != null)
            x,
    ];
    final modes = [
      ('script', Icons.code, tx(context, 'Skripti', 'Script')),
      ('scene', Icons.auto_awesome_outlined, tx(context, 'Tilanne', 'Scene')),
      (
        'control',
        Icons.toggle_on_outlined,
        tx(context, 'Ohjaa laitetta', 'Control a device'),
      ),
      if (st.config.advanced || _buttonMode == 'custom')
        ('custom', Icons.tune, tx(context, 'Oma komento', 'Own command')),
    ];
    final scriptId = t.read['kind'] == 'script'
        ? '${t.read['scriptId']}'
        : null;
    final sceneId = t.read['kind'] == 'scene' ? '${t.read['sceneId']}' : null;
    final tileId = t.read['kind'] == 'tile' ? '${t.read['tileId']}' : null;
    final op = '${t.read['op'] ?? 'toggle'}';
    return [
      _section(
        text,
        tx(context, 'Mitä nappi tekee?', 'What does the button do?'),
        tx(
          context,
          'Valitse skripti, tilanne tai laite. Nappi toimii sovelluksessa ja kodin ulkopuolelta etäkäytön kautta.',
          'Pick a script, a scene or a device. The button works in the app and, when you are away, through remote access.',
        ),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (id, icon, label) in modes)
            ChoiceChip(
              key: ValueKey('button-mode-$id'),
              avatar: Icon(icon, size: 18),
              label: Text(label),
              selected: _buttonMode == id,
              onSelected: (_) => setState(() {
                _buttonMode = id;
                if (id == 'custom') {
                  t.read = {};
                  t.commands = [
                    for (final c in t.commands)
                      if (c.connectionId != autoConnId) c,
                  ];
                } else {
                  t.commands = [];
                  t.read = {};
                }
              }),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (_buttonMode == 'script')
        a.scripts.isEmpty
            ? Text(
                tx(
                  context,
                  'Skriptejä ei vielä ole. Tee skripti kohdassa Automaatiot.',
                  'No scripts yet. Make one under Automations.',
                ),
                key: const ValueKey('button-no-scripts'),
              )
            : DropdownButtonFormField<String>(
                key: const ValueKey('button-script'),
                isExpanded: true,
                initialValue: a.scripts.any((s) => s.id == scriptId)
                    ? scriptId
                    : null,
                decoration: InputDecoration(
                  labelText: tx(context, 'Skripti', 'Script'),
                ),
                items: [
                  for (final s in a.scripts)
                    DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() {
                  final s = a.scripts.firstWhere((s) => s.id == v);
                  _setRun('script', s.id, s.name);
                }),
              ),
      if (_buttonMode == 'scene')
        a.scenes.isEmpty
            ? Text(
                tx(
                  context,
                  'Tilanteita ei vielä ole. Tallenna tilanne kohdassa Automaatiot.',
                  'No scenes yet. Save one under Automations.',
                ),
                key: const ValueKey('button-no-scenes'),
              )
            : DropdownButtonFormField<String>(
                key: const ValueKey('button-scene'),
                isExpanded: true,
                initialValue: a.scenes.any((s) => s.id == sceneId)
                    ? sceneId
                    : null,
                decoration: InputDecoration(
                  labelText: tx(context, 'Tilanne', 'Scene'),
                ),
                items: [
                  for (final s in a.scenes)
                    DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() {
                  final s = a.scenes.firstWhere((s) => s.id == v);
                  _setRun('scene', s.id, s.name);
                }),
              ),
      if (_buttonMode == 'control') ...[
        if (controls.isEmpty)
          Text(
            tx(
              context,
              'Ohjattavia laitteita ei vielä ole. Lisää ensin kytkin.',
              'No switchable devices yet. Add a switch first.',
            ),
            key: const ValueKey('button-no-controls'),
          )
        else ...[
          DropdownButtonFormField<String>(
            key: const ValueKey('button-control'),
            isExpanded: true,
            initialValue: controls.any((x) => x.id == tileId) ? tileId : null,
            decoration: InputDecoration(
              labelText: tx(context, 'Laite', 'Device'),
            ),
            items: [
              for (final x in controls)
                DropdownMenuItem(value: x.id, child: Text(x.title)),
            ],
            onChanged: (v) => setState(() {
              _setControl(v!, op);
              if (_title.text.trim().isEmpty) {
                _title.text = controls.firstWhere((x) => x.id == v).title;
              }
            }),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            key: const ValueKey('button-op'),
            segments: [
              ButtonSegment(
                value: 'on',
                label: Text(tx(context, 'Päälle', 'On')),
              ),
              ButtonSegment(
                value: 'off',
                label: Text(tx(context, 'Pois', 'Off')),
              ),
              ButtonSegment(
                value: 'toggle',
                label: Text(tx(context, 'Vaihda', 'Toggle')),
              ),
            ],
            selected: {op},
            onSelectionChanged: tileId == null
                ? null
                : (v) => setState(() => _setControl(tileId, v.first)),
          ),
        ],
      ],
      const SizedBox(height: 12),
    ];
  }

  /// What the chosen connection / entity can do (everything when none is chosen yet).
  Capabilities get _caps {
    final c = AppScope.read(context).connection(t.connectionId);
    return c == null
        ? Capabilities.any.copyWithCamera()
        : tileCapabilities(c, t.read);
  }

  /// Tile types offered: only the ones the connection supports (t164u), all in raw mode.
  List<TileType> get _types => [
    for (final ty in TileType.values.where((x) => x != TileType.thermostat))
      if (_raw ||
          ty == t.type ||
          _caps.allows(ty) ||
          (ty == TileType.button && t.connectionId == null))
        ty,
  ];

  /// After choosing a connection / entity: keep the type if it fits, else the best one.
  void _fitType() {
    if (_raw) return;
    final c = _caps;
    if (!c.allows(t.type)) t.type = c.best;
  }

  @override
  Widget build(BuildContext context) {
    // R590 (t328u): the energy flow tile has its own editor (sources, not a connection).
    if (isEnergyFlowTile(t)) {
      return EnergyFlowEditor(
        dashboard: widget.dashboard,
        initial: t,
        isNew: widget.isNew,
      );
    }
    if (_contentCard != null) return _buildContentCardEditor(context);
    final st = AppScope.of(context);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isNew
              ? tx(context, 'Uusi ruutu', 'New tile')
              : tx(context, 'Muokkaa ruutua', 'Edit tile'),
        ),
        actions: [
          FilledButton(
            onPressed: _save,
            child: Text(tx(context, 'Tallenna', 'Save')),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (st.config.advanced || widget.isNew)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final ty in _types)
                      ChoiceChip(
                        key: ValueKey('type-${ty.name}'),
                        avatar: Icon(tileTypeIcon(ty), size: 18),
                        label: Text(tileTypeLabel(context, ty)),
                        selected: t.type == ty,
                        onSelected: (_) => setState(() {
                          if ((ty == TileType.camera) !=
                              (t.type == TileType.camera)) {
                            t.connectionId = null;
                            t.read = {};
                            _readKey++;
                          }
                          t.type = ty;
                        }),
                      ),
                  ],
                ),
              // t165u: one tile = one entity; its settings are measurement OR control, never both.
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  switch (tileRole(t)) {
                    EntityRole.measurement => tx(
                      context,
                      'Mittaus: näyttötapa, trendi, värirajat, hälytykset, desimaalit ja skaalaus.',
                      'Measurement: display, trend, colour limits, alarms, decimals and scaling.',
                    ),
                    EntityRole.control => tx(
                      context,
                      'Ohjaus: vahvistus, lukitus / PIN, min / max / askel, käänteinen ja hetkellinen.',
                      'Control: confirmation, lock / PIN, min / max / step, invert and momentary.',
                    ),
                    EntityRole.media => tx(context, 'Kamera', 'Camera'),
                  },
                  key: ValueKey('tile-role-${tileRole(t).name}'),
                  style: text.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                decoration: InputDecoration(
                  labelText: tx(context, 'Otsikko', 'Title'),
                ),
              ),
              BrowserTileShowSetting(
                tileId: t.id,
                mode: _browserShow ?? st.tileBrowserShow(t.id),
                onChanged: (v) => setState(() => _browserShow = v),
              ),
              const SizedBox(height: 10),
              // v0.8.0: an IR heat pump knows only what it sent – show the room temperature from
              // any sensor tile next to it.
              if (_isIrSummary(context)) ...[
                ListTile(
                  key: const ValueKey('ir-room-sensor'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.thermostat),
                  title: Text(
                    tx(
                      context,
                      'Huoneen lämpöanturi',
                      'Room temperature sensor',
                    ),
                  ),
                  subtitle: Text(
                    _roomSensorName(context) ??
                        tx(context, 'Ei valittu', 'None'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final st = AppScope.read(context);
                    final sensors = [
                      for (final d in st.config.dashboards)
                        for (final x in d.tiles)
                          if (x.id != t.id && x.unit.contains('°')) x,
                    ];
                    final ids = await pickTiles(
                      context,
                      sensors,
                      single: true,
                      title: tx(
                        context,
                        'Valitse lämpöanturi',
                        'Choose a temperature sensor',
                      ),
                      initial: [
                        if (t.read['roomTile'] != null) '${t.read['roomTile']}',
                      ],
                    );
                    if (ids == null) return;
                    setState(() {
                      t.read = {...t.read};
                      if (ids.isEmpty) {
                        t.read.remove('roomTile');
                      } else {
                        t.read['roomTile'] = ids.first;
                      }
                    });
                  },
                ),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('icon-picker'),
                      borderRadius: BorderRadius.circular(4),
                      onTap: () async {
                        final v = await pickTileIcon(context, t);
                        if (v != null) setState(() => t.icon = v);
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: tx(context, 'Kuvake', 'Icon'),
                        ),
                        child: Row(
                          children: [
                            Icon(iconFor(t), size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                iconLabel(context, t.icon),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _sizeDrop(
                    tx(context, 'Leveys', 'Width'),
                    t.w2,
                    (v) => t.w2 = v,
                    full: true,
                  ),
                  const SizedBox(width: 10),
                  _sizeDrop(
                    tx(context, 'Korkeus', 'Height'),
                    t.h2,
                    (v) => t.h2 = v,
                    max: maxH2,
                  ),
                ],
              ),
              if (!st.config.advanced && !widget.isNew &&
                  (t.type == TileType.value || t.type == TileType.toggle)) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _valueMap,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: tx(context, 'Tilojen nimet', 'State names'),
                    hintText: tx(context, '0=Pois;1=Kotona;2=Poissa', '0=Off;1=Home;2=Away'),
                  ),
                ),
                ..._stateIconsEditor(text),
              ],
              ..._cameraStreams(text),
              if (t.type == TileType.value && t.read['field'] == 'chart')
                ..._priceChartSettings(text),
              if (isMeasureTile(t) &&
                  tileRole(t) == EntityRole.measurement) ...[
                const SizedBox(height: 20),
                if (resolvedDisplay(t, isMeterTile(t)) != 'value') ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(tx(context, 'Trendin pituus', 'Trend length')),
                      SegmentedButton<int>(
                        key: const ValueKey('trend-hours'),
                        segments: [
                          for (final h in trendRanges)
                            ButtonSegment(
                              value: h,
                              label: Text(rangeLabel(h, langOf(context))),
                            ),
                        ],
                        selected: {t.trendHours},
                        onSelectionChanged: (v) =>
                            setState(() => t.trendHours = v.first),
                      ),
                    ],
                  ),
                  if (resolvedDisplay(t, isMeterTile(t)).contains('trend'))
                    ..._trendLook(text),
                ],
                const SizedBox(height: 12),
                _colorPresets(text),
                if (resolvedDisplay(t, isMeterTile(t)).startsWith('gauge')) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const ValueKey('gauge-min'),
                          initialValue: t.gaugeMin == null
                              ? ''
                              : fmtMeasure(t.gaugeMin!, 1),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          decoration: InputDecoration(
                            labelText: tx(
                              context,
                              'Mittarin minimi',
                              'Gauge minimum',
                            ),
                            hintText: tx(context, 'Automaattinen', 'Automatic'),
                          ),
                          onChanged: (v) => t.gaugeMin = double.tryParse(
                            v.replaceAll(',', '.').trim(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          key: const ValueKey('gauge-max'),
                          initialValue: t.gaugeMax == null
                              ? ''
                              : fmtMeasure(t.gaugeMax!, 1),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          decoration: InputDecoration(
                            labelText: tx(
                              context,
                              'Mittarin maksimi',
                              'Gauge maximum',
                            ),
                            hintText: tx(context, 'Automaattinen', 'Automatic'),
                          ),
                          onChanged: (v) => t.gaugeMax = double.tryParse(
                            v.replaceAll(',', '.').trim(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
              if (!st.config.advanced && !widget.isNew) ...[
                const SizedBox(height: 20),
                Text(
                  tx(
                    context,
                    'Ruudun tekniset asetukset (mistä tila luetaan, mitä komento lähettää) näkyvät, kun otat Asetuksista käyttöön "Edistyneet".',
                    'Technical tile settings appear when you turn on "Advanced" in Settings.',
                  ),
                  style: text.bodySmall,
                ),
              ] else ...[
                if (_hasRead) ...[
                  _section(
                    text,
                    t.type == TileType.camera
                        ? tx(context, 'Kamera', 'Camera')
                        : tx(context, 'Tilan luku', 'State source'),
                    t.type == TileType.toggle || t.type == TileType.slider
                        ? tx(
                            context,
                            'Valinnainen: mistä nykyinen tila luetaan.',
                            'Optional: where the current state is read from.',
                          )
                        : null,
                  ),
                  _connectionPicker(
                    t.connectionId,
                    camera: t.type == TileType.camera,
                    onChanged: (id) => setState(() {
                      t.connectionId = id;
                      t.read = {};
                      _readKey++;
                      _fitType();
                    }),
                  ),
                  if (st.connection(t.connectionId) != null) ...[
                    const SizedBox(height: 10),
                    SpecForm(
                      key: ValueKey('read$_readKey${t.connectionId}'),
                      fields: descriptorFor(st.connection(t.connectionId)!.type)
                          .readFields,
                      values: t.read,
                      scope: '${st.connection(t.connectionId)!.type}.read',
                      // HA: the entity decides the type (a sensor is never a switch).
                      onChanged: () => setState(_fitType),
                    ),
                    if (st.config.advanced)
                      SwitchListTile(
                        key: const ValueKey('tile-raw'),
                        contentPadding: EdgeInsets.zero,
                        value: _raw,
                        onChanged: (v) => setState(() => _raw = v),
                        title: Text(
                          tx(
                            context,
                            'Raaka yhdistelmä (Edistyneet)',
                            'Raw combination (Advanced)',
                          ),
                        ),
                        subtitle: Text(
                          _raw
                              ? tx(
                                  context,
                                  '⚠ Kaikki ruututyypit sallitaan kaikille yhteyksille. Väärä yhdistelmä voi näyttää harhaanjohtavaa tietoa, esim. "Päällä" sähkön hinnalle.',
                                  '⚠ Every tile type is allowed on every connection. A wrong combination can show misleading data, e.g. "On" for the electricity price.',
                                )
                              : tx(
                                  context,
                                  'Pois: vain yhteyden tukemat ruututyypit.',
                                  'Off: only the tile types the connection supports.',
                                ),
                        ),
                      ),
                    if (t.type != TileType.camera) ...[
                      _numField(
                        tx(
                          context,
                          'Päivitysväli (s, 0 = ei kyselyä)',
                          'Poll interval (s, 0 = none)',
                        ),
                        t.pollSeconds,
                        (v) => t.pollSeconds = v.toInt(),
                        helper: tx(
                          context,
                          'MQTT, Home Assistant ja WebSocket päivittyvät reaaliajassa ilman kyselyä.',
                          'MQTT, Home Assistant and WebSocket update live without polling.',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: _testRead,
                            icon: const Icon(Icons.play_arrow_outlined),
                            label: Text(
                              tx(context, 'Testaa luku', 'Test read'),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ),
                      if (_testResult != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: SuccessBox(text: _testResult!),
                        ),
                      if (_testError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: ErrorBox(error: _testError!),
                        ),
                    ],
                  ],
                ],
                if (t.type == TileType.value ||
                    t.type == TileType.slider ||
                    t.type == TileType.toggle) ...[
                  _section(text, tx(context, 'Näyttö', 'Display'), null),
                  if (t.type != TileType.toggle)
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _unit,
                            decoration: InputDecoration(
                              labelText: tx(context, 'Yksikkö', 'Unit'),
                              hintText: '°C',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 140,
                          child: _numField(
                            tx(context, 'Desimaalit', 'Decimals'),
                            t.decimals,
                            (v) => t.decimals = v.toInt(),
                            pad: false,
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _valueMap,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: tx(context, 'Arvojen nimet', 'Value names'),
                      hintText: tx(
                        context,
                        '0=Pois;1=Kotona;2=Poissa',
                        '0=Off;1=Home;2=Away',
                      ),
                    ),
                  ),
                  ..._stateIconsEditor(text),
                  // The price chart has its own ranges in the price section (t318u).
                  if (t.type == TileType.value && t.read['field'] != 'chart')
                    _thresholds(text),
                ],
                if (t.type == TileType.toggle) ...[
                  _section(
                    text,
                    tx(context, 'Kytkimen komennot', 'Toggle commands'),
                    null,
                  ),
                  TextField(
                    controller: _onValue,
                    decoration: InputDecoration(
                      labelText: tx(
                        context,
                        '"Päällä"-arvot (pilkuin, tyhjä = automaattinen)',
                        '"On" values (comma separated, empty = auto)',
                      ),
                      hintText: 'on, 1, armed_away',
                    ),
                  ),
                  const SizedBox(height: 12),
                  _stepCard(
                    tx(context, 'PÄÄLLE-komento', 'ON command'),
                    t.onCommand,
                    (s) => setState(() => t.onCommand = s),
                  ),
                  const SizedBox(height: 12),
                  _stepCard(
                    tx(context, 'POIS-komento', 'OFF command'),
                    t.offCommand,
                    (s) => setState(() => t.offCommand = s),
                  ),
                  ..._powerSection(context, text),
                ],
                if (t.type == TileType.slider) ...[
                  _section(
                    text,
                    tx(context, 'Säädin', 'Slider'),
                    tx(
                      context,
                      'Komennossa {{value}} korvataan säätimen arvolla.',
                      '{{value}} in the command is replaced by the slider value.',
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _numField(
                          'Min',
                          t.min,
                          (v) => t.min = v.toDouble(),
                          pad: false,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _numField(
                          'Max',
                          t.max,
                          (v) => t.max = v.toDouble(),
                          pad: false,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _numField(
                          tx(context, 'Askel', 'Step'),
                          t.step,
                          (v) => t.step = v.toDouble(),
                          pad: false,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _stepCard(
                    tx(context, 'Asetuskomento', 'Set command'),
                    t.commands.isEmpty ? null : t.commands.first,
                    (s) => setState(() => t.commands = s == null ? [] : [s]),
                  ),
                ],
                if (t.type == TileType.button) ..._buttonAction(context, text),
                if (t.type == TileType.button && _buttonMode == 'custom') ...[
                  _section(
                    text,
                    tx(
                      context,
                      'Komennot (suoritetaan järjestyksessä)',
                      'Commands (run in order)',
                    ),
                    tx(
                      context,
                      'Pikakomento voi ohjata useaa laitetta peräkkäin, viiveillä.',
                      'A shortcut can control several devices in sequence, with delays.',
                    ),
                  ),
                  for (var i = 0; i < t.commands.length; i++) ...[
                    _stepCard(
                      '${i + 1}.',
                      t.commands[i],
                      (s) => setState(() {
                        if (s == null) {
                          t.commands.removeAt(i);
                        } else {
                          t.commands[i] = s;
                        }
                      }),
                      withDelay: true,
                      key: ValueKey('step${t.commands[i].hashCode}'),
                    ),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => setState(
                      () => t.commands.add(
                        CommandStep(
                          connectionId: _cmdConns().firstOrNull?.id ?? '',
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.add),
                    label: Text(tx(context, 'Lisää komento', 'Add command')),
                  ),
                ],
                if (t.type != TileType.camera && t.type != TileType.value)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      tx(
                        context,
                        'Kysy vahvistus ennen komentoa',
                        'Ask for confirmation',
                      ),
                    ),
                    value: t.confirm,
                    onChanged: (v) => setState(() => t.confirm = v),
                  ),
              ],
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContentCardEditor(BuildContext context) {
    final title = Theme.of(context).textTheme;
    final kind = _contentCard!;
    final isText = kind == 'markdown';
    final isImage = kind == 'image';
    final isIframe = kind == 'iframe';
    final isCalendar = kind == 'calendar';
    final isMap = kind == 'map';
    final isTaskList = kind == 'task_list';
    final isGroup = isLayoutGroupCard(t);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? tx(context, 'Uusi kortti', 'New card') : tx(context, 'Muokkaa korttia', 'Edit card')),
        actions: [
          FilledButton(onPressed: _save, child: Text(tx(context, 'Tallenna', 'Save'))),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(switch (kind) {
                'heading' => tx(context, 'Otsikkokortti', 'Heading card'),
                'markdown' => tx(context, 'Tekstikortti', 'Text card'),
                'image' => tx(context, 'Kuvakortti', 'Picture card'),
                'iframe' => 'iFrame',
                'calendar' => tx(context, 'Kalenterikortti', 'Calendar card'),
                'map' => tx(context, 'Karttakortti', 'Map card'),
                'date' => tx(context, 'Päiväyskortti', 'Date card'),
                'clock' => tx(context, 'Kellokortti', 'Clock card'),
                'bigclock' => tx(context, 'Iso kello', 'Big clock'),
                'status_row' => tx(context, 'Tilarivi', 'Status row'),
                'quick_buttons' => tx(context, 'Pikapainikkeet', 'Quick buttons'),
                'task_list' => tx(context, 'Tehtävälistakortti', 'Task list card'),
                'horizontal_stack' => tx(context, 'Vaakapino', 'Horizontal stack'),
                'vertical_stack' => tx(context, 'Pystypino', 'Vertical stack'),
                'grid' => tx(context, 'Ruudukko', 'Grid'),
                'entities' => tx(context, 'Entiteetit', 'Entities'),
                'conditional' => tx(context, 'Ehdollinen', 'Conditional'),
                _ => tx(context, 'Kortti', 'Card'),
              }, style: title.titleLarge),
              const SizedBox(height: 8),
              Text(switch (kind) {
                'heading' => tx(context, 'Näyttää otsikon huoneen laitteiden ja korttien joukossa.', 'Shows a heading among the room’s devices and cards.'),
                'markdown' => tx(context, 'Kirjoita huoneeseen oma ohje tai viesti. Voit käyttää **lihavoitua** tekstiä ja luettelomerkkiä -.', 'Write a note or instructions for this room. You can use **bold** text and - list items.'),
                'image' => tx(context, 'Näytä kuva verkko-osoitteesta. Linkki on valinnainen; saavutettava nimi kertoo kuvan sisällön ruudunlukijalle.', 'Show an image from a web address. The link is optional; the accessible name describes the image to screen readers.'),
                'iframe' => tx(context, 'Sivu näytetään upotettuna verkkoversiossa. PC- ja Android-sovelluksessa se avataan selaimessa. Osa sivuista estää upottamisen.', 'The page is embedded in the web version. The PC and Android apps open it in a browser. Some sites block embedding.'),
                'calendar' => tx(context, 'Lisää tapahtumat päivämäärineen. Tämä on Molaplanin oma tapahtumalista; Home Assistantin kalentereita ei vielä haeta automaattisesti.', 'Add dated events here. This is a Molaplan event list; Home Assistant calendars are not imported automatically yet.'),
                'map' => tx(context, 'Näytä OpenStreetMap-kartta koordinaateista. Napautus avaa kartan selaimessa.', 'Show an OpenStreetMap from coordinates. Tapping opens the map in a browser.'),
                'date' => tx(context, 'Päivämäärä päivittyy automaattisesti.', 'The date updates automatically.'),
                'clock' => tx(context, 'Kellonaika päivittyy automaattisesti.', 'The time updates automatically.'),
                'bigclock' => tx(context, 'Iso kellonaika, päivämäärä ja tervehdys koko kortin kokoisena. Sopii seinänäytölle.', 'A large time, date and greeting that fill the card. Made for a wall display.'),
                'status_row' => tx(context, 'Valitse laitteet, joiden tila näytetään vierekkäin yhdellä rivillä.', 'Choose devices whose state is shown side by side in one row.'),
                'quick_buttons' => tx(context, 'Valitse kytkimet, valot ja painikkeet, jotka näytetään isoina pikapainikkeina.', 'Choose switches, lights and buttons shown as large quick buttons.'),
                'task_list' => tx(context, 'Muokkaa tehtävien nimiä tässä. Valmiiksi merkityt tehtävät tallentuvat ja näkyvät muilla laitteillasi.', 'Edit task names here. Completed tasks are saved and sync to your other devices.'),
                'horizontal_stack' => tx(context, 'Valitse tähän ryhmään tulevat laitteet. Vain valitut siirtyvät tähän riviin; muu näkymä pysyy ennallaan.', 'Choose the devices for this group. Only selected devices move into this row; the rest of the dashboard stays as it is.'),
                'vertical_stack' => tx(context, 'Valitse tähän ryhmään tulevat laitteet. Vain valitut siirtyvät tähän sarakkeeseen; muu näkymä pysyy ennallaan.', 'Choose the devices for this group. Only selected devices move into this column; the rest of the dashboard stays as it is.'),
                'grid' => tx(context, 'Valitse tähän ryhmään tulevat laitteet. Vain valitut siirtyvät tähän ruudukkoon; muu näkymä pysyy ennallaan.', 'Choose the devices for this group. Only selected devices move into this grid; the rest of the dashboard stays as it is.'),
                'entities' => tx(context, 'Näytä valitut laitteet ja niiden tilat tiiviinä listana. Vain valitut laitteet näkyvät tässä kortissa.', 'Show the selected devices and their states in a compact list. Only selected devices appear in this card.'),
                'entity_filter' => tx(context, 'Valitse laitteet ja näytä niistä vain päällä olevat, pois olevat tai kaikki. Tila päivittyy heti.', 'Choose devices and show only those that are on, off, or all of them. The filter updates live.'),
                'conditional' => tx(context, 'Valitse laite, jonka tila ohjaa näkymistä, ja kortit, jotka näytetään vain ehdon täyttyessä.', 'Choose a device whose state controls visibility, then the cards shown only while the condition matches.'),
                _ => '',
              }),
              const SizedBox(height: 20),
              TextField(
                key: const ValueKey('content-card-title'),
                controller: _title,
                onChanged: isImage ? (_) => setState(() {}) : null,
                decoration: InputDecoration(labelText: tx(context, 'Nimi', 'Name')),
              ),
              if (kind == 'bigclock') ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('bigclock-date'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tx(context, 'Näytä päivämäärä', 'Show the date')),
                  value: _clockDate,
                  onChanged: (v) => setState(() => _clockDate = v),
                ),
                SwitchListTile(
                  key: const ValueKey('bigclock-greeting'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tx(context, 'Näytä tervehdys (huomenta, iltaa…)', 'Show a greeting (good morning…)')),
                  value: _clockGreeting,
                  onChanged: (v) => setState(() => _clockGreeting = v),
                ),
                SwitchListTile(
                  key: const ValueKey('bigclock-seconds'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tx(context, 'Näytä sekunnit', 'Show seconds')),
                  value: _clockSeconds,
                  onChanged: (v) => setState(() => _clockSeconds = v),
                ),
              ],
              if (_contentCard == 'entity_filter') ...[
                const SizedBox(height: 12),
                Text(tx(context, 'Näytä laitteet, joiden tila on', 'Show devices whose state is'), style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  key: const ValueKey('entity-filter-state'),
                  spacing: 8,
                  children: [
                    for (final (value, labelFi, labelEn) in [
                      ('all', 'Kaikki', 'All'),
                      ('on', 'Päällä', 'On'),
                      ('off', 'Pois', 'Off'),
                    ])
                      ChoiceChip(
                        label: Text(tx(context, labelFi, labelEn)),
                        selected: _entityStateFilter == value,
                        onSelected: (_) => setState(() => _entityStateFilter = value),
                      ),
                  ],
                ),
                Text(tx(context, 'Laite ilman tilatietoa näkyy vain valinnalla Kaikki.', 'Devices without a state appear only when All is selected.'), style: Theme.of(context).textTheme.bodySmall),
              ],
              if (isConditionalCard(t)) ...[
                const SizedBox(height: 12),
                Builder(builder: (context) {
                  final options = widget.dashboard.tiles.where(_canUseAsConditionSource).toList();
                  final selected = options.where((x) => x.id == _conditionTile).firstOrNull;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        key: const ValueKey('conditional-source'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.sensors_outlined),
                        title: Text(tx(context, 'Ehdon laite', 'Condition device')),
                        subtitle: Text(selected?.title ?? tx(context, 'Valitse laite tästä näkymästä', 'Choose a device from this dashboard')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final ids = await pickTiles(
                            context,
                            options,
                            single: true,
                            title: tx(context, 'Minkä laitteen tilaa seurataan?', 'Which device state should be checked?'),
                            initial: [? _conditionTile],
                          );
                          if (ids != null && mounted) setState(() => _conditionTile = ids.firstOrNull);
                        },
                      ),
                      Wrap(
                        key: const ValueKey('conditional-op'),
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final (value, label) in [
                            ('on', tx(context, 'Päällä / aktiivinen', 'On / active')),
                            ('off', tx(context, 'Pois / rauhallinen', 'Off / clear')),
                            ('equals', tx(context, 'Täsmälleen', 'Equals')),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: _conditionOp == value,
                              onSelected: (_) => setState(() => _conditionOp = value),
                            ),
                        ],
                      ),
                      if (_conditionOp == 'equals') ...[
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey('conditional-value'),
                          controller: _conditionValue,
                          decoration: InputDecoration(
                            labelText: tx(context, 'Laitteen tarkka tila', 'Exact device state'),
                            helperText: tx(context, 'Kirjoita laitteen raaka tila, esim. armed_away tai 23.5.', 'Enter the raw device state, e.g. armed_away or 23.5.'),
                          ),
                        ),
                      ],
                    ],
                  );
                }),
              ],
              if (isGroup) ...[
                const SizedBox(height: 12),
                Builder(builder: (context) {
                  final occupied = <String>{
                    for (final other in AppScope.read(context).config.dashboards
                        .where((d) => d.placeId == widget.dashboard.placeId)
                        .expand((d) => d.tiles))
                      if (other.id != t.id && isLayoutGroupCard(other)) ...layoutGroupChildren(other),
                  };
                  final options = widget.dashboard.tiles.where((x) =>
                    x.id != t.id && !occupied.contains(x.id) && !_containsGroup(x, t.id, widget.dashboard.tiles)
                  ).toList();
                  final selectedNames = [
                    for (final id in _cardChildren)
                      widget.dashboard.tiles.where((x) => x.id == id).firstOrNull?.title ?? '',
                  ].where((name) => name.isNotEmpty).join(', ');
                  final selectedGroups = widget.dashboard.tiles.where(
                    (tile) => _cardChildren.contains(tile.id) && isLayoutGroupCard(tile),
                  ).toList();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        key: const ValueKey('layout-group-children'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.dashboard_customize_outlined),
                        title: Text(tx(context, 'Kortit tässä ryhmässä', 'Cards in this group')),
                        subtitle: Text(selectedNames.isEmpty ? tx(context, 'Valitse kortit tai lisää uusi.', 'Choose cards or add a new one.') : selectedNames),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final selected = await pickTiles(
                            context,
                            options,
                            title: tx(context, 'Valitse kortit tähän ryhmään', 'Choose cards for this group'),
                            initial: _cardChildren,
                          );
                          if (selected != null && mounted) {
                            setState(() {
                              _cardChildren..clear()..addAll(selected);
                            });
                          }
                        },
                      ),
                      for (final childGroup in selectedGroups)
                        ListTile(
                          key: ValueKey('layout-group-edit-${childGroup.id}'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.grid_view_rounded),
                          title: Text(childGroup.title),
                          subtitle: Text(tx(context, '${layoutGroupChildren(childGroup).length} korttia · Muokkaa ryhmän sisältöä', '${layoutGroupChildren(childGroup).length} cards · Edit group contents')),
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: () => _editSubgroup(childGroup),
                        ),
                      OutlinedButton.icon(
                        key: const ValueKey('layout-group-add-device'),
                        onPressed: _addDeviceToLayoutGroup,
                        icon: const Icon(Icons.add),
                        label: Text(tx(context, 'Etsi ja lisää laite', 'Find and add a device')),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('layout-group-add-value-card'),
                        onPressed: _addCardToLayoutGroup,
                        icon: const Icon(Icons.add_box_outlined),
                        label: Text(tx(context, 'Lisää kortti tähän ryhmään', 'Add a card to this group')),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('layout-group-add-subgroup'),
                        onPressed: _addSubgroupToLayoutGroup,
                        icon: const Icon(Icons.grid_view_rounded),
                        label: Text(tx(context, 'Lisää ruudukko tai pino', 'Add a grid or stack')),
                      ),
                    ],
                  );
                }),
              ],
              if (isImage) ...[
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('picture-url'),
                  controller: _imageUrl,
                  keyboardType: TextInputType.url,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: tx(context, 'Kuvan URL-osoite', 'Image URL'),
                    hintText: 'https://esimerkki.fi/kuva.jpg',
                    helperText: tx(context, 'Kuvan pitää olla saatavilla tällä laitteella verkon kautta.', 'The image must be reachable over the network from this device.'),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('picture-link'),
                  controller: _imageLink,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tx(context, 'Avattava linkki (valinnainen)', 'Tap link (optional)'),
                    hintText: 'https://esimerkki.fi',
                    helperText: tx(context, 'Kuvan napautus avaa tämän osoitteen.', 'Tapping the image opens this address.'),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('picture-alt'),
                  controller: _imageAlt,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: tx(context, 'Kuvan saavutettava nimi', 'Accessible image name'),
                    helperText: tx(context, 'Kerro lyhyesti, mitä kuvassa näkyy. Tyhjänä käytetään kortin nimeä.', 'Briefly describe the image. The card title is used if this is empty.'),
                  ),
                ),
                const SizedBox(height: 12),
                Text(tx(context, 'Esikatselu', 'Preview'), style: title.titleSmall),
                const SizedBox(height: 6),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(height: 220, width: double.infinity, child: _picturePreview(context)),
                ),
              ],
              if (isIframe) ...[
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('iframe-url'),
                  controller: _webUrl,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    labelText: tx(context, 'Sivun URL-osoite', 'Page URL'),
                    hintText: 'https://esimerkki.fi',
                    helperText: tx(context, 'Vain http- ja https-osoitteet sallitaan.', 'Only http and https addresses are allowed.'),
                  ),
                ),
              ],
              if (isMap) ...[
                const SizedBox(height: 16),
                Text(tx(context, 'Sijainnin koordinaatit', 'Location coordinates'), style: title.titleSmall),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: TextField(
                    key: const ValueKey('map-latitude'), controller: _mapLatitude,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: InputDecoration(labelText: tx(context, 'Leveysaste', 'Latitude'), hintText: '60.1699'),
                  )),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(
                    key: const ValueKey('map-longitude'), controller: _mapLongitude,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                    decoration: InputDecoration(labelText: tx(context, 'Pituusaste', 'Longitude'), hintText: '24.9384'),
                  )),
                ]),
                const SizedBox(height: 6),
                Text(tx(context, 'Voit hakea koordinaatit karttapalvelusta. Sijaintia ei päätellä laitteesta.', 'You can get coordinates from a map service. The location is not inferred from a device.'), style: title.bodySmall),
              ],
              if (isCalendar) ...[
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('calendar-events'),
                  controller: _calendarEvents,
                  minLines: 4,
                  maxLines: 10,
                  decoration: InputDecoration(
                    labelText: tx(context, 'Tapahtumat', 'Events'),
                    hintText: '2026-12-24 | Jouluaatto\n2026-12-31 | Uusivuosi',
                    helperText: tx(context, 'Yksi tapahtuma riville muodossa VVVV-KK-PP | nimi.', 'One event per line in the format YYYY-MM-DD | name.'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
              if (isText) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _cardContent,
                  minLines: 5,
                  maxLines: 12,
                  decoration: InputDecoration(
                    labelText: tx(context, 'Teksti', 'Text'),
                    hintText: tx(context, 'Kirjoita tähän…', 'Write here…'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
              if (isTaskList) ...[
                const SizedBox(height: 12),
                Text(
                  tx(context, 'Lisää tehtävät. Voit merkitä ne myöhemmin valmiiksi näkymässä.', 'Add tasks here. You can mark them complete later on the dashboard.'),
                  style: title.bodyMedium,
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < _tasks.length; i++)
                  Padding(
                    key: ValueKey('task-edit-${_tasks[i]['id']}'),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('task-text-${_tasks[i]['id']}'),
                            initialValue: '${_tasks[i]['text'] ?? ''}',
                            decoration: InputDecoration(
                              labelText: tx(context, 'Tehtävä ${i + 1}', 'Task ${i + 1}'),
                            ),
                            onChanged: (value) => _tasks[i]['text'] = value,
                          ),
                        ),
                        IconButton(
                          key: ValueKey('task-remove-${_tasks[i]['id']}'),
                          tooltip: tx(context, 'Poista tehtävä', 'Remove task'),
                          onPressed: () => setState(() => _tasks.removeAt(i)),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const ValueKey('task-add'),
                    onPressed: () => setState(() => _tasks.add({
                      'id': 'task-${DateTime.now().microsecondsSinceEpoch}',
                      'text': '',
                      'done': false,
                    })),
                    icon: const Icon(Icons.add),
                    label: Text(tx(context, 'Lisää tehtävä', 'Add task')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _picturePreview(BuildContext context) {
    final url = _imageUrl.text.trim();
    if (url.isEmpty) {
      return _picturePlaceholder(context, tx(context, 'Lisää kuvan URL-osoite esikatselua varten.', 'Enter an image URL to preview it.'));
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) || uri.host.isEmpty) {
      return _picturePlaceholder(context, tx(context, 'Kuvan URL-osoite ei kelpaa.', 'The image URL is invalid.'));
    }
    final alt = _imageAlt.text.trim().isEmpty ? _title.text.trim() : _imageAlt.text.trim();
    return Semantics(
      image: true,
      label: alt.isEmpty ? tx(context, 'Kuva', 'Image') : alt,
      child: Image.network(
        url,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => _picturePlaceholder(context, tx(context, 'Kuvaa ei voitu ladata.', 'The image could not be loaded.')),
        loadingBuilder: (context, child, frame) => frame != null
            ? child
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }

  Widget _picturePlaceholder(BuildContext context, String message) => Container(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    alignment: Alignment.center,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.image_outlined, size: 34, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(height: 8),
        Text(message, textAlign: TextAlign.center),
      ],
    ),
  );

  @override
  void dispose() {
    _nominal.dispose();
    _cardContent.dispose();
    _imageUrl.dispose();
    _imageLink.dispose();
    _imageAlt.dispose();
    _webUrl.dispose();
    _mapLatitude.dispose();
    _mapLongitude.dispose();
    _calendarEvents.dispose();
    _conditionValue.dispose();
    super.dispose();
  }

  late final _nominal = TextEditingController(
    text: t.nominalW == null ? '' : t.nominalW!.round().toString(),
  );

  /// R592 (t328u): "Kulutus" – constant power (vakioteho, a manual nominal power gives an
  /// estimate) or variable power (muuttuva teho, only a measurement counts).
  List<Widget> _powerSection(BuildContext context, TextTheme text) {
    final type = AppScope.read(context).connection(t.connectionId)?.type;
    final auto = effectivePowerMode(
      TileConfig(type: t.type, read: t.read),
      connType: type,
    );
    final mode = effectivePowerMode(t, connType: type);
    return [
      _section(
        text,
        tx(context, 'Kulutus', 'Power use'),
        tx(
          context,
          'Energiavirta- ja energiaseuranta käyttävät tätä, kun laitteella ei ole omaa tehomittausta.',
          'Used by the energy flow and energy tracking when the device has no power reading of its own.',
        ),
      ),
      SegmentedButton<String>(
        key: const ValueKey('power-mode'),
        segments: [
          ButtonSegment(
            value: 'auto',
            label: Text(
              auto == 'const'
                  ? tx(context, 'Automaattinen (vakio)', 'Automatic (constant)')
                  : tx(
                      context,
                      'Automaattinen (muuttuva)',
                      'Automatic (variable)',
                    ),
            ),
          ),
          ButtonSegment(
            value: 'const',
            label: Text(tx(context, 'Vakioteho', 'Constant power')),
          ),
          ButtonSegment(
            value: 'variable',
            label: Text(tx(context, 'Muuttuva teho', 'Variable power')),
          ),
        ],
        selected: {t.powerMode},
        showSelectedIcon: false,
        onSelectionChanged: (v) => setState(() => t.powerMode = v.first),
      ),
      const SizedBox(height: 10),
      if (mode == 'const') ...[
        TextField(
          key: const ValueKey('nominal-power'),
          controller: _nominal,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: tx(context, 'Nimellisteho (W)', 'Nominal power (W)'),
            hintText: tx(context, 'esim. 2000', 'e.g. 2000'),
            suffixText: 'W',
          ),
          onChanged: (v) {
            final d = double.tryParse(v.replaceAll(',', '.').trim());
            t.nominalW = d != null && d > 0 && d.isFinite ? d : null;
          },
        ),
        const SizedBox(height: 4),
        Text(
          tx(
            context,
            'Kun laite on päällä, sen kulutukseksi arvioidaan tämä teho (esim. lämmitin, sauna, pumppu, valot). Arvio näkyy ≈-merkillä ja kirjataan energiaseurantaan arviona.',
            'While the device is on, its use is estimated as this power (e.g. a heater, sauna, pump or lights). The estimate shows with ≈ and is logged as an estimate.',
          ),
          style: text.bodySmall,
        ),
      ] else
        Text(
          key: const ValueKey('variable-power-note'),
          tx(
            context,
            'Muuttuvatehoisen laitteen (esim. lämpöpumppu, invertteri, latausasema) kulutusta ei arvioida käsin, koska teho vaihtelee. Käytä laitteen omaa tehomittausta tai erillistä mittaria.',
            'A variable-power device (e.g. a heat pump, inverter or charger) is not estimated by hand because its power varies. Use the device\'s own power reading or a separate meter.',
          ),
          style: text.bodySmall,
        ),
    ];
  }

  Widget _section(TextTheme text, String title, String? sub) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleMedium),
        if (sub != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(sub, style: text.bodySmall),
          ),
      ],
    ),
  );

  /// t144u: 0,5 … 4 in half steps (stored as half-units 1…8).
  /// t169u: width 0,5–4 + "Koko leveys" (the whole row); height 0,5–6.
  Widget _sizeDrop(
    String label,
    int half,
    void Function(int) set, {
    int max = 8,
    bool full = false,
  }) => SizedBox(
    width: full ? 150 : 100,
    child: DropdownButtonFormField<int>(
      key: ValueKey('size-$label'),
      isExpanded: true,
      initialValue: full && half == fullWidthW2 ? half : half.clamp(1, max),
      decoration: InputDecoration(labelText: label),
      items: [
        for (var i = 1; i <= max; i++)
          DropdownMenuItem(
            value: i,
            child: Text(halfLabel(i, langOf(context))),
          ),
        if (full)
          DropdownMenuItem(
            key: const ValueKey('size-full'),
            value: fullWidthW2,
            child: Text(halfLabel(fullWidthW2, langOf(context))),
          ),
      ],
      onChanged: (v) => setState(() => set(v ?? 2)),
    ),
  );

  Widget _numField(
    String label,
    num value,
    void Function(num) set, {
    bool pad = true,
    String? helper,
  }) {
    final f = TextFormField(
      initialValue: value is double && value == value.roundToDouble()
          ? value.toInt().toString()
          : value.toString(),
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 4,
      ),
      onChanged: (s) {
        final n = num.tryParse(s.replaceAll(',', '.'));
        if (n != null) set(n);
      },
    );
    return pad
        ? Padding(padding: const EdgeInsets.only(bottom: 18), child: f)
        : f;
  }

  Widget _connectionPicker(
    String? id, {
    required bool camera,
    required void Function(String?) onChanged,
  }) {
    final conns = _conns(camera: camera);
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            isExpanded: true,
            key: ValueKey('cp$id${conns.length}'),
            initialValue: conns.any((c) => c.id == id) ? id : null,
            decoration: InputDecoration(
              labelText: tx(context, 'Yhteys', 'Connection'),
            ),
            items: [
              for (final c in conns)
                DropdownMenuItem(
                  value: c.id,
                  child: Row(
                    children: [
                      Icon(connectionIcon(c.type), size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(c.name, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
            ],
            onChanged: onChanged,
          ),
        ),
        IconButton(
          tooltip: tx(context, 'Uusi yhteys', 'New connection'),
          icon: const Icon(Icons.add_link),
          onPressed: () async {
            final c = await ConnectionsPage.addManual(context);
            if (c != null) onChanged(c.id);
          },
        ),
      ],
    );
  }

  Widget _stepCard(
    String title,
    CommandStep? step,
    void Function(CommandStep?) onChanged, {
    bool withDelay = false,
    Key? key,
  }) {
    final st = AppScope.of(context);
    final con = st.connection(step?.connectionId);
    return Card(
      key: key,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                const Spacer(),
                if (step != null && con != null)
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await st.runStep(
                          step,
                          value: t.type == TileType.slider
                              ? (t.min + t.max) / 2
                              : 1,
                        );
                        if (mounted) {
                          showSnack(
                            context,
                            tx(context, 'Komento lähetetty', 'Command sent'),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          showSnack(
                            context,
                            friendlyText(context, e),
                            error: true,
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.send_outlined, size: 16),
                    label: Text(tx(context, 'Kokeile', 'Try')),
                  ),
                if (step != null)
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => onChanged(null),
                  ),
              ],
            ),
            _connectionPicker(
              step?.connectionId,
              camera: false,
              onChanged: (id) {
                if (id == null) return;
                onChanged(
                  CommandStep(connectionId: id, delayMs: step?.delayMs ?? 0),
                );
              },
            ),
            if (step != null && con != null) ...[
              const SizedBox(height: 10),
              SpecForm(
                key: ValueKey(
                  'cmd${step.connectionId}${identityHashCode(step)}',
                ),
                fields: descriptorFor(con.type).commandFields,
                values: step.spec,
                scope: '${con.type}.cmd',
              ),
              if (withDelay)
                _numField(
                  tx(context, 'Viive ennen (ms)', 'Delay before (ms)'),
                  step.delayMs,
                  (v) => step.delayMs = v.toInt(),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// t149u: grid, axis labels and point markers ("Automaattinen" = shown on ≥2×2 tiles).

  List<Widget> _priceChartSettings(TextTheme text) {
    Widget chips(
      String key,
      List<(String, String)> opts,
      String value,
      void Function(String) set,
    ) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (id, label) in opts)
          ChoiceChip(
            key: ValueKey('$key-$id'),
            label: Text(label),
            selected: value == id,
            onSelected: (_) => setState(() => set(id)),
          ),
      ],
    );
    final conn = AppScope.read(context).connection(t.connectionId);
    final margin =
        double.tryParse(
          '${conn?.settings['margin'] ?? '0'}'.replaceAll(',', '.'),
        ) ??
        0;
    final showVat =
        conn == null ||
        conn.type == 'price' ||
        conn.settings.containsKey('vat');
    final showMargin = margin != 0 || !t.priceIncludeMargin;
    final colorMode = t.priceColorMode;
    return [
      const SizedBox(height: 20),
      Text(tx(context, 'Näyttötapa', 'Display'), style: text.titleSmall),
      const SizedBox(height: 8),
      chips(
        'price-look',
        [
          ('auto', tx(context, 'Pylväät', 'Bars')),
          ('trend', tx(context, 'Trendi + Nyt-viiva', 'Trend + Now line')),
        ],
        t.display == 'trend' ? 'trend' : 'auto',
        (v) => t.display = v,
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: const ValueKey('price-window'),
        initialValue:
            const ['today', '24h', 'auto', '48h'].contains(t.priceWindow)
            ? t.priceWindow
            : 'auto',
        decoration: InputDecoration(
          labelText: tx(context, 'Aikaväli', 'Range'),
        ),
        items: [
          for (final (id, label) in priceWindowChoices(langOf(context)))
            DropdownMenuItem(value: id, child: Text(label)),
        ],
        onChanged: (v) => setState(() => t.priceWindow = v ?? 'auto'),
      ),
      const SizedBox(height: 12),
      Text(tx(context, 'Tarkkuus', 'Resolution'), style: text.titleSmall),
      const SizedBox(height: 8),
      chips(
        'price-resolution',
        [
          ('auto', tx(context, 'Auto', 'Auto')),
          ('15min', tx(context, '15 min', '15 min')),
          ('hourly', tx(context, '1 h', '1 h')),
        ],
        t.priceResolution,
        (v) => t.priceResolution = v,
      ),
      const SizedBox(height: 12),
      Text(tx(context, 'Väritys', 'Colouring'), style: text.titleSmall),
      const SizedBox(height: 8),
      chips(
        'price-color-mode',
        [
          ('auto', tx(context, 'Auto', 'Auto')),
          (
            'relative',
            tx(
              context,
              'Suhteellinen (päivän min–max)',
              'Relative (day min–max)',
            ),
          ),
          ('thresholds', tx(context, 'Kiinteät rajat', 'Absolute thresholds')),
          ('fixed', tx(context, 'Yksi väri', 'Fixed colour')),
        ],
        colorMode,
        (v) {
          t.priceColorMode = v;
          if (v == 'thresholds' && t.thresholds.isEmpty) {
            t.thresholds.addAll(
              defaultPriceThresholds.map((x) => Threshold(x.above, x.color)),
            );
            _rangesGen++;
          }
        },
      ),
      if (colorMode == 'thresholds' ||
          (colorMode == 'auto' && t.display == 'trend')) ...[
        const SizedBox(height: 12),
        _priceColorBands(text),
      ],
      if (colorMode == 'fixed') ...[
        const SizedBox(height: 12),
        _priceLineColor(text),
      ],
      const SizedBox(height: 8),
      ExpansionTile(
        key: const ValueKey('price-advanced'),
        initiallyExpanded: false,
        tilePadding: EdgeInsets.zero,
        title: Text(tx(context, 'Lisäasetukset', 'Advanced settings')),
        children: [
          SwitchListTile(
            key: const ValueKey('price-tomorrow'),
            contentPadding: EdgeInsets.zero,
            value: t.priceTomorrow,
            onChanged: (v) => setState(() => t.priceTomorrow = v),
            title: Text(
              tx(
                context,
                'Näytä huomenna kun saatavilla',
                'Show tomorrow when available',
              ),
            ),
            subtitle: Text(
              tx(
                context,
                'Huomisen hinnat tulevat näkyviin itsestään, kun ne julkaistaan (n. klo 14).',
                'Tomorrow\'s prices appear by themselves once published (around 14:00).',
              ),
            ),
          ),
          if (t.display != 'trend') ...[
            const SizedBox(height: 8),
            Text(
              tx(context, 'Pylvään leveys', 'Bar width'),
              style: text.titleSmall,
            ),
            const SizedBox(height: 8),
            chips(
              'price-bar-width',
              [
                ('auto', tx(context, 'Auto', 'Auto')),
                ('thin', tx(context, 'Ohut', 'Thin')),
                ('medium', tx(context, 'Keskitaso', 'Medium')),
                ('wide', tx(context, 'Leveä', 'Wide')),
              ],
              t.priceBarWidth,
              (v) => t.priceBarWidth = v,
            ),
            // t318u (R523): bars touch by default; a gap only when asked for.
            const SizedBox(height: 8),
            Text(
              tx(context, 'Pylväiden väli', 'Space between bars'),
              style: text.titleSmall,
            ),
            const SizedBox(height: 8),
            chips(
              'price-bar-gap',
              [
                ('none', tx(context, 'Ei väliä', 'None')),
                ('thin', tx(context, 'Ohut väli', 'Thin gap')),
                ('hour', tx(context, 'Tuntien välissä', 'Between hours')),
              ],
              t.priceBarGap,
              (v) => t.priceBarGap = v,
            ),
          ],
          if (t.display == 'trend') ...[
            ..._trendLook(text),
            const SizedBox(height: 8),
            _priceLineColor(text),
          ],
          if (colorMode != 'thresholds' &&
              !(colorMode == 'auto' && t.display == 'trend')) ...[
            const SizedBox(height: 8),
            _priceColorBands(text),
          ],
          SwitchListTile(
            key: const ValueKey('price-show-minmax'),
            contentPadding: EdgeInsets.zero,
            value: t.priceShowMinMax,
            onChanged: (v) => setState(() => t.priceShowMinMax = v),
            title: Text(
              tx(context, 'Min- ja max-merkinnät', 'Min and max markers'),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('price-show-now'),
            contentPadding: EdgeInsets.zero,
            value: t.priceShowNowLine,
            onChanged: (v) => setState(() => t.priceShowNowLine = v),
            title: Text(tx(context, 'Nyt-viiva', 'Now line')),
          ),
          SwitchListTile(
            key: const ValueKey('price-show-stats'),
            contentPadding: EdgeInsets.zero,
            value: t.priceShowStats,
            onChanged: (v) => setState(() => t.priceShowStats = v),
            title: Text(
              tx(
                context,
                'Tilastorivi (nyt, min, ka, max)',
                'Stats row (now, min, avg, max)',
              ),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('price-y-auto'),
            contentPadding: EdgeInsets.zero,
            value: t.priceYMax == null,
            onChanged: (v) => setState(() => t.priceYMax = v ? null : 40),
            title: Text(
              tx(context, 'Y-asteikko automaattinen', 'Automatic y-axis'),
            ),
          ),
          if (t.priceYMax != null)
            _numField(
              tx(
                context,
                'Y-asteikon maksimi (c/kWh)',
                'Y-axis maximum (c/kWh)',
              ),
              t.priceYMax!,
              (v) {
                t.priceYMax = v.toDouble().clamp(1, 10000);
              },
            ),
          if (showVat)
            SwitchListTile(
              key: const ValueKey('price-include-vat'),
              contentPadding: EdgeInsets.zero,
              value: t.priceIncludeVat,
              onChanged: (v) => setState(() => t.priceIncludeVat = v),
              title: Text(tx(context, 'Sisällytä ALV', 'Include VAT')),
            ),
          if (showMargin)
            SwitchListTile(
              key: const ValueKey('price-include-margin'),
              contentPadding: EdgeInsets.zero,
              value: t.priceIncludeMargin,
              onChanged: (v) => setState(() => t.priceIncludeMargin = v),
              title: Text(
                tx(context, 'Sisällytä marginaali', 'Include margin'),
              ),
            ),
        ],
      ),
    ];
  }

  Widget _priceLineColor(TextTheme text) {
    final current = t.priceLineColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tx(context, 'Viivan / kiinteä väri', 'Line / fixed colour'),
          style: text.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              key: const ValueKey('price-line-auto'),
              label: Text(tx(context, 'Teeman väri', 'Theme colour')),
              selected: current == null,
              onSelected: (_) => setState(() => t.priceLineColor = null),
            ),
            for (final c in palette)
              InkWell(
                onTap: () => setState(() => t.priceLineColor = c),
                child: CircleAvatar(
                  radius: 13,
                  backgroundColor: Color(c),
                  child: current == c
                      ? const Icon(Icons.check, size: 14, color: Colors.black)
                      : null,
                ),
              ),
            InkWell(
              key: const ValueKey('price-line-custom'),
              onTap: () async {
                final c = await pickCustomColor(
                  context,
                  Color(current ?? palette.first),
                );
                if (c != null) setState(() => t.priceLineColor = c.toARGB32());
              },
              child: CircleAvatar(
                radius: 13,
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest,
                child: const Icon(Icons.colorize, size: 14),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// t318u (R520): price colour ranges "alle X / X–Y / yli Y" (stored as ≥ thresholds).
  Widget _priceColorBands(TextTheme text) => ColorRangesEditor(
    key: ValueKey('price-ranges-$_rangesGen'),
    thresholds: t.thresholds,
    unit: 'c/kWh',
    presets: priceRangePresets,
    title: tx(context, 'Värialueet (c/kWh)', 'Colour ranges (c/kWh)'),
    noColorLabel: tx(
      context,
      'Ei omaa väriä (suhteellinen taso)',
      'No own colour (relative level)',
    ),
    onChanged: (l) => setState(() => t.thresholds = l),
    onValidity: (ok) => setState(() => _rangesValid = ok),
  );

  List<Widget> _trendLook(TextTheme text) {
    Widget seg(
      String key,
      String label,
      String value,
      List<(String, String)> opts,
      void Function(String) set,
    ) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(width: 130, child: Text(label)),
          SegmentedButton<String>(
            key: ValueKey(key),
            showSelectedIcon: false,
            segments: [
              for (final (v, l) in opts)
                ButtonSegment(value: v, label: Text(l)),
            ],
            selected: {value},
            onSelectionChanged: (v) => setState(() => set(v.first)),
          ),
        ],
      ),
    );
    final auto = ('auto', tx(context, 'Auto', 'Auto'));
    final onOff = [
      auto,
      ('on', tx(context, 'Näytä', 'Show')),
      ('off', tx(context, 'Piilota', 'Hide')),
    ];
    return [
      seg('trend-grid', tx(context, 'Apuviivat', 'Guide lines'), t.trendGrid, [
        auto,
        ('none', tx(context, 'Ei', 'None')),
        ('h', tx(context, 'Vaaka', 'Horizontal')),
        ('full', tx(context, 'Ruudukko', 'Grid')),
      ], (v) => t.trendGrid = v),
      seg(
        'trend-yaxis',
        tx(context, 'Arvoasteikko', 'Value scale'),
        t.trendYAxis,
        onOff,
        (v) => t.trendYAxis = v,
      ),
      seg(
        'trend-xaxis',
        tx(context, 'Aika-akseli', 'Time axis'),
        t.trendXAxis,
        onOff,
        (v) => t.trendXAxis = v,
      ),
      SwitchListTile(
        key: const ValueKey('trend-dots'),
        contentPadding: EdgeInsets.zero,
        title: Text(tx(context, 'Datapisteet viivalla', 'Data point markers')),
        value: t.trendDots,
        onChanged: (v) => setState(() => t.trendDots = v),
      ),
      Text(
        tx(
          context,
          'Auto: akselit ja apuviivat näkyvät, kun ruutu on vähintään 2×2.',
          'Auto: axes and guide lines show when the tile is at least 2×2.',
        ),
        style: text.bodySmall,
      ),
    ];
  }

  /// t150u (simple part): a colour preset and liukuva / jyrkkä; the limits under Edistyneet.
  /// t153u: a dual-lens / multi-channel camera is one device; each tile picks its stream.
  List<Widget> _cameraStreams(TextTheme text) {
    if (t.type != TileType.camera) return const [];
    final c = AppScope.read(context).connection(t.connectionId);
    final list = c?.settings['streams'];
    if (list is! List || list.length < 2) return const [];
    final cur = (t.read['stream'] as num?)?.toInt() ?? 0;
    return [
      const SizedBox(height: 20),
      Text(tx(context, 'Kuvavirta', 'Stream'), style: text.titleSmall),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < list.length; i++)
            ChoiceChip(
              key: ValueKey('camera-stream-$i'),
              label: Text(
                tx(
                  context,
                  'Linssi / kanava ${i + 1}',
                  'Lens / channel ${i + 1}',
                ),
              ),
              selected: cur == i,
              onSelected: (_) => setState(() {
                final snap = list[i] is Map
                    ? (list[i] as Map)['snapshot'] as String?
                    : null;
                t.read = snap != null
                    ? {...t.read, 'stream': i, 'mode': 'snapshot', 'path': snap}
                    : ({...t.read, 'stream': i, 'mode': 'rtsp'}
                        ..remove('path'));
                _readKey++;
              }),
            ),
        ],
      ),
    ];
  }

  Widget _colorPresets(TextTheme text) {
    final lang = langOf(context);
    final current = colorPresets.indexWhere(
      (p) => sameThresholds(p.thresholds, t.thresholds),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tx(context, 'Värit arvon mukaan', 'Colours by value'),
          style: text.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              key: const ValueKey('color-preset-none'),
              label: Text(tx(context, 'Ei', 'None')),
              selected: t.thresholds.isEmpty,
              onSelected: (_) => setState(() {
                t.thresholds.clear();
                _rangesGen++;
              }),
            ),
            for (var i = 0; i < colorPresets.length; i++)
              ChoiceChip(
                key: ValueKey('color-preset-${colorPresets[i].id}'),
                avatar: _gradientDot(colorPresets[i].thresholds),
                label: Text(tr(lang, colorPresets[i].fi, colorPresets[i].en)),
                selected: current == i,
                onSelected: (_) => setState(() {
                  _rangesGen++;
                  t.thresholds
                    ..clear()
                    ..addAll(
                      colorPresets[i].thresholds.map(
                        (x) => Threshold(x.above, x.color),
                      ),
                    );
                }),
              ),
            if (t.thresholds.isNotEmpty && current < 0)
              ChoiceChip(
                label: Text(tx(context, 'Omat rajat', 'Custom')),
                selected: true,
                onSelected: (_) {},
              ),
          ],
        ),
        if (t.thresholds.isNotEmpty) ...[
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            key: const ValueKey('color-smooth'),
            segments: [
              ButtonSegment(
                value: true,
                label: Text(tx(context, 'Liukuva', 'Smooth')),
              ),
              ButtonSegment(
                value: false,
                label: Text(tx(context, 'Jyrkkä', 'Steps')),
              ),
            ],
            selected: {t.colorSmooth},
            onSelectionChanged: (v) => setState(() => t.colorSmooth = v.first),
          ),
          if (!AppScope.read(context).config.advanced)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                tx(
                  context,
                  'Omat rajat ja värit: Asetukset → Edistyneet.',
                  'Own limits and colours: Settings → Advanced.',
                ),
                style: text.bodySmall,
              ),
            ),
        ],
      ],
    );
  }

  Widget _gradientDot(List<Threshold> th) => Container(
    width: 18,
    height: 18,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: LinearGradient(colors: [for (final x in th) Color(x.color)]),
    ),
  );

  List<(String, String)> _stateIconOptions() {
    final options = <String, String>{};
    for (final part in _valueMap.text.split(RegExp(r'[;\n]'))) {
      final at = part.indexOf('=');
      if (at <= 0) continue;
      final key = part.substring(0, at).trim();
      final label = part.substring(at + 1).trim();
      if (key.isNotEmpty) options.putIfAbsent(key, () => label.isEmpty ? key : label);
    }
    if (options.isEmpty && t.type == TileType.toggle) {
      options['on'] = tx(context, 'Päällä', 'On');
      options['off'] = tx(context, 'Pois', 'Off');
    }
    return options.entries.map((e) => (e.key, e.value)).toList();
  }

  List<Widget> _stateIconsEditor(TextTheme text) {
    final options = _stateIconOptions();
    if (options.isEmpty) return const [];
    return [
      const SizedBox(height: 12),
      Text(
        tx(context, 'Tilakohtaiset kuvakkeet', 'Icons for each state'),
        style: text.titleSmall,
      ),
      const SizedBox(height: 4),
      Text(
        tx(
          context,
          'Valitse kuvake jokaiselle nimetylle tilalle. Tyhjä valinta käyttää ruudun yleistä kuvaketta.',
          'Choose an icon for each named state. An empty choice uses the tile’s main icon.',
        ),
        style: text.bodySmall,
      ),
      for (final entry in options)
        ListTile(
          key: ValueKey('state-icon-row-${entry.$1}'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(entry.$2),
          subtitle: Text(entry.$1),
          trailing: Icon(_stateIcon(entry.$1)),
          onTap: () async {
            final current = _stateIconKey(entry.$1);
            final pickerTile = t.copy()..icon = current ?? t.icon;
            final selected = await pickTileIcon(context, pickerTile);
            if (selected == null) return;
            setState(() {
              final icons = Map<String, dynamic>.from(t.read['stateIcons'] as Map? ?? const {});
              if (selected == 'auto') {
                icons.remove(entry.$1);
              } else {
                icons[entry.$1] = selected;
              }
              t.read = {...t.read};
              if (icons.isEmpty) {
                t.read.remove('stateIcons');
              } else {
                t.read['stateIcons'] = icons;
              }
            });
          },
        ),
    ];
  }

  String? _stateIconKey(String state) {
    final icons = t.read['stateIcons'];
    if (icons is! Map) return null;
    final value = icons[state] ?? icons.entries
        .where((entry) => '${entry.key}'.trim().toLowerCase() == state.trim().toLowerCase())
        .firstOrNull?.value;
    return value is String && tileIcons.containsKey(value) ? value : null;
  }

  IconData _stateIcon(String state) => tileIcons[_stateIconKey(state)] ?? iconFor(t);

  /// t318u (R520): any numeric tile's colours as ordered ranges (stored as ≥ thresholds).
  Widget _thresholds(TextTheme text) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: ColorRangesEditor(
      key: ValueKey('value-ranges-$_rangesGen'),
      thresholds: t.thresholds,
      unit: _unit.text.trim(),
      presets: valueRangePresets,
      title: tx(context, 'Värialueet', 'Colour ranges'),
      onChanged: (l) => setState(() => t.thresholds = l),
      onValidity: (ok) => setState(() => _rangesValid = ok),
    ),
  );
}

bool _containsGroup(TileConfig candidate, String targetId, List<TileConfig> tiles, [Set<String>? seen]) {
  if (!isLayoutGroupCard(candidate)) return false;
  final visited = seen ?? <String>{};
  if (!visited.add(candidate.id)) return false;
  final byId = {for (final tile in tiles) tile.id: tile};
  for (final childId in layoutGroupChildren(candidate)) {
    if (childId == targetId) return true;
    final child = byId[childId];
    if (child != null && _containsGroup(child, targetId, tiles, visited)) return true;
  }
  return false;
}

String iconLabel(BuildContext context, String key) {
  final l = tileIconLabels[key];
  if (l == null) return tx(context, 'Automaattinen', 'Automatic');
  return tx(context, l.$1, l.$2);
}

/// Visual icon picker: a grid of icons with names.
Future<String?> pickTileIcon(
  BuildContext context,
  TileConfig t,
) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (c) {
    final cs = Theme.of(c).colorScheme;
    Widget cell(String key, IconData icon, String label) {
      final sel =
          key == t.icon || (key == 'auto' && !tileIcons.containsKey(t.icon));
      return InkWell(
        key: ValueKey('icon-$key'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.pop(c, key),
        child: Container(
          decoration: BoxDecoration(
            color: sel ? cs.primaryContainer : null,
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 28, color: sel ? cs.onPrimaryContainer : null),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(c).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.7,
        ),
        child: GridView.extent(
          shrinkWrap: true,
          maxCrossAxisExtent: 96,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: [
            cell(
              'auto',
              iconFor(TileConfig(type: t.type)),
              tx(c, 'Automaattinen', 'Automatic'),
            ),
            for (final e in tileIcons.entries)
              cell(e.key, e.value, iconLabel(c, e.key)),
          ],
        ),
      ),
    );
  },
);
