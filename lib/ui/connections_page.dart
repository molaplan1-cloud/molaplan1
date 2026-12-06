import 'dart:async';

import '../templates/device_templates.dart';

import 'package:material_ui/material_ui.dart';

import '../core/fields.dart';
import '../drivers/registry.dart';
import '../devices/ha_routes.dart';
import '../models/models.dart';
import 'account_nudge.dart';
import 'channel_repair.dart';
import 'tile_route_badge.dart';
import 'place_status.dart';
import '../devices/rtsp_route.dart' show CameraLoginResult;
import '../state/app_state.dart';
import '../state/place_locator.dart';
import 'app_scope.dart';
import 'ha_connection_flow.dart';
import 'ha_picker.dart';
import 'guides_page.dart';
import 'heatpump_pages.dart';
import 'heatpump_import.dart';
import 'error_box.dart';
import 'modbus_scan_page.dart';
import 'spec_form.dart';
import 'template_gallery.dart';
import 'notify_prefs.dart';

IconData connectionIcon(String type) => switch (type) {
  'http' => Icons.http,
  'mqtt' => Icons.hub_outlined,
  'modbus' => Icons.settings_input_component_outlined,
  'homeassistant' => Icons.home_outlined,
  'camera' => Icons.videocam_outlined,
  'websocket' => Icons.swap_horiz,
  'tcp' => Icons.cable,
  'udp' => Icons.podcasts,
  'ir' => Icons.settings_remote_outlined,
  'ntfy' => Icons.send_outlined,
  'ntfy_device' => Icons.settings_remote_outlined,
  _ => Icons.device_hub,
};

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({super.key});

  /// Opens the device template gallery (the easy way).
  static Future<bool?> addNew(BuildContext context, {Dashboard? dashboard}) async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => TemplateGalleryPage(dashboard: dashboard)),
    );
    if (added == true && context.mounted) await maybePromptAccount(context);
    return added;
  }

  /// Raw connection type picker (for experts / "other device").
  static Future<ConnectionConfig?> addManual(BuildContext context) async {
    final lang = AppScope.read(context).lang;
    final type = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                tx(context, 'Valitse yhteystyyppi', 'Choose connection type'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final d in driverDescriptors)
              ListTile(
                leading: Icon(connectionIcon(d.type)),
                title: Text(d.label(lang)),
                onTap: () => Navigator.pop(c, d.type),
              ),
          ],
        ),
      ),
    );
    if (type == null || !context.mounted) return null;
    final c = ConnectionConfig(name: descriptorFor(type).label(lang), type: type);
    return Navigator.push<ConnectionConfig>(
      context,
      MaterialPageRoute(builder: (_) => ConnectionEditor(initial: c, isNew: true)),
    );
  }

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

/// One list row: a section header or a connection.
typedef _Row = ({String? header, String? sub, ConnectionConfig? con, String key});

class _ConnectionsPageState extends State<ConnectionsPage> {
  bool _selecting = false;
  final Set<String> _selected = {};

