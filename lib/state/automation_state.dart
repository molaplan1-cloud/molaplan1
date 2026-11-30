/// App side of v0.7.0: edits scenes / automations / scripts, decides where they run, pushes them
/// to the home bridge and shows incoming push notifications (ntfy) in the app, as Android
/// notifications or Windows toasts.
library;

import '../notify/notify_filter.dart';
import '../notify/alarm_rules.dart';
import 'dart:async';
import '../core/plat.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../drivers/driver.dart' show TimedValue;
import '../automation/engine.dart';
import '../automation/host.dart';
import '../automation/model.dart';
import '../automation/reminders.dart';
import '../automation/runner.dart';
import '../core/template.dart';
import '../l10n/l10n.dart';
import '../models/models.dart' show TileConfig;
import '../remote/protocol.dart' show RemoteUnavailable;
import '../remote/router.dart' show RoutedDriver;
import '../ui/notify.dart';
import '../notify/ntfy_listen.dart';
import 'app_state.dart';
import 'tile_runtime.dart';

/// One push notification received (in-app banner).
class PushMessage {
  PushMessage(this.title, this.body, this.priority, this.tileId, this.at, {this.id = ''});
  final String title, body;
  final int priority;
  final String? tileId;
  final DateTime at;
  final String id;
}

class AutomationState extends ChangeNotifier with WidgetsBindingObserver {
  bool _disposed = false;
  AutomationState(this.app) {
    local = AutomationHost(
      read: (connId, spec) async {
        final d = app.driverFor(connId);
        if (d == null) throw StateError('connection missing');
        return d.read(spec).timeout(const Duration(seconds: 15));
      },
      send: (connId, spec, value) async {
        final d = app.driverFor(connId);
        if (d == null) throw StateError('connection missing');
        // t193u: a device that never answers must not leave a script (and its button) hanging.
        return d.send(spec, value: value).timeout(const Duration(seconds: 30));
      },
      // Only when ntfy is unreachable: the subscription shows the normal ones.
      fallbackNotify: (t, b, p, tile) async => _show(t, b, p, tile, fromFallback: true),
      saveHistory: (j) => unawaited(app.secretStore.write(historyKey, j)),
      saveReminders: (j) => unawaited(app.secretStore.write(reminderKey, j)),
      // In-app delivery of a reminder that is not pushed via ntfy (pushed ones come back through
      // the ntfy subscription like every other notification). If push fails, show it here too.
      onNotice: (n, r) {
        if (!r.push || !n.pushed) _show(n.title, n.body, n.priority, null);
      },
      listenCommands: true,
      eventDrivenStates: true,
      push: pushClient,
    );
    local.changes.listen((_) => notifyListeners());
  }

  final AppState app;
  late final AutomationHost local;
  static const historyKey = 'molaplan.autolog.v1';
  static const reminderKey = 'molaplan.remstate.v1';

  /// Test hook (ntfy client).
  static NtfyPush? pushClient;

  AutomationSettings get settings => app.config.automation;

  /// Where automations run: 'self' (this device is the home bridge), 'bridge' (the paired home
  /// bridge), 'local' (this app, while it is open) or 'off'.
  String get where {
    if (app.remote.bridge != null) return 'self';
    if (app.remote.router.client != null && !bridgeTooOld) return 'bridge';
    return app.config.autoLocal ? 'local' : 'off';
  }

  /// The paired bridge runs an older Molaplan without automations.
  bool bridgeTooOld = false;
  String? pushError;

  /// Status from the bridge (history, last runs, running scripts).
  Map<String, dynamic>? bridgeStatus;
  DateTime? bridgeStatusAt;

  final _inApp = StreamController<PushMessage>.broadcast();
  Stream<PushMessage> get messages => _inApp.stream;
  final received = <PushMessage>[];

  bool _started = false;
  WidgetsBinding? _binding;
  Timer? _pushTimer;
  Timer? _nativeReceivedTimer;
  bool _nativeReceivedBusy = false;
  String? _sent;
  StreamSubscription? _sub;
  String? _subKey;
  final Map<String, StreamSubscription<Object?>> _localEventSubs = {};
  final Map<String, String> _localEventKeys = {};
  final Map<String, RoutedDriver> _localEventDrivers = {};
  final Map<String, Timer> _localWatchRetryTimers = {};
  final Map<String, Timer> _localPollTimers = {};
  final Set<String> _localPollBusy = {};
  final Set<String> _localEventStarting = {};
  final Map<String, bool> _bridgeEventOn = {};
  final Map<String, Future<void>> _bridgeFallbackQueues = {};

