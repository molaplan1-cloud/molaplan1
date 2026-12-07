/// MPL-41 (R802, R805): live link to one sold device over the Molaplan MQTT service.
///
/// The app logs in with the signed-in user's access token (username "user"); the broker lets only the
/// device's owner in. Commands go to `mp/<id>/cmd`, status comes retained on `mp/<id>/state`, online /
/// offline on `mp/<id>/online`, command results on `mp/<id>/resp`. The controller keeps traffic small:
/// setpoint changes are debounced (1.2 s), commands are merged and sent at most every 3 s (the
/// device's own cooldown), status is asked once when the view opens.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';

import 'ilp_model.dart';
import 'mqtt_ws_io.dart' if (dart.library.js_interop) 'mqtt_ws_web.dart';
import 'owned_api.dart';

/// What the link needs from MQTT (a fake in tests).
abstract class IlpTransport {
  Future<bool> connect(
    String url,
    String clientId,
    String username,
    String password,
  );
  void subscribe(String filter);
  void publish(String topic, String payload);
  Stream<(String, String)> get messages;
  Stream<void> get disconnected;
  void close();
}

class MqttIlpTransport implements IlpTransport {
  MqttClient? _c;
  final _msgs = StreamController<(String, String)>.broadcast();
  final _down = StreamController<void>.broadcast();
  StreamSubscription? _sub;

  @override
  Stream<(String, String)> get messages => _msgs.stream;
  @override
  Stream<void> get disconnected => _down.stream;

  @override
  Future<bool> connect(
    String url,
    String clientId,
    String username,
    String password,
  ) async {
    final c = makeWsClient(url, clientId)
      ..keepAlivePeriod = 60
      ..connectTimeoutPeriod = 15000
      ..logging(on: false)
      ..setProtocolV311();
    c.onDisconnected = () => _down.add(null);
    c.connectionMessage = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .startClean();
    _c = c;
    try {
      // mqtt_client does not time out the WebSocket handshake (only the CONNACK wait
      // after the socket is open). Safari on cellular can stall on WSS; bound the whole
      // attempt so the UI cannot sit on "Yhdistetään…" forever.
      final s = await c
          .connect(username, password)
          .timeout(const Duration(seconds: 12));
      if (s?.state != MqttConnectionState.connected) return false;
    } catch (_) {
      try {
        c.disconnect();
      } catch (_) {}
      return false;
    }
    _sub = c.updates?.listen((events) {
      for (final e in events) {
        final m = e.payload;
        if (m is MqttPublishMessage) {
          String text;
          try {
            text = utf8.decode(m.payload.message);
          } catch (_) {
            continue;
          }
          _msgs.add((e.topic, text));
        }
      }
    });
    return true;
  }

  @override
  void subscribe(String filter) => _c?.subscribe(filter, MqttQos.atMostOnce);

  @override
  void publish(String topic, String payload) {
    final b = MqttClientPayloadBuilder()..addUTF8String(payload);
    _c?.publishMessage(topic, MqttQos.atLeastOnce, b.payload!);
  }

  @override
  void close() {
    _sub?.cancel();
    try {
      _c?.disconnect();
    } catch (_) {}
  }
}

enum IlpLinkState { connecting, connected, notOwner, noConnection }

class IlpController extends ChangeNotifier {
  IlpController({
    required this.id,
    required this.token,
    IlpTransport Function()? transport,
    this.base = mqttBrokerBase,
    this.cooldown = const Duration(milliseconds: 3200),
    this.debounce = const Duration(milliseconds: 1200),
    this.offlineHold = const Duration(seconds: 8),
    this.connectTimeout = const Duration(seconds: 12),
    this.lastSeen,
  }) : _newTransport = transport ?? MqttIlpTransport.new,
       topics = IlpTopics(id);

  final String id;
  final Future<String?> Function() token;
  final IlpTransport Function() _newTransport;
  final String base;
  final Duration cooldown, debounce;

  /// How long a drop must last before the badge shows "offline" (short flaps stay hidden).
  final Duration offlineHold;

  /// Bound for token fetch + MQTT connect (the browser client has no handshake timeout).
  final Duration connectTimeout;
  final IlpTopics topics;

  IlpTransport? _t;
  IlpLinkState state = IlpLinkState.connecting;
  IlpStatus? status;
  bool? deviceOnline;
  DateTime? lastUpdate;

