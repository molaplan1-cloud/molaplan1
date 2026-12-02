// Visual check of the default phone view (t361u). Every picture is labelled ESIMERKKIDATA.
//   MOLAPLAN_SHOTS=/workspace/t361-shots SHOT_PREFIX=ennen flutter test test/phone_shots_t361_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/energy/weather.dart' show HomeLocation;
import 'package:molaplan/main.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/dash_pages.dart' show lookPromptEnabled;

import 'dash_shots_t358_test.dart' show shotBadge, shotFont, shotSave;

class _Fx extends Driver {
  _Fx(this.v) : super(ConnectionConfig(id: 'fx', name: 'fx', type: 'http'));
  final Map<String, Object?> v;
  @override
  Future<Object?> read(Map<String, dynamic> spec) async =>
      v[spec['path'] ?? spec['field']];
  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) async =>
      null;
  @override
  Future<String> test() async => 'ok';
}

TileConfig _btn(String id, String title, String icon) => TileConfig(
  id: id,
  type: TileType.button,
  title: title,
  icon: icon,
  connectionId: 'fx',
  read: {'path': id},
);

/// An old-style "all places" view: a few rooms with plain buttons, a light and a status – no look chosen.
Future<AppState> phoneState() async {
  final st = AppState(
    configStore: MemoryConfigStore(),
    secretStore: MemorySecretStore(),
  );
  await st.load();
  await st.setOnboardingDone(true);
  st.config.connections.add(
    ConnectionConfig(id: 'fx', name: 'Esimerkki', type: 'http'),
  );
  st.debugSetDriver(
    'fx',
    _Fx({'l1': 'off', 's1': 'Valvonta päällä', 'l2': 'on', 't1': 21.5}),
  );
  final a = st.config.dashboards.first;
  a.name = 'Varasto';
  a.tiles.addAll([
    TileConfig(
      id: 'l1',
      type: TileType.toggle,
      title: 'Sisävalo',
      icon: 'lightbulb',
      connectionId: 'fx',
      read: {'path': 'l1'},
    ),
    _btn('b1', 'Valvonta päälle', 'alarm'),
    _btn('b2', 'Valvonta pois', 'alarm'),
    _btn('b3', 'Kuittaa hälytys', 'check'),
    _btn('b4', 'Kuittaa ja valvonta pois', 'check'),
    TileConfig(
      id: 's1',
      type: TileType.value,
      title: 'Kameravalvonta – tila',
      icon: 'camera',
      connectionId: 'fx',
      read: {'path': 's1'},
    ),
  ]);
  final b = await st.addDashboard('Varasto piha');
  b.tiles.addAll([
    TileConfig(
      id: 'l2',
      type: TileType.toggle,
      title: 'Pihavalo',
      icon: 'lightbulb',
      connectionId: 'fx',
      read: {'path': 'l2'},
    ),
    TileConfig(
      id: 't1',
      type: TileType.value,
      title: 'Pihalämpötila',
      unit: '°C',
      connectionId: 'fx',
      read: {'path': 't1'},
    ),
    _btn('b5', 'Portti auki', 'garage'),
  ]);
  st.config.energy.home = HomeLocation(lat: 60.17, lon: 24.94, name: 'Koti');
  return st;
}

void main() {
  final dir = Platform.environment['MOLAPLAN_SHOTS'];
  final prefix = Platform.environment['SHOT_PREFIX'] ?? 'x';
  if (dir == null) {
    test('shots skipped without MOLAPLAN_SHOTS', () {});
    return;
  }
  testWidgets('t361 phone shots', (tester) async {
    await initializeDateFormatting('fi');
    await shotFont('Roboto', 'Roboto-Regular.ttf');
    await shotFont('MaterialIcons', 'MaterialIcons-Regular.otf');
    Directory(dir).createSync(recursive: true);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (n, sz) in [
      ('412x892', const Size(412, 892)),
      ('472x1024', const Size(472, 1024)),
    ]) {
      for (final dark in [false, true]) {
        final s = await phoneState();
        tester.view.physicalSize = sz;
        await s.setTheme(dark ? 'dark' : 'light');
        await tester.pumpWidget(shotBadge(MolaplanApp(state: s), bottom: 64));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        await shotSave(
          tester,
          dir,
          '$prefix-$n-${dark ? 'tumma' : 'vaalea'}.png',
        );
        await tester.pumpWidget(const SizedBox());
      }
    }
    // The one-time prompt after the update (only meaningful with the new code).
    if (prefix != 'ennen') {
      lookPromptEnabled = true;
      addTearDown(() => lookPromptEnabled = false);
      final s = await phoneState();
      await s.setTheme('light');
      tester.view.physicalSize = const Size(412, 892);
      await tester.pumpWidget(shotBadge(MolaplanApp(state: s), bottom: 64));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await shotSave(tester, dir, '$prefix-412x892-valitse-ulkoasu.png');
      await tester.tap(find.byKey(const ValueKey('look-prompt-ocean')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('look-prompt-done')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await shotSave(tester, dir, '$prefix-412x892-meri-paletti.png');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
