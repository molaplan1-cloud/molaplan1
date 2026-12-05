import '../core/capabilities.dart';
import '../core/plat.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../devices/find.dart';
import '../drivers/registry.dart' show createDriver;
import '../remote/protocol.dart' show RemoteDeviceError, RemoteUnavailable;
import '../remote/route_blame.dart';
import '../devices/registry.dart';
import '../devices/rtsp_catalog.dart';
import '../models/models.dart';
import '../templates/device_templates.dart' show TemplateResult;
import 'app_scope.dart';
import 'already_added.dart';
import 'duplicate_check.dart';
import 'remote_pages.dart';

enum WizStep { remote, find, connect, choose, done }

IconData providerIcon(DeviceProvider p) => switch (p.category) {
  'light' => Icons.lightbulb_outline,
  'hub' => Icons.hub_outlined,
  'cloud' => Icons.cloud_outlined,
  'camera' => Icons.videocam_outlined,
  'climate' => Icons.heat_pump_outlined,
  'solar' => Icons.solar_power_outlined,
  'ev' => Icons.ev_station_outlined,
  'media' => Icons.tv_outlined,
  _ => Icons.power_outlined,
};

Color providerColor(DeviceProvider p) => switch (p.id) {
  'hue' => const Color(0xFFFFB74D),
  'dirigera' => const Color(0xFF42A5F5),
  'shelly_cloud' => const Color(0xFF7E57C2),
  'sonoff' => const Color(0xFF1E88E5),
  'tuya' || 'tuya_local' => const Color(0xFFFF6F00),
  _ when p.category == 'camera' => const Color(0xFF5C6BC0),
  _ when p.category == 'climate' => const Color(0xFFFF7043),
  _ when p.category == 'solar' => const Color(0xFFFFB300),
  _ when p.category == 'ev' => const Color(0xFF43A047),
  _ when p.category == 'media' => const Color(0xFF5E35B1),
  _ => const Color(0xFF26A69A),
};

/// Plain-language title + what to do, for every problem.
(String, String) problemText(
  BuildContext context,
  AddProblem p, {
  String brand = 'laite',
  String address = '',
  String ports = '',
}) {
  String t(String fi, String en) => tx(context, fi, en);
  return switch (p) {
    AddProblem.noNetwork when Plat.isWeb => (
      t(
        'Selain ei pääse kotiverkon laitteisiin',
        'The browser cannot reach devices on your home network',
      ),
      t(
        'Verkkosivu ei voi etsiä eikä avata yhteyttä kotiverkon laitteisiin (esim. $brand). Käytä Molaplan Windows- tai Android-sovellusta kotiverkossa, tai ota käyttöön kotisilta – silloin haku ja ohjaus kulkevat kotona olevan laitteen kautta.',
        'A web page cannot search for or open connections to devices on your home network (e.g. $brand). Use the Molaplan Windows or Android app on the home network, or set up the home bridge – then search and control go through a device at home.',
      ),
    ),
    AddProblem.noNetwork => (
      t('Tämä laite ei ole yhteydessä wifiin', 'This device is not on Wi-Fi'),
      t(
        'Yhdistä tämä laite kodin wifiin (samaan, jossa $brand on). Tai jos olet kodin ulkopuolella, ota käyttöön kotisilta – silloin haku tehdään kotona olevan laitteen kautta.',
        'Connect this device to your home Wi-Fi (the one $brand uses). Or, if you are away, set up the home bridge so the search runs on a device at home.',
      ),
    ),
    AddProblem.unreachable => (
      address.isEmpty
          ? t('Laitetta ei tavoitettu', 'Could not reach the device')
          : t(
              'Laitetta ei tavoitettu osoitteesta $address',
              'Could not reach the device at $address',
            ),
      t(
        '1. Tarkista että $brand on päällä (valo palaa).\n2. Tämän laitteen (tai kotisillan) pitää olla samassa wifissä kuin $brand.\n3. Tarkista osoite – se voi vaihtua. Paina "Takaisin" ja hae uudelleen.',
        '1. Check that $brand is powered.\n2. This device (or the home bridge) must be on the same Wi-Fi.\n3. Check the address – it can change. Tap "Back" and search again.',
      ),
    ),
    AddProblem.notThisBrand => (
      t('Osoitteessa on jokin muu laite', 'A different device answered'),
      t(
        'Osoitteesta vastasi laite, joka ei ole $brand. Tarkista osoite ja kokeile uudelleen. Tarkempi syy näkyy teknisissä tiedoissa.',
        'The device at that address is not $brand. Check the address. The technical details show what answered.',
      ),
    ),
    AddProblem.needsPassword => (
      t('Laite pyytää salasanaa', 'The device asks for a password'),
      t(
        'Olet asettanut laitteeseen salasanan. Kirjoita se alle ja paina "Yhdistä".',
        'A password is set on the device. Type it below and tap "Connect".',
      ),
    ),
    AddProblem.needsDetails => (
      t('Tarvitaan vielä yksi tieto', 'One more detail is needed'),
      t(
        '$brand ei kerro tätä itse. Kirjoita se alle ja paina "Yhdistä".',
        '$brand does not tell this by itself. Type it below and tap "Connect".',
      ),
    ),
    AddProblem.wrongPassword => (
      t('Salasana ei kelpaa', 'Wrong password'),
      t(
        'Tarkista salasana (isot ja pienet kirjaimet). Sen voi vaihtaa laitteen omasta sovelluksesta.',
        'Check the password (case matters). You can change it in the device app.',
      ),
    ),
    AddProblem.buttonNotPressed => (
      t('Painiketta ei painettu ajoissa', 'The button was not pressed in time'),
      t(
        'Paina "Yritä uudelleen" ja paina sitten painiketta heti.',
        'Tap "Try again" and then press the button right away.',
      ),
    ),
    AddProblem.nothingToAdd => (
      t('Laitteelta ei löytynyt ohjattavaa', 'Nothing to control was found'),
      t(
        'Laite vastasi, mutta siinä ei ollut kytkimiä tai valoja. Jos käytät pilveä, kirjoita laitteen tunnus (Device ID) käsin.',
        'The device answered but has no switches or lights. For the cloud, type the Device ID.',
      ),
    ),
    AddProblem.cameraNoStream => (
      t(
        'Kamera löytyi, mutta videon osoitetta ei löytynyt',
        'Camera found, but not its video address',
      ),
      t(
        'Kamera vastasi, mutta ei kertonut videokuvan osoitetta, eikä yksikään yleisistä RTSP-osoitteista toiminut tällä tunnuksella. Tarkista että RTSP/ONVIF on päällä kameran sovelluksessa, tai valitse merkki alta ja paina "Yhdistä".',
        'The camera answered but did not tell its video address, and none of the usual RTSP addresses worked with this login. Check that RTSP/ONVIF is on in the camera app, or pick the brand below and tap "Connect".',
      ),
    ),
    AddProblem.cloudBadKey => (
      t(
        'Pilviavain tai palvelin ei kelpaa',
        'Cloud key or server not accepted',
      ),
      t(
        'Kopioi avain ja palvelimen osoite uudelleen Shelly-sovelluksesta (Käyttäjäasetukset → Authorization cloud key).',
        'Copy the key and server again from the Shelly app (User settings → Authorization cloud key).',
      ),
    ),
    AddProblem.cloudOffline => (
      t('Pilveen ei saatu yhteyttä', 'Could not reach the cloud'),
      t(
        'Tarkista nettiyhteys ja yritä uudelleen.',
        'Check the internet connection.',
      ),
    ),
    AddProblem.cloudRateLimit => (
      t('Liian monta pyyntöä', 'Too many requests'),
      t(
        'Pilvi rajoittaa pyyntöjä. Odota hetki ja yritä uudelleen.',
        'The cloud limits requests. Wait a moment.',
      ),
    ),
    AddProblem.bridgeOld => (
      t('Kotisilta on vanha versio', 'The home bridge is out of date'),
      t(
        'Päivitä kotisillan Molaplan (Asetukset → Tarkista päivitykset) ja yritä uudelleen.',
        'Update Molaplan on the bridge (Settings → Check for updates).',
      ),
    ),
    AddProblem.portClosed => (
      ports.isEmpty
          ? t(
              'Laite vastaa, mutta ONVIF-portti on kiinni',
              'The device answers, but the ONVIF port is closed',
            )
          : t(
              'Laite vastaa, mutta ONVIF-portti on kiinni (yritettiin portteja $ports)',
              'The device answers, but the ONVIF port is closed (tried ports $ports)',
            ),
      t(
        'Tarkista kameran ONVIF-portti ja kirjoita se tarvittaessa (Tapo: 2020). Tapo-sovellus → kamera → Lisäasetukset → Kameran tili: tee sinne käyttäjä ja salasana (ei Tapo-pilvitunnus).',
        'Check the camera\'s ONVIF port and type it if needed (Tapo: 2020). Tapo app → camera → Advanced settings → Camera account: create a user and password there (not your Tapo cloud login).',
      ),
    ),
    AddProblem.bridgeOffline => (
      t('Kotisilta ei ole päällä', 'The home bridge is off'),
      t(
        'Tarkista että kotona oleva kotisilta (tabletti tai PC) on päällä, Molaplan on auki ja sillä on netti.',
        'Check that the bridge at home is on, Molaplan is open and it has internet.',
      ),
    ),
    AddProblem.badResponse => (
      t(
        'Laitteeseen saatiin yhteys, mutta vastausta ei voitu lukea',
        'Connected to the device, but the reply could not be read',
      ),
      t(
        'Yhteys $brand-laitteeseen avautui, mutta vastaus puuttui tai oli odottamaton. Yritä uudelleen. Tarkempi syy näkyy teknisissä tiedoissa.',
        'The connection to the $brand device opened, but the reply was missing or unexpected. Try again. The technical details show the exact reason.',
      ),
    ),
    AddProblem.unknown => (
      t('Laitteeseen ei saatu yhteyttä', 'Could not connect to the device'),
      t(
        'Tarkista osoite ja että laite on päällä, ja yritä uudelleen. Tarkempi syy näkyy teknisissä tiedoissa.',
        'Check the address and that the device is on, then try again. The technical details show the exact reason.',
      ),
    ),
  };
}

