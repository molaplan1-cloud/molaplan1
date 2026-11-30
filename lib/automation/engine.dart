/// Runs automations, scenes and scripts (t126u, t135u, t136u). Pure Dart: the app runs it when
/// there is no home bridge; otherwise the bridge runs it (also when every app is closed).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../l10n/l10n.dart';
import '../core/security_state.dart';
import '../drivers/driver.dart' show TimedValue;
import 'model.dart';
import '../notify/event_prefs.dart';
import 'reminders.dart';
import 'script_lang.dart';

/// What the engine needs from its host (the app or the bridge).
abstract class AutoEnv {
  DateTime now();

  /// Current raw value of a tile (throws when the device does not answer).
  Future<Object?> read(String tileId);

  /// Truthiness of [v] for the tile (its own on-value, else the usual true/on/1…).
  bool isOn(String tileId, Object? v);

  /// op: on | off | toggle | set (value).
  Future<void> act(String tileId, String op, Object? value);

  /// Tile id by its title (scripts use names).
  String? tileByName(String name);
  String tileTitle(String tileId);

  /// Spot price now (c/kWh) and today's prices per local hour (null = unknown).
  Future<double?> priceNow();
  Future<Map<int, double>> pricesToday();

  /// t168u: today's slots at the area's resolution (15 min where published; hours when
  /// "Näytä tuntikeskiarvona" is on): (start, minutes, c/kWh).
  Future<List<(DateTime, int, double)>> priceSlotsToday();
  Future<double?> outdoorTemp();

  /// Home location for sunrise/sunset (null = unknown).
  (double, double)? get location;

  /// Delivers a notification (ntfy and/or local). Quiet hours/mute are handled by the engine.
  Future<void> notify(String title, String body, int priority, String? tileId);

  /// Morning summary text (weather, price, home) for the `{summary}` placeholder.
  Future<String> summaryText();
}

/// v0.11.0: extra data for reminders (implemented by [PackageEnv]; other envs skip the
/// price / forecast reminders).
abstract class ReminderEnv {
  /// Price slots of today + [offset] days (start, minutes, c/kWh incl. VAT); empty = unknown.
  Future<List<(DateTime, int, double)>> priceSlotsDay(int offset);

  /// Hourly forecast (hour start, °C) for today and the next days; empty = unknown.
  Future<List<(DateTime, double)>> forecastPoints();
  String get lang;
}

/// t168u: the start of the slot containing [now] if it is among today's [hours] cheapest
/// hours' worth of slots (n × 4 quarters on 15-min data), else null.
DateTime? cheapestSlotNow(List<(DateTime, int, double)> slots, int hours, DateTime now) {
  if (slots.isEmpty) return null;
  final minutes = slots.first.$2;
  final take = (hours * 60 / minutes).round();
  final cheap = ([...slots]..sort((x, y) => x.$3.compareTo(y.$3))).take(take);
  for (final s in cheap) {
    if (!now.isBefore(s.$1) && now.isBefore(s.$1.add(Duration(minutes: s.$2)))) return s.$1;
  }
  return null;
}

String hashPin(String pin) => sha256.convert(utf8.encode('molaplan-pin:${pin.trim()}')).toString();