  /// Last time we knew the device was on the broker, or the account's last_seen.
  DateTime? lastSeen;
  IlpDiag? diag;

  /// Online-to-offline transitions in this session (for the "yhteys katkeilee" badge).
  int flapCount = 0;
  final List<DateTime> _drops = [];
  Timer? _offlineHoldTimer;
  bool _settledOffline = false;

  /// Last command problem in plain Finnish / English (null = none).
  (String, String)? notice;
  bool _closed = false;
  int _tries = 0;
  Timer? _retry, _sendTimer, _debounceTimer;
  final Map<String, Object?> _pending = {};
  DateTime? _lastSent;
  final List<StreamSubscription> _subs = [];
  @visibleForTesting
  final sent = <Map<String, dynamic>>[];

  /// Whether the device has been offline long enough to treat it as down (commands, badge).
  bool get deviceSettledOffline => deviceOnline == false && _settledOffline;

  /// Recent drops (2+ in 60 s) mean the badge should say the link is flapping, not blink.
  bool get linkFlapping {
    final now = DateTime.now();
    final n = _drops
        .where((t) => now.difference(t) <= const Duration(seconds: 60))
        .length;
    return n >= 2;
  }

  /// Finnish / English badge for the connection indicator. [kind] is connecting / notOwner /
  /// noConnection / flapping / online / offline / waiting.
  (String, String, String) get linkBadge {
    if (state == IlpLinkState.connecting)
      return (
        'Yhdistetään palvelimeen',
        'Connecting to the service',
        'connecting',
      );
    if (state == IlpLinkState.notOwner)
      return ('Ei käyttöoikeutta', 'No access', 'notOwner');
    // A link that just dropped and is being re-opened is not shown as "no connection" (t413u): the
    // badge keeps the device's last known state for [linkGrace] while the app reconnects.
    if (state == IlpLinkState.noConnection && !_inGrace)
      return (
        'Ei yhteyttä palveluun',
        'No connection to the service',
        'noConnection',
      );
    if (state == IlpLinkState.connected || state == IlpLinkState.noConnection) {
      if (linkFlapping)
        return ('Yhteys katkeilee', 'Connection is flapping', 'flapping');
      if (deviceOnline == true || (deviceOnline == false && !_settledOffline)) {
        return ('Yhteydessä', 'Online', 'online');
      }
      if (deviceOnline == false)
        return ('Laite ei ole yhteydessä', 'Device is offline', 'offline');
      return ('Odotetaan laitetta…', 'Waiting for the device…', 'waiting');
    }
    return (
      'Yhdistetään palvelimeen',
      'Connecting to the service',
      'connecting',
    );
  }

  /// How long a dropped app link may be hidden while it reconnects.
  static const linkGrace = Duration(seconds: 12);
  DateTime? _lostAt;
  Timer? _graceTimer;
  bool get _inGrace =>
      _lostAt != null && DateTime.now().difference(_lostAt!) < linkGrace;

  Future<void> start() async {
    _closed = false;
    await _connect();
  }

  Future<void> _connect() async {
    try {
      await _connectOnce();
    } catch (_) {
      // Any unexpected error must end in a visible state + retry, never an endless spinner.
      if (_closed) return;
      _t?.close();
      _failConnect();
    }
  }

