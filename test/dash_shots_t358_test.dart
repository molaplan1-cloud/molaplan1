// Manual visual check of the dashboard builder. Every picture is labelled ESIMERKKIDATA.
//   MOLAPLAN_SHOTS=/workspace/t358-shots flutter test test/dash_shots_t358_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/dashboard/dash_style.dart';
import 'package:molaplan/dashboard/kiosk.dart';
import 'package:molaplan/dashboard/dash_templates.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/energy/weather.dart' show HomeLocation;
import 'package:molaplan/main.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/dash_pages.dart';

class _Fixed extends Driver {
  _Fixed(this.v) : super(ConnectionConfig(id: 'fx', name: 'fx', type: 'http'));
  final Map<String, Object?> v;
  @override
  Future<Object?> read(Map<String, dynamic> spec) async => v[spec['path'] ?? spec['field']];
  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) async => null;
  @override
  Future<String> test() async => 'ok';
}

Future<void> shotFont(String family, String file) async {
  final root = Directory('${Platform.environment['HOME']}/flutter/bin/cache/artifacts/material_fonts');
  final l = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File('${root.path}/$file').readAsBytesSync())));
  await l.load();
}

final shotKey = GlobalKey();

Future<void> shotSave(WidgetTester tester, String dir, String name) async {
  final ro = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
  final image = await tester.runAsync(() => ro.toImage());
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  File('$dir/$name').writeAsBytesSync(bytes!.buffer.asUint8List());
}

Widget shotBadge(Widget child, {double bottom = 4}) => RepaintBoundary(
  key: shotKey,
  child: Stack(
    textDirection: TextDirection.ltr,
    children: [
      child,
      Positioned(
        left: 4,
        bottom: bottom,
        child: IgnorePointer(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            color: const Color(0xFFB3261E),
            child: const Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                'ESIMERKKIDATA',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14, fontFamily: 'Roboto', decoration: TextDecoration.none),
              ),
            ),
          ),
        ),
      ),
    ],
  ),
);

TileConfig _v(String id, String title, String unit, {String icon = 'auto'}) => TileConfig(
  id: id, type: TileType.value, title: title, unit: unit, icon: icon, connectionId: 'fx', read: {'path': id},
);

TileConfig _t(String id, String title, {String icon = 'lightbulb'}) =>
    TileConfig(id: id, type: TileType.toggle, title: title, icon: icon, connectionId: 'fx', read: {'path': id});

Future<AppState> shotState() async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await st.load();
  await st.setOnboardingDone(true);
  st.config.connections.add(ConnectionConfig(id: 'fx', name: 'Esimerkki', type: 'http'));
  st.debugSetDriver(
    'fx',
    _Fixed({
      't1': 22.4, 't2': 19.8, 't3': 17.1, 'h1': 41, 'h2': 55, 'a1': 612, 'p1': 1450, 'p2': 3200, 'e1': 18.4,
      'b1': 72, 'l1': 'on', 'l2': 'off', 'l3': 'on', 's1': 'on', 'sc1': null,
    }),
  );
  final d = st.config.dashboards.first;
  d.name = 'Koti';
  d.tiles.addAll([
    _v('t1', 'Olohuone', '°C'),
    _v('t2', 'Makuuhuone', '°C'),
    _v('t3', 'Ulkona', '°C'),
    _v('h1', 'Kosteus', '%'),
    _v('h2', 'Kylpyhuone kosteus', '%'),
    _v('a1', 'Hiilidioksidi', 'ppm'),
    _v('p1', 'Kokonaisteho', 'W'),
    _v('p2', 'Sähkökiuas', 'W'),
    _v('e1', 'Päivän kulutus', 'kWh'),
    _v('b1', 'Akku', '%', icon: 'battery'),
    _t('l1', 'Olohuoneen valo'),
    _t('l2', 'Keittiön valo'),
    _t('l3', 'Terassin valo'),
    _t('s1', 'Pistorasia', icon: 'plug'),
    TileConfig(id: 'sc1', type: TileType.button, title: 'Hyvää yötä', connectionId: 'fx', read: {'path': 'sc1'}),
    TileConfig(id: 'sc2', type: TileType.button, title: 'Poissa', connectionId: 'fx', read: {'path': 'sc2'}),
    TileConfig(id: 'cam1', type: TileType.camera, title: 'Etuovi', connectionId: 'fx'),
    TileConfig(id: 'cam2', type: TileType.camera, title: 'Piha', connectionId: 'fx', read: {'path': 'cam2'}),
  ]);
  st.config.energy.home = HomeLocation(lat: 60.17, lon: 24.94, name: 'Koti');
  return st;
}

void main() {
  final dir = Platform.environment['MOLAPLAN_SHOTS'];
  if (dir == null) {
    test('shots skipped without MOLAPLAN_SHOTS', () {});
    return;
  }
  testWidgets('t358 shots', (tester) async {
    await initializeDateFormatting('fi');
    await shotFont('Roboto', 'Roboto-Regular.ttf');
    await shotFont('MaterialIcons', 'MaterialIcons-Regular.otf');
    Directory(dir).createSync(recursive: true);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF3F7CE0), fontFamily: 'Roboto');

    Future<void> page(AppState st, Widget home, String name, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        AppScope(state: st, child: shotBadge(MaterialApp(debugShowCheckedModeBanner: false, theme: theme, home: home))),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await shotSave(tester, dir, name);
    }

    final st = await shotState();
    final first = st.config.dashboards.first;
    await page(st, DashGalleryPage(target: first), '01-pohjat-valikoima.png', const Size(1280, 1500));
    await page(st, DashTemplatePage(template: dashTemplateById('wallpanel')!, target: first), '02-esikatselu-wallpanel-tabletti.png', const Size(1280, 800));
    await page(st, DashTemplatePage(template: dashTemplateById('energy')!, target: first), '03-esikatselu-energia-puhelin.png', const Size(420, 900));
    await page(st, DashStylePage(dashboard: first), '04-ulkoasu-asetukset.png', const Size(1280, 800));

    // Finished dashboards: real home page with a template-created room as the start room.
    Future<void> finished(String template, String name, Size size, {bool kiosk = false}) async {
      final s = await shotState();
      final t = dashTemplateById(template)!;
      final d = await applyDashTemplate(s, t, DashStyle.fromJson(t.style), target: s.config.dashboards.first);
      dashOpenRequest.value = null;
      await s.setStartView(d.id);
      tester.view.physicalSize = size;
      await tester.pumpWidget(shotBadge(MolaplanApp(state: s)));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (kiosk) {
        Kiosk.instance.set(true).ignore();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
      await shotSave(tester, dir, name);
      if (kiosk) Kiosk.instance.set(false).ignore();
      await tester.pumpWidget(const SizedBox());
    }

    await finished('home', '10-valmis-koti-tabletti-1280x800.png', const Size(1280, 800));
    await finished('home', '11-valmis-koti-tyopoyta-1440x900.png', const Size(1440, 900));
    await finished('wallpanel', '12-valmis-wallpanel-kiosk-tabletti-1280x800.png', const Size(1280, 800), kiosk: true);
    await finished('energy', '13-valmis-energia-tyopoyta-1440x900.png', const Size(1440, 900));
    await finished('night', '14-valmis-tumma-yo-tabletti-1280x800.png', const Size(1280, 800));
    await finished('cameras', '15-valmis-kamerat-tyopoyta-1440x900.png', const Size(1440, 900));
    await finished('climate', '16-valmis-lammitys-puhelin-420x900.png', const Size(420, 900));
  });
}
