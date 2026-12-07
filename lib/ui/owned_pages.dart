/// MPL-41 (R799, R800, R803, R805): bought Molaplan devices – claim with the label code, the
/// dedicated heat pump (ILP) view and its "Edistyneet" section.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/plat.dart';
import '../owned/ilp_link.dart';
import '../owned/ilp_model.dart';
import '../owned/owned_api.dart';
import '../owned/owned_store.dart';
import '../owned/web_push.dart';
import '../owned/wifi_setup.dart';
import '../state/app_state.dart' show AppState;
import 'account_page.dart';
import 'app_scope.dart';
import 'ilp_controls.dart';

bool get _canScan =>
    !Plat.isWeb && !Plat.isWindows && !Plat.isLinux && !Plat.isMacOS;

String _two(int n) => n.toString().padLeft(2, '0');
String _when(BuildContext context, DateTime t) {
  final l = t.toLocal();
  final now = DateTime.now();
  final hm = '${_two(l.hour)}:${_two(l.minute)}';
  if (l.year == now.year && l.month == now.month && l.day == now.day) return hm;
  return '${l.day}.${l.month}. $hm';
}

/// "Omat Molaplan-laitteet": the list of bought devices + "Lisää ostettu laite".
class OwnedDevicesPage extends StatefulWidget {
  const OwnedDevicesPage({super.key});
  @override
  State<OwnedDevicesPage> createState() => _OwnedDevicesPageState();
}

