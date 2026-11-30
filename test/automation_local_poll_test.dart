import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/automation/model.dart';
import 'package:molaplan/automation/reminders.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/remote/router.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';

class _PollDriver extends Driver {
  _PollDriver() : super(ConnectionConfig(id: 'local', name: 'Local', type: 'http'));
  Object? motion = false;
  final actions = <String>[];

  @override
  Future<Object?> read(Map<String, dynamic> spec) async => motion;

  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) async {
    actions.add('${spec['path']}');
    return null;
  }

  @override
  Future<String> test() async => 'OK';
}

class _PushDriver extends _PollDriver {
  final StreamController<Object?> updates = StreamController<Object?>.broadcast();

  @override
  Stream<Object?>? watch(Map<String, dynamic> spec) => updates.stream;

  @override
  Future<void> dispose() => updates.close();
}

Future<AppState> _makeApp() async {
  final app = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await app.load();
  app.config.connections.add(ConnectionConfig(id: 'local', name: 'Local', type: 'http'));
  final motion = TileConfig(
    id: 'motion',
    type: TileType.value,
    title: 'Liike',
    sensor: 'motion',
    connectionId: 'local',
    read: const {'path': 'motion'},
    pollSeconds: 1,
  );
  final light = TileConfig(
    id: 'light',
    type: TileType.toggle,
    title: 'Valo',
    connectionId: 'local',
    read: const {'path': 'light'},
    onCommand: CommandStep(connectionId: 'local', spec: const {'path': 'light', 'state': 'on'}),
  );
  app.config.dashboards.first.tiles.addAll([motion, light]);
  app.config.automation.automations.add(
    Automation(
      name: 'Liikevalo',
      trigger: Trigger('state', const {'tileId': 'motion', 'to': 'on'}),
      actions: [ActionStep.tile('light', 'on')],
    ),
  );
  app.config.automation.reminders.add(
    Reminder(
      name: 'Liikettä havaittu',
      kind: 'device',
      args: const {'tileId': 'motion', 'state': 'on'},
      push: false,
    ),
  );
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a poll-only LAN driver triggers state automation without using the relay', () async {
    final app = await _makeApp();
    final driver = _PollDriver();
    app.debugSetDriver('local', RoutedDriver(driver, app.remote.router));
    app.automations.changed();
    await Future<void>.delayed(const Duration(milliseconds: 100)); // seed the initial false state

    driver.motion = true;
    // Read-only LAN drivers without a change stream use the safe 10-second fallback.
    await Future<void>.delayed(const Duration(milliseconds: 10250));

    expect(driver.actions, ['light']);
    expect(app.automations.local.engine.notices.map((n) => n.title), ['Liikettä havaittu']);
    expect(app.remote.router.localHere('local'), isTrue);
    app.automations.dispose();
    app.dispose();
  });

  test('a same-id connection driver replacement rebinds the event subscription', () async {
    final app = await _makeApp();
    final old = _PushDriver();
    app.debugSetDriver('local', RoutedDriver(old, app.remote.router));
    app.automations.changed();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    old.updates.add(false);
    old.updates.add(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(old.actions, ['light']);

    final replacement = _PushDriver();
    app.debugSetDriver('local', RoutedDriver(replacement, app.remote.router));
    app.automations.changed();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    old.updates.add(false);
    old.updates.add(true); // cancelled watcher must not dispatch
    replacement.updates.add(false);
    replacement.updates.add(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(old.actions, ['light']);
    expect(replacement.actions, ['light']);
    app.automations.dispose();
    app.dispose();
    await old.dispose();
  });
}
