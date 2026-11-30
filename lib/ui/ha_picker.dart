import 'package:material_ui/material_ui.dart';

import '../devices/registry.dart';
import '../drivers/ha_catalog.dart';
import '../models/models.dart';
import '../templates/device_templates.dart';
import 'add_device_wizard.dart';
import 'already_added.dart';
import 'app_scope.dart';
import 'ha_connection_flow.dart';

String haDomainLabel(BuildContext context, String d) => switch (d) {
  'light' => tx(context, 'Valot', 'Lights'),
  'switch' => tx(context, 'Kytkimet', 'Switches'),
  'climate' => tx(context, 'Lämpöpumput ja ilmastointi', 'Heat pumps and AC'),
  'sensor' => tx(context, 'Anturit', 'Sensors'),
  'binary_sensor' => tx(context, 'Tila-anturit', 'Binary sensors'),
  'cover' => tx(context, 'Verhot ja ovet', 'Covers and doors'),
  'lock' => tx(context, 'Lukot', 'Locks'),
  'alarm_control_panel' => tx(context, 'Hälytys', 'Alarm'),
  'camera' => tx(context, 'Kamerat', 'Cameras'),
  'fan' => tx(context, 'Puhaltimet', 'Fans'),
  'scene' => tx(context, 'Tilannekuvat', 'Scenes'),
  'script' => tx(context, 'Skriptit', 'Scripts'),
  'button' => tx(context, 'Painikkeet', 'Buttons'),
  'number' || 'input_number' => tx(context, 'Säätimet', 'Number inputs'),
  'input_boolean' => tx(context, 'Apukytkimet', 'Helper toggles'),
  'automation' => tx(context, 'Automaatiot', 'Automations'),
  'media_player' => tx(context, 'Mediasoittimet', 'Media players'),
  'vacuum' => tx(context, 'Robotti-imurit', 'Robot vacuums'),
  'valve' => tx(context, 'Venttiilit', 'Valves'),
  'humidifier' => tx(context, 'Ilmankostuttimet', 'Humidifiers'),
  _ => d,
};

bool _haDimmable(HaEntity e) {
  final modes = e.attributes['supported_color_modes'];
  return e.domain == 'light' &&
      ((modes is List && modes.any((m) => m != 'onoff')) || e.attributes['brightness'] != null);
}

String _defaultHaPresentation(BuildContext context, HaEntity e) =>
    haPresentationOptions(context, e).first.$1;