int? _hm(String? s) {
  final m = RegExp(r'^(\d{1,2})[:.](\d{2})$').firstMatch(s?.trim() ?? '');
  if (m == null) return null;
  return int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

String hmText(int minutes) => '${'${(minutes ~/ 60) % 24}'.padLeft(2, '0')}:${'${minutes % 60}'.padLeft(2, '0')}';

/// Inside 'HH:MM'–'HH:MM' (wraps midnight).
bool inWindow(DateTime t, String? from, String? to) {
  final a = _hm(from), b = _hm(to);
  if (a == null || b == null) return false;
  final m = t.hour * 60 + t.minute;
  return a <= b ? (m >= a && m < b) : (m >= a || m < b);
}

/// Sunrise and sunset (local time) for [day] at lat/lon – NOAA algorithm, ±1 min. Null in polar
/// day/night.
(DateTime, DateTime)? sunTimes(DateTime day, double lat, double lon) {
  final d = DateTime.utc(day.year, day.month, day.day);
  final n = d.difference(DateTime.utc(day.year, 1, 1)).inDays + 1;
  const rad = math.pi / 180;
  DateTime? at(bool rise) {
    final lngHour = lon / 15;
    final t = n + ((rise ? 6 : 18) - lngHour) / 24;
    final m = 0.9856 * t - 3.289;
    var l = m + 1.916 * math.sin(m * rad) + 0.020 * math.sin(2 * m * rad) + 282.634;
    l = (l % 360 + 360) % 360;
    var ra = math.atan(0.91764 * math.tan(l * rad)) / rad;
    ra = (ra % 360 + 360) % 360;
    ra += (l / 90).floor() * 90 - (ra / 90).floor() * 90;
    ra /= 15;
    final sinDec = 0.39782 * math.sin(l * rad);
    final cosDec = math.cos(math.asin(sinDec));
    final cosH = (math.cos(90.833 * rad) - sinDec * math.sin(lat * rad)) / (cosDec * math.cos(lat * rad));
    if (cosH > 1 || cosH < -1) return null;
    var h = rise ? 360 - math.acos(cosH) / rad : math.acos(cosH) / rad;
    h /= 15;
    final localT = h + ra - 0.06571 * t - 6.622;
    final ut = ((localT - lngHour) % 24 + 24) % 24;
    return d.add(Duration(seconds: (ut * 3600).round())).toLocal();
  }

  final r = at(true), s = at(false);
  if (r == null || s == null) return null;
  return (r, s);
}

bool compare(Object? v, String cmp, Object? target) {
  final a = v is num ? v.toDouble() : double.tryParse('$v'.replaceAll(',', '.'));
  final b = target is num ? target.toDouble() : double.tryParse('$target'.replaceAll(',', '.'));
  if (a == null || b == null) {
    final eq = '$v'.toLowerCase() == '$target'.toLowerCase();
    return cmp == '!=' ? !eq : (cmp == '==' && eq);
  }
  return switch (cmp) {
    '>' => a > b,
    '<' => a < b,
    '>=' => a >= b,
    '<=' => a <= b,
    '!=' => a != b,
    _ => a == b,
  };
}

class _AState {
  bool? last; // previous truth of an edge trigger
  String? firedKey; // time/sun/price-hour key already fired
  DateTime? lastRun;
  DateTime? stateSince;
  bool stateDelayFired = false;
  DateTime? offlineSince;
  bool offlineFired = false;
}

class AutomationEngine {
  AutomationEngine(
    this.env, {
    this.onHistory,
    this.onChange,
    this.maxHistory = 200,
    this.onReminderState,
    this.onNotice,
    this.eventDrivenStates = false,
  });

  /// v0.11.0: persist reminder state (what was already notified + the notice list).
  final void Function(Map<String, dynamic> state)? onReminderState;

  /// A reminder was delivered (the app shows the ones that were not pushed via ntfy).
  final void Function(Notice n, Reminder r)? onNotice;

  /// App-side engines can rely on LAN push events for state transitions. Bridge/CLI engines keep
  /// their polling fallback, because they may not own a live driver stream.
  final bool eventDrivenStates;

  /// Delivered reminder notifications, newest first (the general list).
  final notices = <Notice>[];

  /// Reminder id → last matched key; `edge:<id>` → '1' / '0' (sensor / device state).
  final remFired = <String, String>{};
  final _remLastRun = <String, DateTime>{};
  final _remOffline = <String, DateTime>{};
  final _tileEventQueues = <String, Future<void>>{};
  DateTime? _remLastTick;
  DateTime? _remSlowAt;
  static const maxNotices = 100;
  final AutoEnv env;
  AutomationSettings settings = AutomationSettings();

  /// Persist the history (called after each entry).
  final void Function(List<RunEntry>)? onHistory;
  final void Function()? onChange;
  final int maxHistory;

  final history = <RunEntry>[];
  final _state = <String, _AState>{};
  // Last state delivered through the live event channel, kept per tile rather than per rule.
  // This gives newly added rules a baseline even when a listener was already running before the
  // rule was created, while still ensuring the first observed state never fires an edge trigger.
  final _lastTileEventOn = <String, bool>{};
  final _stateDelayTimers = <String, Timer>{};
  final running = <String, ScriptCancel>{};
  Timer? _timer;
  bool _ticking = false;
  bool _started = false;
  Duration _baseEvery = const Duration(seconds: 30);

  void update(AutomationSettings s) {
    final previous = settings.automations;
    settings = s;
    _state.removeWhere((k, _) => !s.automations.any((a) => a.id == k));
    for (final id in List<String>.of(_stateDelayTimers.keys)) {
      final oldRule = previous.where((a) => a.id == id).firstOrNull;
      final newRule = s.automations.where((a) => a.id == id && a.enabled).firstOrNull;
      final oldDelay = (oldRule?.trigger.args['forSeconds'] as num?)?.toInt() ?? 0;
      final newDelay = (newRule?.trigger.args['forSeconds'] as num?)?.toInt() ?? 0;
      final targetChanged = oldRule == null ||
          newRule == null ||
          oldRule.trigger.kind != newRule.trigger.kind ||
          oldRule.trigger.tileId != newRule.trigger.tileId ||
          oldRule.trigger.args['to'] != newRule.trigger.args['to'];
      if (newRule == null || targetChanged || oldDelay != newDelay) {
        _stateDelayTimers.remove(id)?.cancel();
        final state = _state[id];
        if (targetChanged && state != null) {
          state
            ..last = null
            ..stateSince = null
            ..stateDelayFired = false;
        } else if (newRule != null &&
            newDelay > 0 &&
            state?.last == true &&
            state?.stateSince != null &&
            state?.stateDelayFired != true) {
          _scheduleStateDelay(newRule, newRule.trigger.tileId, newDelay, state!.stateSince!);
        } else if (newDelay <= 0 && state != null) {
          state
            ..stateSince = null
            ..stateDelayFired = false;
        }
      }
    }
    final ids = {for (final r in s.reminders) r.id};
    remFired.removeWhere((k, _) => !ids.contains(k.startsWith('edge:') ? k.substring(5) : k));
    _remSlowAt = null; // re-check prices / forecast at once after a change
    _configureTimer();
  }

  void start({Duration every = const Duration(seconds: 30)}) {
    _started = true;
    _baseEvery = every;
    _configureTimer();
    unawaited(tick());
  }

  /// State changes with a delay schedule one one-shot timer per automation below; the regular
  /// engine tick can stay at its normal interval instead of polling every second.
  void _configureTimer() {
    if (!_started) return;
    _timer?.cancel();
    _timer = Timer.periodic(_baseEvery, (_) => tick());
  }

  void stop() {
    _started = false;
    _timer?.cancel();
    _timer = null;
    for (final timer in _stateDelayTimers.values) {
      timer.cancel();
    }
    _stateDelayTimers.clear();
    for (final c in running.values) {
      c.cancel();
    }
  }

  /// Handles a state update already observed by a live tile (for example, a Home Assistant
  /// websocket event). State triggers and device reminders must react to the transition itself;
  /// periodic reads can miss short doorbell and motion pulses.
  Future<void> onTileState(String tileId, Object? value) {
    final previous = _tileEventQueues[tileId] ?? Future<void>.value();
    late final Future<void> current;
    current = previous
        .catchError((Object _) {})
        .then((_) => _handleTileState(tileId, value))
        .whenComplete(() {
          if (identical(_tileEventQueues[tileId], current)) _tileEventQueues.remove(tileId);
        });
    _tileEventQueues[tileId] = current;
    return current;
  }

  Future<void> _handleTileState(String tileId, Object? value) async {
    final now = env.now();
    // Normalize here as well as in the UI listener: bridge-owned watches and read fallbacks use
    // this engine directly and may carry the driver's timestamp wrapper.
    final eventValue = value is TimedValue ? value.value : value;
    final previousOn = _lastTileEventOn[tileId];
    final on = env.isOn(tileId, eventValue);
    for (final a in List.of(settings.automations)) {
      if (!a.enabled || a.trigger.kind != 'state' || a.trigger.tileId != tileId) continue;
      final s = _st(a.id);
      final matches = a.trigger.args['to'] == 'off' ? !on : on;
      // A normal dashboard tick may have already recorded the previous state before the live
      // stream emits its first edge. Use that per-rule baseline when no stream event has arrived;
      // otherwise a real LAN transition could be mistaken for the stream's initial snapshot.
      final previousMatches = previousOn == null
          ? s.last
          : (a.trigger.args['to'] == 'off' ? !previousOn : previousOn);
      final forSeconds = (a.trigger.args['forSeconds'] as num?)?.toInt() ?? 0;
      var fire = false;
      if (forSeconds <= 0) {
        _stateDelayTimers.remove(a.id)?.cancel();
        // Use consecutive event snapshots as the source of truth. Polling can miss short pulses,
        // and a newly added rule may not have its own previous state yet even though the tile
        // listener has already observed a baseline.
        final ruleAlreadyAtTarget = s.last == matches;
        s.last = matches;
        // Bridge polling is a fallback when its paired app is closed. If that read already ran
        // this edge, the later LAN push must not run the same automation a second time.
        fire = previousMatches == false && matches && !ruleAlreadyAtTarget;
      } else if (!matches) {
        _stateDelayTimers.remove(a.id)?.cancel();
        s.stateSince = null;
        s.stateDelayFired = false;
        s.last = false;
      } else {
        s.last = true;
        s.stateSince ??= now;
        if (!s.stateDelayFired && now.difference(s.stateSince!) >= Duration(seconds: forSeconds)) {
          _stateDelayTimers.remove(a.id)?.cancel();
          s.stateDelayFired = true;
          fire = true;
        } else if (!s.stateDelayFired) {
          _scheduleStateDelay(a, tileId, forSeconds, s.stateSince!);
        }
      }
      late final String decision;
      if (fire) {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Käynnistysehto täyttyi.', 'Event received: $eventValue. Trigger matched.');
      } else if (forSeconds > 0 && matches && s.stateDelayFired) {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Tämä viive-ehto on jo käynnistynyt.', 'Event received: $eventValue. This delayed trigger has already fired.');
      } else if (forSeconds > 0 && matches) {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Viive käynnissä ($forSeconds s).', 'Event received: $eventValue. Delay running ($forSeconds s).');
      } else if (forSeconds > 0) {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Tila ei vastaa käynnistysehtoa.', 'Event received: $eventValue. State does not match the trigger.');
      } else if (previousMatches == null) {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Alkutila asetettu; odotetaan tilan muutosta.', 'Event received: $eventValue. Initial state set; waiting for a change.');
      } else if (previousMatches == matches) {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Sama tila on jo käsitelty.', 'Event received: $eventValue. This state was already handled.');
      } else {
        decision = _traceText('Tapahtuma vastaanotettu: $eventValue. Tila ei vastaa käynnistysehtoa.', 'Event received: $eventValue. State does not match the trigger.');
      }
      _log(RunEntry(at: now, kind: 'trigger', id: a.id, name: a.name, msg: decision));
      if (fire) await runAutomation(a, stateEvent: true);
    }
    _lastTileEventOn[tileId] = on;
    for (final r in List.of(settings.reminders)) {
      if (!r.enabled || (r.kind != 'device' && r.kind != 'sensor') || r.tileId != tileId || r.args['state'] == 'offline') {
        continue;
      }
      final hit = await _stateHit(r, now, observedValue: eventValue, hasObservedValue: true);
      // _stateHit already detects the false→true edge and rejects duplicate state events. Do not
      // dedupe by hit.key here: it is timestamp-based, so two real pulses within the same
      // millisecond would collapse into one (e.g. a quick doorbell press).
      if (hit == null) continue;
      remFired[r.id] = hit.key;
      await _deliver(r, hit.vars);
      _saveReminders();
    }
    _saveReminders();
  }

  void _scheduleStateDelay(Automation automation, String tileId, int seconds, DateTime since) {
    if (_stateDelayTimers.containsKey(automation.id)) return;
    final remaining = Duration(seconds: seconds) - env.now().difference(since);
    late final Timer timer;
    timer = Timer(remaining.isNegative ? Duration.zero : remaining, () async {
      if (identical(_stateDelayTimers[automation.id], timer)) _stateDelayTimers.remove(automation.id);
      final current = settings.automations.where((a) => a.id == automation.id && a.enabled).firstOrNull;
      if (current == null || current.trigger.kind != 'state' || current.trigger.tileId != tileId) return;
      final currentDelay = (current.trigger.args['forSeconds'] as num?)?.toInt() ?? 0;
      if (currentDelay != seconds) return;
      final state = _st(current.id);
      if (state.stateDelayFired || state.stateSince != since) return;
      try {
        final value = await env.read(tileId);
        if (state.stateDelayFired || state.stateSince != since) return;
        final stillConfigured = settings.automations.any(
          (a) => a.id == current.id && a.enabled && a.trigger.kind == 'state' && a.trigger.tileId == tileId,
        );
        if (!stillConfigured) return;
        final on = env.isOn(tileId, value is TimedValue ? value.value : value);
        final matches = current.trigger.args['to'] == 'off' ? !on : on;
        if (!matches) {
          state
            ..stateSince = null
            ..stateDelayFired = false
            ..last = false;
          return;
        }
        state.stateDelayFired = true;
        _log(RunEntry(
          at: env.now(),
          kind: 'trigger',
          id: current.id,
          name: current.name,
          msg: _traceText('Viive täyttyi ($seconds s); tila on yhä voimassa.', 'Delay elapsed ($seconds s); the state is still active.'),
        ));
        await runAutomation(current, stateEvent: true);
      } catch (e) {
        _log(RunEntry(
          at: env.now(),
          kind: 'trigger',
          id: current.id,
          name: current.name,
          ok: false,
          msg: _traceText('Viiveen jälkeistä tilaa ei voitu tarkistaa: $e', 'Could not verify the state after the delay: $e'),
        ));
      }
    });
    _stateDelayTimers[automation.id] = timer;
  }

  DateTime? lastRun(String automationId) =>
      _state[automationId]?.lastRun ?? history.where((h) => h.id == automationId).firstOrNull?.at;

  void _log(RunEntry e) {
    history.insert(0, e);
    if (history.length > maxHistory) history.removeRange(maxHistory, history.length);
    onHistory?.call(history);
    onChange?.call();
  }

  /// One evaluation round (every 30 s, and right after a change).
  Future<void> tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      for (final a in List.of(settings.automations)) {
        if (!a.enabled) continue;
        try {
          if (await _fired(a)) {
            if (_hasWaitUntil(a.actions)) {
              // R289: e.g. "charge until the cheap hours end" can wait for hours – run it beside the
              // evaluation round (one run at a time per automation) instead of blocking every other one.
              if (_longRuns.add(a.id)) {
                unawaited(runAutomation(a).catchError((_) => false).whenComplete(() => _longRuns.remove(a.id)));
              }
            } else {
              await runAutomation(a);
            }
          }
        } catch (_) {}
      }
      await tickReminders();
    } finally {
      _ticking = false;
    }
  }

  _AState _st(String id) => _state.putIfAbsent(id, _AState.new);

  String _traceText(String fi, String en) => tr(env is ReminderEnv ? (env as ReminderEnv).lang : 'fi', fi, en);

  final Set<String> _longRuns = {};
  static bool _hasWaitUntil(List<ActionStep> l) => l.any(
    (s) => s.kind == 'waitUntil' || (s.kind == 'if' && (_hasWaitUntil(s.thenSteps) || _hasWaitUntil(s.elseSteps))),
  );

  // ------------------------------------------------------------ v0.11.0 reminders

  void loadReminderState(Map<String, dynamic>? j) {
    if (j == null) return;
    remFired
      ..clear()
      ..addAll({for (final e in ((j['fired'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'});
    notices
      ..clear()
      ..addAll([
        for (final e in (j['notices'] as List? ?? const [])) Notice.fromJson(Map<String, dynamic>.from(e as Map)),
      ]);
  }

  Map<String, dynamic> reminderState() => {
    'fired': remFired,
    'notices': [for (final n in notices) n.toJson()],
  };

  void _saveReminders() {
    onReminderState?.call(reminderState());
    onChange?.call();
  }

  /// Evaluates every enabled reminder: time / arrival / sensor / device on each tick, price and
  /// forecast at most every 5 minutes (they come from the shared caches).
  Future<void> tickReminders() async {
    final list = settings.reminders.where((r) => r.enabled).toList();
    final now = env.now();
    final last = _remLastTick;
    _remLastTick = now;
    if (list.isEmpty) return;
    final before = jsonEncode(remFired), nBefore = notices.length;
    final slow = _remSlowAt == null || now.difference(_remSlowAt!) >= const Duration(minutes: 5);
    if (slow) _remSlowAt = now;
    final re = env is ReminderEnv ? env as ReminderEnv : null;
    final dayCache = <int, DayPrices>{};
    Future<DayPrices> day(int o) async => dayCache[o] ??= DayPrices(re == null ? const [] : await re.priceSlotsDay(o));
    List<(DateTime, double)>? fc;
    for (final r in list) {
      try {
        ReminderHit? hit;
        switch (r.kind) {
          case 'price' || 'price_high':
            if (!slow) continue;
            final o = r.args['day'] == 'tomorrow' ? 1 : 0;
            final d = await day(o);
            final start = DateTime(now.year, now.month, now.day + o);
            if (r.kind == 'price') {
              hit = checkPrice(r, d, start, now);
            } else {
              final ref = await day(o - 1);
              hit = checkPriceHigh(r, d, start, now, reference: ref.known ? ref.avg : null);
            }
          case 'forecast':
            if (!slow || re == null) continue;
            fc ??= await re.forecastPoints();
            hit = checkForecast(r, fc, now);
          case 'time':
            hit = checkTime(r, now, last);
          case 'arrival':
            hit = checkArrival(r, now);
          case 'sensor' || 'device':
            // Live tile events handle ordinary state transitions. Polling here could consume a
            // short pulse before the websocket event reaches onTileState. Offline reminders are
            // the exception: they need a periodic reachability check, not a state edge.
            if (!eventDrivenStates || (r.kind == 'device' && r.args['state'] == 'offline')) {
              hit = await _stateHit(r, now);
            } else {
              continue;
            }
        }
        if (hit == null || remFired[r.id] == hit.key) continue;
        remFired[r.id] = hit.key;
        await _deliver(r, hit.vars);
      } catch (_) {}
    }
    if (jsonEncode(remFired) != before || notices.length != nBefore || notices.length == maxNotices) _saveReminders();
  }

  /// Sensor value / device state: notifies when the condition becomes true (not on the very first
  /// look, so a restart does not repeat it; the last state is kept in [remFired]).
  Future<ReminderHit?> _stateHit(Reminder r, DateTime now, {Object? observedValue, bool hasObservedValue = false}) async {
    final id = r.tileId;
    if (id.isEmpty) return null;
    bool ok;
    String value;
    final lang = env is ReminderEnv ? (env as ReminderEnv).lang : 'fi';
    if (r.kind == 'device' && r.args['state'] == 'offline') {
      final mins = (r.args['minutes'] as num?)?.toInt() ?? 15;
      try {
        await env.read(id);
        _remOffline.remove(id);
        ok = false;
      } catch (_) {
        final since = _remOffline.putIfAbsent(id, () => now);
        ok = now.difference(since).inMinutes >= mins;
      }
      value = tr(lang, 'ei vastaa ($mins min)', 'not answering ($mins min)');
    } else {
      final received = hasObservedValue ? observedValue : await env.read(id);
      final v = received is TimedValue ? received.value : received;
      if (r.kind == 'device' && r.args['condition'] == 'numeric') {
        ok = compare(v, '${r.args['cmp'] ?? '>'}', r.args['value']);
        value = v is num ? (v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1)) : '$v';
      } else if (r.kind == 'device' && r.args['condition'] == 'security') {
        final state = securityStateOf(v).name;
        ok = state == '${r.args['stateValue'] ?? ''}';
        value = securityLabel(v, lang);
      } else if (r.kind == 'device' && r.args['state'] == 'specific') {
        final wanted = '${r.args['stateValue'] ?? ''}'.trim().toLowerCase();
        ok = wanted.isNotEmpty && '$v'.trim().toLowerCase() == wanted;
        value = '$v';
      } else if (r.kind == 'device') {
        final on = env.isOn(id, v);
        ok = (r.args['state'] ?? 'on') == 'on' ? on : !on;
        value = on ? tr(lang, 'päällä', 'on') : tr(lang, 'pois päältä', 'off');
      } else {
        ok = compare(v, '${r.args['cmp'] ?? '>'}', r.args['value']);
        value = v is num ? (v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1)) : '$v';
      }
    }
    final key = 'edge:${r.id}';
    final prev = remFired[key];
    remFired[key] = ok ? '1' : '0';
    if (!(prev == '0' && ok)) return null;
    final lr = _remLastRun[r.id];
    if (lr != null && now.difference(lr).inMinutes < r.cooldownMin) return null;
    _remLastRun[r.id] = now;
    return ReminderHit('${now.millisecondsSinceEpoch}', {'tile': env.tileTitle(id), 'value': value});
  }

  Future<void> _deliver(Reminder r, Map<String, String> vars, {bool test = false}) async {
    final lang = env is ReminderEnv ? (env as ReminderEnv).lang : 'fi';
    final body = fillMessage(r.message.trim().isEmpty ? defaultMessage(r, lang) : r.message, vars);
    final title = test ? '${tr(lang, 'Kokeilu', 'Test')}: ${r.name}' : r.name;
    var pushed = false;
    if (r.push) {
      try {
        pushed = await sendNotification(title, body, priority: r.priority, tileId: r.tileId.isEmpty ? null : r.tileId);
      } catch (e) {
        // Keep the reminder visible even when the bridge cannot reach ntfy. Previously this
        // exception escaped to tickReminders' silent catch, so it looked as if no rule fired.
        _log(
          RunEntry(
            at: env.now(),
            kind: 'notify',
            id: r.tileId,
            name: title,
            ok: false,
            msg: 'Puhelinilmoituksen lähetys epäonnistui: $e',
          ),
        );
      }
    } else {
      _log(RunEntry(at: env.now(), kind: 'notify', id: r.id, name: title, msg: body));
    }
    final n = Notice(
      at: env.now(),
      source: 'reminder',
      id: r.id,
      title: title,
      body: body,
      priority: r.priority,
      pushed: pushed,
    );
    notices.insert(0, n);
    if (notices.length > maxNotices) notices.removeRange(maxNotices, notices.length);
    onNotice?.call(n, r);
  }

  /// "Kokeile": sends the reminder now with the current values where they are known.
  Future<void> testReminder(String id) async {
    final r = settings.reminders.where((x) => x.id == id).firstOrNull;
    if (r == null) throw StateError('not found');
    final now = env.now();
    final vars = <String, String>{};
    final re = env is ReminderEnv ? env as ReminderEnv : null;
    if (re != null && (r.kind == 'price' || r.kind == 'price_high')) {
      final o = r.args['day'] == 'tomorrow' ? 1 : 0;
      final d = DayPrices(await re.priceSlotsDay(o));
      if (d.known) {
        vars.addAll({'avg': fmt1(d.avg), 'max': fmt1(d.max), 'min': fmt1(d.min), 'hour': hhmm(d.maxAt)});
      }
      final s = DateTime(now.year, now.month, now.day + o);
      vars['date'] = '${s.day}.${s.month}.';
    }
    final arr = checkArrival(Reminder(name: '', kind: 'arrival', args: {...r.args, 'leadHours': 100000}), now);
    if (arr != null) vars.addAll(arr.vars);
    if (r.tileId.isNotEmpty) {
      vars['tile'] = env.tileTitle(r.tileId);
      try {
        vars['value'] = '${await env.read(r.tileId)}';
      } catch (_) {}
    }
    await _deliver(r, vars, test: true);
    _saveReminders();
  }

  /// Edge: true only when the condition goes false → true (not on the very first look).
  bool _edge(_AState s, bool now) {
    final prev = s.last;
    s.last = now;
    return prev == false && now;
  }

  Future<bool> _fired(Automation a) async {
    final t = a.trigger, s = _st(a.id), now = env.now();
    final day = '${now.year}-${now.month}-${now.day}';
    switch (t.kind) {
      case 'time':
        final at = _hm('${t.args['at']}');
        if (at == null) return false;
        final days = (t.args['days'] as List?)?.map((e) => (e as num).toInt()).toList() ?? const [];
        if (days.isNotEmpty && !days.contains(now.weekday)) return false;
        final m = now.hour * 60 + now.minute;
        if (m < at || m > at + 2) return false; // catch up within 2 min
        final key = '$day $at';
        if (s.firedKey == key) return false;
        s.firedKey = key;
        return true;
      case 'sun':
        final loc = env.location;
        if (loc == null) return false;
        final st = sunTimes(now, loc.$1, loc.$2);
        if (st == null) return false;
        final base = t.args['event'] == 'sunrise' ? st.$1 : st.$2;
        final at = base.add(Duration(minutes: (t.args['offset'] as num?)?.toInt() ?? 0));
        final diff = now.difference(at);
        if (diff.isNegative || diff > const Duration(minutes: 3)) return false;
        final key = '$day ${t.args['event']}';
        if (s.firedKey == key) return false;
        s.firedKey = key;
        return true;
      case 'price':
        final mode = '${t.args['mode'] ?? 'below'}';
        if (mode == 'cheapest') {
          final n = (t.args['hours'] as num?)?.toInt() ?? 3;
          final slot = cheapestSlotNow(await env.priceSlotsToday(), n, now);
          if (slot == null) return false;
          final key = '$day h${slot.hour}:${slot.minute}';
          if (s.firedKey == key) return false;
          s.firedKey = key;
          return true;
        }
        final p = await env.priceNow();
        if (p == null) return false;
        return _edge(s, compare(p, mode == 'above' ? '>' : '<', t.args['value']));
      case 'weather':
        final w = await env.outdoorTemp();
        if (w == null) return false;
        return _edge(s, compare(w, '${t.args['cmp'] ?? '<'}', t.args['value']));
      case 'offline':
        final mins = (t.args['minutes'] as num?)?.toInt() ?? 5;
        try {
          await env.read(t.tileId);
          s.offlineSince = null;
          s.offlineFired = false;
          return false;
        } catch (_) {
          s.offlineSince ??= now;
          if (s.offlineFired || now.difference(s.offlineSince!) < Duration(minutes: mins)) return false;
          s.offlineFired = true;
          return true;
        }
      case 'state':
        final v = await env.read(t.tileId);
        final on = env.isOn(t.tileId, v);
        final matches = t.args['to'] == 'off' ? !on : on;
        final forSeconds = (t.args['forSeconds'] as num?)?.toInt() ?? 0;
        // Immediate state triggers are event-only. A polling read can observe a pulsed state
        // before its websocket event is handled and incorrectly consume the transition.
        if (forSeconds <= 0 && eventDrivenStates) return false;
        if (forSeconds <= 0) return _edge(s, matches);
        if (!matches) {
          s.stateSince = null;
          s.stateDelayFired = false;
          s.last = false;
          return false;
        }
        s.last = true;
        s.stateSince ??= now;
        if (s.stateDelayFired || now.difference(s.stateSince!) < Duration(seconds: forSeconds)) return false;
        s.stateDelayFired = true;
        return true;
      case 'value':
        final v = await env.read(t.tileId);
        return _edge(s, compare(v, '${t.args['cmp'] ?? '>'}', t.args['value']));
    }
    return false;
  }

  Future<bool> check(Condition c) async {
    final now = env.now();
    switch (c.kind) {
      case 'time':
        return inWindow(now, '${c.args['from']}', '${c.args['to']}');
      case 'days':
        final days = (c.args['days'] as List?)?.map((e) => (e as num).toInt()).toList() ?? const [];
        return days.isEmpty || days.contains(now.weekday);
      case 'tile':
        final v = await env.read('${c.args['tileId']}');
        if (c.args['state'] != null) {
          final on = env.isOn('${c.args['tileId']}', v);
          return c.args['state'] == 'on' ? on : !on;
        }
        return compare(v, '${c.args['cmp'] ?? '=='}', c.args['value']);
      case 'price':
        final p = await env.priceNow();
        return p != null && compare(p, '${c.args['cmp'] ?? '<'}', c.args['value']);
      case 'cheapest':
        // R289: now is (not) one of the day's N cheapest hours.
        final n = (c.args['hours'] as num?)?.toInt() ?? 3;
        final inCheap = cheapestSlotNow(await env.priceSlotsToday(), n, now) != null;
        return c.args['not'] == true ? !inCheap : inCheap;
      case 'weather':
        final w = await env.outdoorTemp();
        return w != null && compare(w, '${c.args['cmp'] ?? '<'}', c.args['value']);
      case 'sun':
        final loc = env.location;
        if (loc == null) return false;
        final st = sunTimes(now, loc.$1, loc.$2);
        if (st == null) return false;
        if (c.args['when'] == 'twilight') {
          final daylightStarts = st.$1.add(const Duration(minutes: 30));
          final daylightEnds = st.$2.subtract(const Duration(minutes: 30));
          return now.isBefore(daylightStarts) || now.isAfter(daylightEnds);
        }
        final light = now.isAfter(st.$1) && now.isBefore(st.$2);
        return c.args['when'] == 'light' ? light : !light;
    }
    return true;
  }

  /// Runs an automation now (also "Suorita nyt" in the UI): conditions, then the actions.
  Future<bool> runAutomation(Automation a, {bool force = false, bool stateEvent = false}) async {
    final s = _st(a.id), now = env.now();
    if (!force && s.lastRun != null && now.difference(s.lastRun!) < Duration(minutes: a.cooldownMin)) {
      if (stateEvent) {
        _log(
          RunEntry(
            at: now,
            kind: 'trigger',
            id: a.id,
            name: a.name,
            msg: _traceText('Suoritus estyi: automaation jäähyaika on vielä voimassa.', 'Run blocked: the automation cooldown is still active.'),
          ),
        );
      }
      return false;
    }
    if (!force) {
      for (final c in a.conditions) {
        if (!await check(c)) {
          if (stateEvent) {
            _log(
              RunEntry(
                at: now,
                kind: 'trigger',
                id: a.id,
                name: a.name,
                msg: _traceText('Suoritus estyi: automaation lisäehto ei täyttynyt (${c.kind}).', 'Run blocked: an additional condition was not met (${c.kind}).'),
              ),
            );
          }
          return false;
        }
      }
    }
    if (stateEvent) {
      _log(
        RunEntry(
          at: now,
          kind: 'trigger',
          id: a.id,
          name: a.name,
          msg: _traceText('Automaatio käynnistyi.', 'Automation started.'),
        ),
      );
    }
    s.lastRun = now;
    try {
      await runSteps(a.actions, source: a.name);
      _log(RunEntry(at: now, kind: 'automation', id: a.id, name: a.name));
      try {
        await _notifyAutomationRun(a);
      } catch (e) {
        // A push outage must not turn a successfully executed automation into a failed run.
        _log(RunEntry(at: env.now(), kind: 'notify', id: a.id, name: a.name, ok: false, msg: '$e'));
      }
      return true;
    } catch (e) {
      _log(RunEntry(at: now, kind: 'automation', id: a.id, name: a.name, ok: false, msg: '$e'));
      return false;
    }
  }

  /// t281u: a push when the automation itself has no notify action, at the configured importance.
  Future<void> _notifyAutomationRun(Automation a) async {
    if (a.actions.any((s) => s.kind == 'notify')) return;
    final prio = a.notifyPriority ?? notifyPriorityFor('automation', global: settings.notify.events);
    if (prio <= 0) return;
    final lang = env is ReminderEnv ? (env as ReminderEnv).lang : 'fi';
    await sendNotification(eventTitle('automation', lang, detail: a.name), '', priority: prio);
  }

  Future<void> runScene(String id) async {
    final sc = settings.scene(id);
    if (sc == null) throw StateError('Tilannetta ei löydy');
    final now = env.now();
    try {
      await runSteps(sc.actions, source: sc.name);
      _log(RunEntry(at: now, kind: 'scene', id: id, name: sc.name));
    } catch (e) {
      _log(RunEntry(at: now, kind: 'scene', id: id, name: sc.name, ok: false, msg: '$e'));
      rethrow;
    }
  }

  /// Runs a script (simple steps or advanced code). Returns the script's return value.
  Future<Object?> runScript(String id, {int depth = 0}) async {
    final sc = settings.script(id);
    if (sc == null) throw StateError('Skriptiä ei löydy');
    if (depth > 4) throw StateError('Skriptit kutsuvat toisiaan liian syvälle');
    final now = env.now();
    final cancel = ScriptCancel();
    running[id]?.cancel();
    running[id] = cancel;
    onChange?.call();
    final logs = <String>[];
    try {
      Object? out;
      if (sc.advanced) {
        out = await ScriptRun(_api(cancel, depth), cancel: cancel, log: logs.add).run(sc.code!);
      } else {
        await runSteps(sc.steps, source: sc.name, cancel: cancel, depth: depth);
      }
      _log(RunEntry(at: now, kind: 'script', id: id, name: sc.name, msg: logs.join(' · ')));
      return out;
    } catch (e) {
      _log(RunEntry(at: now, kind: 'script', id: id, name: sc.name, ok: false, msg: '$e'));
      rethrow;
    } finally {
      if (running[id] == cancel) running.remove(id);
      onChange?.call();
    }
  }

  void stopScript(String id) => running[id]?.cancel();

  Future<void> runSteps(List<ActionStep> steps, {String source = '', ScriptCancel? cancel, int depth = 0}) async {
    for (final st in steps) {
      if (cancel?.cancelled ?? false) throw StateError('Pysäytetty');
      switch (st.kind) {
        case 'tile':
          await env.act(st.tileId, st.op, st.value);
        case 'scene':
          await runScene('${st.args['sceneId']}');
        case 'script':
          await runScript('${st.args['scriptId']}', depth: depth + 1);
        case 'notify':
          final tid = st.args['tileId'] as String?;
          final body = '${st.args['body'] ?? ''}';
          await sendNotification(
            '${st.args['title'] ?? source}',
            body.isEmpty && tid != null && tid.isNotEmpty ? env.tileTitle(tid) : body,
            priority: (st.args['priority'] as num?)?.toInt() ?? 3,
            tileId: st.args['tileId'] as String?,
          );
        case 'wait':
          await _sleep(Duration(milliseconds: (((st.args['seconds'] as num?) ?? 1) * 1000).round()), cancel);
        case 'waitUntil':
          final c = st.cond;
          final limit = Duration(seconds: (st.args['timeout'] as num?)?.toInt() ?? 600);
          final end = env.now().add(limit);
          while (c != null && !await check(c)) {
            if (env.now().isAfter(end)) break; // timeout: continue with the next step
            await _sleep(const Duration(seconds: 5), cancel);
          }
        case 'if':
          final c = st.cond;
          final ok = c == null ? true : await check(c);
          await runSteps(ok ? st.thenSteps : st.elseSteps, source: source, cancel: cancel, depth: depth);
      }
    }
  }

  static Future<void> _sleep(Duration d, ScriptCancel? cancel) async {
    final end = DateTime.now().add(d);
    while (DateTime.now().isBefore(end)) {
      if (cancel?.cancelled ?? false) throw StateError('Pysäytetty');
      final left = end.difference(DateTime.now());
      await Future<void>.delayed(left < const Duration(milliseconds: 250) ? left : const Duration(milliseconds: 250));
    }
  }

  /// Quiet hours: only priority 5 passes. Mute: nothing passes. Returns true if delivered.
  Future<bool> sendNotification(String title, String body, {int priority = 3, String? tileId}) async {
    final n = settings.notify, now = env.now();
    String? why;
    if (!n.enabled) {
      why = 'ilmoitukset pois päältä';
    } else if (n.mutedUntil != null && now.millisecondsSinceEpoch < n.mutedUntil!) {
      why = 'mykistetty';
    } else if (priority < 5 && n.quietFrom != null && inWindow(now, n.quietFrom, n.quietTo)) {
      why = 'hiljainen aika';
    }
    if (why != null) {
      _log(RunEntry(at: now, kind: 'notify', id: tileId ?? '', name: title, msg: 'ei lähetetty: $why'));
      return false;
    }
    if (body.contains('{summary}')) body = body.replaceAll('{summary}', await env.summaryText());
    await env.notify(title, body, priority.clamp(1, 5), tileId);
    _log(RunEntry(at: now, kind: 'notify', id: tileId ?? '', name: title, msg: body));
    return true;
  }

  /// Remote command from the ntfy command topic / an iPhone Shortcut: `run <script name or id> <PIN>`.
  Future<String> handleCommand(String text) async {
    final m = RegExp(r'^\s*(run|aja)\s+(.+?)\s+(\S+)\s*$', caseSensitive: false).firstMatch(text);
    if (m == null) return 'Tuntematon komento';
    final key = m[2]!.toLowerCase();
    final sc = settings.scripts
        .where((s) => s.remote && (s.id.toLowerCase() == key || s.name.toLowerCase() == key))
        .firstOrNull;
    if (sc == null) return 'Skriptiä ei löydy tai etäajo ei ole sallittu';
    if (sc.pinHash == null || hashPin(m[3]!) != sc.pinHash) {
      _log(RunEntry(at: env.now(), kind: 'script', id: sc.id, name: sc.name, ok: false, msg: 'väärä PIN (etäajo)'));
      return 'Väärä PIN';
    }
    unawaited(runScript(sc.id).catchError((_) => null));
    return 'Käynnistetty: ${sc.name}';
  }

  // ------------------------------------------------------------ API for advanced scripts
  Map<String, ScriptFn> _api(ScriptCancel cancel, int depth) {
    String tile(Object? name) {
      final n = '$name';
      final id = env.tileByName(n);
      if (id == null) throw ScriptError('laitetta "$n" ei löydy');
      return id;
    }

    return {
      'get': (a) => env.read(tile(a.first)),
      'isOn': (a) async {
        final id = tile(a.first);
        return env.isOn(id, await env.read(id));
      },
      'set': (a) => env.act(tile(a.first), 'set', a.length > 1 ? a[1] : null),
      'on': (a) => env.act(tile(a.first), 'on', null),
      'off': (a) => env.act(tile(a.first), 'off', null),
      'toggle': (a) => env.act(tile(a.first), 'toggle', null),
      'notify': (a) => sendNotification(
        a.length > 1 ? ScriptRun.str(a.first) : 'Molaplan',
        ScriptRun.str(a.length > 1 ? a[1] : a.first),
        priority: a.length > 2 && a[2] is num ? (a[2] as num).toInt() : 3,
      ),
      'scene': (a) {
        final n = '${a.first}'.toLowerCase();
        final sc = settings.scenes.where((s) => s.name.toLowerCase() == n || s.id == a.first).firstOrNull;
        if (sc == null) throw ScriptError('tilannetta "${a.first}" ei löydy');
        return runScene(sc.id);
      },
      'run': (a) {
        final n = '${a.first}'.toLowerCase();
        final sc = settings.scripts.where((s) => s.name.toLowerCase() == n || s.id == a.first).firstOrNull;
        if (sc == null) throw ScriptError('skriptiä "${a.first}" ei löydy');
        return runScript(sc.id, depth: depth + 1);
      },
      'price': (a) => env.priceNow(),
      'cheapest': (a) async {
        final n = a.isEmpty ? 3 : (a.first as num).toInt();
        return cheapestSlotNow(await env.priceSlotsToday(), n, env.now()) != null;
      },
      'temp': (a) => env.outdoorTemp(),
      'time': (a) => hmText(env.now().hour * 60 + env.now().minute),
      'hour': (a) => env.now().hour,
      'minute': (a) => env.now().minute,
      'weekday': (a) => env.now().weekday,
      'dark': (a) {
        final loc = env.location;
        if (loc == null) return null;
        final st = sunTimes(env.now(), loc.$1, loc.$2);
        if (st == null) return null;
        return !(env.now().isAfter(st.$1) && env.now().isBefore(st.$2));
      },
    };
  }
}

/// Ready-made automations offered in "Luo automaatio" (t135u). [tiles] picks sensible targets.
class AutomationTemplate {
  const AutomationTemplate(this.id, this.fi, this.en, this.descFi, this.descEn, this.icon);
  final String id, fi, en, descFi, descEn, icon;

  static const all = [
    AutomationTemplate(
      'leak_alarm',
      'Vesivuoto → hälytys',
      'Water leak → alarm',
      'Kiireellinen ilmoitus heti, kun vuotoanturi havaitsee vettä (myös hiljaisena aikana).',
      'An urgent notification as soon as a leak sensor detects water (also during quiet hours).',
      'water',
    ),
    AutomationTemplate(
      'sunset_lights',
      'Valot päälle auringonlaskulla',
      'Lights on at sunset',
      'Valitut valot syttyvät, kun aurinko laskee.',
      'The chosen lights turn on when the sun sets.',
      'wb_twilight',
    ),
    AutomationTemplate(
      'motion_dark_lights',
      'Liikkeestä valot päälle pimeällä',
      'Motion turns lights on in the dark',
      'Valitut valot syttyvät liiketunnistimesta hämärässä ja pimeässä. Vaatii kodin sijainnin.',
      'Chosen lights turn on when the motion sensor detects movement at dusk or in the dark. Requires a home location.',
      'motion',
    ),
    AutomationTemplate(
      'fan_speed_night',
      'Puhallin hiljaiselle illalla',
      'Lower the fan speed at night',
      'Valitun puhaltimen nopeus asetetaan arvoon 25 % klo 22. Aikaa ja nopeutta voi muuttaa automaation asetuksista.',
      'Sets the selected fan to 25% at 22:00. Change the time and speed in the automation settings.',
      'fan',
    ),
    AutomationTemplate(
      'heating_setback',
      'Laske lämmitystä yöksi',
      'Lower the heating setpoint at night',
      'Valitun termostaatin asetusarvo lasketaan 18 asteeseen klo 22. Aikaa ja arvoa voi muuttaa automaation asetuksista.',
      'Sets the selected thermostat to 18° at 22:00. Change the time and temperature in the automation settings.',
      'thermostat',
    ),
    AutomationTemplate(
      'heating_off_night',
      'Lämmitys pois yöksi',
      'Turn the heating off at night',
      'Sammuttaa valitun lämmityslaitteen klo 23. Aikaa voi muuttaa automaation asetuksista.',
      'Turns the selected heating device off at 23:00. Change the time in the automation settings.',
      'power',
    ),
    AutomationTemplate(
      'heating_on_morning',
      'Lämmitys päälle aamulla',
      'Turn the heating on in the morning',
      'Käynnistää valitun lämmityslaitteen klo 6. Aikaa voi muuttaa automaation asetuksista.',
      'Turns the selected heating device on at 06:00. Change the time in the automation settings.',
      'thermostat',
    ),
    AutomationTemplate(
      'night_off',
      'Kaikki pois klo 23',
      'Everything off at 23:00',
      'Valitut laitteet sammuvat illalla.',
      'The chosen devices turn off in the evening.',
      'bedtime',
    ),
    AutomationTemplate(
      'offline_alert',
      'Ilmoita, kun laite ei vastaa',
      'Notify when a device stops answering',
      'Ilmoitus, jos laite on ollut tavoittamattomissa 10 minuuttia.',
      'A notification when a device has been unreachable for 10 minutes.',
      'wifi_off',
    ),
    AutomationTemplate(
      'temp_low',
      'Ilmoita, kun lämpötila laskee',
      'Notify when the temperature drops',
      'Ilmoitus, kun anturin lukema laskee rajan alle.',
      'A notification when a sensor reading drops below a limit.',
      'thermostat',
    ),
    AutomationTemplate(
      'cheap_hours',
      'Halvimmat tunnit: laite päälle',
      'Cheapest hours: device on',
      'Laite päälle päivän halvimpina tunteina (esim. varaaja).',
      'A device on during the day’s cheapest hours (e.g. a water heater).',
      'savings',
    ),
    AutomationTemplate(
      'price_high',
      'Ilmoita kalliista sähköstä',
      'Notify about expensive electricity',
      'Ilmoitus, kun pörssisähkö nousee yli 20 c/kWh.',
      'A notification when the spot price goes above 20 c/kWh.',
      'trending_up',
    ),
    AutomationTemplate(
      'ev_surplus',
      'Lataa auto aurinkosähkön ylijäämällä',
      'Charge the car on solar surplus',
      'Laturi päälle, kun verkkoon myydään yli 1,4 kW. Pois, kun verkosta ostetaan yli 1 kW (vähintään 10 min lataus).',
      'Charger on when more than 1.4 kW is exported. Off when more than 1 kW is imported (at least 10 min of charging).',
      'solar',
    ),
    AutomationTemplate(
      'ev_cheap',
      'Lataa auto halvimpina tunteina',
      'Charge the car in the cheapest hours',
      'Laturi päälle päivän 4 halvimpana tuntina ja pois, kun halvat tunnit loppuvat.',
      'Charger on in the day’s 4 cheapest hours and off when they end.',
      'ev',
    ),
    AutomationTemplate(
      'frost',
      'Pakkasvaroitus',
      'Frost warning',
      'Ilmoitus, kun ulkona on alle −15 °C.',
      'A notification when it is below −15 °C outside.',
      'ac_unit',
    ),
    AutomationTemplate(
      'morning',
      'Aamukatsaus klo 7',
      'Morning summary at 7:00',
      'Sää, sähkön hinta ja kodin tila ilmoituksena joka aamu.',
      'Weather, electricity price and the state of your home as a notification every morning.',
      'wb_sunny',
    ),
  ];

  /// Builds the automation. [targets] = chosen tile ids (lights/switches/sensors).
  Automation build(List<String> targets, {required String lang}) {
    switch (id) {
      case 'leak_alarm':
        final t = targets.isEmpty ? '' : targets.first;
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('state', {'tileId': t, 'to': 'on'}),
          cooldownMin: 5,
          actions: [ActionStep.notify(tr(lang, 'VESIVUOTO!', 'WATER LEAK!'), '', priority: 5, tileId: t)],
        );
      case 'sunset_lights':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('sun', {'event': 'sunset', 'offset': 0}),
          actions: [for (final t in targets) ActionStep.tile(t, 'on')],
        );
      case 'motion_dark_lights':
        final motion = targets.isEmpty ? '' : targets.first;
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('state', {'tileId': motion, 'to': 'on'}),
          conditions: [Condition('sun', {'when': 'twilight'})],
          actions: targets.length > 1
              ? [for (final t in targets.skip(1)) ActionStep.tile(t, 'on')]
              : [ActionStep.notify('Choose a light', 'Add at least one light to this automation.')],
          notifyPriority: 0,
        );
      case 'fan_speed_night':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('time', {'at': '22:00'}),
          actions: [for (final t in targets) ActionStep.tile(t, 'set', 25)],
          notifyPriority: 0,
        );
      case 'heating_setback':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('time', {'at': '22:00'}),
          actions: [for (final t in targets) ActionStep.tile(t, 'set', 18)],
          notifyPriority: 0,
        );
      case 'heating_off_night':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('time', {'at': '23:00'}),
          actions: [for (final t in targets) ActionStep.tile(t, 'off')],
          notifyPriority: 0,
        );
      case 'heating_on_morning':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('time', {'at': '06:00'}),
          actions: [for (final t in targets) ActionStep.tile(t, 'on')],
          notifyPriority: 0,
        );
      case 'night_off':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('time', {'at': '23:00'}),
          actions: [for (final t in targets) ActionStep.tile(t, 'off')],
        );
      case 'offline_alert':
        final t = targets.isEmpty ? '' : targets.first;
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('offline', {'tileId': t, 'minutes': 10}),
          actions: [ActionStep.notify(tr(lang, 'Laite ei vastaa', 'Device not answering'), '', priority: 4, tileId: t)],
        );
      case 'temp_low':
        final t = targets.isEmpty ? '' : targets.first;
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('value', {'tileId': t, 'cmp': '<', 'value': 18}),
          cooldownMin: 60,
          actions: [ActionStep.notify(tr(lang, 'Lämpötila laski', 'Temperature dropped'), '', priority: 4, tileId: t)],
        );
      case 'cheap_hours':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('price', {'mode': 'cheapest', 'hours': 3}),
          actions: [for (final t in targets) ActionStep.tile(t, 'on')],
        );
      case 'price_high':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('price', {'mode': 'above', 'value': 20}),
          cooldownMin: 120,
          actions: [ActionStep.notify(tr(lang, 'Sähkö on kallista', 'Electricity is expensive'), '', priority: 3)],
        );
      case 'ev_surplus':
        final grid = targets.isEmpty ? '' : targets.first;
        final charger = targets.length > 1 ? targets[1] : '';
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('value', {'tileId': grid, 'cmp': '<', 'value': -1400}),
          cooldownMin: 15,
          actions: [
            ActionStep.tile(charger, 'on'),
            ActionStep('wait', {'seconds': 600}),
            ActionStep('waitUntil', {
              'cond': Condition('tile', {'tileId': grid, 'cmp': '>', 'value': 1000}).toJson(),
              'timeout': 12 * 3600,
            }),
            ActionStep.tile(charger, 'off'),
          ],
        );
      case 'ev_cheap':
        final charger = targets.isEmpty ? '' : targets.first;
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('price', {'mode': 'cheapest', 'hours': 4}),
          actions: [
            ActionStep.tile(charger, 'on'),
            ActionStep('waitUntil', {
              'cond': Condition('cheapest', {'hours': 4, 'not': true}).toJson(),
              'timeout': 12 * 3600,
            }),
            ActionStep.tile(charger, 'off'),
          ],
        );
      case 'frost':
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('weather', {'cmp': '<', 'value': -15}),
          cooldownMin: 360,
          actions: [ActionStep.notify(tr(lang, 'Pakkasvaroitus', 'Frost warning'), '', priority: 4)],
        );
      default: // morning
        return Automation(
          name: tr(lang, fi, en),
          template: id,
          trigger: Trigger('time', {'at': '07:00'}),
          actions: [
            ActionStep('notify', {'title': tr(lang, 'Huomenta', 'Good morning'), 'body': '{summary}', 'priority': 2}),
          ],
        );
    }
  }

  /// Companion rule for the motion-light template: the sensor must remain calm for [seconds].
  Automation buildMotionLightsOff(List<String> targets, int seconds, {required String lang}) {
    final motion = targets.isEmpty ? '' : targets.first;
    return Automation(
      name: tr(lang, 'Liikevalot pois viiveellä', 'Turn motion lights off after a delay'),
      template: id,
      trigger: Trigger('state', {'tileId': motion, 'to': 'off', 'forSeconds': seconds}),
      actions: [for (final t in targets.skip(1)) ActionStep.tile(t, 'off')],
      notifyPriority: 0,
    );
  }
}
