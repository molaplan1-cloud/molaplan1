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
  Future<bool> connect(String url, String clientId, String username, String password);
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
  Future<bool> connect(String url, String clientId, String username, String password) async {
    final c = makeWsClient(url, clientId)
      ..keepAlivePeriod = 60
      ..connectTimeoutPeriod = 15000
      ..logging(on: false)
      ..setProtocolV311();
    c.onDisconnected = () => _down.add(null);
    c.connectionMessage = MqttConnectMessage().withClientIdentifier(clientId).startClean();
    _c = c;
    try {
      final s = await c.connect(username, password);
      if (s?.state != MqttConnectionState.connected) return false;
    } catch (_) {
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
  }) : _newTransport = transport ?? MqttIlpTransport.new,
       topics = IlpTopics(id);

  final String id;
  final Future<String?> Function() token;
  final IlpTransport Function() _newTransport;
  final String base;
  final Duration cooldown, debounce;
  final IlpTopics topics;

  IlpTransport? _t;
  IlpLinkState state = IlpLinkState.connecting;
  IlpStatus? status;
  bool? deviceOnline;
  DateTime? lastUpdate;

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

  Future<void> start() async {
    _closed = false;
    await _connect();
  }

  Future<void> _connect() async {
    if (_closed) return;
    state = IlpLinkState.connecting;
    notifyListeners();
    final tok = await token();
    if (tok == null) {
      state = IlpLinkState.notOwner;
      notifyListeners();
      return;
    }
    final t = _newTransport();
    _t = t;
    final clientId = 'app-${Random().nextInt(1 << 32).toRadixString(16)}';
    final ok = await t.connect('$base$id', clientId, 'user', tok);
    if (_closed) {
      t.close();
      return;
    }
    if (!ok) {
      t.close();
      _tries++;
      // Refused right away twice in a row with a fresh token = not this user's device.
      state = _tries >= 3 ? IlpLinkState.noConnection : IlpLinkState.connecting;
      notifyListeners();
      _scheduleRetry();
      return;
    }
    _tries = 0;
    state = IlpLinkState.connected;
    _subs
      ..forEach((s) => s.cancel())
      ..clear();
    _subs.add(t.messages.listen(_onMessage));
    _subs.add(t.disconnected.listen((_) {
      if (_closed) return;
      state = IlpLinkState.connecting;
      notifyListeners();
      _scheduleRetry();
    }));
    t.subscribe(topics.all);
    _publish({'cmd': 'status'});
    notifyListeners();
  }

  void _scheduleRetry() {
    _retry?.cancel();
    final s = [3, 5, 10, 30, 60][min(_tries, 4)];
    _retry = Timer(Duration(seconds: s), () {
      _t?.close();
      unawaited(_connect());
    });
  }

  void _onMessage((String, String) m) {
    final (topic, text) = m;
    if (topic == topics.state) {
      try {
        status = IlpStatus.fromJson(Map<String, dynamic>.from(jsonDecode(text) as Map));
        lastUpdate = status!.ts ?? DateTime.now();
        // Our own unsent changes stay visible until they are sent.
        if (_pending.isNotEmpty) status = _optimistic(status!);
      } catch (_) {}
    } else if (topic == topics.online) {
      deviceOnline = text.trim() == '1';
    } else if (topic == topics.resp) {
      try {
        final j = Map<String, dynamic>.from(jsonDecode(text) as Map);
        if (j['ok'] == false) {
          final e = '${j['error']}';
          if (e == 'cooldown') {
            _armSend(Duration(milliseconds: ((j['wait'] as num?)?.toInt() ?? 1000) + 300));
          } else {
            notice = switch (e) {
              'rate_limited' => ('Liian monta muutosta – odota hetki.', 'Too many changes – wait a moment.'),
              'device_offline' => ('Laite ei ole yhteydessä. Muutos ei mennyt perille.', 'The device is offline. The change did not get through.'),
              'heat pump brand not chosen' => ('Valitse lämpöpumpun merkki kohdasta Edistyneet.', 'Choose the heat pump brand under Advanced.'),
              _ => ('Laite ei hyväksynyt muutosta: $e', 'The device did not accept the change: $e'),
            };
          }
        } else {
          notice = null;
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  IlpStatus _optimistic(IlpStatus s) => s.copyWith(
    power: _pending['power'] as bool? ?? (_pending['mode'] != null ? true : null),
    mode: _pending['mode'] as String?,
    setpoint: (_pending['temp'] as num?)?.toDouble(),
    fan: _pending['fan'] as String?,
    swing: _pending['swing'] as bool?,
  );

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
    final since = _lastSent == null ? cooldown : DateTime.now().difference(_lastSent!);
    var wait = since >= cooldown ? Duration.zero : cooldown - since;
    if (extra > wait) wait = extra;
    _sendTimer = Timer(wait, _flush);
  }

  void _flush() {
    if (_pending.isEmpty || state != IlpLinkState.connected) return;
    if (_debounceTimer?.isActive ?? false) return;
    _publish({'cmd': 'set', ..._pending});
    _pending.clear();
    _lastSent = DateTime.now();
  }

  void setSetpoint(double v) => _queue({'temp': (v * 2).round() / 2}, debounced: true);
  void setMode(String m) => _queue({'mode': m});
  void setPower(bool on) => _queue({'power': on});
  void setFan(String f) => _queue({'fan': f});
  void setSwing(bool on) => _queue({'swing': on});
  void setBrand(String brand) => _publish({'cmd': 'config', 'variant': status?.variant ?? 'ir', 'brand': brand});

  /// Hardware variant (IR / wired); the brand is chosen again for the new variant.
  void setVariant(String variant) => _publish({'cmd': 'config', 'variant': variant, 'brand': ''});
  void refresh() => _publish({'cmd': 'status'});
  void updateFirmware() => _publish({'cmd': 'ota'});

  @override
  void dispose() {
    _closed = true;
    _retry?.cancel();
    _sendTimer?.cancel();
    _debounceTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _t?.close();
    super.dispose();
  }
}