  /// MPL-34: connections grouped per place, then by how they are reached right now.
  List<_Row> _rows(BuildContext context, AppState st) {
    final rows = <_Row>[];
    final shown = <String>{};
    void group(List<ConnectionConfig> list, String keyPrefix, String? bridgeName) {
      final groups = <RouteGroup, List<ConnectionConfig>>{};
      for (final c in list) {
        (groups[routeGroupFor(st, c)] ??= []).add(c);
      }
      for (final g in RouteGroup.values) {
        final items = groups[g];
        if (items == null || items.isEmpty) continue;
        rows.add((header: null, sub: routeGroupLabel(context, g, bridgeName: bridgeName), con: null, key: 'connections-group-$keyPrefix-${g.name}'));
        for (final c in items) {
          rows.add((header: null, sub: null, con: c, key: c.id));
        }
      }
    }

    if (st.config.places.isEmpty) {
      group(st.config.connections, 'all', null);
      return rows;
    }
    for (final p in st.config.places) {
      final list = st.connectionsInPlace(p.id).where((c) => shown.add(c.id)).toList();
      if (list.isEmpty) continue;
      final here = st.currentPlace?.id == p.id;
      rows.add((
        header: '${st.placeName(p)}${here ? ' · ${tx(context, 'olet täällä', 'you are here')}' : ''}',
        sub: bridgeWhereText(context, st, p),
        con: null,
        key: 'connections-place-${p.id}',
      ));
      group(list, p.id, st.placeBridgeName(p));
    }
    final rest = st.config.connections.where((c) => !shown.contains(c.id)).toList();
    if (rest.isNotEmpty) {
      rows.add((header: tx(context, 'Ei paikkaa', 'No place'), sub: null, con: null, key: 'connections-place-none'));
      group(rest, 'none', null);
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final conns = st.config.connections;
    final rows = _rows(context, st);
    _selected.removeWhere((id) => st.connection(id) == null);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selecting
              ? tx(context, 'Valittu ${_selected.length}', '${_selected.length} selected')
              : tx(context, 'Yhteydet', 'Connections'),
        ),
        actions: [
          if (conns.isNotEmpty && st.config.places.isNotEmpty)
            TextButton(
              key: const ValueKey('connections-select'),
              onPressed: () => setState(() {
                _selecting = !_selecting;
                _selected.clear();
              }),
              child: Text(_selecting ? tx(context, 'Valmis', 'Done') : tx(context, 'Valitse', 'Select')),
            ),
        ],
      ),
      bottomNavigationBar: _selecting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  key: const ValueKey('connections-move-selected'),
                  onPressed: _selected.isEmpty
                      ? null
                      : () async {
                          final moved = await showMoveToPlaceDialog(context, Set.of(_selected));
                          if (moved && mounted) {
                            setState(() {
                              _selecting = false;
                              _selected.clear();
                            });
                          }
                        },
                  icon: const Icon(Icons.home_work_outlined),
                  label: Text(tx(context, 'Siirrä toiseen paikkaan…', 'Move to another place…')),
                ),
              ),
            )
          : null,
      floatingActionButton: _selecting
          ? null
          : FloatingActionButton.extended(
              onPressed: () => ConnectionsPage.addNew(context),
              icon: const Icon(Icons.add),
              label: Text(tx(context, 'Uusi yhteys', 'New connection')),
            ),
      body: conns.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  tx(
                    context,
                    'Ei yhteyksiä vielä. Lisää laite tai palvelu, esim. IV-kone (Modbus), Home Assistant tai kamera.',
                    'No connections yet. Add a device or service, e.g. ventilation unit (Modbus), Home Assistant or a camera.',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (c, i) {
                final row = rows[i];
                final con = row.con;
                if (con == null) {
                  final theme = Theme.of(c);
                  return Padding(
                    key: ValueKey(row.key),
                    padding: EdgeInsets.fromLTRB(4, row.header != null ? 12 : 4, 4, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (row.header != null) Text(row.header!, style: theme.textTheme.titleMedium),
                        if (row.sub != null)
                          Text(
                            row.sub!,
                            style: row.header != null ? theme.textTheme.bodySmall : theme.textTheme.labelLarge,
                          ),
                      ],
                    ),
                  );
                }
                final s = con.settings;
                final addr = s.str('baseUrl', s.str('host', s.str('url')));
                final route = liveRouteFor(st, con);
                final routeLabel = route == null
                    ? null
                    : liveRouteMessage(c, route, bridgeName: liveRouteBridgeName(st, con));
                return Card(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        key: ValueKey('connection-tile-${con.id}'),
                        leading: _selecting
                            ? Checkbox(
                                key: ValueKey('connection-select-${con.id}'),
                                value: _selected.contains(con.id),
                                onChanged: (v) => setState(() => v == true ? _selected.add(con.id) : _selected.remove(con.id)),
                              )
                            : Icon(connectionIcon(con.type)),
                        title: Text(con.name),
                        subtitle: Text(
                          [
                            descriptorFor(con.type).label(st.lang),
                            if (addr.isNotEmpty) addr,
                            ?routeLabel,
                          ].join(' · '),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (con.type == 'homeassistant') HaRouteChip(connection: con),
                            if (route != null)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: TileRouteBadge(
                                  key: ValueKey('connection-route-${con.id}'),
                                  route: route,
                                  bridgeName: liveRouteBridgeName(st, con),
                                  iconOnly: true,
                                ),
                              ),
                            const Icon(Icons.chevron_right),
                          ],
                        ),
                        onTap: _selecting
                            ? () => setState(() => _selected.contains(con.id) ? _selected.remove(con.id) : _selected.add(con.id))
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => ConnectionEditor(initial: con.copy())),
                              ),
                        onLongPress: st.config.places.isEmpty
                            ? null
                            : () => setState(() {
                                _selecting = true;
                                _selected.add(con.id);
                              }),
                      ),
                      ChannelRepairBanner(key: ValueKey('repair-${con.id}'), connection: con),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class ConnectionEditor extends StatefulWidget {
  const ConnectionEditor({super.key, required this.initial, this.isNew = false});
  final ConnectionConfig initial;
  final bool isNew;

  @override
  State<ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEditorState extends State<ConnectionEditor> {
  late ConnectionConfig c = widget.initial;
  late final Map<String, dynamic> values = c.all;
  late final _name = TextEditingController(text: c.name);
  int _formKey = 0;
  bool _testing = false;
  String? _result;
  Object? _error;

  @override
  void initState() {
    super.initState();
    // Older forms wrote the plain MQTT port as an explicit value. Show the TLS default
    // when editing those saved connections, and persist it on the next save.
    if (c.type == 'mqtt' && values['tls'] == true && values['port'] == 1883) {
      values['port'] = 8883;
    }
    if (c.type == 'homeassistant') syncHaFieldsFromSettings(values);
  }

  bool _credTesting = false;
  CameraLoginResult? _credResult;

  /// One RTSP login check of the camera as typed in the form (this device or the home bridge).
  Future<void> _testCameraLogin() async {
    final st = AppScope.read(context);
    setState(() {
      _credTesting = true;
      _credResult = null;
    });
    final r = await st.testCameraLogin(_build());
    if (!mounted) return;
    setState(() {
      _credTesting = false;
      _credResult = r;
    });
  }

  ConnectionConfig _build() {
    final d = descriptorFor(c.type);
    final secretKeys = d.secretKeys;
    final out = ConnectionConfig(id: c.id, name: _name.text.trim().isEmpty ? d.en : _name.text.trim(), type: c.type);
    values.forEach((k, v) {
      if (secretKeys.contains(k)) {
        if (v != null && v.toString().isNotEmpty) out.secrets[k] = v.toString();
      } else if (v != null) {
        out.settings[k] = v;
      }
    });
    if (c.type == 'homeassistant') {
      applyHaFieldsToSettings(out.settings, activeUrl: '${out.settings['baseUrl'] ?? ''}');
    }
    return out;
  }

  bool _releasing = false;
  String? _releaseNote;

  /// R784: frees the one account slot Molaplan itself holds on a Mitsubishi Heavy module. Never
  /// touches the Smart M-Air phone accounts (the module cannot list them). testaamatta laitteella.
  Future<void> _releaseMhiAccount() async {
    final app = AppScope.read(context);
    final saved = app.config.connections.firstWhere((e) => e.id == c.id);
    final ok = await confirmDialog(
      context,
      tx(context, 'Poistetaanko Molaplanin käyttäjä laitteesta?', 'Remove Molaplan\'s user from the unit?'),
      tx(
        context,
        'Vain Molaplanin oma käyttäjä poistetaan ja yksi paikka vapautuu. Smart M-Air -sovelluksen puhelimia ei poisteta. '
            'Poiston jälkeen Molaplan ei voi säätää laitetta (vain lukea), kunnes se rekisteröityy uudelleen ensimmäisellä säädöllä.',
        'Only Molaplan\'s own user is removed and one slot is freed. Phones in the Smart M-Air app are not touched. '
            'Afterwards Molaplan can only read the unit until it registers again with the first control.',
      ),
      ok: tx(context, 'Poista', 'Remove'),
    );
    if (!ok || !mounted) return;
    setState(() {
      _releasing = true;
      _releaseNote = null;
      _result = null;
      _error = null;
    });
    final d = app.remote.router.wrap(saved);
    try {
      final r = await d.send({'hp': 'set', 'field': 'release_account'}).timeout(const Duration(seconds: 20));
      if (mounted) setState(() => _releaseNote = '$r');
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      unawaited(d.dispose());
      if (mounted) setState(() => _releasing = false);
    }
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
      _error = null;
    });
    try {
      final r = await AppScope.read(context).testConnection(_build());
      setState(() {
        _result = r;
      });
    } catch (e) {
      setState(() {
        _error = e;
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    final d = descriptorFor(c.type);
    for (final f in d.connectionFields.where((f) => f.required)) {
      if ((values[f.key]?.toString() ?? '').isEmpty) {
        showSnack(
          context,
          '${tx(context, 'Pakollinen kenttä', 'Required field')}: ${f.label(AppScope.read(context).lang)}',
          error: true,
        );
        return;
      }
    }
    // t244u: the command topic overwritten with the reply topic = commands go where the device
    // never listens (it only answers there).
    if (c.type == 'ntfy_device') {
      if (ntfySameTopic('${values['topic'] ?? ''}', '${values['replyTopic'] ?? ''}')) {
        final ok = await confirmDialog(
          context,
          tx(context, 'Sama kanava kahdesti?', 'The same topic twice?'),
          tx(
            context,
            'Komentokanava ja Vastauskanava ovat samat. Useimmat laitteet (esim. kameravalvonnan paneeli) kuuntelevat komentoja omalla komentokanavallaan ja vastaavat sinun ilmoituskanavaasi – silloin komennot eivät mene perille. Tallennetaanko silti?',
            'The command topic and the reply topic are the same. Most devices (e.g. the camera surveillance panel) listen on their own command topic and answer on your notification topic – then commands never arrive. Save anyway?',
          ),
          ok: tx(context, 'Tallenna silti', 'Save anyway'),
        );
        if (!ok || !mounted) return;
      }
    }
    final built = _build();
    await AppScope.read(context).upsertConnection(built);
    if (mounted) Navigator.pop(context, built);
  }

  Future<void> _delete() async {
    final st = AppScope.read(context);
    final used = st.config.dashboards
        .expand((d) => d.tiles)
        .where(
          (t) =>
              t.connectionId == c.id ||
              t.onCommand?.connectionId == c.id ||
              t.offCommand?.connectionId == c.id ||
              t.commands.any((s) => s.connectionId == c.id),
        )
        .length;
    final ok = await confirmDialog(
      context,
      tx(context, 'Poistetaanko yhteys?', 'Delete connection?'),
      used > 0
          ? tx(
              context,
              '$used ruutua käyttää tätä yhteyttä, ne lakkaavat toimimasta.',
              '$used tiles use this connection and will stop working.',
            )
          : tx(context, 'Yhteys poistetaan tältä laitteelta.', 'The connection will be removed from this device.'),
      ok: tx(context, 'Poista', 'Delete'),
    );
    if (!ok || !mounted) return;
    await st.deleteConnection(c.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final d = descriptorFor(c.type);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? tx(context, 'Uusi yhteys', 'New connection') : c.name),
        actions: [
          if (!widget.isNew)
            IconButton(
              tooltip: tx(context, 'Poista', 'Delete'),
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
          const SizedBox(width: 4),
          FilledButton(onPressed: _save, child: Text(tx(context, 'Tallenna', 'Save'))),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Icon(connectionIcon(c.type), color: cs.primary),
                  const SizedBox(width: 8),
                  Flexible(child: Text(d.label(st.lang), style: Theme.of(context).textTheme.titleMedium)),
                ],
              ),
              if (liveRouteFor(st, c) != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    TileRouteBadge(
                      key: ValueKey('connection-editor-route-${c.id}'),
                      route: liveRouteFor(st, c)!,
                      bridgeName: liveRouteBridgeName(st, c),
                      iconOnly: true,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        liveRouteMessage(context, liveRouteFor(st, c)!, bridgeName: liveRouteBridgeName(st, c)),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ],
              // MPL-34: the place this device belongs to, and moving it to another place.
              if (!widget.isNew && st.connection(c.id) != null && st.config.places.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.home_work_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        st.placesOfConnection(c.id).isEmpty
                            ? tx(context, 'Ei paikkaa', 'No place')
                            : st.placesOfConnection(c.id).map(st.placeName).join(', '),
                        key: ValueKey('connection-editor-place-${c.id}'),
                      ),
                    ),
                    TextButton(
                      key: ValueKey('connection-move-${c.id}'),
                      onPressed: () async {
                        final nav = Navigator.of(context);
                        final moved = await showMoveToPlaceDialog(context, {c.id});
                        // The saved connection changed (bridge fallback); this form holds an old copy.
                        if (moved && mounted) nav.pop();
                      },
                      child: Text(tx(context, 'Siirrä toiseen paikkaan…', 'Move to another place…')),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                decoration: InputDecoration(labelText: tx(context, 'Nimi', 'Name')),
              ),
              const SizedBox(height: 10),
              if (c.type == 'homeassistant') ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: HaRouteChip(connection: _build()),
                ),
                const SizedBox(height: 8),
              ],
              SpecForm(
                key: ValueKey('conn$_formKey'),
                fields: d.connectionFields,
                values: values,
                scope: '${c.type}.conn',
                advancedTitle: c.type == 'homeassistant' ? tx(context, 'Edistyneet', 'Advanced') : null,
                advancedSubtitle: c.type == 'homeassistant'
                    ? tx(
                        context,
                        'Tailscale, Nabu Casa ja muut etäosoitteet. Tunnus on tallennettu tähän yhteyteen.',
                        'Tailscale, Nabu Casa and other remote addresses. The token is stored on this connection.',
                      )
                    : null,
              ),
              if (c.type == 'homeassistant') ...[
                const HaTailscaleGuideLink(),
                HaRouteHelp(
                  urls: [
                    '${values['baseUrl'] ?? ''}',
                    '${values['localUrl'] ?? ''}',
                    '${values['tailscaleUrl'] ?? ''}',
                    '${values['remoteUrl'] ?? ''}',
                  ],
                ),
                if (!widget.isNew)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: OutlinedButton.icon(
                      key: const ValueKey('ha-add-entities'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => HaEntityPickerPage(connection: c)),
                      ),
                      icon: const Icon(Icons.add),
                      label: Text(tx(context, 'Lisää entiteettejä', 'Add entities')),
                    ),
                  ),
              ],
              DeviceNotifyPrefsSection(values: values, onChanged: () => setState(() {})),
              if (st.stateTopicOffer?.id == c.id) StateTopicOfferCard(connectionId: c.id, suggested: st.stateTopicOffer!.suggested),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _testing ? null : _test,
                    icon: _testing
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.network_check),
                    label: Text(tx(context, 'Testaa yhteys', 'Test connection')),
                  ),
                  if (c.type == 'camera')
                    OutlinedButton.icon(
                      key: const ValueKey('camera-login-test'),
                      onPressed: _credTesting ? null : _testCameraLogin,
                      icon: _credTesting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.key_outlined),
                      label: Text(
                        tx(
                          context,
                          'Testaa kameran tunnukset',
                          'Test the camera login',
                        ),
                      ),
                    ),
                  if (c.type == 'modbus')
                    OutlinedButton.icon(
                      key: const ValueKey('modbus-scan'),
                      onPressed: () async {
                        final f = await showModbusScan(context, port: int.tryParse('${values['port'] ?? ''}'));
                        if (f == null || !mounted) return;
                        setState(() {
                          values['host'] = f.ip;
                          values['port'] = f.port;
                          values['unitId'] = f.unit;
                          values['framing'] = f.rtu ? 'rtu' : 'tcp';
                          _formKey++;
                        });
                      },
                      icon: const Icon(Icons.radar),
                      label: Text(tx(context, 'Skannaa Modbus', 'Scan Modbus')),
                    ),
                ],
              ),
              if (c.type == 'ir') ...[
                const SizedBox(height: 12),
                Text(
                  tx(
                    context,
                    'IR on yksisuuntainen: lämpöpumppu ei kerro takaisin, menikö komento perille. Ruuduissa näkyy viimeksi lähetetty tila.',
                    'IR is one-way: the heat pump does not confirm commands. Tiles show the last sent state.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (st.config.connections.any((e) => e.id == c.id) &&
                    '${values['transport'] ?? ''}' != 'http' &&
                    '${values['transport'] ?? ''}' != 'mqtt')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      key: const ValueKey('ir-learn'),
                      onPressed: () => openIrLearn(context, c),
                      icon: const Icon(Icons.settings_remote_outlined),
                      label: Text(tx(context, 'Opeta uusi komento', 'Teach a new command')),
                    ),
                  ),
              ],
              if (c.type == 'heatpump' &&
                  '${values['brand'] ?? ''}' == 'gshp_modbus' &&
                  st.config.connections.any((e) => e.id == c.id))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OutlinedButton.icon(
                    key: const ValueKey('nibe-csv-import'),
                    onPressed: () async {
                      final saved = st.config.connections.firstWhere((e) => e.id == c.id);
                      final n = await importNibeCsv(context, saved);
                      if (n != null && mounted) {
                        // Keep the editor's copy in step, so "Tallenna" does not drop the list.
                        setState(() {
                          values['profile'] = 'custom';
                          values['registers'] = saved.settings['registers'];
                          _formKey++;
                        });
                      }
                    },
                    icon: const Icon(Icons.upload_file),
                    label: Text(tx(context, 'Tuo pumpun rekisterilista (CSV)', 'Import the pump\'s register list (CSV)')),
                  ),
                ),
              if (c.type == 'heatpump' &&
                  '${values['brand'] ?? ''}' == 'mhi' &&
                  st.config.connections.any((e) => e.id == c.id))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OutlinedButton.icon(
                    key: const ValueKey('mhi-release-account'),
                    onPressed: _releasing ? null : _releaseMhiAccount,
                    icon: const Icon(Icons.person_remove_outlined),
                    label: Text(tx(context, 'Poista Molaplanin käyttäjä laitteesta', 'Remove Molaplan\'s user from the unit')),
                  ),
                ),
              if (_releaseNote != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SuccessBox(text: _releaseNote!),
                ),
              if (c.type == 'camera')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    tx(
                      context,
                      'Testi tekee yhden kirjautumisyrityksen kameraan. Älä paina sitä monta kertaa peräkkäin: väärillä tunnuksilla kamera voi lukita tilin hetkeksi.',
                      'The test makes one login attempt to the camera. Do not press it many times in a row: with a wrong login the camera may lock the account for a while.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (_credResult != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    key: const ValueKey('camera-login-result'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_credResult!.ok)
                        SuccessBox(
                          text: tx(context, _credResult!.fi, _credResult!.en),
                        )
                      else
                        Material(
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(14),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.error_outline,
                                  color: Theme.of(context).colorScheme.onErrorContainer,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    tx(context, _credResult!.fi, _credResult!.en),
                                    style: TextStyle(
                                      color: Theme.of(context).colorScheme.onErrorContainer,
                                      fontSize: 15.5,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (_credResult!.tech.isNotEmpty)
                        Theme(
                          data: Theme.of(context)
                              .copyWith(dividerColor: Colors.transparent),
                          child: ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                              tx(
                                context,
                                'Tekniset tiedot',
                                'Technical details',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: SelectableText(
                                  _credResult!.tech.join('\n'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              if (_result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SuccessBox(text: '${tx(context, 'Yhteys toimii!', 'Connection works!')} ($_result)'),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: ErrorBox(error: _error!),
                ),
              const SizedBox(height: 16),
              Text(
                tx(
                  context,
                  'Salasanat ja tokenit tallennetaan laitteen suojattuun tallennustilaan.',
                  'Passwords and tokens are stored in the device\'s secure storage.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