  Future<void> _connectOnce() async {
    if (_closed) return;
    state = IlpLinkState.connecting;
    notifyListeners();
    String? tok;
    try {
      tok = await token().timeout(connectTimeout);
    } on TimeoutException {
      tok = null;
      // A hung token refresh is a service problem, not "not the owner".
      _failConnect();
      return;
    }
    if (tok == null) {
      state = IlpLinkState.notOwner;
      notifyListeners();
      return;
    }
    final t = _newTransport();
    _t = t;
    // NB: `1 << 32` is 0 in the browser (JS 32-bit shifts) → nextInt(0) threw a RangeError there and the
    // view sat on "Yhdistetään…" forever (web only). Keep the bound ≤ 2^31.
    final clientId = 'app-${Random().nextInt(0x7fffffff).toRadixString(16)}';
    bool ok = false;
    try {
      ok = await t
          .connect('$base$id', clientId, 'user', tok)
          .timeout(connectTimeout);
    } on TimeoutException {
      t.close();
      ok = false;
    }
    if (_closed) {
      t.close();
      return;
    }
    if (!ok) {
      t.close();
      _failConnect();
      return;
    }
    _tries = 0;
    _lostAt = null;
    state = IlpLinkState.connected;
    _subs
      ..forEach((s) => s.cancel())
      ..clear();
    _subs.add(t.messages.listen(_onMessage));
    _subs.add(
      t.disconnected.listen((_) {
        if (_closed) return;
        // Do not sit on "Yhdistetään…" between retries — show the error and retry in the background.
        // A link that was up until now is re-opened at once and the badge holds for [linkGrace].
        if (state == IlpLinkState.connected) {
          _lostAt = DateTime.now();
          _tries = 0;
          _graceTimer?.cancel();
          _graceTimer = Timer(
            linkGrace + const Duration(milliseconds: 200),
            () {
              if (!_closed) notifyListeners();
            },
          );
        } else {
          _tries++;
        }
        state = IlpLinkState.noConnection;
        notifyListeners();
        _scheduleRetry();
      }),
    );
    t.subscribe(topics.all);
    _publish({'cmd': 'status'});
    notifyListeners();
  }

  void _failConnect() {
    _tries++;
    state = IlpLinkState.noConnection;
    notifyListeners();
    _scheduleRetry();
  }

  void _scheduleRetry() {
    _retry?.cancel();
    final s = _inGrace && _tries == 0 ? 1 : [3, 5, 10, 30, 60][min(_tries, 4)];
    _retry = Timer(Duration(seconds: s), () {
      _t?.close();
      unawaited(_connect());
    });
  }