List<(String, String)> haPresentationOptions(BuildContext context, HaEntity e) {
  if (e.domain == 'light') {
    return [
      ('switch', tx(context, 'Kytkin · päälle ja pois', 'Switch · on and off')),
      if (_haDimmable(e)) ('slider', tx(context, 'Himmennin · kirkkauden liukusäädin', 'Dimmer · brightness slider')),
      ('button', tx(context, 'Painike · sytytä valo', 'Button · turn the light on')),
      ('icon', tx(context, 'Tilakuvake · oma kuvake päälle ja pois -tiloille', 'State icon · different icons for on and off')),
      ('value', tx(context, 'Tila tekstinä · päälle tai pois', 'State text · on or off')),
    ];
  }
  if (e.domain == 'binary_sensor' ||
      (e.domain == 'sensor' &&
          e.unit.isEmpty &&
          double.tryParse(e.state.replaceAll(',', '.')) == null)) {
    return [
      ('default', tx(context, 'Anturikortti', 'Sensor tile')),
      ('icon', tx(context, 'Tilakuvake · oma kuvake kummallekin tilalle', 'State icon · different icon for each state')),
      ('value', tx(context, 'Tila tekstinä', 'State as text')),
    ];
  }
  if (e.domain == 'sensor' &&
      (e.deviceClass == 'temperature' ||
          e.unit.isNotEmpty ||
          double.tryParse(e.state.replaceAll(',', '.')) != null)) {
    return [
      ('value', tx(context, 'Numero', 'Number')),
      ('gauge', tx(context, 'Mittari', 'Gauge')),
      ('trend', tx(context, 'Trendi', 'Trend')),
      ('gauge_trend', tx(context, 'Mittari ja trendi', 'Gauge and trend')),
    ];
  }
  if (e.domain == 'switch' || e.domain == 'input_boolean') {
    return [
      ('switch', tx(context, 'Kytkin · ohjaa päälle ja pois', 'Switch · control on and off')),
      ('button', tx(context, 'Painike · kytke päälle', 'Button · turn on')),
      ('icon', tx(context, 'Tilakuvake · oma kuvake päälle ja pois -tiloille', 'State icon · different icons for on and off')),
      ('value', tx(context, 'Tila tekstinä', 'State as text')),
    ];
  }
  if (e.domain == 'fan') {
    final supportsSpeed = e.attributes['percentage'] != null ||
        e.attributes['percentage_step'] != null ||
        e.attributes['percentageStep'] != null;
    return [
      ('switch', tx(context, 'Kytkin · puhallin päälle ja pois', 'Switch · fan on and off')),
      if (supportsSpeed) ('slider', tx(context, 'Nopeus · liukusäädin', 'Speed · slider')),
      ('icon', tx(context, 'Tilakuvake · oma kuvake päälle ja pois -tiloille', 'State icon · different icon for each state')),
      ('value', tx(context, 'Tila tekstinä', 'State as text')),
    ];
  }
  if (e.domain == 'cover') {
    final features = (e.attributes['supported_features'] as num?)?.toInt() ?? 0;
    final supportsPosition =
        e.attributes['current_position'] != null || (features & 4) != 0;
    return [
      ('switch', tx(context, 'Avaa ja sulje', 'Open and close')),
      if (supportsPosition) ('slider', tx(context, 'Asento · liukusäädin', 'Position · slider')),
      ('icon', tx(context, 'Tilakuvake · auki tai kiinni', 'State icon · open or closed')),
      ('value', tx(context, 'Tila tekstinä', 'State as text')),
    ];
  }
  if (e.domain == 'number' || e.domain == 'input_number') {
    return [
      ('slider', tx(context, 'Liukusäädin', 'Slider')),
      ('value', tx(context, 'Numero', 'Number')),
      ('gauge', tx(context, 'Mittari', 'Gauge')),
      ('trend', tx(context, 'Trendi', 'Trend')),
    ];
  }
  return const [];
}

/// Pick Home Assistant entities -> tiles. Searchable, filter by room and type, suggestions first.
/// Never imports everything; can be reopened later (Settings → Home Assistant).
class HaEntityPickerPage extends StatefulWidget {
  const HaEntityPickerPage({
    super.key,
    required this.connection,
    this.dashboard,
    this.loader,
    this.initialQuery,
  });
  final ConnectionConfig connection;

  /// Prefilled search (t155u: "Käytä Home Assistantin kautta" opens with e.g. "airfi").
  final String? initialQuery;
  final Dashboard? dashboard;
  final Future<HaCatalog> Function()? loader;

  @override
  State<HaEntityPickerPage> createState() => _HaEntityPickerPageState();
}

class _HaEntityPickerPageState extends State<HaEntityPickerPage> {
  static const _haAreasDestination = '__ha_areas__';
  static const _chooseDestination = '__choose_room__';
  HaCatalog? cat;
  String? error;
  String query = '';
  String? area; // null = all rooms, '' = no room
  String? domain;
  bool showAll = false;
  bool showAlreadyAdded = false;
  String destination = _haAreasDestination;
  final selected = <String>{};
  bool adding = false;
  late final _searchCtl = TextEditingController(
    text: widget.initialQuery ?? '',
  );