/// Ports listed in the technical details of a port-closed / probe error ('tried ports: 80, 2020').
String _triedPorts(String detail) {
  final m = RegExp(r'tried ports:\s*([0-9, ]+)|no answer on ports\s*([0-9, ]+)')
      .firstMatch(detail);
  return ((m?.group(1) ?? m?.group(2) ?? '').replaceAll(' ', ''));
}

/// Step-by-step: (remote setup) -> find -> connect/pair -> choose tiles -> done.
class AddDeviceWizard extends StatefulWidget {
  const AddDeviceWizard({
    super.key,
    required this.provider,
    this.dashboard,
    this.initial,
    this.finder,
    this.locals,
    this.driverFor,
  });
  final DeviceProvider provider;
  final Dashboard? dashboard;

  /// Already found (network scan "Etsi laitteet"): skip the search and connect to it.
  final Candidate? initial;

  /// Test hooks.
  final Future<List<Candidate>> Function(DeviceProvider p)? finder;
  final Future<List<String>> Function()? locals;
  final AddContext Function(BuildContext)? driverFor;

  @override
  State<AddDeviceWizard> createState() => _AddDeviceWizardState();
}

class _AddDeviceWizardState extends State<AddDeviceWizard> {
  late DeviceProvider p = widget.provider;
  WizStep step = WizStep.find;
  List<Candidate> found = [];
  List<String> locals = [];
  bool searching = false;
  bool searchedBridge = false;

  /// R558: how many each source found (shown as 'Tässä verkossa: N · Kotisillan kautta: M').
  int foundLocal = 0, foundBridge = 0;
  AddDeviceError? searchError;
  bool manual = false;
  final addrCtl = TextEditingController();
  final pwCtl = TextEditingController();
  final cred = <String, TextEditingController>{};
  Candidate? picked;
  bool busy = false;
  int? countdown;

  /// R547: a message shown while pairing (Home Connect: sign-in address + code), (fi, en).
  (String, String)? pairMessage;
  AddDeviceError? error;
  Connected? connected;
  final names = <String, TextEditingController>{};
  final skip = <String>{};
  bool extras = true;

  /// t340u: entity keys already on a dashboard; hidden unless [showAlreadyAdded].
  final alreadyKeys = <String>{};
  bool showAlreadyAdded = false;

  /// t165u: one row per entity (measurement or control), each becoming its own tile.
  List<WizEntity> entities = const [];
  int added = 0;
  Map<String, String> creds = {};
  bool _cancel = false;
  String? targetDashboardId;

  bool get cloud => p.kind == ProviderKind.cloud;
  String get brand => p.name(AppScope.read(context).lang);