  Future<void> start() async {
    if (_started) return;
    _started = true;
    // AppState is also used by headless integrations and non-widget tests. Automation
    // processing must still start there; lifecycle hooks are optional until Flutter binds.
    try {
      _binding = WidgetsBinding.instance;
      _binding!.addObserver(this);
    } catch (_) {
      _binding = null;
    }
    await _loadNativeReceived();
    if (_binding?.lifecycleState == AppLifecycleState.resumed) {
      _startNativeReceivedRefresh();
    }
    local.loadHistory(await app.secretStore.read(historyKey));
    local.loadReminders(await app.secretStore.read(reminderKey));
    _apply();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadNativeReceived());
      _startNativeReceivedRefresh();
    } else {
      _nativeReceivedTimer?.cancel();
      _nativeReceivedTimer = null;
    }
  }

  void _startNativeReceivedRefresh() {
    _nativeReceivedTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(_loadNativeReceived());
    });
  }

  Future<void> _loadNativeReceived() async {
    if (_nativeReceivedBusy || _disposed) return;
    _nativeReceivedBusy = true;
    try {
      final rows = await LocalNotify.recentReceived();
      if (_disposed) return;
      var changed = false;
      for (final row in rows) {
        final id = '${row['id'] ?? ''}';
        if (id.isEmpty || received.any((m) => m.id == id)) continue;
        final atValue = row['at'];
        final at = atValue is num ? DateTime.fromMillisecondsSinceEpoch(atValue.toInt()) : DateTime.now();
        final rawTile = row['tileId'] as String?;
        received.add(PushMessage(
          '${row['title'] ?? 'Molaplan'}',
          '${row['body'] ?? ''}',
          (row['priority'] as num?)?.toInt() ?? 3,
          rawTile == null || rawTile.isEmpty ? null : rawTile,
          at,
          id: id,
        ));
        changed = true;
      }
      if (changed) {
        received.sort((a, b) => b.at.compareTo(a.at));
        if (received.length > 50) received.removeRange(50, received.length);
        notifyListeners();
      }
    } finally {
      _nativeReceivedBusy = false;
    }
  }

  /// After every save / remote change.
  void changed() {
    if (!_started) return;
    final w = where;
    final nothing =
        settings.automations.isEmpty && settings.scripts.isEmpty && settings.scenes.isEmpty && settings.reminders.isEmpty;
    if ((w != 'self' && w != 'bridge') || (nothing && _sent == null)) {
      // Nothing to send: apply right away (cheap, no timer).
      _pushTimer?.cancel();
      _applyLocal();
      return;
    }
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(seconds: 2), _apply);
  }

  void _applyLocal() {
    local.update(_localPackage());
    _localBusy() ? local.start() : local.stop();
    _subscribe();
    _syncLocalEventWatches();
  }

  /// v0.11.0: reminders run in this app when no home bridge evaluates them (no bridge, or the
  /// paired bridge is older than 0.11.0) – while the app is open.
  bool get remindersHere {
    final w = where;
    return w == 'local' || w == 'off' || (w == 'bridge' && remindersBridgeOld);
  }

  /// The paired bridge runs automations but not reminders (older than 0.11.0).
  bool remindersBridgeOld = false;

  bool _localBusy() {
    final localTiles = _localOtherPlaceTileIds;
    final autos = (where == 'local' && (settings.automations.any((a) => a.enabled) || settings.scripts.any((x) => x.remote))) ||
        (where == 'bridge' && settings.automations.any((a) => a.enabled && a.trigger.kind == 'state' && localTiles.contains(a.trigger.tileId)));
    final localReminders = where == 'bridge' && !remindersBridgeOld
        ? settings.reminders.any(
            (r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor') && localTiles.contains(r.tileId),
          )
        : remindersHere && settings.reminders.any((r) => r.enabled);
    return autos || localReminders;
  }

  /// State tiles confirmed by a push stream on this device's LAN, where the paired bridge belongs
  /// to a different place. Only these rules need a local event runner; all other rules stay on the
  /// bridge.
  Set<String> get _localOtherPlaceTileIds {
    final pairedHome = app.remote.router.client?.paired.home;
    if (pairedHome == null) return const {};
    final out = <String>{};
    for (final db in app.config.dashboards) {
      for (final t in db.tiles) {
        final connId = t.connectionId;
        if (connId == null || !app.remote.router.localHere(connId)) continue;
        final connectionHome = app.connection(connId)?.settings['bridgeHome'];
        final home = connectionHome is String && connectionHome.isNotEmpty
            ? connectionHome
            : app.place(db.placeId)?.bridgeHome;
        if (home != pairedHome) out.add(t.id);
      }
    }
    return out;
  }

  /// Keeps event listeners for configured triggers even when their dashboard is not mounted.
  /// Only the LAN side of RoutedDriver is used here: no relay polling is started for these
  /// listeners. TileRuntime may independently display the same stream; engine edge state
  /// suppresses duplicate effects.
  void _syncLocalEventWatches() {
    final wantedIds = <String>{};
    final w = where;
    if (w == 'local' || w == 'bridge' || w == 'self') {
      wantedIds.addAll(
        settings.automations
            .where((a) => a.enabled && a.trigger.kind == 'state')
            .map((a) => a.trigger.tileId)
            .where((id) => id.isNotEmpty),
      );
    }
    if (w == 'off' || w == 'local' || w == 'self' || (w == 'bridge' && remindersBridgeOld)) {
      wantedIds.addAll(
        settings.reminders
            .where((r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor'))
            .map((r) => r.tileId)
            .where((id) => id.isNotEmpty),
      );
    } else if (w == 'bridge') {
      wantedIds.addAll(
        settings.reminders
            .where((r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor'))
            .map((r) => r.tileId)
            .where((id) => id.isNotEmpty),
      );
    }

    final wanted = <String, TileConfig>{};
    for (final db in app.config.dashboards) {
      for (final tile in db.tiles) {
        if (!wantedIds.contains(tile.id) || tile.connectionId == null || tile.read.isEmpty) continue;
        final localCandidate = switch (w) {
          'local' || 'off' || 'self' => true,
          // Watch HA/local state sources on this device in either case: another-place rules run
          // here, while same-place events are forwarded to the paired bridge for immediate use.
          'bridge' => true,
          _ => false,
        };
        if (localCandidate) wanted[tile.id] = tile;
      }
    }

    final signatures = <String, String>{
      for (final entry in wanted.entries)
        entry.key: jsonEncode([entry.value.connectionId, entry.value.read]),
    };
    final drivers = <String, RoutedDriver>{};
    for (final entry in wanted.entries) {
      final driver = app.driverFor(entry.value.connectionId);
      if (driver is RoutedDriver) drivers[entry.key] = driver;
    }
    final activeIds = {..._localEventSubs.keys, ..._localPollTimers.keys};
    for (final id in activeIds) {
      if (signatures[id] == _localEventKeys[id] && identical(drivers[id], _localEventDrivers[id])) continue;
      unawaited(_localEventSubs.remove(id)?.cancel());
      _localWatchRetryTimers.remove(id)?.cancel();
      _localPollTimers.remove(id)?.cancel();
      _localEventKeys.remove(id);
      _localEventDrivers.remove(id);
    }
    for (final entry in wanted.entries) {
      final id = entry.key;
      final signature = signatures[id]!;
      if (_localEventSubs.containsKey(id) || _localPollTimers.containsKey(id) || !_localEventStarting.add(id)) continue;
      try {
        final driver = drivers[id];
        if (driver == null) continue;
        final stream = driver.watchLocal(entry.value.read);
        _localEventKeys[id] = signature;
        _localEventDrivers[id] = driver;
        if (stream != null) {
          _localEventSubs[id] = stream.listen(
            (value) {
              if (_localEventKeys[id] != signature || !identical(_localEventDrivers[id], driver)) return;
              onTileEvent(entry.value, value, null, true);
            },
            onError: (Object e) {
              if (_localEventKeys[id] != signature || !identical(_localEventDrivers[id], driver)) return;
              debugPrint('local automation watch failed for $id; switching to LAN polling: $e');
              unawaited(_localEventSubs.remove(id)?.cancel());
              _startLocalStatePolling(id, signature, entry.value, driver);
              _retryLocalEventWatch(id, signature);
            },
            onDone: () {
              if (_localEventKeys[id] != signature || !identical(_localEventDrivers[id], driver)) return;
              debugPrint('local automation watch ended for $id; switching to LAN polling');
              _localEventSubs.remove(id);
              _startLocalStatePolling(id, signature, entry.value, driver);
              _retryLocalEventWatch(id, signature);
            },
          );
        } else {
          // Some direct devices only expose reads. Poll this device's LAN endpoint at its tile
          // interval and feed observed changes through the same edge detector. readLocal never
          // uses the relay, so away snapshots cannot trigger a local rule or reminder.
          // A zero interval means the normal display tile is intentionally not polled; for a
          // state automation use a modest 10-second fallback, never a 1-second sensor loop.
          _startLocalStatePolling(id, signature, entry.value, driver);
        }
      } finally {
        _localEventStarting.remove(id);
      }
    }
  }

  /// A dropped Home Assistant websocket should not permanently downgrade event triggers to
  /// polling. Keep a modest polling safety net, then try the live subscription again.
  void _retryLocalEventWatch(String id, String signature) {
    _localWatchRetryTimers.remove(id)?.cancel();
    _localWatchRetryTimers[id] = Timer(const Duration(seconds: 20), () {
      _localWatchRetryTimers.remove(id);
      if (_disposed || _localEventKeys[id] != signature || _localEventSubs.containsKey(id)) return;
      _localPollTimers.remove(id)?.cancel();
      _syncLocalEventWatches();
    });
  }

  void _startLocalStatePolling(String id, String signature, TileConfig tile, RoutedDriver driver) {
    if (_localPollTimers.containsKey(id)) return;
    // Device display refresh can be configured very aggressively. Automation fallback polling
    // stays at least 10 seconds; event-capable drivers use their live stream instead.
    final seconds = tile.pollSeconds <= 0 ? 10 : tile.pollSeconds.clamp(10, 86400).toInt();
    unawaited(_pollLocalState(id, signature, tile, driver));
    _localPollTimers[id] = Timer.periodic(Duration(seconds: seconds), (_) {
      unawaited(_pollLocalState(id, signature, tile, driver));
    });
  }

  Future<void> _pollLocalState(String id, String signature, TileConfig tile, RoutedDriver driver) async {
    if (!_localPollBusy.add(id)) return;
    try {
      final value = await driver.readLocal(tile.read).timeout(const Duration(seconds: 15));
      if (_localEventKeys[id] != signature || !identical(_localEventDrivers[id], driver)) return;
      onTileEvent(tile, value, DateTime.now(), true);
    } catch (e) {
      debugPrint('local automation poll failed for $id: $e');
    } finally {
      _localPollBusy.remove(id);
    }
  }

  /// What this app's own engine runs: everything in local mode; only the reminders when it is just
  /// the reminder fallback (automations stay on the bridge – never switched twice).
  AutomationPackage _localPackage() {
    final pkg = AutomationPackage.fromConfig(app.config, lang: app.lang);
    if (where == 'local') return pkg;
    final localTiles = _localOtherPlaceTileIds;
    final s = pkg.settings.copy()
      ..scripts.clear()
      ..automations.removeWhere((a) => !(
        where == 'bridge' && a.trigger.kind == 'state' && localTiles.contains(a.trigger.tileId)
      ));
    if (where == 'bridge' && !remindersBridgeOld) {
      s.reminders.removeWhere((r) => !((r.kind == 'device' || r.kind == 'sensor') && localTiles.contains(r.tileId)));
    } else if (!remindersHere) {
      s.reminders.clear();
    }
    return AutomationPackage(
      settings: s,
      tiles: pkg.tiles,
      zone: pkg.zone,
      vat: pkg.vat,
      location: pkg.location,
      lang: pkg.lang,
      hourly: pkg.hourly,
    );
  }

  /// Handle a live tile update. TileRuntime also reports display-watch values here, but its stream
  /// can fall back to remote polling. Only the dedicated LAN push subscription may trigger rules.
  void onTileEvent(TileConfig tile, Object? value, DateTime? at, bool localEvent) {
    // TileRuntime.watch() can fall back to polling the paired bridge while this device is away.
    // Those snapshots are useful for display, but they are not state-change events and can replay
    // the same relay state on every poll. AutomationState owns a separate watchLocal subscription;
    // only values from that LAN push stream are allowed to run/forward state triggers.
    if (!localEvent) return;
    // TileRuntime unwraps TimedValue for display, but eventObserver receives the original object.
    // Rules must compare the actual state (e.g. ntfy security 'triggered'), not its time wrapper.
    final eventValue = value is TimedValue ? value.value : value;
    final w = where;
    if (w == 'self') {
      if (tile.connectionId == null || !app.remote.router.localHere(tile.connectionId)) return;
      final engine = app.remote.bridge?.automations.engine;
      if (engine != null) unawaited(engine.onTileState(tile.id, eventValue));
      return;
    }
    if (w == 'local') {
      if (tile.connectionId == null || !app.remote.router.localHere(tile.connectionId)) return;
      final hasRule = settings.automations.any(
            (a) => a.enabled && a.trigger.kind == 'state' && a.trigger.tileId == tile.id,
          ) ||
          settings.reminders.any((r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor') && r.tileId == tile.id);
      if (hasRule) unawaited(local.engine.onTileState(tile.id, eventValue));
      return;
    }
    if (w == 'off') {
      if (tile.connectionId == null || !app.remote.router.localHere(tile.connectionId)) return;
      final hasReminder = settings.reminders.any(
        (r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor') && r.tileId == tile.id,
      );
      if (hasReminder) unawaited(local.engine.onTileState(tile.id, eventValue));
      return;
    }
    final localTiles = _localOtherPlaceTileIds;
    if (w == 'bridge' && remindersBridgeOld && !localTiles.contains(tile.id)) {
      final hasReminder = settings.reminders.any(
        (r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor') && r.tileId == tile.id,
      );
      if (hasReminder) unawaited(local.engine.onTileState(tile.id, eventValue));
      return;
    }
    if (w != 'bridge' || tile.connectionId == null || !app.remote.router.localHere(tile.connectionId)) return;
    final hasRule =
        settings.automations.any((a) => a.enabled && a.trigger.kind == 'state' && a.trigger.tileId == tile.id) ||
        (settings.reminders.any(
          (r) => r.enabled && (r.kind == 'device' || r.kind == 'sensor') && r.tileId == tile.id,
        ));
    if (!hasRule) return;
    if (!localTiles.contains(tile.id)) {
      // This device is on the same place as its bridge. Send the exact observed state to the
      // bridge's engine, so a brief LAN pulse doesn't have to wait for the polling interval.
      final on = local.engine.env.isOn(tile.id, eventValue);
      final previousOn = _bridgeEventOn[tile.id];
      _bridgeEventOn[tile.id] = on;
      final client = app.remote.router.client;
      if (client != null) {
        unawaited(
          client
              .call('automations', spec: {'event': {'tileId': tile.id, 'value': eventValue}})
              .catchError((Object e) {
                debugPrint('forward automation event failed for ${tile.id}: $e');
                // A timeout/no-internet error is ambiguous: the bridge may already have
                // received and run this action. Recover only when RemoteClient confirms the
                // event could not be sent at all, so non-idempotent actions are never replayed.
                final definitelyNotSent = e is RemoteUnavailable &&
                    const {'bridge_offline', 'not_paired', 'refused'}.contains(e.reason);
                if (definitelyNotSent && previousOn != null && previousOn != on) {
                  _queueBridgeEventFallback(tile, eventValue, previousOn, on);
                }
                return <String, dynamic>{};
              }),
        );
      } else if (previousOn != null && previousOn != on) {
        _queueBridgeEventFallback(tile, eventValue, previousOn, on);
      }
      return;
    }
    // Move only the confirmed local rules off the other-place bridge. Its other rules remain
    // untouched. The local engine receives the exact observed value so short pulses are not lost.
    _applyLocal();
    unawaited(local.engine.onTileState(tile.id, eventValue));
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(milliseconds: 100), _apply);
  }

  /// The bridge is normally the sole runner for this place. Recover locally only when its event
  /// definitely was not sent. Keep this to immediate edges: delayed triggers remain bridge-owned,
  /// where their timer survives this app closing.
  void _queueBridgeEventFallback(TileConfig tile, Object? value, bool previousOn, bool on) {
    final id = tile.id;
    final previous = _bridgeFallbackQueues[id] ?? Future<void>.value();
    late final Future<void> current;
    current = previous
        .catchError((Object _) {})
        .then((_) => _runBridgeEventFallback(tile, value, previousOn, on))
        .whenComplete(() {
          if (identical(_bridgeFallbackQueues[id], current)) _bridgeFallbackQueues.remove(id);
        });
    _bridgeFallbackQueues[id] = current;
  }

  Future<void> _runBridgeEventFallback(
    TileConfig tile,
    Object? value,
    bool previousOn,
    bool on,
  ) async {
    if (_disposed || !app.remote.router.localHere(tile.connectionId ?? '')) return;
    final base = AutomationPackage.fromConfig(app.config, lang: app.lang);
    final matching = base.settings.automations.where((automation) {
      if (!automation.enabled || automation.trigger.kind != 'state' ||
          automation.trigger.tileId != tile.id ||
          ((automation.trigger.args['forSeconds'] as num?)?.toInt() ?? 0) > 0) {
        return false;
      }
      final was = automation.trigger.args['to'] == 'off' ? !previousOn : previousOn;
      final now = automation.trigger.args['to'] == 'off' ? !on : on;
      return !was && now;
    }).toList();
    final reminders = base.settings.reminders.where((reminder) =>
        reminder.enabled && reminder.tileId == tile.id &&
        (reminder.kind == 'device' || reminder.kind == 'sensor') &&
        reminder.args['state'] != 'offline').toList();
    if (matching.isEmpty && reminders.isEmpty) return;

    try {
      final settings = base.settings.copy();
      settings.automations
        ..clear()
        ..addAll(matching);
      settings.reminders.clear();
      local.update(AutomationPackage(
        settings: settings,
        tiles: base.tiles,
        zone: base.zone,
        vat: base.vat,
        location: base.location,
        lang: base.lang,
        hourly: base.hourly,
      ));
      for (final automation in matching) {
        await local.engine.runAutomation(automation, stateEvent: true);
      }

      if (reminders.isNotEmpty) {
        final reminderSettings = base.settings.copy()..automations.clear();
        reminderSettings.reminders
          ..clear()
          ..addAll(reminders);
        local.update(AutomationPackage(
          settings: reminderSettings,
          tiles: base.tiles,
          zone: base.zone,
          vat: base.vat,
          location: base.location,
          lang: base.lang,
          hourly: base.hourly,
        ));
        for (final reminder in reminders) {
          local.engine.remFired['edge:${reminder.id}'] = '0';
        }
        await local.engine.onTileState(tile.id, value);
      }
    } catch (e) {
      debugPrint('local automation event recovery failed for ${tile.id}: $e');
    } finally {
      if (!_disposed) local.update(_localPackage());
    }
  }

  void _apply() {
    final w = where;
    local.update(_localPackage());
    if (_localBusy()) {
      local.start();
    } else {
      local.stop();
    }
    final nothing =
        settings.automations.isEmpty && settings.scripts.isEmpty && settings.scenes.isEmpty && settings.reminders.isEmpty;
    if ((w == 'self' || w == 'bridge') && !(nothing && _sent == null)) {
      unawaited(
        push().catchError((Object e) {
          debugPrint('automation push failed: $e');
          return false;
        }),
      );
    }
    _subscribe();
    _syncLocalEventWatches();
    notifyListeners();
  }

  /// Sends the package (with connections, end-to-end encrypted) to the bridge.
  Future<bool> push({bool force = false}) async {
    final pkg = _bridgePackage();
    final j = jsonEncode(pkg.toJson());
    if (!force && j == _sent) return false;
    final b = app.remote.bridge;
    try {
      if (b != null) {
        await b.setAutomations(pkg);
        bridgeStatus = b.automations.status();
      } else {
        final c = app.remote.router.client;
        if (c == null) return false;
        final v = await c.call('automations', spec: {'package': pkg.toJson()});
        if (v is Map) bridgeStatus = Map<String, dynamic>.from(v);
      }
      _sent = j;
      pushError = null;
      bridgeTooOld = false;
      _checkReminderBridge();
    } catch (e) {
      if ('$e'.contains('Connection missing') || '$e'.contains('Yhteys puuttuu')) {
        // A pre-0.7.0 bridge: run here instead until the bridge is updated.
        bridgeTooOld = true;
        _apply();
      }
      pushError = '$e';
      rethrow;
    } finally {
      bridgeStatusAt = DateTime.now();
      notifyListeners();
    }
    return true;
  }

  AutomationPackage _bridgePackage() {
    final pkg = AutomationPackage.fromConfig(app.config, withConnections: true, lang: app.lang);
    if (where != 'bridge') return pkg;
    final localTiles = _localOtherPlaceTileIds;
    final s = pkg.settings.copy()
      ..automations.removeWhere((a) => a.trigger.kind == 'state' && localTiles.contains(a.trigger.tileId))
      ..reminders.removeWhere((r) => (r.kind == 'device' || r.kind == 'sensor') && localTiles.contains(r.tileId));
    return AutomationPackage(
      settings: s,
      tiles: pkg.tiles,
      conns: pkg.conns,
      zone: pkg.zone,
      vat: pkg.vat,
      location: pkg.location,
      lang: pkg.lang,
      hourly: pkg.hourly,
    );
  }

  /// Fresh status (history etc.) from where automations run.
  Future<void> refreshStatus() async {
    final w = where;
    try {
      if (w == 'self') {
        bridgeStatus = app.remote.bridge!.automations.status();
      } else if (w == 'bridge') {
        final v = await app.remote.router.client!.call('automations', spec: {});
        if (v is Map) bridgeStatus = Map<String, dynamic>.from(v);
      }
      bridgeStatusAt = DateTime.now();
      _checkReminderBridge();
    } catch (e) {
      pushError = '$e';
    }
    notifyListeners();
  }

  void _checkReminderBridge() {
    final old = where == 'bridge' && bridgeStatus != null && bridgeStatus!['reminders'] != true;
    if (old == remindersBridgeOld) return;
    remindersBridgeOld = old;
    _applyLocal();
  }

  /// The general notification list: reminders (from where they run) + smart heating's own
  /// notices, newest first.
  List<Notice> get notices {
    final out = <Notice>[];
    final st = bridgeStatus?['notices'];
    if ((where == 'self' || where == 'bridge') && !remindersBridgeOld && st is List) {
      out.addAll([for (final e in st) Notice.fromJson(Map<String, dynamic>.from(e as Map))]);
    }
    if (remindersHere || out.isEmpty) {
      final ids = {for (final n in out) '${n.at.millisecondsSinceEpoch}|${n.id}'};
      out.addAll(local.engine.notices.where((n) => !ids.contains('${n.at.millisecondsSinceEpoch}|${n.id}')));
    }
    final heat = app.heatingStatus?['notices'];
    if (heat is List) {
      for (final e in heat) {
        final m = Map<String, dynamic>.from(e as Map);
        out.add(
          Notice(
            at: DateTime.fromMillisecondsSinceEpoch((m['at'] as num?)?.toInt() ?? 0),
            source: 'heating',
            id: '${m['kind'] ?? ''}',
            title: tr(app.lang, 'Älykäs lämmitys', 'Smart heating'),
            body: '${app.lang == 'fi' ? m['fi'] : (m['en'] ?? m['fi'])}',
            priority: (m['priority'] as num?)?.toInt() ?? 3,
          ),
        );
      }
    }
    // Notifications received by this device (including native Android background delivery) are
    // part of the same visible recent list as reminders and heating notices.
    for (final m in received) {
      // Distinct ntfy message ids are distinct events even when an identical doorbell or motion
      // notice arrives twice within a short interval. Only collapse the same id delivered by
      // both the live Flutter listener and Android's background listener.
      final duplicate = m.id.isNotEmpty && out.any((n) => n.id == m.id);
      if (duplicate) continue;
      out.add(Notice(
        at: m.at,
        source: 'push',
        id: m.id.isNotEmpty ? m.id : '${m.title}|${m.body}|${m.at.millisecondsSinceEpoch}',
        title: m.title,
        body: m.body,
        priority: m.priority,
        pushed: true,
      ));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  Future<void> testReminder(String id) => run('reminder', id);

  Future<void> saveReminder(Reminder r) async {
    final l = settings.reminders;
    final i = l.indexWhere((x) => x.id == r.id);
    i < 0 ? l.add(r) : l[i] = r;
    await _save();
  }

  Future<void> setReminderEnabled(Reminder r, bool on) async {
    r.enabled = on;
    await _save();
  }

  Future<void> deleteReminder(String id) async {
    settings.reminders.removeWhere((x) => x.id == id);
    await _save();
  }

  List<RunEntry> get history {
    final w = where;
    if ((w == 'self' || w == 'bridge') && bridgeStatus?['history'] is List) {
      return [for (final e in bridgeStatus!['history'] as List) RunEntry.fromJson(Map<String, dynamic>.from(e as Map))];
    }
    return local.engine.history;
  }

  DateTime? lastRun(String id) {
    final w = where;
    if (w == 'self' || w == 'bridge') {
      final m = bridgeStatus?['lastRun'];
      final v = m is Map ? m[id] : null;
      return v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    }
    return local.engine.lastRun(id);
  }

  bool isRunning(String scriptId) {
    final w = where;
    if (w == 'self' || w == 'bridge') {
      final r = bridgeStatus?['running'];
      return r is List && r.contains(scriptId);
    }
    return local.engine.running.containsKey(scriptId);
  }

  /// Runs on the bridge when there is one (scripts keep going when the app closes), else here.
  /// t193u: afterwards the tiles the scene / script switched are refreshed at once (they used to
  /// keep their old state until the next poll, so a working button looked like it did nothing).
  Future<Object?> run(String kind, String id) async {
    try {
      return await _runWhere(kind, id);
    } finally {
      if (kind == 'script' || kind == 'scene') TileRuntime.refreshSoon(touchedTiles(kind, id));
    }
  }

  /// Tile ids a scene / script switches (also inside if / else and called scripts / scenes).
  Set<String> touchedTiles(String kind, String id) {
    final out = <String>{};
    final seen = <String>{};
    late final void Function(String k, String i) visit;
    void walk(List<ActionStep> steps) {
      for (final st in steps) {
        switch (st.kind) {
          case 'tile':
            if (st.tileId.isNotEmpty) out.add(st.tileId);
          case 'scene':
            visit('scene', '${st.args['sceneId']}');
          case 'script':
            visit('script', '${st.args['scriptId']}');
          case 'if':
            walk(st.thenSteps);
            walk(st.elseSteps);
        }
      }
    }

    visit = (String k, String i) {
      if (!seen.add('$k:$i')) return;
      if (k == 'scene') walk(settings.scene(i)?.actions ?? const []);
      if (k == 'script') {
        final sc = settings.script(i);
        if (sc == null) return;
        // Code scripts name their devices in text: refresh everything.
        if (sc.advanced) {
          for (final d in app.config.dashboards) {
            out.addAll(d.tiles.map((t) => t.id));
          }
        }
        walk(sc.steps);
      }
    };

    visit(kind, id);
    return out;
  }

  /// t193u: the bridge could not be reached at all (nothing was sent to it), so running here
  /// is safe – no risk of switching twice. A timeout after sending is *not* one of these.
  static bool canRunHereAfter(Object e) =>
      e is RemoteUnavailable && const {'bridge_offline', 'no_internet', 'not_paired', 'refused'}.contains(e.reason);

  Future<Object?> _runWhere(String kind, String id) async {
    final w = where;
    if (w == 'self') {
      final b = app.remote.bridge!;
      // t173u: this device is the bridge – give it the latest scripts / tiles first (a script
      // saved a moment ago was still waiting for the 2-s debounced push: "Skriptiä ei löydy").
      _pushTimer?.cancel();
      await push();
      try {
        return await b.automations.run(kind, id);
      } finally {
        bridgeStatus = b.automations.status();
        notifyListeners();
      }
    }
    if (w == 'bridge') {
      try {
        // Make sure the bridge has the latest version first.
        await push();
        final v = await app.remote.router.client!.call(
          'automations',
          spec: {
            'run': {'kind': kind, 'id': id},
          },
        );
        if (v is Map) {
          bridgeStatus = Map<String, dynamic>.from(v);
          notifyListeners();
          return v['result'];
        }
        return null;
      } catch (e) {
        if (!canRunHereAfter(e) || kind == 'stop') rethrow;
        // t193u: the home bridge is off / unreachable – run it here instead (works for cloud
        // devices anywhere and for LAN devices when this device is at home).
        debugPrint('bridge unreachable ($e) – running $kind here');
        lastRunFallback = DateTime.now();
      }
    }
    local.update(AutomationPackage.fromConfig(app.config, lang: app.lang));
    try {
      return await local.run(kind, id);
    } finally {
      notifyListeners();
    }
  }

  /// When a run last fell back to this device because the home bridge was unreachable.
  DateTime? lastRunFallback;

  Future<void> runScene(String id) => run('scene', id);
  Future<Object?> runScript(String id) => run('script', id);
  Future<void> stopScript(String id) => run('stop', id);
  Future<Object?> runAutomation(String id) => run('automation', id);
  Future<Object?> testNotification(String text) => run('test-notify', text);

  // ------------------------------------------------------------------ editing
  Future<void> _save() async {
    await app.save();
    notifyListeners();
  }

  Future<void> saveAutomation(Automation a) async {
    final l = settings.automations;
    final i = l.indexWhere((x) => x.id == a.id);
    i < 0 ? l.add(a) : l[i] = a;
    await _save();
  }

  Future<void> setEnabled(Automation a, bool on) async {
    a.enabled = on;
    await _save();
  }

  Future<void> deleteAutomation(String id) async {
    settings.automations.removeWhere((x) => x.id == id);
    await _save();
  }

  Future<void> saveScene(Scene s) async {
    final l = settings.scenes;
    final i = l.indexWhere((x) => x.id == s.id);
    i < 0 ? l.add(s) : l[i] = s;
    await _save();
  }

  Future<void> deleteScene(String id) async {
    settings.scenes.removeWhere((x) => x.id == id);
    await _save();
  }

  Future<void> saveScript(Script s) async {
    final l = settings.scripts;
    final i = l.indexWhere((x) => x.id == s.id);
    i < 0 ? l.add(s) : l[i] = s;
    await _save();
  }

  Future<void> deleteScript(String id) async {
    settings.scripts.removeWhere((x) => x.id == id);
    await _save();
  }

  Future<void> saveNotify(void Function(NotifySettings n) edit) async {
    edit(settings.notify);
    await _save();
  }

  /// R501 / R503 (t317u): which messages of one listened topic notify ('auto' | 'security' |
  /// 'all' | 'none'). Saved locally (and synced); the ntfy server gets the same choice for iPhone pushes
  /// when it supports it. Returns whether the server applied it.
  Future<bool> setNotifyFilter(String server, String topic, String mode, {String kind = 'device', String token = ''}) async {
    if (!notifyFilterModes.contains(mode)) return false;
    await saveNotify((n) {
      n.filters = Map.of(n.filters);
      if (mode == notifyFilterDefault(kind)) {
        n.filters.remove(topic);
      } else {
        n.filters[topic] = mode;
      }
    });
    return (pushClient ?? local.push).setServerPolicy(server, topic, notifyFilterServerMode(mode), token: token);
  }

  /// t167u: show the priciest hour too on the morning card.
  Future<void> setMorningPriciest(bool v) async {
    settings.morningPriciest = v;
    _summary = null;
    await _save();
  }

  Future<void> muteFor(Duration? d) =>
      saveNotify((n) => n.mutedUntil = d == null ? null : DateTime.now().add(d).millisecondsSinceEpoch);

  bool get muted {
    final m = settings.notify.mutedUntil;
    return m != null && DateTime.now().millisecondsSinceEpoch < m;
  }

  /// "Tallenna nykytila": a scene from the current state of [tileIds] (on/off; sliders' values).
  Future<Scene> captureScene(String name, List<String> tileIds, {String icon = 'scene'}) async {
    final pkg = AutomationPackage.fromConfig(app.config, lang: app.lang);
    final env = local.env..pkg = pkg;
    final steps = <ActionStep>[];
    for (final id in tileIds) {
      final t = pkg.tiles[id];
      if (t == null) continue;
      Object? v;
      try {
        v = await env.read(id);
      } catch (_) {
        continue;
      }
      if (t.type == 'slider') {
        final n = v is num ? v : num.tryParse('$v');
        if (n != null) steps.add(ActionStep.tile(id, 'set', n));
      } else if (t.type == 'toggle' || t.isGroup) {
        steps.add(
          ActionStep.tile(id, isTruthy(v, onValue: t.onValue) || (t.isGroup && v is num && v > 0) ? 'on' : 'off'),
        );
      }
    }
    final s = Scene(name: name, icon: icon, actions: steps);
    await saveScene(s);
    return s;
  }

  /// Morning summary text (weather, price, home), cached for 10 minutes.
  Future<String> summary() async {
    final c = _summary;
    if (c != null && c.$3 == app.lang && DateTime.now().difference(c.$1).inMinutes < 10) return c.$2;
    final env = local.env..pkg = AutomationPackage.fromConfig(app.config, lang: app.lang);
    final s = await env.summaryText().timeout(const Duration(seconds: 20), onTimeout: () => '');
    _summary = (DateTime.now(), s, app.lang);
    return s;
  }

  (DateTime, String, String)? _summary;

  /// Repaint listeners after a UI-only change.
  void changedUi() => notifyListeners();

  /// The morning card was closed today (yyyy-mm-dd).
  String? summaryDismissed;

  // ------------------------------------------------------------------ receiving
  void _subscribe() {
    final n = settings.notify;
    final want = n.enabled && app.config.notifyInApp && !pushTestMode;
    final key = want ? '${NtfyPush.topicUrl(n)}|${n.token}' : null;
    if (key == _subKey) return;
    unawaited(_sub?.cancel());
    _sub = null;
    _subKey = key;
    if (key == null) return;
    final since = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    _sub = (pushClient ?? local.push).subscribe(n, n.topic, since: since).listen((m) {
      final click = '${m['click'] ?? ''}';
      final tile = click.startsWith('molaplan://tile/') ? click.substring('molaplan://tile/'.length) : null;
      final title = '${m['title'] ?? 'Molaplan'}';
      final body = '${m['message'] ?? ''}';
      final tags = [if (m['tags'] is List) for (final t in m['tags'] as List) '$t'];
      _show(
        title,
        body,
        (m['priority'] as num?)?.toInt() ?? 3,
        tile,
        id: '${m['id'] ?? ''}',
        tags: tags,
        // R502 (t317u): status / info messages update the app silently.
        silent:
            !ntfyListenShouldNotify(event: '${m['event'] ?? 'message'}', title: title, message: body, tags: tags) ||
            !notifyFilterAllows(
              n.filterFor(n.topic, kind: 'notify'),
              title: title,
              message: body,
              tags: tags,
              priority: (m['priority'] as num?)?.toInt() ?? 3,
            ),
      );
    });
  }

  /// Tests switch the live subscription off.
  static bool pushTestMode = !kIsWeb && Plat.isFlutterTest;

  void _show(
    String title,
    String body,
    int priority,
    String? tileId, {
    bool fromFallback = false,
    List<String> tags = const [],
    bool silent = false,
    String id = '',
  }) {
    if (silent) {
      notifyListeners();
      return;
    }
    if (id.isNotEmpty && received.any((existing) => existing.id == id)) return;
    final m = PushMessage(title, body, priority, tileId, DateTime.now(), id: id);
    received.insert(0, m);
    if (received.length > 50) received.removeLast();
    final fg = !LocalNotify.appInBackground;
    if (fg && _inApp.hasListener) _inApp.add(m);
    // Windows: always a toast (the window may be hidden in the tray). Android: when in
    // background, unless the native ntfy listener (t282u) already posts the OS notification.
    final androidNative = !kIsWeb && defaultTargetPlatform == TargetPlatform.android && NtfyListen.nativeActive;
    if ((!fg || defaultTargetPlatform == TargetPlatform.windows) && !androidNative) {
      unawaited(
        LocalNotify.show(
          title,
          body,
          link: tileId == null ? null : 'molaplan://tile/$tileId',
          priority: priority,
          // R464: alarms shown by the open app use the loud alarm channel too.
          alarm: alarmMatches(
            settings.notify.alarm,
            topic: settings.notify.topic,
            title: title,
            priority: priority,
            tags: tags,
            message: body,
          ),
          insistent: settings.notify.alarm.insistent,
        ),
      );
    }
    notifyListeners();
  }

  /// Link for the ntfy app (Android/iOS) to subscribe – it delivers when Molaplan is closed.
  String get ntfySubscribeLink {
    final n = settings.notify;
    final u = Uri.parse(NtfyPush.topicUrl(n));
    return 'ntfy://${u.host}${u.hasPort && u.port != 443 && u.port != 80 ? ':${u.port}' : ''}/${n.topic}';
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _binding?.removeObserver(this);
    _binding = null;
    _nativeReceivedTimer?.cancel();
    _nativeReceivedTimer = null;
    _pushTimer?.cancel();
    unawaited(_sub?.cancel());
    for (final sub in _localEventSubs.values) {
      unawaited(sub.cancel());
    }
    for (final timer in _localPollTimers.values) {
      timer.cancel();
    }
    _localEventSubs.clear();
    for (final timer in _localWatchRetryTimers.values) {
      timer.cancel();
    }
    _localWatchRetryTimers.clear();
    _localEventKeys.clear();
    _localEventDrivers.clear();
    _localPollTimers.clear();
    _localPollBusy.clear();
    _localEventStarting.clear();
    unawaited(local.dispose());
    unawaited(_inApp.close());
    super.dispose();
  }
}

/// Greeting for the livelier home header, in [lang] (fi/en/sv/et/es).
String greeting(String lang, DateTime t) => t.hour < 5
    ? tr(lang, 'Hyvää yötä', 'Good night')
    : t.hour < 10
    ? tr(lang, 'Hyvää huomenta', 'Good morning')
    : t.hour < 17
    ? tr(lang, 'Hyvää päivää', 'Good afternoon')
    : t.hour < 22
    ? tr(lang, 'Hyvää iltaa', 'Good evening')
    : tr(lang, 'Hyvää yötä', 'Good night');

/// Morning summary is shown 05–11.
bool morningTime(DateTime t) => t.hour >= 5 && t.hour < 11;

/// For engine users that want plain text (`hmText` re-export).
String hm(int minutes) => hmText(minutes);