  @override
  void initState() {
    super.initState();
    query = widget.initialQuery ?? '';
    // If the picker was opened from a Molaplan room, keep imported entities in that room by
    // default. HA areas remain available as an explicit destination for users who want them.
    final rooms = AppScope.read(context).config.dashboards;
    destination = widget.dashboard?.id ??
        (rooms.isEmpty ? _haAreasDestination : _chooseDestination);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      error = null;
      cat = null;
    });
    final c = widget.connection;
    try {
      final r =
          await (widget.loader?.call() ??
              fetchHaCatalog(
                '${c.settings['baseUrl'] ?? ''}',
                c.secrets['token'] ?? '',
                allowSelfSigned: c.settings['allowSelfSigned'] == true,
              ));
      if (mounted) setState(() => cat = r);
    } catch (e) {
      if (!mounted) return;
      setState(
        () => error = '$e' == '401'
            ? tx(
                context,
                'Tunnus (token) ei kelpaa. Luo uusi Home Assistantissa.',
                'The token is not accepted. Create a new one in Home Assistant.',
              )
            : tx(
                context,
                'Home Assistantiin ei saatu yhteyttä. Tarkista osoite.',
                'Could not reach Home Assistant. Check the address.',
              ),
      );
    }
  }

  int _hueLights(HaCatalog c) => c.entities
      .where((e) => e.platform == 'hue' && e.entityId.startsWith('light.'))
      .length;

  bool _hasHue() => AppScope.read(context).config.connections.any(
    (x) =>
        x.type == 'http' &&
        x.name == 'Hue' &&
        (x.secrets['token'] ?? '').isNotEmpty,
  );

  Set<String> _existing() {
    final st = AppScope.read(context);
    return {
      for (final d in st.config.dashboards)
        for (final t in d.tiles)
          for (final entity in cat?.entities ?? const <HaEntity>[])
            if (_tileUsesEntity(t, entity.entityId)) entity.entityId,
    };
  }

  bool _tileUsesEntity(TileConfig tile, String entityId) {
    bool contains(dynamic value) {
      if (value is Map) {
        return value.entries.any((entry) =>
            (entry.key == 'entityId' && '${entry.value}' == entityId) || contains(entry.value));
      }
      if (value is Iterable) return value.any(contains);
      return false;
    }

    if (tile.connectionId == widget.connection.id &&
        (contains(tile.read) || contains(tile.commands.map((command) => command.spec)) ||
            (tile.onCommand != null && contains(tile.onCommand!.spec)) ||
            (tile.offCommand != null && contains(tile.offCommand!.spec)))) {
      return true;
    }
    // HA camera proxy tiles use a dedicated bearer connection. Match their stored source HA
    // connection id; entity names and proxy paths can be identical on separate HA servers.
    if (tile.type != TileType.camera ||
        '${tile.read['path'] ?? ''}' != '/api/camera_proxy_stream/$entityId') {
      return false;
    }
    if (tile.read['haConnectionId'] == widget.connection.id &&
        tile.read['entityId'] == entityId) {
      return true;
    }
    // Existing installations predate the explicit HA id on camera tiles. Recover their source
    // conservatively by checking the dedicated camera connection's server and bearer token.
    // Never identify an old camera tile by entity name alone: another HA server may use it too.
    final cameraConnection = AppScope.read(context).connection(tile.connectionId);
    if (cameraConnection?.type != 'camera') return false;
    String origin(dynamic value) {
      final uri = Uri.tryParse('${value ?? ''}');
      return uri?.hasScheme == true && uri?.host.isNotEmpty == true
          ? '${uri!.scheme.toLowerCase()}://${uri.host.toLowerCase()}:${uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80)}'
          : '';
    }
    final cameraOrigin = origin(cameraConnection!.settings['baseUrl']);
    final haOrigin = origin(widget.connection.settings['baseUrl']);
    final sameServer = cameraOrigin.isNotEmpty && cameraOrigin == haOrigin;
    final oldToken = cameraConnection.secrets['token'] ?? '';
    final haToken = widget.connection.secrets['token'] ?? '';
    return sameServer && oldToken.isNotEmpty && oldToken == haToken;
  }

  /// Detaches a moved tile from container cards left in its old room. These cards store child
  /// IDs rather than owning the child tiles; without this cleanup a stack/grid would keep an ID
  /// that no longer exists in the room and render as an empty card. Removing a condition source
  /// also invalidates its conditional card, so remove that card and propagate the removal through
  /// any parent groups.
  Future<void> _detachFromRoomGroups(Dashboard room, String movedTileId) async {
    final st = AppScope.read(context);
    final removedIds = <String>{movedTileId};
    var changed = false;
    var discovered = true;
    while (discovered) {
      discovered = false;
      final removeGroups = <String>{};
      final updates = <TileConfig>[];
      for (final group in room.tiles.where(isLayoutGroupCard).toList()) {
        final children = layoutGroupChildren(group);
        final nextChildren = children.where((id) => !removedIds.contains(id)).toList();
        final conditionLost = isConditionalCard(group) && removedIds.contains(group.read['conditionTile']);
        if (nextChildren.length == children.length && !conditionLost) continue;
        changed = true;
        if (conditionLost || nextChildren.isEmpty) {
          removeGroups.add(group.id);
          if (removedIds.add(group.id)) discovered = true;
        } else {
          updates.add(group.copy()..read = {...group.read, 'children': nextChildren});
        }
      }
      if (removeGroups.isNotEmpty) {
        room.tiles.removeWhere((tile) => removeGroups.contains(tile.id));
      }
      for (final updated in updates) {
        final index = room.tiles.indexWhere((tile) => tile.id == updated.id);
        if (index >= 0) room.tiles[index] = updated;
      }
    }
    if (changed) {
      await st.save();
      st.notifyListeners();
    }
  }

  Future<void> _add() async {
    if (destination == _chooseDestination) return;
    final st = AppScope.read(context);
    final c = cat!;
    final lang = st.lang;
    setState(() => adding = true);
    final picked = c.entities
        .where((e) => selected.contains(e.entityId))
        .toList();
    final presentationEntities = picked.where((e) => haPresentationOptions(context, e).length > 1).toList();
    final presentationByEntity = <String, String>{};
    if (presentationEntities.isNotEmpty) {
      final choices = {
        for (final e in presentationEntities)
          e.entityId: _defaultHaPresentation(context, e),
      };
      final selectedChoices = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(tx(context, 'Valitse ruudun esitystapa', 'Choose how each tile is shown')),
            content: SizedBox(
              width: 500,
              child: ListView(
                shrinkWrap: true,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(tx(
                      context,
                      'Valinta määrittää, näytetäänkö tieto tekstinä, kuvakkeena, mittarina vai trendinä.',
                      'Choose whether the information appears as text, an icon, a gauge or a trend.',
                    )),
                  ),
                  for (final entity in presentationEntities)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('ha-presentation-${entity.entityId}'),
                        initialValue: choices[entity.entityId],
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: entity.name,
                          isDense: true,
                        ),
                        items: [for (final (value, label) in haPresentationOptions(context, entity))
                          DropdownMenuItem(value: value, child: Text(label))],
                        onChanged: (value) {
                          if (value != null) setDialogState(() => choices[entity.entityId] = value);
                        },
                      ),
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
                key: const ValueKey('ha-presentation-continue'),
                onPressed: () => Navigator.pop(dialogContext, Map<String, String>.of(choices)),
                child: Text(tx(context, 'Jatka', 'Continue')),
              ),
            ],
          ),
        ),
      );
      if (selectedChoices == null || !mounted) {
        if (mounted) setState(() => adding = false);
        return;
      }
      presentationByEntity.addAll(selectedChoices);
    }
    final cam = picked.any((e) => e.domain == 'camera')
        ? ConnectionConfig(
            name: 'Home Assistant – ${tx(context, 'kamerat', 'cameras')}',
            type: 'camera',
            settings: {
              'baseUrl': widget.connection.settings['baseUrl'],
              'auth': 'bearer',
            },
            secrets: {'token': widget.connection.secrets['token'] ?? ''},
          )
        : null;
    // Entities without an area go to the view the user came from (or 'Koti') – never to a new
    // integration-named view (t138u).
    final home =
        widget.dashboard ??
        st.config.dashboards
            .where((x) => x.name == tx(context, 'Koti', 'Home'))
            .firstOrNull ??
        st.config.dashboards.first;
    final chosenRoom = destination == _haAreasDestination
        ? null
        : st.config.dashboards.where((x) => x.id == destination).firstOrNull;
    var movedCount = 0;
    var moveFailedCount = 0;
    final alreadyInDestination = <String>{};
    if (chosenRoom != null) {
      for (final entity in picked) {
        final existingTiles = [
          for (final room in st.config.dashboards)
            if (room.tiles.any((tile) => _tileUsesEntity(tile, entity.entityId)))
              for (final tile in room.tiles)
                if (_tileUsesEntity(tile, entity.entityId))
                  (room, tile),
        ];
        if (existingTiles.isEmpty) continue;
        // If the destination already has this entity, leave other copies alone. Otherwise move
        // one existing tile; moving every match can create duplicates in a room, and importing a
        // fresh copy after a failed move hides the original tile and its custom presentation.
        final destinationMatch = existingTiles
            .where((entry) => entry.$1.id == chosenRoom.id)
            .firstOrNull;
        if (destinationMatch != null) {
          alreadyInDestination.add(entity.entityId);
          continue;
        }
        final (sourceRoom, sourceTile) = existingTiles.first;
        if (await st.moveTileToRoom(sourceTile, from: sourceRoom, to: chosenRoom)) {
          movedCount++;
          await _detachFromRoomGroups(sourceRoom, sourceTile.id);
        } else {
          moveFailedCount++;
        }
        alreadyInDestination.add(entity.entityId);
      }
    }
    final toImport = picked.where((entity) => !alreadyInDestination.contains(entity.entityId)).toList();
    final groups = <String?, List<HaEntity>>{};
    for (final e in toImport) {
      groups.putIfAbsent(
        chosenRoom != null ? null : e.areaName,
        () => [],
      ).add(e);
    }
    var count = 0;
    final created = <Dashboard>[];
    for (final g in groups.entries) {
      Dashboard? d = chosenRoom ?? home;
      if (chosenRoom == null && g.key != null) {
        final areaName = g.key!.trim();
        d = st.config.dashboards
            .where((x) =>
                x.placeId == home.placeId &&
                x.name.trim().toLowerCase() == areaName.toLowerCase())
            .firstOrNull;
        // Older imports created a dashboard from the HA area name without assigning it to a
        // physical place. Attach that room to this import's place so it appears in the room row,
        // stays editable, and its devices are visible in the place view.
        if (d == null) {
          final legacy = st.config.dashboards
              .where((x) =>
                  x.placeId == null &&
                  x.name.trim().toLowerCase() == areaName.toLowerCase())
              .firstOrNull;
          if (legacy != null && home.placeId != null) {
            await st.setDashboardPlace(legacy, home.placeId);
            d = legacy;
          }
        }
        if (d == null) {
          final only = st.config.dashboards.length == 1 &&
              st.config.dashboards.first.tiles.isEmpty &&
              st.config.dashboards.first.placeId == home.placeId &&
              !groups.containsKey(null);
          if (only) {
            // Reuse the empty default room as the first imported HA room.
            d = st.config.dashboards.first;
            await st.renameDashboard(d, areaName);
          } else {
            d = await st.addDashboard(areaName, placeId: home.placeId);
            created.add(d);
          }
        }
      }
      final tiles = haTilesForPicked(
        g.value,
        widget.connection.id,
        lang,
        cameraConnId: cam?.id,
        all: c.entities,
        presentationByEntity: presentationByEntity,
      );
      count += tiles.length;
      await st.applyTemplate(TemplateResult([?cam], tiles), into: d);
    }
    // Never leave an empty auto-created view behind.
    for (final d in created.where((d) => d.tiles.isEmpty)) {
      await st.deleteDashboard(d);
    }
    if (!mounted) return;
    showSnack(
      context,
      tx(
        context,
        '$count ruutua lisätty · $movedCount siirretty${moveFailedCount > 0 ? ' · $moveFailedCount siirto epäonnistui' : ''}',
        '$count tiles added · $movedCount moved${moveFailedCount > 0 ? ' · $moveFailedCount could not be moved' : ''}',
      ),
    );
    // This page is normally pushed from a room, but keeping the picker usable as a root page
    // (e.g. deep links/tests) must not assert when there is no route to pop.
    if (Navigator.canPop(context)) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final st = AppScope.of(context);
    final molaplanRooms = st.config.dashboards;
    final c = cat;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tx(
            context,
            'Valitse Home Assistantin laitteet',
            'Pick Home Assistant devices',
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(child: HaRouteChip(connection: widget.connection)),
          ),
        ],
      ),
      body: error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _load,
                      child: Text(tx(context, 'Yritä uudelleen', 'Try again')),
                    ),
                  ],
                ),
              ),
            )
          : c == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(tx(context, 'Haetaan laitteita…', 'Loading devices…')),
                ],
              ),
            )
          : _list(context, c, text),
      bottomNavigationBar: c == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('ha-destination'),
                            initialValue: destination,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: tx(
                                context,
                                'Lisää valitut laitteet huoneeseen',
                                'Add selected devices to a room',
                              ),
                              isDense: true,
                            ),
                            items: [
                              if (widget.dashboard == null && molaplanRooms.isNotEmpty)
                                DropdownMenuItem(
                                  value: _chooseDestination,
                                  child: Text(tx(context, 'Valitse paikka ja huone', 'Choose a place and room')),
                                ),
                              DropdownMenuItem(
                                value: _haAreasDestination,
                                child: Text(
                                  tx(
                                    context,
                                    'HA-alueen mukaan',
                                    'Match Home Assistant areas',
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              for (final room in molaplanRooms)
                                DropdownMenuItem(
                                  value: room.id,
                                  key: ValueKey('ha-destination-room-${room.id}'),
                                  child: Text(
                                    room.placeId == null
                                        ? room.name
                                        : '${st.place(room.placeId)?.name ?? ''} · ${room.name}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => destination = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          key: const ValueKey('ha-add'),
                          onPressed: selected.isEmpty || adding || destination == _chooseDestination ? null : _add,
                          icon: const Icon(Icons.add),
                          label: Text(
                            tx(
                              context,
                              'Lisää ${selected.length}',
                              'Add ${selected.length}',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tx(
                        context,
                        destination == _haAreasDestination
                            ? 'HA-alueen mukaan valinta etsii tai luo vastaavan huoneen.'
                            : 'Valinta tuo laitteet valittuun Molaplan-huoneeseen. Aiemmin tuodut laitteet siirretään tänne.',
                        destination == _haAreasDestination
                            ? 'Matching Home Assistant areas finds or creates the corresponding room.'
                            : 'Selected devices go to this Molaplan room. Previously imported devices are moved here.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _list(BuildContext context, HaCatalog c, TextTheme text) {
    final existing = _existing();
    final raw = c.filter(
      query: query,
      area: area,
      domain: domain,
      showAll: showAll,
    );
    final addedCount = raw.where((e) => existing.contains(e.entityId)).length;
    final items = showAlreadyAdded
        ? raw
        : [
            for (final e in raw)
              if (!existing.contains(e.entityId)) e,
          ];
    final hiddenCount = showAll
        ? 0
        : c.entities.where((e) => e.technical).length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            key: const ValueKey('ha-search'),
            controller: _searchCtl,
            onChanged: (v) => setState(() => query = v),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: tx(
                context,
                'Hae nimellä tai tunnuksella',
                'Search by name or id',
              ),
              isDense: true,
            ),
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              if (c.areas.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: DropdownButton<String?>(
                    key: const ValueKey('ha-area'),
                    value: area,
                    hint: Text(tx(context, 'HA-alue: kaikki', 'HA area: all')),
                    items: [
                      DropdownMenuItem(
                        value: null,
                        child: Text(tx(context, 'HA-alue: kaikki', 'HA area: all')),
                      ),
                      for (final a in c.areas)
                        DropdownMenuItem(value: a.id, child: Text(a.name)),
                      DropdownMenuItem(
                        value: '',
                        child: Text(tx(context, 'Ei huonetta', 'No room')),
                      ),
                    ],
                    onChanged: (v) => setState(() => area = v),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Text(tx(context, 'Kaikki', 'All')),
                  selected: domain == null,
                  onSelected: (_) => setState(() => domain = null),
                ),
              ),
              for (final d in c.domains)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    key: ValueKey('ha-domain-$d'),
                    label: Text(haDomainLabel(context, d)),
                    selected: domain == d,
                    onSelected: (_) =>
                        setState(() => domain = domain == d ? null : d),
                  ),
                ),
            ],
          ),
        ),
        if (_hueLights(c) > 0 && !_hasHue())
          Card(
            key: const ValueKey('ha-hue-direct'),
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: ListTile(
              leading: const Icon(Icons.lightbulb_outline),
              title: Text(
                tx(
                  context,
                  '${_hueLights(c)} valoa on Philips Hue -valoja',
                  '${_hueLights(c)} lights are Philips Hue lights',
                ),
              ),
              subtitle: Text(
                tx(
                  context,
                  'Suoraan Hue-sillan kautta ne toimivat nopeammin ja ilman Home Assistantia.',
                  'Directly through the Hue Bridge they respond faster and work without Home Assistant.',
                ),
              ),
              trailing: TextButton(
                key: const ValueKey('ha-hue-direct-add'),
                onPressed: () {
                  final p = providerById('hue');
                  if (p == null) return;
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AddDeviceWizard(
                        provider: p,
                        dashboard: widget.dashboard,
                      ),
                    ),
                  );
                },
                child: Text(tx(context, 'Lisää Hue-silta', 'Add Hue Bridge')),
              ),
            ),
          ),
        SwitchListTile(
          key: const ValueKey('ha-show-all'),
          dense: true,
          value: showAll,
          onChanged: (v) => setState(() => showAll = v),
          title: Text(tx(context, 'Näytä kaikki', 'Show all')),
          subtitle: hiddenCount == 0
              ? null
              : Text(
                  tx(
                    context,
                    '$hiddenCount teknistä kohdetta piilotettu (diagnostiikka, asetukset, päivitykset)',
                    '$hiddenCount technical items hidden (diagnostics, configuration, updates)',
                  ),
                ),
        ),
        if (addedCount > 0)
          ShowAlreadyAddedToggle(
            count: addedCount,
            value: showAlreadyAdded,
            onChanged: (v) => setState(() => showAlreadyAdded = v),
          ),
        if (!c.registryOk)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              tx(
                context,
                'Huoneita ei saatu luettua – näytetään laitteet ilman huoneita.',
                'Rooms could not be read – showing devices without rooms.',
              ),
              style: text.bodySmall,
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: (raw.isNotEmpty && addedCount == raw.length)
                      ? const AllAlreadyAddedNotice()
                      : Text(tx(context, 'Ei osumia', 'No matches')),
                )
              : ListView.builder(
                  key: const ValueKey('ha-list'),
                  itemCount: items.length,
                  itemExtent: 64,
                  itemBuilder: (context, i) {
                    final e = items[i];
                    final added = existing.contains(e.entityId);
                    final state = e.state.isEmpty
                        ? ''
                        : ' · ${e.state}${e.unit.isEmpty ? '' : ' ${e.unit}'}';
                    return CheckboxListTile(
                      key: ValueKey('ha-${e.entityId}'),
                      // Never pre-check already-added; a duplicate needs a deliberate tick (t340u).
                      value: selected.contains(e.entityId),
                      onChanged: (v) => setState(
                        () => v == true
                            ? selected.add(e.entityId)
                            : selected.remove(e.entityId),
                      ),
                      title: Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        added
                            ? '${e.entityId} · ${alreadyAddedBadge(tr: (fi, en) => tx(context, fi, en))}'
                            : '${e.entityId}${e.areaName == null ? '' : ' · ${e.areaName}'}$state',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
