// Manual visual check for t374 (R783) – before/after pictures of the overlays that had dark text on a dark surface.
//   MOLAPLAN_SHOTS=/workspace/t372-shots/after flutter test test/contrast_shots_t374_test.dart
// Uses only APIs that exist in both v0.20.65 and later, so the same file renders the "before" pictures.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Threshold;
import 'package:molaplan/dashboard/dash_style.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/template_gallery.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_look.dart';

import 'dash_shots_t358_test.dart' show shotFont, shotKey, shotSave;

void main() {
  final out = Platform.environment['MOLAPLAN_SHOTS'];
  if (out == null) return;

  ThemeData fonts(ThemeData t) => t.copyWith(textTheme: t.textTheme.apply(fontFamily: 'Roboto'));

  for (final app in Brightness.values) {
    for (final scene in ['look-paper', 'look-night', 'dialog-paper', 'menu-paper', 'gallery']) {
      testWidgets('${app.name} $scene', (tester) async {
        Directory(out).createSync(recursive: true);
        await shotFont('Roboto', 'Roboto-Regular.ttf');
        await shotFont('MaterialIcons', 'MaterialIcons-Regular.otf');
        final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
        await st.load();
        await st.setOnboardingDone(true);
        tester.view.physicalSize = const Size(900, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        late BuildContext inRoom;
        final look = scene.endsWith('night') ? 'night' : 'paper';
        await tester.pumpWidget(
          AppScope(
            state: st,
            child: RepaintBoundary(
              key: shotKey,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: fonts(molaplanTheme(brightness: Brightness.light)),
                darkTheme: fonts(molaplanTheme()),
                themeMode: app == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
                home: scene == 'gallery'
                    ? const TemplateGalleryPage()
                    : Scaffold(
                        body: DashStyled(
                          style: DashStyle(palette: look),
                          child: Builder(
                            builder: (c) {
                              inRoom = c;
                              return const SizedBox();
                            },
                          ),
                        ),
                      ),
              ),
            ),
          ),
        );
        await tester.pump();
        if (scene.startsWith('look')) {
          final t = TileConfig(id: 'x', type: TileType.value, title: 'Lämpö');
          st.config.dashboards.first.tiles.add(t);
          showTileLook(inRoom, t);
        } else if (scene.startsWith('dialog')) {
          confirmDialog(inRoom, 'Poistetaanko ruutu?', 'Lämpö', ok: 'Poista');
        } else if (scene.startsWith('menu')) {
          showMenu<int>(
            context: inRoom,
            position: const RelativeRect.fromLTRB(60, 120, 400, 600),
            items: const [
              PopupMenuItem(value: 1, child: Text('Nimeä paikka')),
              PopupMenuItem(value: 2, child: Text('Poista tyhjä paikka')),
            ],
          );
        }
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 400));
        }
        await shotSave(tester, out, '${scene}_${app.name}.png');
      });
    }
  }
}
