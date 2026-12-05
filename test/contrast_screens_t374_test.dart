// t374 (R783): the key screens in the dark and the light theme – every visible Text and Icon must reach
// WCAG AA against the surface it is drawn on (see test/support/contrast.dart). Catches hard-coded
// dark/light colours and theme mix-ups on any of these screens.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Threshold;
import 'package:molaplan/devices/cameras.dart';
import 'package:molaplan/devices/provider.dart';
import 'package:molaplan/drivers/camera_driver.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/examples.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/add_device_wizard.dart';
import 'package:molaplan/ui/add_sheet.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/settings_page.dart';
import 'package:molaplan/ui/template_gallery.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_editor.dart';

import 'support/contrast.dart';

Future<AppState> _state(WidgetTester tester, Brightness b) async {
  final cfg = exampleConfig('fi')
    ..onboardingDone = true
    ..advanced = true
    ..theme = b == Brightness.dark ? 'dark' : 'light';
  final st = AppState(
    configStore: MemoryConfigStore()..data = jsonEncode(cfg.toJson()),
    secretStore: MemorySecretStore(),
  );
  await tester.runAsync(st.load);
  return st;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  for (final b in Brightness.values) {
    group('theme ${b.name}', () {
      Future<AppState> setup(WidgetTester tester) async {
        tester.view.physicalSize = const Size(1000, 2200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        return _state(tester, b);
      }

      Widget host(AppState st, Widget home) => AppScope(
        state: st,
        child: MaterialApp(
          theme: molaplanTheme(brightness: Brightness.light),
          darkTheme: molaplanTheme(),
          themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          home: home,
        ),
      );

      void check(WidgetTester tester, String what) {
        final bad = lowContrast(tester);
        expect(bad, isEmpty, reason: 'theme ${b.name} / $what:\n${bad.join('\n')}');
      }

      testWidgets('home page, place menu, add sheet', (tester) async {
        final st = await setup(tester);
        await tester.pumpWidget(MolaplanApp(state: st));
        await _settle(tester);
        check(tester, 'home page');
        final menus = find.byType(PopupMenuButton<String>);
        if (menus.evaluate().isNotEmpty) {
          await tester.tap(menus.first);
          await _settle(tester);
          check(tester, 'first popup menu');
          await tester.tapAt(const Offset(5, 5));
          await _settle(tester);
        }
        late BuildContext ctx;
        await tester.pumpWidget(
          host(
            st,
            Builder(
              builder: (c) {
                ctx = c;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        );
        showAddSheet(ctx, dashboard: st.config.dashboards.first);
        await _settle(tester);
        check(tester, 'add sheet');
      });

      testWidgets('settings', (tester) async {
        final st = await setup(tester);
        await tester.pumpWidget(host(st, const SettingsPage()));
        await _settle(tester);
        check(tester, 'settings');
      });

      testWidgets('tile editor (new tile and an existing value tile)', (tester) async {
        final st = await setup(tester);
        final d = st.config.dashboards.first;
        final existing = d.tiles.first;
        await tester.pumpWidget(host(st, TileEditor(dashboard: d, initial: existing.copy())));
        await _settle(tester);
        check(tester, 'tile editor (existing)');
        await tester.pumpWidget(
          host(
            st,
            TileEditor(
              dashboard: d,
              initial: TileConfig(type: TileType.toggle, title: 'Uusi'),
              isNew: true,
            ),
          ),
        );
        await _settle(tester);
        check(tester, 'tile editor (new)');
      });

      testWidgets('device gallery and the add-device wizard', (tester) async {
        final st = await setup(tester);
        await tester.pumpWidget(host(st, const TemplateGalleryPage()));
        await _settle(tester);
        check(tester, 'device gallery');
        final p = CameraProvider(cameraPresetById('tapo')!, rtspCheck: (u) async => 200);
        await tester.pumpWidget(
          host(
            st,
            AddDeviceWizard(
              provider: p,
              locals: () async => ['192.168.88.20'],
              finder: (_) async => [Candidate(provider: p.id, address: '192.168.88.80', name: 'Eteinen')],
              driverFor: (_) => AddContext(driver: CameraDriver.new),
            ),
          ),
        );
        await _settle(tester);
        check(tester, 'add-device wizard');
      });
    });
  }
}