class _OwnedDevicesPageState extends State<OwnedDevicesPage> {
  final store = OwnedStore.instance;
  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(store.refresh(AppScope.read(context)));
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tx(context, 'Ostetut Molaplan-laitteet', 'Bought Molaplan devices'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!st.account.signedIn) ...[
            Text(
              tx(
                context,
                'Ostettu laite liitetään Molaplan-tiliin, jotta voit ohjata sitä myös kodin ulkopuolelta. Kirjaudu tai luo tili ensin.',
                'A bought device is linked to your Molaplan account so you can control it away from home too. Sign in or create an account first.',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const AccountPage(startWithCode: true),
                ),
              ),
              child: Text(
                tx(
                  context,
                  'Kirjaudu tai luo tili',
                  'Sign in or create an account',
                ),
              ),
            ),
          ] else ...[
            if (store.loading && store.devices.isEmpty)
              const Center(child: CircularProgressIndicator()),
            if (!store.loading && store.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  tx(
                    context,
                    'Sinulla ei vielä ole ostettuja Molaplan-laitteita. Lisää laite laitteen tarrassa olevalla lunastuskoodilla.',
                    'You have no bought Molaplan devices yet. Add one with the claim code on the device label.',
                  ),
                ),
              ),
            for (final d in store.devices)
              Card(
                child: ListTile(
                  key: ValueKey('owned-${d.id}'),
                  leading: const Icon(Icons.thermostat),
                  title: Text(d.displayName),
                  subtitle: Text(
                    d.isIlp
                        ? tx(
                            context,
                            'Ilmalämpöpumpun ohjain · ${d.shortName}',
                            'Heat pump controller · ${d.shortName}',
                          )
                        : d.shortName,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => IlpPage(device: d)),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('owned-add'),
              icon: const Icon(Icons.add),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ClaimDevicePage()),
              ),
              label: Text(
                tx(context, 'Lisää ostettu laite', 'Add a bought device'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Lisää ostettu laite": QR or typed claim code → linked to this account (R799).
class ClaimDevicePage extends StatefulWidget {
  const ClaimDevicePage({
    super.key,
    this.initialCode,
    this.returnDevice = false,
    this.expectId,
  });
  final String? initialCode;

  /// Pop with the claimed [OwnedDevice] instead of opening the heat pump view (LAN scan / tile picker).
  final bool returnDevice;

  /// The device the user picked in the LAN list (shown in the hint; a different claimed id is still accepted).
  final String? expectId;
  @override
  State<ClaimDevicePage> createState() => _ClaimDevicePageState();
}

class _ClaimDevicePageState extends State<ClaimDevicePage> {
  late final code = TextEditingController(
    text: widget.initialCode == null
        ? ''
        : prettyClaimCode(widget.initialCode!),
  );
  final name = TextEditingController();
  bool busy = false;
  ClaimProblem? problem;

  @override
  void dispose() {
    code.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final v = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const _ClaimScanPage()),
    );
    if (v == null || !mounted) return;
    final c = parseClaimCode(v);
    setState(() {
      if (c != null) code.text = prettyClaimCode(c);
      problem = c == null ? ClaimProblem.badCode : null;
    });
  }

  Future<void> _claim() async {
    final st = AppScope.read(context);
    final c = parseClaimCode(code.text);
    if (c == null) {
      setState(() => problem = ClaimProblem.badCode);
      return;
    }
    setState(() {
      busy = true;
      problem = null;
    });
    final r = await OwnedStore.instance
        .api(st)
        .claim(c, name: name.text.trim());
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        busy = false;
        problem = r.problem;
      });
      return;
    }
    await OwnedStore.instance.refresh(st);
    if (!mounted) return;
    final d =
        OwnedStore.instance.byId(r.id) ??
        OwnedDevice(id: r.id, model: r.model, name: r.name);
    if (widget.returnDevice) {
      Navigator.pop(context, d);
      return;
    }
    unawaited(
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => IlpPage(device: d, justClaimed: true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tx(context, 'Lisää ostettu laite', 'Add a bought device')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tx(
              context,
              'Lunastuskoodi on laitteen tarrassa ja pakkauksessa. Koodi toimii kerran: laite liitetään tähän tiliin, eikä kukaan muu voi sen jälkeen ohjata sitä.',
              'The claim code is on the device label and box. It works once: the device is linked to this account and nobody else can control it after that.',
            ),
          ),
          const SizedBox(height: 16),
          if (!st.account.signedIn) ...[
            Text(
              tx(
                context,
                'Kirjaudu ensin Molaplan-tiliin tai luo uusi tili.',
                'Sign in to your Molaplan account or create one first.',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('claim-signin'),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AccountPage(startWithCode: true),
                  ),
                );
                if (mounted) setState(() {});
              },
              child: Text(
                tx(
                  context,
                  'Kirjaudu tai luo tili',
                  'Sign in or create an account',
                ),
              ),
            ),
          ] else ...[
            if (_canScan)
              OutlinedButton.icon(
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: busy ? null : _scan,
                label: Text(
                  tx(context, 'Lue tarran QR-koodi', 'Scan the label QR code'),
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('claim-code'),
              controller: code,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: tx(context, 'Lunastuskoodi', 'Claim code'),
                hintText: 'XXXX-XXXX-XX',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('claim-name'),
              controller: name,
              decoration: InputDecoration(
                labelText: tx(context, 'Nimi (valinnainen)', 'Name (optional)'),
                hintText: tx(context, 'Esim. Olohuone', 'E.g. Living room'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (problem != null) ...[
              const SizedBox(height: 12),
              Text(
                tx(
                  context,
                  claimProblemText(problem!).$1,
                  claimProblemText(problem!).$2,
                ),
                key: const ValueKey('claim-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('claim-submit'),
              onPressed: busy ? null : _claim,
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      tx(
                        context,
                        'Liitä laite tiliin',
                        'Link the device to my account',
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ClaimScanPage extends StatefulWidget {
  const _ClaimScanPage();
  @override
  State<_ClaimScanPage> createState() => _ClaimScanPageState();
}

class _ClaimScanPageState extends State<_ClaimScanPage> {
  bool _done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        tx(
          context,
          'Osoita kameralla tarran QR-koodia',
          'Point the camera at the label QR code',
        ),
      ),
    ),
    body: MobileScanner(
      onDetect: (cap) {
        final v = cap.barcodes
            .map((b) => b.rawValue)
            .whereType<String>()
            .where((s) => parseClaimCode(s) != null)
            .firstOrNull;
        if (v != null && !_done) {
          _done = true;
          Navigator.pop(context, v);
        }
      },
      errorBuilder: (context, error) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            tx(
              context,
              'Kameraa ei voi käyttää. Kirjoita koodi käsin.',
              'Cannot use the camera. Type the code instead.',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}

/// The dedicated heat pump view (R805): dial + setpoint, mode, fan, power, room temperature,
/// online / offline, faults and last update. Fine-tuning is under "Edistyneet".
class IlpPage extends StatefulWidget {
  const IlpPage({
    super.key,
    required this.device,
    this.justClaimed = false,
    this.controller,
  });
  final OwnedDevice device;
  final bool justClaimed;

  /// Tests: a controller with a fake transport.
  final IlpController? controller;
  @override
  State<IlpPage> createState() => _IlpPageState();
}

class _IlpPageState extends State<IlpPage> {
  late IlpController c;
  late OwnedDevice d = widget.device;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      c = widget.controller!;
    } else {
      final st = AppScope.read(context);
      c = IlpController(
        id: d.id,
        lastSeen: d.lastSeen,
        token: () async {
          if (!st.account.signedIn) return null;
          try {
            return (await st.account.freshSession()).access;
          } catch (_) {
            return null;
          }
        },
      );
      unawaited(c.start());
    }
    c.addListener(_changed);
  }

  bool _nameSynced = false;
  void _changed() {
    // The account's name wins; make sure the device stores the same one (mDNS / LAN scan, t400u).
    final s = c.status;
    if (!_nameSynced &&
        s != null &&
        s.nameKnown &&
        c.state == IlpLinkState.connected &&
        d.name.trim().isNotEmpty &&
        s.name != d.name.trim()) {
      _nameSynced = true;
      c.setName(d.name);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    if (widget.controller == null) c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = c.status;
    final theme = Theme.of(context);
    final online =
        c.state == IlpLinkState.connected &&
        !c.deviceSettledOffline &&
        (c.deviceOnline == true ||
            (c.deviceOnline == false && !c.deviceSettledOffline));
    var (badgeFi, badgeEn, kind) = c.linkBadge;
    if (kind == 'offline') {
      final seen = c.lastSeen ?? d.lastSeen;
      if (seen != null) {
        final w = _when(context, seen);
        badgeFi = 'Laite ei ole yhteydessä (viimeksi nähty $w)';
        badgeEn = 'Device is offline (last seen $w)';
      }
    }
    final badgeColor = switch (kind) {
      'online' => Colors.green,
      'flapping' => Colors.orange,
      'offline' || 'notOwner' || 'noConnection' => theme.colorScheme.error,
      _ => Colors.grey,
    };
    final faults = s?.faults ?? const <String>[];
    return Scaffold(
      appBar: AppBar(title: Text(d.displayName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.justClaimed) _SetupHint(device: d),
          Row(
            children: [
              Icon(Icons.circle, size: 12, color: badgeColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tx(context, badgeFi, badgeEn),
                  key: const ValueKey('ilp-online'),
                ),
              ),
              if (c.lastUpdate != null)
                Text(
                  tx(
                    context,
                    'Päivitetty ${_when(context, c.lastUpdate!)}',
                    'Updated ${_when(context, c.lastUpdate!)}',
                  ),
                  key: const ValueKey('ilp-updated'),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
          const SizedBox(height: 16),
          _Dial(
            setpoint: s?.setpoint ?? 21,
            room: s?.room,
            power: s?.power ?? false,
            enabled: online && s != null,
            onChanged: c.setSetpoint,
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            key: const ValueKey('ilp-power'),
            title: Text(tx(context, 'Virta', 'Power')),
            value: s?.power ?? false,
            onChanged: online && s != null ? c.setPower : null,
          ),
          const SizedBox(height: 4),
          Text(tx(context, 'Tila', 'Mode'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final m in ilpModes)
                ChoiceChip(
                  key: ValueKey('ilp-mode-$m'),
                  label: Text(
                    tx(context, ilpModeText(m).$1, ilpModeText(m).$2),
                  ),
                  selected: s?.mode == m && (s?.power ?? false),
                  onSelected: online && s != null ? (_) => c.setMode(m) : null,
                ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const ValueKey('ilp-fan'),
            initialValue: ilpFans.contains(s?.fan) ? s!.fan : 'auto',
            decoration: InputDecoration(
              labelText: tx(context, 'Puhallin', 'Fan'),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final f in ilpFans)
                DropdownMenuItem(
                  value: f,
                  child: Text(tx(context, ilpFanText(f).$1, ilpFanText(f).$2)),
                ),
            ],
            onChanged: online && s != null
                ? (v) => v == null ? null : c.setFan(v)
                : null,
          ),
          if (s != null &&
              (ilpVaneOptions(s).isNotEmpty ||
                  ilpHVaneOptions(s).isNotEmpty)) ...[
            const SizedBox(height: 12),
            Text(
              tx(context, 'Ilmavirran suunta', 'Airflow direction'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            if (ilpVaneOptions(s).isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey('ilp-vane-${s.vane}'),
                initialValue: ilpVaneOptions(s).contains(s.vane)
                    ? s.vane
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tx(context, 'Ylös / alas', 'Up / down'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.swap_vert),
                ),
                items: [
                  for (final v in ilpVaneOptions(s))
                    DropdownMenuItem(
                      value: v,
                      child: Text(
                        tx(context, ilpVaneText(v).$1, ilpVaneText(v).$2),
                      ),
                    ),
                ],
                onChanged: online
                    ? (v) => v == null ? null : c.setVane(v)
                    : null,
              ),
            if (ilpHVaneOptions(s).isNotEmpty) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: ValueKey('ilp-hvane-${s.hvane}'),
                initialValue: ilpHVaneOptions(s).contains(s.hvane)
                    ? s.hvane
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: tx(context, 'Vasen / oikea', 'Left / right'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.swap_horiz),
                ),
                items: [
                  for (final v in ilpHVaneOptions(s))
                    DropdownMenuItem(
                      value: v,
                      child: Text(
                        tx(context, ilpHVaneText(v).$1, ilpHVaneText(v).$2),
                      ),
                    ),
                ],
                onChanged: online
                    ? (v) => v == null ? null : c.setHVane(v)
                    : null,
              ),
            ],
          ],
          if (s != null && !s.wired)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                tx(
                  context,
                  'IR-versio lähettää vain käskyjä: se ei kuule kaukosäädintä, joten kaukosäätimellä tehty muutos ei näy täällä ennen kuin teet muutoksen sovelluksella. Johdotettu versio lukee yksikön todellisen tilan ja päivittää kaikki laitteesi automaattisesti.',
                  'The IR variant only sends commands: it cannot hear the remote control, so a change made with the remote does not show here until you change something in the app. The wired variant reads the unit\'s real state and updates all your devices automatically.',
                ),
                key: const ValueKey('ilp-ir-note'),
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (c.notice != null) ...[
            const SizedBox(height: 12),
            Text(
              tx(context, c.notice!.$1, c.notice!.$2),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          if (s != null && s.wired) _UnitInfo(status: s),
          const SizedBox(height: 16),
          Text(
            tx(context, 'Vikatilanteet', 'Faults'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          if (s == null)
            Text(tx(context, 'Ei tietoa vielä.', 'No information yet.'))
          else if (faults.isEmpty)
            Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.green, size: 18),
                const SizedBox(width: 6),
                Text(
                  tx(context, 'Ei vikoja', 'No faults'),
                  key: const ValueKey('ilp-nofaults'),
                ),
              ],
            )
          else
            for (final f in faults)
              Card(
                color: theme.colorScheme.errorContainer,
                child: ListTile(
                  key: ValueKey('ilp-fault-$f'),
                  leading: Icon(
                    Icons.warning_amber,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                  title: Text(
                    tx(context, ilpFaultText(f).$1, ilpFaultText(f).$2),
                  ),
                  subtitle: f == 'hp_error' && s.hpError.isNotEmpty
                      ? Text(
                          tx(
                            context,
                            'Koodi ${s.hpError}',
                            'Code ${s.hpError}',
                          ),
                        )
                      : null,
                ),
              ),
          const SizedBox(height: 16),
          _Advanced(
            controller: c,
            device: d,
            onRenamed: (n) => setState(
              () => d = OwnedDevice(
                id: d.id,
                model: d.model,
                name: n,
                notifyTopic: d.notifyTopic,
                claimedAt: d.claimedAt,
                fw: d.fw,
                lastSeen: d.lastSeen,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Variant B: what the indoor unit itself reports (outdoor temperature, compressor, defrost, fault code).
class _UnitInfo extends StatelessWidget {
  const _UnitInfo({required this.status});
  final IlpStatus status;
  @override
  Widget build(BuildContext context) {
    final s = status;
    String n(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
    final rows = <(String, String)>[
      (
        tx(context, 'Yhteys sisäyksikköön', 'Indoor unit link'),
        s.hpLink == true
            ? tx(context, 'Kunnossa', 'OK')
            : tx(context, 'Ei vastausta', 'No answer'),
      ),
      if (s.outdoor != null)
        (
          tx(context, 'Ulkolämpötila', 'Outdoor temperature'),
          '${n(s.outdoor!)} °C',
        ),
      if (s.compressorHz != null)
        (tx(context, 'Kompressori', 'Compressor'), '${n(s.compressorHz!)} Hz'),
      if (s.running != null)
        (
          tx(context, 'Käynnissä', 'Running'),
          s.running! ? tx(context, 'Kyllä', 'Yes') : tx(context, 'Ei', 'No'),
        ),
      if (s.defrost)
        (tx(context, 'Sulatus', 'Defrost'), tx(context, 'Käynnissä', 'On')),
      if (s.hpError.isNotEmpty)
        (tx(context, 'Vikakoodi', 'Fault code'), s.hpError),
    ];
    return Card(
      key: const ValueKey('ilp-unit'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(context, 'Sisäyksikkö', 'Indoor unit'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(r.$1)),
                    Text(r.$2),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SetupHint extends StatelessWidget {
  const _SetupHint({required this.device});
  final OwnedDevice device;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(
        tx(
          context,
          'Laite on nyt liitetty tiliisi. Kytke se virtaan lämpöpumpun lähelle. Jos laite ei vielä ole kodin Wi-Fi-verkossa, '
              'liity puhelimella tai tietokoneella verkkoon ${device.shortName} (salasana on tarran asetuskoodi) ja valitse kodin verkko '
              'avautuvalta sivulta. Voit antaa Wi-Fi-tiedot myös kohdasta Edistyneet › Wi-Fi-asetus.',
          'The device is now linked to your account. Plug it in near the heat pump. If it is not on your home Wi-Fi yet, join the '
              'network ${device.shortName} with your phone or computer (the password is the setup code on the label) and choose your '
              'home network on the page that opens. You can also give the Wi-Fi details under Advanced › Wi-Fi setup.',
        ),
      ),
    ),
  );
}

/// Thermostat dial: arc 16–31 °C, big setpoint, room temperature, − / + buttons (0.5 °C steps).
class _Dial extends StatelessWidget {
  const _Dial({
    required this.setpoint,
    required this.room,
    required this.power,
    required this.enabled,
    required this.onChanged,
  });
  final double setpoint;
  final double? room;
  final bool power, enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = power ? theme.colorScheme.primary : theme.disabledColor;
    String fmt(double v) => v
        .toStringAsFixed(v.truncateToDouble() == v ? 0 : 1)
        .replaceAll('.', ',');
    return Column(
      children: [
        SizedBox(
          width: 220,
          height: 220,
          child: CustomPaint(
            painter: _ArcPainter(
              (setpoint - 16) / 15,
              color,
              theme.colorScheme.surfaceContainerHighest,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${fmt(setpoint)} °C',
                    key: const ValueKey('ilp-setpoint'),
                    style: theme.textTheme.displaySmall?.copyWith(color: color),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    room == null
                        ? tx(context, 'Huone: –', 'Room: –')
                        : tx(
                            context,
                            'Huone: ${fmt(room!)} °C',
                            'Room: ${fmt(room!)} °C',
                          ),
                    key: const ValueKey('ilp-room'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filledTonal(
              key: const ValueKey('ilp-minus'),
              iconSize: 32,
              tooltip: tx(context, 'Viileämmäksi', 'Cooler'),
              onPressed: enabled && setpoint > 16
                  ? () => onChanged(setpoint - 0.5)
                  : null,
              icon: const Icon(Icons.remove),
            ),
            const SizedBox(width: 32),
            IconButton.filledTonal(
              key: const ValueKey('ilp-plus'),
              iconSize: 32,
              tooltip: tx(context, 'Lämpimämmäksi', 'Warmer'),
              onPressed: enabled && setpoint < 31
                  ? () => onChanged(setpoint + 0.5)
                  : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
      ],
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.f, this.color, this.track);
  final double f;
  final Color color, track;
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(12, 12, size.width - 24, size.height - 24);
    const start = math.pi * 0.75, sweep = math.pi * 1.5;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, start, sweep, false, p..color = track);
    canvas.drawArc(
      r,
      start,
      sweep * f.clamp(0.0, 1.0),
      false,
      p..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter o) => o.f != f || o.color != color;
}

/// "Edistyneet" (R805): brand, swing, name, Wi-Fi from the app, firmware, notifications, release.
class _Advanced extends StatelessWidget {
  const _Advanced({
    required this.controller,
    required this.device,
    required this.onRenamed,
  });
  final IlpController controller;
  final OwnedDevice device;
  final ValueChanged<String> onRenamed;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.status;
    final online =
        c.state == IlpLinkState.connected &&
        !c.deviceSettledOffline &&
        c.deviceOnline != null;
    final brands = s?.wired == true ? ilpWiredBrands : ilpBrands;
    return ExpansionTile(
      key: const ValueKey('ilp-advanced'),
      tilePadding: EdgeInsets.zero,
      title: Text(tx(context, 'Edistyneet', 'Advanced')),
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('ilp-variant-${s?.variant ?? ''}'),
          initialValue: s?.variant ?? 'ir',
          isExpanded: true,
          decoration: InputDecoration(
            labelText: tx(context, 'Laitteen versio', 'Device variant'),
            border: const OutlineInputBorder(),
          ),
          items: [
            for (final v in ilpVariants)
              DropdownMenuItem(
                value: v.$1,
                child: Text(tx(context, v.$2, v.$3)),
              ),
          ],
          onChanged: online && s != null
              ? (v) => v == null || v == s.variant ? null : c.setVariant(v)
              : null,
        ),
        const SizedBox(height: 12),
        KeyedSubtree(
          key: ValueKey('ilp-brand-${s?.variant ?? ''}-${s?.brand ?? ''}'),
          child: DropdownButtonFormField<String>(
            key: const ValueKey('ilp-brand'),
            initialValue: brands.any((b) => b.$1 == s?.brand) ? s!.brand : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: s?.wired == true
                  ? tx(
                      context,
                      'Sisäyksikön liitäntä (merkki)',
                      'Indoor unit connector (brand)',
                    )
                  : tx(context, 'Lämpöpumpun merkki', 'Heat pump brand'),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final b in brands)
                DropdownMenuItem(value: b.$1, child: Text(b.$2)),
            ],
            onChanged: online ? (v) => v == null ? null : c.setBrand(v) : null,
          ),
        ),
        SwitchListTile(
          title: Text(tx(context, 'Lamellien kääntö', 'Swing')),
          value: s?.swing ?? false,
          onChanged: online && s != null ? c.setSwing : null,
        ),
        ListTile(
          leading: const Icon(Icons.edit),
          title: Text(tx(context, 'Nimeä uudelleen', 'Rename')),
          onTap: () => _rename(context),
        ),
        if (!Plat.isWeb)
          ListTile(
            key: const ValueKey('ilp-wifi'),
            leading: const Icon(Icons.wifi),
            title: Text(tx(context, 'Wi-Fi-asetus', 'Wi-Fi setup')),
            subtitle: Text(
              tx(
                context,
                'Liity ensin laitteen verkkoon ${device.shortName}',
                'Join the device network ${device.shortName} first',
              ),
            ),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => _WifiDialog(device: device),
            ),
          ),
        ListTile(
          leading: const Icon(Icons.system_update),
          title: Text(
            tx(context, 'Päivitä laiteohjelmisto', 'Update the firmware'),
          ),
          subtitle: Text(
            tx(
              context,
              'Versio ${s?.fw.isNotEmpty == true ? s!.fw : (device.fw ?? '–')}',
              'Version ${s?.fw.isNotEmpty == true ? s!.fw : (device.fw ?? '–')}',
            ),
          ),
          onTap: online
              ? () {
                  c.updateFirmware();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tx(
                          context,
                          'Laite hakee uusimman version, jos sellainen on.',
                          'The device fetches the latest version if there is one.',
                        ),
                      ),
                    ),
                  );
                }
              : null,
        ),
        _NotifyTile(device: device),
        ListTile(
          key: const ValueKey('ilp-diag'),
          leading: const Icon(Icons.monitor_heart_outlined),
          title: Text(tx(context, 'Diagnostiikka', 'Diagnostics')),
          subtitle: Text(
            tx(
              context,
              'Yhteys, muisti ja tapahtumat',
              'Link, memory and events',
            ),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => _DiagPage(controller: c)),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.refresh),
          title: Text(tx(context, 'Hae tila nyt', 'Get the status now')),
          onTap: c.state == IlpLinkState.connected ? c.refresh : null,
        ),
        ListTile(
          key: const ValueKey('ilp-release'),
          leading: Icon(
            Icons.link_off,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(tx(context, 'Vapauta laite', 'Release the device')),
          subtitle: Text(
            tx(
              context,
              'Esim. myyntiä varten: laite irrotetaan tilistäsi.',
              'E.g. before selling: the device is unlinked from your account.',
            ),
          ),
          onTap: () => _release(context),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'ID ${device.id}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Future<void> _rename(BuildContext context) async {
    final st = AppScope.read(context);
    final ctl = TextEditingController(text: device.name);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx(ctx, 'Nimeä uudelleen', 'Rename')),
        content: TextField(controller: ctl, autofocus: true, maxLength: 60),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tx(ctx, 'Peruuta', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: Text(tx(ctx, 'Tallenna', 'Save')),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (v == null) return;
    try {
      await OwnedStore.instance.api(st).rename(device.id, v);
      if (controller.status?.nameKnown == true) controller.setName(v);
      onRenamed(v);
      unawaited(OwnedStore.instance.refresh(st));
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tx(
                context,
                'Nimen tallennus epäonnistui.',
                'Saving the name failed.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _release(BuildContext context) async {
    final st = AppScope.read(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx(ctx, 'Vapautetaanko laite?', 'Release the device?')),
        content: Text(
          tx(
            ctx,
            'Laite irrotetaan tilistäsi, etkä voi enää ohjata sitä. Tarran vanha koodi lakkaa toimimasta; saat uuden kertakäyttöisen '
                'koodin, jonka voit antaa uudelle omistajalle. Laitteen tehdasasetusten palautus ei vapauta laitetta.',
            'The device is unlinked from your account and you can no longer control it. The old label code stops working; you get a '
                'new one-time code to give to the new owner. Resetting the device does not release it.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tx(ctx, 'Peruuta', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('ilp-release-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tx(ctx, 'Vapauta', 'Release')),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    String? code;
    try {
      code = await OwnedStore.instance.api(st).release(device.id);
    } catch (_) {}
    if (!context.mounted) return;
    if (code == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tx(
              context,
              'Vapautus epäonnistui. Yritä uudelleen.',
              'Releasing failed. Try again.',
            ),
          ),
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx(ctx, 'Laite vapautettu', 'Device released')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(
                ctx,
                'Uusi lunastuskoodi uudelle omistajalle (näytetään vain nyt):',
                'New claim code for the new owner (shown only now):',
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              prettyClaimCode(code!),
              key: const ValueKey('ilp-new-code'),
              style: Theme.of(ctx).textTheme.headlineSmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: prettyClaimCode(code!))),
            child: Text(tx(ctx, 'Kopioi', 'Copy')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tx(ctx, 'Valmis', 'Done')),
          ),
        ],
      ),
    );
    await OwnedStore.instance.refresh(st);
    if (context.mounted) Navigator.pop(context);
  }
}

class _NotifyTile extends StatefulWidget {
  const _NotifyTile({required this.device});
  final OwnedDevice device;
  @override
  State<_NotifyTile> createState() => _NotifyTileState();
}

class _NotifyTileState extends State<_NotifyTile> {
  String? msgFi, msgEn;
  @override
  Widget build(BuildContext context) {
    final topic = widget.device.notifyTopic;
    if (Plat.isWeb) {
      return ListTile(
        key: const ValueKey('ilp-push'),
        leading: const Icon(Icons.notifications_active),
        title: Text(
          tx(
            context,
            'Ilmoitukset tähän selaimeen',
            'Notifications to this browser',
          ),
        ),
        subtitle: Text(
          msgFi == null
              ? tx(
                  context,
                  'Vioista ja yhteyden katkeamisesta. iPhonessa lisää Molaplan ensin Koti-valikkoon.',
                  'About faults and lost connection. On iPhone add Molaplan to the Home Screen first.',
                )
              : tx(context, msgFi!, msgEn!),
        ),
        onTap: _webPush,
      );
    }
    return ListTile(
      leading: const Icon(Icons.notifications),
      title: Text(tx(context, 'Ilmoitukset', 'Notifications')),
      subtitle: Text(
        tx(
          context,
          Plat.isAndroid
              ? 'Vioista ja yhteyden katkeamisesta ilmoitetaan tässä sovelluksessa.'
              : 'Vioista ja yhteyden katkeamisesta voi ilmoittaa ntfy-sovellus: kopioi tilausosoite.',
          Plat.isAndroid
              ? 'Faults and lost connection are notified in this app.'
              : 'The ntfy app can notify you about faults and lost connection: copy the subscription address.',
        ),
      ),
      onTap: topic == null || Plat.isAndroid
          ? null
          : () => Clipboard.setData(ClipboardData(text: '$ntfyServer/$topic')),
    );
  }

  Future<void> _webPush() async {
    final st = AppScope.read(context);
    void say(String fi, String en) => setState(() {
      msgFi = fi;
      msgEn = en;
    });
    if (!webPushSupported)
      return say(
        'Tämä selain ei tue ilmoituksia.',
        'This browser does not support notifications.',
      );
    try {
      final r = await http.get(Uri.parse('https://mqtt.molaplan.com/v1/vapid'));
      final key = (jsonDecode(r.body) as Map)['key'] as String?;
      if (key == null || key.isEmpty)
        return say(
          'Ilmoituspalvelu ei ole käytössä.',
          'The notification service is not available.',
        );
      final sub = await webPushSubscribe(key);
      if (sub == null)
        return say(
          'Ilmoituksia ei sallittu.',
          'Notifications were not allowed.',
        );
      await OwnedStore.instance
          .api(st)
          .addPushSubscription(sub.$1, sub.$2, sub.$3);
      say(
        'Ilmoitukset tulevat nyt tähän selaimeen.',
        'Notifications now come to this browser.',
      );
    } catch (_) {
      say(
        'Ilmoitusten käyttöönotto epäonnistui.',
        'Turning on notifications failed.',
      );
    }
  }
}

class _WifiDialog extends StatefulWidget {
  const _WifiDialog({required this.device});
  final OwnedDevice device;
  @override
  State<_WifiDialog> createState() => _WifiDialogState();
}

class _WifiDialogState extends State<_WifiDialog> {
  final code = TextEditingController(),
      ssid = TextEditingController(),
      pass = TextEditingController();
  bool busy = false;
  WifiSetupResult? result;

  @override
  void dispose() {
    code.dispose();
    ssid.dispose();
    pass.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (fi, en) = switch (result) {
      null => ('', ''),
      WifiSetupResult.ok => (
        'Tallennettu. Laite liittyy nyt kodin verkkoon – palaa omaan verkkoosi.',
        'Saved. The device now joins your home network – go back to your own network.',
      ),
      WifiSetupResult.wrongCode => (
        'Asetuskoodi oli väärin.',
        'The setup code was wrong.',
      ),
      WifiSetupResult.notReachable => (
        'Laitetta ei tavoitettu. Liity ensin verkkoon ${widget.device.shortName}.',
        'Could not reach the device. Join the network ${widget.device.shortName} first.',
      ),
      WifiSetupResult.rejected => (
        'Laite ei hyväksynyt tietoja.',
        'The device did not accept the details.',
      ),
    };
    return AlertDialog(
      title: Text(tx(context, 'Wi-Fi-asetus', 'Wi-Fi setup')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tx(
                context,
                'Pidä laitteen painiketta pohjassa 3 sekuntia, jos sen oma verkko ${widget.device.shortName} ei näy. Liity siihen ja täytä tiedot.',
                'Hold the device button for 3 seconds if its own network ${widget.device.shortName} is not visible. Join it and fill in the details.',
              ),
            ),
            TextField(
              controller: code,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: tx(
                  context,
                  'Asetuskoodi (tarrasta)',
                  'Setup code (label)',
                ),
              ),
            ),
            TextField(
              controller: ssid,
              decoration: InputDecoration(
                labelText: tx(
                  context,
                  'Kodin Wi-Fi-verkon nimi',
                  'Home Wi-Fi name',
                ),
              ),
            ),
            TextField(
              controller: pass,
              obscureText: true,
              decoration: InputDecoration(
                labelText: tx(context, 'Wi-Fi-salasana', 'Wi-Fi password'),
              ),
            ),
            if (result != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(tx(context, fi, en)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx(context, 'Sulje', 'Close')),
        ),
        FilledButton(
          onPressed: busy
              ? null
              : () async {
                  setState(() => busy = true);
                  final r = await sendWifiToDevice(
                    setupCode: code.text,
                    ssid: ssid.text.trim(),
                    password: pass.text,
                  );
                  if (mounted) {
                    setState(() {
                      busy = false;
                      result = r;
                    });
                  }
                },
          child: Text(tx(context, 'Lähetä laitteelle', 'Send to the device')),
        ),
      ],
    );
  }
}

/// Opens the claim page for a code from a link (…/app/?claim=CODE), once the home view is up.
void openPendingClaim(BuildContext context, AppState st) {
  final c = pendingClaimCode;
  if (c == null) return;
  pendingClaimCode = null;
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ClaimDevicePage(initialCode: c)),
  );
}

/// Diagnostics of one owned device (snapshot over MQTT `diag`, event log, copy).
class _DiagPage extends StatefulWidget {
  const _DiagPage({required this.controller});
  final IlpController controller;
  @override
  State<_DiagPage> createState() => _DiagPageState();
}

class _DiagPageState extends State<_DiagPage> {
  late final IlpController c = widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    if (c.state == IlpLinkState.connected) c.requestDiag();
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final d = c.diag;
    final flaps = c.flapCount;
    return Scaffold(
      appBar: AppBar(
        title: Text(tx(context, 'Diagnostiikka', 'Diagnostics')),
        actions: [
          TextButton(
            onPressed: c.state == IlpLinkState.connected ? c.requestDiag : null,
            child: Text(tx(context, 'Päivitä', 'Refresh')),
          ),
          TextButton(
            onPressed: d == null
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: d.asText()));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(tx(context, 'Kopioitu', 'Copied')),
                      ),
                    );
                  },
            child: Text(tx(context, 'Kopioi', 'Copy')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (flaps > 0)
            ListTile(
              leading: const Icon(Icons.sync_problem, color: Colors.orange),
              title: Text(
                tx(context, 'Yhteys katkeilee', 'Connection is flapping'),
              ),
              subtitle: Text(
                tx(
                  context,
                  '$flaps katkosta tällä istunnolla',
                  '$flaps drops this session',
                ),
              ),
            ),
          if (d == null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tx(
                  context,
                  'Ei vielä diagnostiikkatietoja. Paina Päivitä, kun laite on yhteydessä.',
                  'No diagnostics yet. Tap Refresh when the device is online.',
                ),
              ),
            )
          else ...[
            _row(context, 'Laiteohjelmisto', 'Firmware', d.fw),
            _row(context, 'Kortti', 'Board', d.board),
            _row(context, 'Käyntiaika', 'Uptime', '${d.upS} s'),
            _row(context, 'Käynnistyksen syy', 'Reset reason', d.reset),
            _row(
              context,
              'Vapaa muisti',
              'Free heap',
              '${d.heap} / min ${d.heapMin}',
            ),
            _row(
              context,
              'Wi-Fi',
              'Wi-Fi',
              d.wifi
                  ? 'RSSI ${d.rssi} dBm (${tx(context, d.rssiVerdict.$1, d.rssiVerdict.$2)}), kanava ${d.ch}'
                  : tx(context, 'ei yhteyttä', 'no connection'),
            ),
            _row(
              context,
              'Wi-Fi-katkot',
              'Wi-Fi drops',
              '${d.wifiDown} (syy ${d.wifiReason})',
            ),
            _row(
              context,
              'MQTT',
              'MQTT',
              d.mqtt
                  ? tx(context, 'yhteydessä', 'connected')
                  : tx(context, 'katkennut', 'down'),
            ),
            _row(
              context,
              'MQTT-katkot',
              'MQTT drops',
              '${d.mqttDown} (virhe ${d.mqttErr})',
            ),
            _row(
              context,
              'Silmukan viive (max)',
              'Loop max latency',
              '${d.loopMaxMs} ms',
            ),
            _row(
              context,
              'Väylä',
              'Bus',
              'ok ${d.busOk}, virhe ${d.busBad}, aikakatkaisu ${d.busTo}, tyhjä ${d.busIdle}'
                  '${d.spiMaxUs != null ? ', SPI max ${d.spiMaxUs} µs, CPU ${d.spiCpuPct ?? 0} %' : ''}',
            ),
            const SizedBox(height: 16),
            Text(
              tx(context, 'Tapahtumat', 'Events'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (d.log.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  tx(
                    context,
                    'Ei tapahtumia puskurissa.',
                    'No events in the buffer.',
                  ),
                ),
              )
            else
              for (final e in d.log.reversed)
                ListTile(
                  dense: true,
                  title: Text('${e['k'] ?? ''}  ${e['d'] ?? ''}'),
                  subtitle: Text('+${e['ms'] ?? 0} ms'),
                ),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String fi, String en, String value) {
    return ListTile(
      dense: true,
      title: Text(tx(context, fi, en)),
      subtitle: Text(value),
    );
  }
}