  @override
  void initState() {
    super.initState();
    targetDashboardId = widget.dashboard?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final st = AppScope.read(context);
      if (widget.initial != null) {
        addrCtl.text = widget.initial!.address;
        _pick(widget.initial!);
        return;
      }
      final needRemote = !cloud && !st.remote.isPaired && !st.remote.bridgeOn;
      setState(() => step = needRemote ? WizStep.remote : WizStep.find);
      if (!needRemote) _search();
    });
  }

  @override
  void dispose() {
    _cancel = true;
    addrCtl.dispose();
    pwCtl.dispose();
    for (final c in [...cred.values, ...names.values]) {
      c.dispose();
    }
    super.dispose();
  }

  AddContext _ctx() {
    if (widget.driverFor != null) return widget.driverFor!(context);
    final st = AppScope.read(context);
    return AddContext(
      driver: (connection) {
        final home = picked?.bridgeHome ?? st.place(widget.dashboard?.placeId)?.bridgeHome;
        if (home != null) connection.settings['bridgeHome'] = home;
        if (picked?.viaBridge == true) connection.settings['viaBridge'] = true;
        // t373u: with a bridge in play, probe this device's own LAN first when the address is on it,
        // and label anything that comes back from the bridge (name + app version).
        final bridgeHome = home ?? st.remote.paired?.home;
        final addr = hostOf('${connection.settings['address'] ?? ''}');
        final ownLan = isIPv4(addr) && locals.isNotEmpty && sameSubnet(addr, locals);
        final viaOnly = picked?.viaBridge == true;
        if (!Plat.isWeb &&
            connection.type != 'camera' &&
            st.remote.isPaired &&
            (viaOnly || ownLan)) {
          return LocalFirstDriver(
            createDriver(connection),
            st.remote.router,
            bridgeHome: bridgeHome,
            bridgeName: st.ownBridges.where((b) => b.home == bridgeHome).firstOrNull?.name ?? st.remote.paired?.name ?? '',
            minBridgeVersion: p.minBridgeVersion,
            skipLocal: viaOnly,
          );
        }
        return st.remote.router.wrap(connection);
      },
      lang: st.lang,
    );
  }

  Future<void> _search() async {
    if (cloud) return;
    final st = AppScope.read(context);
    setState(() {
      searching = true;
      searchError = null;
    });
    try {
      locals = await (widget.locals ?? localIPv4s)();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        searching = false;
        manual = true;
        searchError = explain(e);
      });
      return;
    }
    final localRes = <Candidate>[], bridgeRes = <Candidate>[];
    AddDeviceError? localErr, bridgeErr;
    // This device can host its own bridge and still be paired to another site's bridge.
    final selectedHome = st.place(widget.dashboard?.placeId)?.bridgeHome;
    final bridgeHome = selectedHome ?? st.remote.paired?.home;
    final canSearchBridge = bridgeHome != null &&
        st.ownBridges.any((b) => b.home == bridgeHome && b.grant != null);
    // R558: BOTH at once – this device's own network (where the platform allows it) and, when one
    // is set up, the home bridge's network – then merged into one list.
    await Future.wait([
      (widget.finder != null ? widget.finder!(p) : findLocal(p, locals: locals))
          .then(localRes.addAll)
          .catchError((Object e) {
            localErr = explain(e);
          }),
      if (canSearchBridge && widget.finder == null)
        findViaBridge(st.remote.router, p, bridgeHome: bridgeHome).then(bridgeRes.addAll).catchError((
          Object e,
        ) async {
          bridgeErr = explain(
            e is RemoteDeviceError || e is RemoteUnavailable
                ? await blameBridge(
                    st.remote.router,
                    bridgeError: e,
                    bridgeHome: bridgeHome,
                    bridgeName: st.ownBridges.where((b) => b.home == bridgeHome).firstOrNull?.name ?? '',
                    minBridgeVersion: p.minBridgeVersion,
                  )
                : e,
          );
        }),
    ]);
    if (!mounted) return;
    final merged = mergeCandidates([
      for (final c in localRes)
        c.viaBridge || c.local ? c : c.copyWith(local: true),
      ...bridgeRes,
    ]);
    setState(() {
      searching = false;
      searchedBridge = canSearchBridge;
      foundLocal = merged.where((c) => c.local).length;
      foundBridge = merged.where((c) => c.bridge).length;
      found = merged;
      searchError = found.isEmpty ? localErr ?? bridgeErr : null;
      if (found.isEmpty) manual = true;
    });
  }

  void _go(WizStep s) {
    _cancel = false;
    setState(() {
      step = s;
      error = null;
    });
  }

  Future<void> _pick(Candidate c) async {
    picked = c;
    creds = {};
    pwCtl.clear();
    _go(WizStep.connect);
    await _connect();
  }

  Future<void> _manualNext() async {
    final a = addrCtl.text.trim();
    if (a.isEmpty) {
      showSnack(
        context,
        tx(context, 'Kirjoita ensin osoite', 'Type the address first'),
        error: true,
      );
      return;
    }
    final st = AppScope.read(context);
    final chk = checkAddress(a, locals);
    if (chk.issue == AddressIssue.badFormat) {
      showSnack(context, addressHint(a, locals, st.lang)!, error: true);
      return;
    }
    if (chk.issue == AddressIssue.notPrivate) {
      final fix = chk.suggestion;
      final r = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.spellcheck, size: 36),
          title: Text(tx(c, 'Tarkista osoite', 'Check the address')),
          content: Text(
            tx(
                  c,
                  '${hostOf(a)} ei ole kotiverkon osoite. Kotiverkon osoitteet alkavat yleensä 192.168. – katso osoite uudelleen $brand-sovelluksesta.',
                  '${hostOf(a)} is not a home network address. They usually start with 192.168. – check it again in the $brand app.',
                ) +
                (fix == null
                    ? ''
                    : '\n\n${tx(c, 'Tarkoititko $fix?', 'Did you mean $fix?')}'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tx(c, 'Korjaan itse', 'I\'ll fix it')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, 'as-is'),
              child: Text(tx(c, 'Kokeile silti', 'Try anyway')),
            ),
            if (fix != null)
              FilledButton(
                key: const ValueKey('wiz-use-fix'),
                onPressed: () => Navigator.pop(c, 'fix'),
                child: Text(tx(c, 'Käytä $fix', 'Use $fix')),
              ),
          ],
        ),
      );
      if (r == null || !mounted) return;
      if (r == 'fix') {
        addrCtl.text = a.replaceFirst(hostOf(a), fix!);
        return _manualNext();
      }
    }
    final h = hostOf(addrCtl.text.trim());
    if (!st.remote.isPaired &&
        locals.isNotEmpty &&
        isIPv4(h) &&
        !sameSubnet(h, locals)) {
      final mine = locals.first.substring(0, locals.first.lastIndexOf('.'));
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.wifi_off, size: 36),
          title: Text(
            tx(
              c,
              'Osoite on eri verkossa',
              'The address is on another network',
            ),
          ),
          content: Text(
            tx(
              c,
              'Osoite $h ei ole samassa verkossa kuin tämä laite ($mine.x). Yleensä se tarkoittaa, että tämä laite on eri wifissä kuin $brand.\n\nYhdistä tämä laite samaan wifiin kuin $brand, tai ota kotisilta käyttöön.',
              'Address $h is not on the same network as this device ($mine.x). Usually this device is on a different Wi-Fi than $brand.\n\nJoin the same Wi-Fi, or set up the home bridge.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tx(c, 'Takaisin', 'Back')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tx(c, 'Kokeile silti', 'Try anyway')),
            ),
          ],
        ),
      );
      if (go != true) return;
    }
    final addr = addrCtl.text.trim();
    final via = st.remote.isPaired && addressOnOtherNetwork(addr, locals);
    final placeHome = st.place(widget.dashboard?.placeId)?.bridgeHome;
    if (via && mounted) {
      showSnack(
        context,
        tx(
          context,
          'Osoite on eri verkossa kuin tämä laite – yhteys kameran kanssa tehdään kotisillan kautta.',
          'The address is on a different network than this device – the camera is reached through the home bridge.',
        ),
      );
    }
    await _pick(
      Candidate(
        provider: p.id,
        address: addr,
        viaBridge: via,
        bridge: via,
        bridgeHome: placeHome ?? (via ? st.remote.paired?.home : null),
      ),
    );
  }

  Future<void> _connect() async {
    final st = AppScope.read(context);
    final c = picked!;
    setState(() {
      busy = true;
      error = null;
      countdown = null;
    });
    try {
      if (!cloud &&
          !st.remote.isPaired &&
          !c.viaBridge &&
          widget.locals == null &&
          (await localIPv4s()).isEmpty) {
        throw AddDeviceError(AddProblem.noNetwork);
      }
      if (locals.isEmpty && !cloud && st.remote.isPaired) {
        try {
          locals = await (widget.locals ?? localIPv4s)();
        } catch (_) {}
      }
      final ctx = _ctx();
      if (p.pairMode == PairMode.button && !p.isPaired(creds)) {
        // R541: Bosch Smart Home needs the system password before the button is pressed.
        if (p.pairNeedsPassword && pwCtl.text.isEmpty) {
          throw AddDeviceError(AddProblem.needsPassword);
        }
        setState(() {
          countdown = p.pairWindow.inSeconds;
          pairMessage = null;
        });
        final paired = await p.pairWith(
          ctx,
          c,
          {...creds, if (pwCtl.text.isNotEmpty) 'password': pwCtl.text},
          tick: (s) {
            if (mounted && !_cancel) setState(() => countdown = s);
          },
          message: (fi, en) {
            if (mounted && !_cancel) setState(() => pairMessage = (fi, en));
          },
        );
        creds = {...creds, ...paired}..remove('password');
        if (!mounted || _cancel) return;
        setState(() {
          countdown = null;
          pairMessage = null;
        });
      }
      if (p.pairMode == PairMode.password && pwCtl.text.isNotEmpty) {
        creds['password'] = pwCtl.text;
      }
      // Local devices: extra details typed with the password (camera user, Sonoff device id).
      if (!cloud) {
        for (final e in cred.entries) {
          if (e.value.text.trim().isNotEmpty) {
            creds[e.key] = e.value.text.trim();
          }
        }
      }
      final r = await p.connect(ctx, c, creds);
      if (!mounted || _cancel) return;
      final placeHome = st.place(widget.dashboard?.placeId)?.bridgeHome;
      final targetHome = c.bridgeHome ?? placeHome ?? (c.viaBridge ? st.remote.paired?.home : null);
      if (targetHome != null) r.connection.settings['bridgeHome'] = targetHome;
      if (c.viaBridge) r.connection.settings['viaBridge'] = true;
      connected = r;
      entities = wizEntities(p, r, AppScope.read(context).lang);
      alreadyKeys
        ..clear()
        ..addAll({
          for (final e in entities)
            if (tileAlreadyOnDashboards(st, e.tile, extra: [r.connection]))
              e.key,
        });
      showAlreadyAdded = false;
      skip
        ..clear()
        // Never pre-check items already on a dashboard (t340u).
        ..addAll(
          entities
              .where((e) => !e.preselect || alreadyKeys.contains(e.key))
              .map((e) => e.key),
        );
      for (final e in entities) {
        (names[e.key] ??= TextEditingController()).text = e.name;
      }
      _go(WizStep.choose);
    } catch (e) {
      if (!mounted) return;
      setState(() => error = explain(e, havePassword: pwCtl.text.isNotEmpty));
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          countdown = null;
        });
      }
    }
  }

  Future<void> _cloudNext() async {
    for (final f in p.credFields.where((f) => !f.optional)) {
      if ((cred[f.key]?.text.trim() ?? '').isEmpty) {
        showSnack(
          context,
          '${tx(context, 'Täytä ensin', 'Fill in first')}: ${tx(context, f.fi, f.en)}',
          error: true,
        );
        return;
      }
    }
    creds = {for (final e in cred.entries) e.key: e.value.text.trim()};
    picked = Candidate(provider: p.id, address: creds['server'] ?? '');
    _go(WizStep.connect);
    await _connect();
  }

  Future<void> _add() async {
    final st = AppScope.read(context);
    final r = connected!;
    final tiles = wizTiles(
      p,
      r,
      entities,
      skip: skip,
      names: {for (final e in names.entries) e.key: e.value.text},
      lang: st.lang,
    );
    if (tiles.isEmpty) {
      showSnack(
        context,
        tx(context, 'Valitse vähintään yksi', 'Pick at least one'),
        error: true,
      );
      return;
    }
    final requested = widget.dashboard ?? st.config.dashboards.first;
    final d = st.config.dashboards.where((x) => x.id == targetDashboardId).firstOrNull ?? requested;
    if (!await confirmNoDuplicates(context, d, tiles, extra: [r.connection]) ||
        !mounted) {
      return;
    }
    await st.applyTemplate(
      TemplateResult([r.connection], tiles),
      into: d,
    );
    added = tiles.length;
    _go(WizStep.done);
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final lang = AppScope.of(context).lang;
    final idx = WizStep.values.indexOf(step);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tx(context, 'Lisää: ${p.name(lang)}', 'Add: ${p.name(lang)}'),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                LinearProgressIndicator(
                  value: (idx + 1) / WizStep.values.length,
                  minHeight: 4,
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: switch (step) {
                      WizStep.remote => _remote(context),
                      WizStep.find =>
                        cloud ? _cloudForm(context) : _find(context),
                      WizStep.connect => _connecting(context),
                      WizStep.choose => _choose(context),
                      WizStep.done => _done(context),
                    },
                  ),
                ),
                _bottom(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottom(BuildContext context) {
    Widget? next;
    VoidCallback? back = () => Navigator.maybePop(context);
    switch (step) {
      case WizStep.remote:
        break;
      case WizStep.find:
        final st = AppScope.read(context);
        if (!cloud && !st.remote.isPaired && !st.remote.bridgeOn) {
          back = () => _go(WizStep.remote);
        }
        next = cloud
            ? FilledButton.icon(
                key: const ValueKey('wiz-next'),
                onPressed: _cloudNext,
                icon: const Icon(Icons.arrow_forward),
                label: Text(tx(context, 'Seuraava', 'Next')),
              )
            : manual
            ? FilledButton.icon(
                key: const ValueKey('wiz-next'),
                onPressed: _manualNext,
                icon: const Icon(Icons.arrow_forward),
                label: Text(tx(context, 'Seuraava', 'Next')),
              )
            : null;
      case WizStep.connect:
        back = () {
          _cancel = true;
          _go(WizStep.find);
        };
      case WizStep.choose:
        back = () => _go(WizStep.find);
        final n = entities.where((e) => !skip.contains(e.key)).length;
        next = FilledButton.icon(
          key: const ValueKey('wiz-add'),
          onPressed: n == 0 ? null : _add,
          icon: const Icon(Icons.check),
          label: Text(tx(context, 'Lisää kotinäkymään', 'Add to home view')),
        );
      case WizStep.done:
        back = null;
        next = FilledButton.icon(
          key: const ValueKey('wiz-finish'),
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.home_outlined),
          label: Text(tx(context, 'Näytä kotinäkymä', 'Show home view')),
        );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          if (back != null)
            OutlinedButton.icon(
              key: const ValueKey('wiz-back'),
              onPressed: back,
              icon: const Icon(Icons.arrow_back),
              label: Text(tx(context, 'Takaisin', 'Back')),
            ),
          const Spacer(),
          ?next,
        ],
      ),
    );
  }

  Widget _title(BuildContext context, String t, [String? sub]) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t, style: Theme.of(context).textTheme.headlineSmall),
        if (sub != null) ...[
          const SizedBox(height: 8),
          Text(sub, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ],
    ),
  );

  Widget _bigChoice(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String title,
    required String body,
    required VoidCallback onTap,
  }) => Card(
    key: key,
    margin: const EdgeInsets.only(bottom: 12),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon, size: 36, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(body, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    ),
  );

  List<Widget> _remote(BuildContext context) {
    final st = AppScope.read(context);
    final text = Theme.of(context).textTheme;
    Widget section(String s) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Text(
        s,
        style: text.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
    final cloud = p.id == 'shelly'
        ? [
            section(
              tx(context, 'A) Ilman kotisiltaa', 'A) Without a home bridge'),
            ),
            _bigChoice(
              context,
              key: const ValueKey('wiz-use-cloud'),
              icon: Icons.cloud_outlined,
              title: tx(
                context,
                'Käytä Shelly Cloudia (ei kotisiltaa)',
                'Use Shelly Cloud (no bridge)',
              ),
              body: tx(
                context,
                'Paras, jos mikään laite ei ole aina kotona – esim. kun tabletti kulkee mukanasi. Ohjaus kulkee Shellyn oman pilven kautta. Tarvitset avaimen Shelly-sovelluksesta (näytämme mistä).',
                'Best if no device always stays at home – e.g. your tablet travels with you. Control goes via Shelly\'s own cloud. You need a key from the Shelly app (we show where).',
              ),
              onTap: () => setState(() {
                p = providerById('shelly_cloud')!;
                step = WizStep.find;
              }),
            ),
            section(
              tx(context, 'B) Kotisillan kautta', 'B) Through a home bridge'),
            ),
          ]
        : <Widget>[];
    return [
      _title(
        context,
        tx(
          context,
          'Miten ohjaat kotia muualta?',
          'How will you control your home when away?',
        ),
        tx(
              context,
              'Kotisilta on laite, joka on AINA kotona, päällä ja samassa wifissä kuin $brand – esim. vanha puhelin, tabletti tai PC. Muut laitteesi ottavat siihen yhteyden netin yli (salattu, ei porttiohjauksia). Jos laite lähtee mukaasi, se ei sovi kotisillaksi.',
              'A home bridge is a device that ALWAYS stays at home, switched on and on the same Wi-Fi as $brand – e.g. an old phone, tablet or PC. Your other devices reach it over the internet (encrypted, no port forwarding). A device you carry around is not a good bridge.',
            ) +
            (st.account.signedIn
                ? ' ${tx(context, 'Koska olet kirjautunut, kotiyhteys siirtyy kaikille laitteillesi automaattisesti.', 'As you are signed in, the home connection reaches all your devices automatically.')}'
                : ''),
      ),
      ...cloud,
      if (!Plat.isWeb)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton.icon(
            key: const ValueKey('wiz-make-bridge'),
            icon: const Icon(Icons.router_outlined),
            label: Text(tx(
              context,
              'Valinnainen: tee tästä laitteesta kotisilta (vain aina päällä olevalle kotilaitteelle)',
              'Optional: make this device the bridge (only for a device that stays on at home)',
            )),
            onPressed: () async {
              await st.setBridgeMode(true);
              await keepScreenOn(true);
              if (!mounted) return;
              _go(WizStep.find);
              unawaited(_search());
            },
          ),
        ),
      _bigChoice(
        context,
        key: const ValueKey('wiz-pair'),
        icon: Icons.qr_code_scanner,
        title: tx(
          context,
          'Kotisilta on jo toisella laitteella – yhdistä siihen',
          'The bridge is on another device – connect to it',
        ),
        body: tx(
          context,
          'Skannaa kotisillan QR-koodi. Sen jälkeen laitteet haetaan kotisillan kautta, vaikka olisit muualla.',
          'Scan the bridge QR code. Devices are then found through the bridge, even when you are away.',
        ),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PairPage()),
          );
          if (!mounted) return;
          _go(WizStep.find);
          unawaited(_search());
        },
      ),
      TextButton(
        key: const ValueKey('wiz-skip-remote'),
        onPressed: () {
          _go(WizStep.find);
          _search();
        },
        child: Text(
          tx(
            context,
            'Ohita nyt – lisään laitteen kotiverkossa (etäyhteyden voi ottaa käyttöön myöhemmin)',
            'Skip for now – add on the home network (remote access can be set up later)',
          ),
        ),
      ),
    ];
  }

  Widget _banner(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String text,
    List<Widget> actions = const [],
  }) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(fontSize: 15, height: 1.35),
              ),
            ),
          ],
        ),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 8, runSpacing: 8, children: actions),
          ),
      ],
    ),
  );

  List<Widget> _find(BuildContext context) {
    final st = AppScope.read(context);
    // The browser cannot search the home network itself: that is not "no Wi-Fi".
    final noWifi =
        !searching && locals.isEmpty && !st.remote.isPaired && !Plat.isWeb;
    final bridge = st.remote.isPaired;
    return [
      _title(
        context,
        tx(context, 'Etsitään: $brand', 'Finding: $brand'),
        Plat.isWeb
            ? (bridge
                  ? tx(
                      context,
                      'Selain ei voi etsiä laitteita omasta verkostaan, joten haku tehdään kotisillan kautta (toimii myös kodin ulkopuolella).',
                      'A browser cannot search its own network, so the search goes through the home bridge (works away from home too).',
                    )
                  : tx(
                      context,
                      'Selain ei voi etsiä laitteita kotiverkosta. Käytä Windows- tai Android-sovellusta, ota kotisilta käyttöön tai kirjoita laitteen osoite itse.',
                      'A browser cannot search the home network. Use the Windows or Android app, set up the home bridge, or type the device address.',
                    ))
            : (bridge
                  ? tx(
                      context,
                      'Etsin sekä tämän laitteen wifistä että kotisillan kautta (toimii myös kodin ulkopuolella). Napauta omaasi.',
                      'Searching both on this device\'s Wi-Fi and through the home bridge (works away from home too). Tap yours.',
                    )
                  : tx(
                      context,
                      'Etsin laitteita tämän laitteen wifistä. Napauta omaasi.',
                      'Looking on this device\'s Wi-Fi. Tap yours.',
                    )),
      ),
      if (!searching && bridge && !Plat.isWeb)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            '${tx(context, 'Tässä verkossa', 'On this network')}: $foundLocal · ${tx(context, 'Kotisillan kautta', 'Through the home bridge')}: $foundBridge',
            key: const ValueKey('wiz-source-counts'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      if (noWifi)
        _banner(
          context,
          icon: Icons.wifi_off,
          color: Colors.redAccent,
          text:
              '${problemText(context, AddProblem.noNetwork, brand: brand).$1}\n${problemText(context, AddProblem.noNetwork, brand: brand).$2}',
          actions: [
            if (Plat.isAndroid)
              FilledButton.tonalIcon(
                key: const ValueKey('wiz-wifi-settings'),
                onPressed: () =>
                    const MethodChannel('molaplan/multicast')
                        .invokeMethod('wifiSettings'),
                icon: const Icon(Icons.wifi),
                label: Text(
                  tx(context, 'Avaa wifi-asetukset', 'Open Wi-Fi settings'),
                ),
              ),
            OutlinedButton.icon(
              onPressed: _search,
              icon: const Icon(Icons.refresh),
              label: Text(
                tx(
                  context,
                  'Yhdistin – etsi uudelleen',
                  'Connected – search again',
                ),
              ),
            ),
          ],
        ),
      if (searchError != null)
        _banner(
          context,
          icon: Icons.error_outline,
          color: Colors.orange,
          text:
              '${problemText(context, searchError!.problem, brand: brand).$1}\n${problemText(context, searchError!.problem, brand: brand).$2}'
              '${searchError!.detail.isEmpty ? '' : '\n\n${searchError!.detail}'}',
        ),
      if (searching)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(
                tx(
                  context,
                  'Etsitään… (noin 5 sekuntia)',
                  'Searching… (about 5 seconds)',
                ),
              ),
            ],
          ),
        )
      else ...[
        for (final c in found)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: ListTile(
              key: ValueKey('wiz-found-${c.address}'),
              minVerticalPadding: 14,
              leading: Icon(providerIcon(p), size: 32, color: providerColor(p)),
              title: Text(
                c.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              subtitle: Text(
                [
                  if (c.model.isNotEmpty && c.model != c.title) c.model,
                  c.address,
                  if (c.local && c.bridge)
                    tx(
                      context,
                      'tässä verkossa ja kotisillan kautta',
                      'on this network and via the home bridge',
                    )
                  else if (c.local)
                    tx(context, 'tässä verkossa', 'on this network')
                  else if (c.bridge)
                    tx(context, 'kotisillan kautta', 'via home bridge'),
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pick(c),
            ),
          ),
        if (found.isEmpty && !noWifi)
          _banner(
            context,
            icon: Icons.search_off,
            color: Colors.blueGrey,
            text: tx(
              context,
              Plat.isWeb
                  ? 'Selain ei voi etsiä laitteita kotiverkosta${bridge ? ', ja kotisillan kautta ei löytynyt mitään' : ''}. Kirjoita laitteen osoite alle tai käytä Windows- tai Android-sovellusta.'
                  : 'Laitteita ei löytynyt automaattisesti. Tarkista että $brand on päällä ja samassa wifissä kuin tämä laite${bridge ? ' tai kotisilta' : ''}. Voit myös kirjoittaa osoitteen alle.',
              Plat.isWeb
                  ? 'A browser cannot search the home network${bridge ? ', and nothing was found through the home bridge' : ''}. Type the device address below or use the Windows or Android app.'
                  : 'Nothing found automatically. Check that $brand is on and on the same Wi-Fi as this device${bridge ? ' (or the home bridge)' : ''}. You can also type the address below.',
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('wiz-search-again'),
              onPressed: _search,
              icon: const Icon(Icons.refresh),
              label: Text(tx(context, 'Etsi uudelleen', 'Search again')),
            ),
            if (!manual)
              TextButton.icon(
                key: const ValueKey('wiz-manual'),
                onPressed: () => setState(() => manual = true),
                icon: const Icon(Icons.keyboard),
                label: Text(
                  tx(context, 'Kirjoita osoite itse', 'Type the address'),
                ),
              ),
          ],
        ),
      ],
      if (manual) ...[
        const SizedBox(height: 20),
        Text(
          tx(context, 'Tai kirjoita osoite itse', 'Or type the address'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('wiz-address'),
          controller: addrCtl,
          keyboardType: TextInputType.url,
          style: const TextStyle(fontSize: 18),
          decoration: InputDecoration(
            labelText: tx(context, 'IP-osoite', 'IP address'),
            hintText: subnetHint(locals, p.addressHint),
            helperText: addressHint(
              addrCtl.text,
              locals,
              AppScope.read(context).lang,
            ),
            helperMaxLines: 3,
            helperStyle: TextStyle(
              color: Theme.of(context).colorScheme.tertiary,
            ),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _manualNext(),
        ),
        const SizedBox(height: 8),
        Text(
          '${tx(context, 'Mistä löydän sen?', 'Where do I find it?')} ${tx(context, p.addressHelpFi, p.addressHelpEn)}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ],
    ];
  }

  List<Widget> _cloudForm(BuildContext context) => [
    _title(
      context,
      p.name(AppScope.read(context).lang),
      tx(context, p.descFi, p.descEn),
    ),
    for (final f in p.credFields) ...[
      TextField(
        key: ValueKey('wiz-cred-${f.key}'),
        controller: cred[f.key] ??= TextEditingController(),
        obscureText: f.secret,
        decoration: InputDecoration(
          labelText:
              tx(context, f.fi, f.en) +
              (f.optional
                  ? tx(context, ' (vapaaehtoinen)', ' (optional)')
                  : ''),
          hintText: f.hint,
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 16),
        child: Text(
          tx(context, f.helpFi, f.helpEn),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  ];

  List<Widget> _connecting(BuildContext context) {
    final c = picked!;
    final e = error;
    final out = <Widget>[];
    if (countdown != null && pairMessage != null) {
      // R547: Home Connect device flow – show the sign-in address and code while waiting.
      final m = pairMessage!;
      final text = tx(context, m.$1, m.$2);
      final url = RegExp(r'https://\S+').firstMatch(text)?.group(0);
      out.addAll([
        _title(
          context,
          tx(context, 'Kirjaudu ja hyväksy', 'Sign in and approve'),
          text,
        ),
        Icon(Icons.open_in_browser, size: 72, color: providerColor(p)),
        if (url != null)
          Center(
            child: FilledButton.icon(
              key: const ValueKey('wiz-pair-open'),
              onPressed: () => launchUrl(
                Uri.parse(url),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new),
              label: Text(
                tx(context, 'Avaa kirjautumissivu', 'Open the sign-in page'),
              ),
            ),
          ),
        const SizedBox(height: 16),
        LinearProgressIndicator(
          value: countdown! / p.pairWindow.inSeconds,
          minHeight: 10,
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            tx(context, 'Aikaa jäljellä $countdown s', '$countdown s left'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ]);
      return out;
    }
    if (countdown != null) {
      out.addAll([
        _title(
          context,
          tx(context, 'Paina painiketta nyt', 'Press the button now'),
          tx(context, p.pairHelpFi, p.pairHelpEn),
        ),
        Icon(Icons.touch_app, size: 96, color: providerColor(p)),
        const SizedBox(height: 16),
        LinearProgressIndicator(
          value: countdown! / p.pairWindow.inSeconds,
          minHeight: 10,
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            tx(context, 'Aikaa jäljellä $countdown s', '$countdown s left'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ]);
      return out;
    }
    if (busy) {
      out.addAll([
        _title(
          context,
          tx(context, 'Yhdistetään…', 'Connecting…'),
          '${c.title}${c.address != c.title && !cloud ? ' (${c.address})' : ''}',
        ),
        const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(),
          ),
        ),
      ]);
      return out;
    }
    if (e == null) return out;
    var (title, body) = problemText(
      context,
      e.problem,
      brand: brand,
      address: cloud ? '' : c.address,
      ports: _triedPorts(e.detail),
    );
    if (e.problem == AddProblem.bridgeOld &&
        (e.detail.startsWith('Kotisilta ') || e.detail.startsWith('The home bridge '))) {
      body = e.detail.split('\n').first; // t373u: names the bridge and its version
    }
    final st = AppScope.read(context);
    final login =
        e.problem == AddProblem.needsPassword ||
        e.problem == AddProblem.wrongPassword;
    // Cameras: when the address answers but no video address is known (or the maker is not the
    // expected one), the video address can be typed / chosen by hand, or the camera is added as a
    // plain ONVIF/RTSP camera.
    final noStream =
        (e.problem == AddProblem.cameraNoStream ||
            e.problem == AddProblem.notThisBrand) &&
        p.category == 'camera';
    final addAnyway =
        p.category == 'camera' &&
        p.id != 'camera_onvif' &&
        const {
          AddProblem.cameraNoStream,
          AddProblem.notThisBrand,
          AddProblem.unknown,
        }.contains(e.problem);
    final details =
        !cloud && (login || noStream || e.problem == AddProblem.needsDetails);
    if (p.category == 'camera' && e.problem == AddProblem.needsPassword) {
      title = tx(context, 'Kirjaudu kameraan', 'Sign in to the camera');
      body = tx(context, p.pairHelpFi, p.pairHelpEn);
    } else if (login && p.passwordHelpFi.isNotEmpty) {
      // R541: e.g. Bosch Smart Home – the system password, then the button.
      if (e.problem == AddProblem.needsPassword) {
        title = tx(context, 'Järjestelmän salasana', 'System password');
      }
      body = e.problem == AddProblem.wrongPassword
          ? '$body\n\n${tx(context, p.passwordHelpFi, p.passwordHelpEn)}'
          : tx(context, p.passwordHelpFi, p.passwordHelpEn);
    } else if (details && p.pairHelpFi.isNotEmpty) {
      body = '$body\n\n${tx(context, p.pairHelpFi, p.pairHelpEn)}';
    }
    out.addAll([
      _title(context, title),
      _banner(
        context,
        icon: Icons.info_outline,
        color: Colors.orange,
        text: body,
      ),
      if (details)
        for (final f in p.credFields)
          if (e.problem == AddProblem.needsDetails ||
              p.category == 'camera') ...[
            TextField(
              key: ValueKey('wiz-cred-${f.key}'),
              controller: cred[f.key] ??= TextEditingController(),
              obscureText: f.secret,
              style: const TextStyle(fontSize: 18),
              decoration: InputDecoration(
                labelText: tx(context, f.fi, f.en),
                hintText: f.hint,
                helperText: f.helpFi.isEmpty
                    ? null
                    : tx(context, f.helpFi, f.helpEn),
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: 12),
          ],
      if (noStream) ..._manualRtsp(context),
      if (login || noStream) ...[
        TextField(
          key: const ValueKey('wiz-password'),
          controller: pwCtl,
          obscureText: true,
          autofocus: true,
          style: const TextStyle(fontSize: 18),
          decoration: InputDecoration(
            labelText: tx(context, 'Laitteen salasana', 'Device password'),
          ),
          onSubmitted: (_) => _connect(),
        ),
        const SizedBox(height: 12),
      ],
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const ValueKey('wiz-retry'),
            onPressed: () {
              if (e.problem == AddProblem.needsPassword && pwCtl.text.isEmpty) {
                return;
              }
              if (e.problem == AddProblem.needsDetails &&
                  cred.values.every((c) => c.text.trim().isEmpty)) {
                return;
              }
              if (p.pairMode == PairMode.button &&
                  e.problem == AddProblem.needsPassword) {
                p.forgetPairing(creds);
              }
              _connect();
            },
            icon: Icon(details ? Icons.login : Icons.refresh),
            label: Text(
              details
                  ? tx(context, 'Yhdistä', 'Connect')
                  : tx(context, 'Yritä uudelleen', 'Try again'),
            ),
          ),
          if (addAnyway)
            OutlinedButton.icon(
              key: const ValueKey('wiz-add-anyway'),
              onPressed: () {
                final generic = providerById('camera_onvif');
                if (generic == null) return;
                setState(() {
                  p = generic;
                  picked = Candidate(
                    provider: generic.id,
                    address: picked!.address,
                    id: picked!.id,
                    model: picked!.model,
                    name: picked!.name,
                    viaBridge: picked!.viaBridge,
                    local: picked!.local,
                    bridge: picked!.bridge,
                  );
                });
                _connect();
              },
              icon: const Icon(Icons.videocam_outlined),
              label: Text(
                tx(
                  context,
                  'Lisää silti ONVIF/RTSP-kamerana',
                  'Add anyway as an ONVIF/RTSP camera',
                ),
              ),
            ),
          if ((e.problem == AddProblem.unreachable ||
                  e.problem == AddProblem.noNetwork) &&
              !st.remote.isPaired &&
              !st.remote.bridgeOn &&
              !Plat.isWeb)
            OutlinedButton.icon(
              onPressed: () => _go(WizStep.remote),
              icon: const Icon(Icons.router_outlined),
              label: Text(
                tx(context, 'Olen kodin ulkopuolella', 'I am away from home'),
              ),
            ),
          if (e.problem == AddProblem.noNetwork && Plat.isAndroid)
            OutlinedButton.icon(
              onPressed: () =>
                  const MethodChannel('molaplan/multicast')
                      .invokeMethod('wifiSettings'),
              icon: const Icon(Icons.wifi),
              label: Text(
                tx(context, 'Avaa wifi-asetukset', 'Open Wi-Fi settings'),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(
          tx(context, 'Tekniset tiedot', 'Technical details'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        children: [
          SelectableText(
            e.detail.isEmpty ? e.problem.name : e.detail,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ]);
    return out;
  }

  /// t153u: brand presets for typing the camera's RTSP address by hand.
  List<Widget> _manualRtsp(BuildContext context) {
    final ctl = cred['rtsp'] ??= TextEditingController();
    return [
      Text(
        tx(context, 'Kameran merkki', 'Camera brand'),
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final r in rtspPatterns)
            ActionChip(
              key: ValueKey('rtsp-preset-${r.main}'),
              label: Text(r.name),
              onPressed: () => setState(
                () => ctl.text = r.mainUrl.replaceFirst(
                  '{{host}}',
                  hostOf(picked!.address),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('wiz-cred-rtsp'),
        controller: ctl,
        style: const TextStyle(fontSize: 16),
        decoration: InputDecoration(
          labelText: tx(context, 'RTSP-osoite', 'RTSP address'),
          hintText: 'rtsp://192.168.x.x:554/av_stream/ch0',
          helperText: tx(
            context,
            'Ilman tunnusta – käyttäjä ja salasana lisätään itse.',
            'Without the login – the user and password are added automatically.',
          ),
        ),
      ),
      const SizedBox(height: 12),
    ];
  }

  List<Widget> _choose(BuildContext context) {
    final r = connected!;
    final st = AppScope.read(context);
    final lang = st.lang;
    final initialDashboard = widget.dashboard ?? st.config.dashboards.first;
    final destinationRooms = st.config.dashboards
        .where((dashboard) => dashboard.placeId == initialDashboard.placeId)
        .toList();
    final selectedDashboardId = destinationRooms.any((dashboard) => dashboard.id == targetDashboardId)
        ? targetDashboardId
        : initialDashboard.id;
    final extrasList = entities.where((e) => e.index > 0).toList();
    final light = r.items.any((i) => i.kind == 'light');
    // t165u: devices with both get 'Mittaukset' and 'Ohjaukset' as separate groups.
    final split =
        entities.any((e) => e.role == EntityRole.measurement) &&
        entities.any((e) => e.role == EntityRole.control);
    final ordered = split
        ? [
            for (final role in const [
              EntityRole.control,
              EntityRole.measurement,
              EntityRole.media,
            ])
              ...entities.where((e) => e.role == role),
          ]
        : entities;
    String heading(WizEntity e) =>
        split ? entityRoleLabel(e.role, lang) : e.group;
    final visible = [
      for (final e in ordered)
        if (showAlreadyAdded || !alreadyKeys.contains(e.key)) e,
    ];
    return [
      _title(
        context,
        tx(context, 'Löytyi: ${r.label}', 'Found: ${r.label}'),
        tx(
          context,
          'Valitse mitkä tulevat kotinäkymään ja anna niille nimet (esim. Lämmitys, Ulkovalot).',
          'Pick what goes on the home view and name them.',
        ),
      ),
      if (destinationRooms.length > 1) ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: const ValueKey('wiz-destination-room'),
          initialValue: selectedDashboardId,
          decoration: InputDecoration(
            labelText: tx(context, 'Lisää paikkaan ja huoneeseen', 'Add to place and room'),
            helperText: tx(
              context,
              'Laitteet lisätään Molaplanin huoneeseen. Home Assistantin alueita ei luoda tänne automaattisesti.',
              'Devices are added to a Molaplan room. Home Assistant areas are not created here automatically.',
            ),
          ),
          items: [
            for (final room in destinationRooms)
              DropdownMenuItem(value: room.id, child: Text(room.name)),
          ],
          onChanged: (value) => setState(() => targetDashboardId = value),
        ),
      ],
      for (final w in (r.data['warnings'] as List?) ?? const [])
        _banner(
          context,
          icon: Icons.info_outline,
          color: Colors.orange,
          text: '$w',
        ),
      if (((r.data['tech'] as List?) ?? const []).isNotEmpty)
        ExpansionTile(
          key: const ValueKey('wiz-tech'),
          tilePadding: EdgeInsets.zero,
          title: Text(
            tx(context, 'Tekniset tiedot', 'Technical details'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          children: [
            SelectableText(
              ((r.data['tech'] as List).map((x) => '$x')).join('\n'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      if (alreadyKeys.isNotEmpty)
        ShowAlreadyAddedToggle(
          count: alreadyKeys.length,
          value: showAlreadyAdded,
          onChanged: (v) => setState(() => showAlreadyAdded = v),
        ),
      if (ordered.every((e) => alreadyKeys.contains(e.key)))
        const AllAlreadyAddedNotice(),
      if (visible.length > 3)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const ValueKey('wiz-select-all'),
            onPressed: () => setState(() {
              // Select-all applies to new items only – already-added stay unchecked.
              final keys = visible
                  .where((e) => !alreadyKeys.contains(e.key))
                  .map((e) => e.key)
                  .toSet();
              if (keys.isEmpty) return;
              final allOn = keys.every((k) => !skip.contains(k));
              if (allOn) {
                skip.addAll(keys);
              } else {
                skip.removeAll(keys);
              }
            }),
            child: Text(
              visible
                      .where(
                        (e) =>
                            !alreadyKeys.contains(e.key) &&
                            !skip.contains(e.key),
                      )
                      .isEmpty
                  ? tx(context, 'Poista valinnat', 'Select none')
                  : tx(
                      context,
                      'Valitse kaikki (${visible.where((e) => !alreadyKeys.contains(e.key)).length})',
                      'Select all (${visible.where((e) => !alreadyKeys.contains(e.key)).length})',
                    ),
            ),
          ),
        ),
      for (final (i, e) in visible.indexed) ...[
        if (heading(e).isNotEmpty &&
            (i == 0 || heading(visible[i - 1]) != heading(e)))
          Padding(
            key: ValueKey('wiz-group-${heading(e)}'),
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Text(
              heading(e),
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ),
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
            child: Row(
              children: [
                Checkbox(
                  key: ValueKey('wiz-item-${e.key}'),
                  value: !skip.contains(e.key),
                  onChanged: (v) => setState(
                    () => v == true ? skip.remove(e.key) : skip.add(e.key),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        key: ValueKey('wiz-name-${e.key}'),
                        controller: names[e.key],
                        style: const TextStyle(fontSize: 17),
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: tx(context, 'Nimi', 'Name'),
                        ),
                      ),
                      if (e.subtitle.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            e.subtitle,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      if (alreadyKeys.contains(e.key))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            alreadyAddedBadge(
                              tr: (fi, en) => tx(context, fi, en),
                            ),
                            key: ValueKey('wiz-added-${e.key}'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(
                  e.icon,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ],
      if (extrasList.isNotEmpty)
        SwitchListTile(
          key: const ValueKey('wiz-extras'),
          contentPadding: EdgeInsets.zero,
          value: extras,
          onChanged: (v) => setState(() {
            extras = v;
            for (final e in extrasList) {
              if (alreadyKeys.contains(e.key)) continue;
              v ? skip.remove(e.key) : skip.add(e.key);
            }
          }),
          title: Text(
            light
                ? tx(
                    context,
                    'Lisää myös kirkkaus / teho',
                    'Also add brightness / power',
                  )
                : tx(context, 'Näytä myös teho (W)', 'Also show power (W)'),
          ),
        ),
    ];
  }

  List<Widget> _done(BuildContext context) {
    final st = AppScope.read(context);
    final remoteOk = cloud || st.remote.isPaired || st.remote.bridgeOn;
    return [
      const Icon(Icons.check_circle, size: 96, color: Colors.green),
      const SizedBox(height: 12),
      _title(
        context,
        tx(
          context,
          'Valmis! $added ruutua lisätty',
          'Done! $added tiles added',
        ),
        remoteOk
            ? (cloud
                  ? tx(
                      context,
                      'Ruudut toimivat kotona ja kodin ulkopuolella pilven kautta – mitään muuta ei tarvitse tehdä.',
                      'The tiles work at home and away through the cloud – nothing else to do.',
                    )
                  : tx(
                      context,
                      'Ruudut toimivat kotona ja kodin ulkopuolella kotisillan kautta – mitään muuta ei tarvitse tehdä.',
                      'The tiles work at home and away through the home bridge – nothing else to do.',
                    ))
            : tx(
                context,
                'Ruudut toimivat nyt tässä verkossa. Etäohjaus onnistuu laitteen omalla pilvipalvelulla tai etäosoitteella. Kotisilta tarvitaan vain, jos laite vaatii yhteyden paikallisverkkoon; silloin sillan pitää olla aina päällä samassa paikassa.',
                'The tiles work on this network. Remote control can use the device’s own cloud service or a reachable remote address. A home bridge is only needed for devices that require local network access; that bridge must stay on at the site.',
              ),
      ),
      if (!remoteOk)
        OutlinedButton.icon(
          key: const ValueKey('wiz-setup-remote'),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const RemoteHubPage()),
          ),
          icon: const Icon(Icons.cloud_outlined),
          label: Text(
            tx(context, 'Etäkäyttö: pilvi, osoite tai kotisilta', 'Remote access: cloud, address or bridge'),
          ),
        ),
    ];
  }
}

/// t165u: one checklist row = one entity = one tile.
class WizEntity {
  WizEntity({
    required this.item,
    required this.index,
    required this.tile,
    required this.name,
    required this.preselect,
    this.group = '',
    this.subtitle = '',
  });
  final String item;
  final int index; // 0 = the item's main tile; 1… = its extra entities (power, brightness…)
  final TileConfig tile;
  final String name, group, subtitle;
  final bool preselect;

  String get key => index == 0 ? item : '$item#$index';
  EntityRole get role => tileRole(tile);
  IconData get icon => switch (role) {
    EntityRole.measurement => Icons.show_chart,
    EntityRole.control => Icons.toggle_on_outlined,
    EntityRole.media => Icons.videocam_outlined,
  };
}

/// Splits a connected device into entities: every tile the provider makes for an item is
/// its own row (the switch and its power meter separately).
List<WizEntity> wizEntities(DeviceProvider p, Connected r, String lang) {
  final out = <WizEntity>[];
  final keys = r.items.map((i) => i.key).toSet();
  for (final it in r.items) {
    final tiles = p.tiles(
      r,
      names: {it.key: it.name},
      skip: keys.difference({it.key}),
      power: true,
      lang: lang,
    );
    for (final (j, t) in tiles.indexed) {
      out.add(
        WizEntity(
          item: it.key,
          index: j,
          tile: t,
          name: j == 0 ? it.name : t.title,
          preselect: it.preselect,
          group: it.group,
          subtitle: j == 0
              ? it.subtitle
              : [if (t.unit.isNotEmpty) t.unit].join(),
        ),
      );
    }
  }
  return out;
}

/// The tiles for the ticked entities, with the names typed in the checklist.
List<TileConfig> wizTiles(
  DeviceProvider p,
  Connected r,
  List<WizEntity> entities, {
  required Set<String> skip,
  required Map<String, String> names,
  required String lang,
}) {
  final keys = r.items.map((i) => i.key).toSet();
  final out = <TileConfig>[];
  for (final it in r.items) {
    final mine = entities.where((e) => e.item == it.key).toList();
    if (mine.every((e) => skip.contains(e.key))) continue;
    final main = names[it.key]?.trim() ?? '';
    final tiles = p.tiles(
      r,
      names: {it.key: main.isEmpty ? it.name : main},
      skip: keys.difference({it.key}),
      power: true,
      lang: lang,
    );
    for (final (j, t) in tiles.indexed) {
      final e = mine.where((x) => x.index == j).firstOrNull;
      if (e == null || skip.contains(e.key)) continue;
      final typed = names[e.key]?.trim() ?? '';
      if (j > 0 && typed.isNotEmpty && typed != e.name) t.title = typed;
      out.add(t);
    }
  }
  return out;
}
