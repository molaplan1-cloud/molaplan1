// Manual visual check of the phone / tablet / desktop UI. Every picture is labelled ESIMERKKIDATA.
//   MOLAPLAN_SHOTS=/workspace/t360-shots flutter test test/mobile_shots_t360_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/dashboard/dash_style.dart';
import 'package:molaplan/dashboard/dash_templates.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/dash_pages.dart';

import 'dash_shots_t358_test.dart' show shotBadge, shotFont, shotSave, shotState;

void main() {
  final dir = Platform.environment['MOLAPLAN_SHOTS'];
  if (dir == null) {
    test('shots skipped without MOLAPLAN_SHOTS', () {});
    return;
  }
  testWidgets('t360 shots', (tester) async {
    await initializeDateFormatting('fi');
    await shotFont('Roboto', 'Roboto-Regular.ttf');
    await shotFont('MaterialIcons', 'MaterialIcons-Regular.otf');
    Directory(dir).createSync(recursive: true);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> run(String label, Size size, {String template = 'home'}) async {
      final s = await shotState();
      final t = dashTemplateById(template)!;
      final d = await applyDashTemplate(s, t, DashStyle.fromJson(t.style), target: s.config.dashboards.first);
      dashOpenRequest.value = null;
      await s.setStartView(d.id);
      tester.view.physicalSize = size;
      await tester.pumpWidget(shotBadge(MolaplanApp(state: s), bottom: size.width < 600 ? 64 : 4));
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      await settle();
      await shotSave(tester, dir, '$label-1-kayttotila.png');
      final bar = find.byKey(const ValueKey('phone-bar-add'));
      if (bar.evaluate().isNotEmpty) {
        await tester.tap(bar);
        await settle();
        await shotSave(tester, dir, '$label-3-lisaa-kortti.png');
        await tester.tapAt(const Offset(5, 5));
        await settle();
      }
      // Edit mode.
      final editBar = find.byKey(const ValueKey('phone-bar-edit'));
      if (editBar.evaluate().isNotEmpty) {
        await tester.tap(editBar);
      } else {
        final menu = find.byType(PopupMenuButton<String>);
        await tester.tap(menu.last);
        await settle();
        await tester.tap(find.text('Muokkaa huonetta').first);
      }
      await settle();
      await shotSave(tester, dir, '$label-2-muokkaus.png');
      final act = find.byKey(ValueKey('tile-actions-${s.config.dashboards.firstWhere((x) => x.id == d.id).tiles.first.id}'));
      if (act.evaluate().isNotEmpty) {
        await tester.tap(act);
        await settle();
        await shotSave(tester, dir, '$label-4-kortin-toiminnot.png');
      }
      await tester.pumpWidget(const SizedBox());
    }

    Future<void> page(String name, Size size, Widget Function(dynamic s) build) async {
      final s = await shotState();
      tester.view.physicalSize = size;
      await tester.pumpWidget(AppScope(state: s, child: shotBadge(MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF3F7CE0), fontFamily: 'Roboto'), home: build(s)))));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await shotSave(tester, dir, name);
      await tester.pumpWidget(const SizedBox());
    }

    for (final (n, sz) in [('360', const Size(360, 800)), ('420', const Size(420, 900))]) {
      await page('p$n-5-pohjat.png', sz, (s) => DashGalleryPage(target: s.config.dashboards.first));
      await page('p$n-6-esikatselu.png', sz, (s) => DashTemplatePage(template: dashTemplateById('energy')!, target: s.config.dashboards.first));
      await page('p$n-7-tilin-tyyli.png', sz, (s) => DashStylePage(dashboard: s.config.dashboards.first, account: true));
    }
    await run('p360', const Size(360, 800));
    await run('p420', const Size(420, 900));
    await run('tabletti1024', const Size(1024, 768));
    await run('tyopoyta1440', const Size(1440, 900));
  });
}