  void _onMessage((String, String) m) {
    final (topic, text) = m;
    if (topic == topics.state) {
      try {
        status = IlpStatus.fromJson(
          Map<String, dynamic>.from(jsonDecode(text) as Map),
        );
        lastUpdate = status!.ts ?? DateTime.now();
        // Our own unsent changes stay visible until they are sent.
        if (_pending.isNotEmpty) status = _optimistic(status!);
      } catch (_) {}
    } else if (topic == topics.online) {
      final up = text.trim() == '1';
      _onOnline(up);
    } else if (topic == topics.diag) {
      try {
        final parsed = IlpDiag.tryParse(jsonDecode(text));
        if (parsed != null) {
          // Keep a previously fetched event log if this snapshot has none.
          if (parsed.log.isEmpty && diag != null && diag!.log.isNotEmpty) {
            final m = Map<String, dynamic>.from(parsed.raw);
            m['log'] = diag!.log;
            diag = IlpDiag(m);
          } else {
            diag = parsed;
          }
        }
      } catch (_) {}
    } else if (topic == topics.resp) {
      try {
        final j = Map<String, dynamic>.from(jsonDecode(text) as Map);
        if (j['ok'] == false) {
          final e = '${j['error']}';
          if (e == 'cooldown') {
            _armSend(
              Duration(
                milliseconds: ((j['wait'] as num?)?.toInt() ?? 1000) + 300,
              ),
            );
          } else {
            notice = switch (e) {
              'stale' => (
                'Toisaalla tehtiin uudempi muutos – näytetään laitteen todellinen tila.',
                'A newer change was made elsewhere – showing the device\'s real state.',
              ),
              'rate_limited' => (
                'Liian monta muutosta – odota hetki.',
                'Too many changes – wait a moment.',
              ),
              'device_offline' => (
                'Laite ei ole yhteydessä. Muutos ei mennyt perille.',
                'The device is offline. The change did not get through.',
              ),
              'heat pump brand not chosen' => (
                'Valitse lämpöpumpun merkki kohdasta Edistyneet.',
                'Choose the heat pump brand under Advanced.',
              ),
              _ => (
                'Laite ei hyväksynyt muutosta: $e',
                'The device did not accept the change: $e',
              ),
            };
          }
        } else {
          notice = null;
          final parsed = IlpDiag.tryParse(j);
          if (parsed != null && (parsed.log.isNotEmpty || parsed.fw.isNotEmpty))
            diag = parsed;
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  void _onOnline(bool up) {
    final was = deviceOnline;
    deviceOnline = up;
    if (up) {
      _offlineHoldTimer?.cancel();
      _settledOffline = false;
      lastSeen = DateTime.now();
    } else {
      if (was == true) {
        flapCount++;
        _drops.add(DateTime.now());
      }
      _offlineHoldTimer?.cancel();
      _offlineHoldTimer = Timer(offlineHold, () {
        if (deviceOnline == false) {
          _settledOffline = true;
          notifyListeners();
        }
      });
    }
  }

  IlpStatus _optimistic(IlpStatus s) => s.copyWith(
    power:
        _pending['power'] as bool? ?? (_pending['mode'] != null ? true : null),
    mode: _pending['mode'] as String?,
    setpoint: (_pending['temp'] as num?)?.toDouble(),
    fan: _pending['fan'] as String?,
    swing: _pending['swing'] as bool?,
    vane:
        _pending['vane'] as String? ??
        (_pending['swing'] is bool
            ? (_pending['swing'] == true ? 'auto' : 'off')
            : null),
    hvane:
        _pending['hvane'] as String? ??
        (_pending['hswing'] is bool
            ? (_pending['hswing'] == true ? 'auto' : 'off')
            : null),
  );

  static int _lastSeq = 0;

  /// Strictly increasing command order for the device (last change wins, also across clients):
  /// the wall clock, but never behind what the device already applied.
  int _nextSeq() {
    var n = DateTime.now().millisecondsSinceEpoch;
    final dev = status?.seq ?? 0;
    if (n <= dev) n = dev + 1;
    if (n <= _lastSeq) n = _lastSeq + 1;
    return _lastSeq = n;
  }

  void _publish(Map<String, dynamic> cmd) {
    sent.add(cmd);
    _t?.publish(topics.cmd, jsonEncode(cmd));
  }

  /// Merges [fields] into the next "set" command; sent when the device's cooldown allows.
  void _queue(Map<String, Object?> fields, {bool debounced = false}) {
    _pending.addAll(fields);
    if (status != null) status = _optimistic(status!);
    notice = null;
    notifyListeners();
    if (debounced) {
      _debounceTimer?.cancel();
      _debounceTimer = Timer(debounce, () => _armSend(Duration.zero));
    } else {
      _armSend(Duration.zero);
    }
  }

  void _armSend(Duration extra) {
    _sendTimer?.cancel();
    final since = _lastSent == null
        ? cooldown
        : DateTime.now().difference(_lastSent!);
    var wait = since >= cooldown ? Duration.zero : cooldown - since;
    if (extra > wait) wait = extra;
    _sendTimer = Timer(wait, _flush);
  }

  void _flush() {
    if (_pending.isEmpty || state != IlpLinkState.connected) return;
    if (_debounceTimer?.isActive ?? false) return;
    _publish({'cmd': 'set', ..._pending, 'seq': _nextSeq()});
    _pending.clear();
    _lastSent = DateTime.now();
  }

  void setSetpoint(double v) =>
      _queue({'temp': (v * 2).round() / 2}, debounced: true);
  void setMode(String m) => _queue({'mode': m});
  void setPower(bool on) => _queue({'power': on});
  void setFan(String f) => _queue({'fan': f});
  void setSwing(bool on) => _queue({'vane': on ? 'auto' : 'off'});
  void setVane(String v) => _queue({'vane': v});
  void setHVane(String v) => _queue({'hvane': v});
  void setBrand(String brand) => _publish({
    'cmd': 'config',
    'variant': status?.variant ?? 'ir',
    'brand': brand,
  });

  /// Hardware variant (IR / wired); the brand is chosen again for the new variant.
  void setVariant(String variant) =>
      _publish({'cmd': 'config', 'variant': variant, 'brand': ''});
  void refresh() => _publish({'cmd': 'status'});
  void requestDiag() => _publish({'cmd': 'diag_log'});

  /// Customer-chosen name, stored on the device too (NVS, mDNS TXT, /api/info) – t400u.
  void setName(String name) => _publish({'cmd': 'config', 'name': name.trim()});
  void updateFirmware() => _publish({'cmd': 'ota'});

  @override
  void dispose() {
    _closed = true;
    _retry?.cancel();
    _sendTimer?.cancel();
    _debounceTimer?.cancel();
    _offlineHoldTimer?.cancel();
    _graceTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _t?.close();
    super.dispose();
  }
}
