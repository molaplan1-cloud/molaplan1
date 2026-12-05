// t374 (R783): "useassa paikassa tumma teksti ja tausta". A room's look (palette) re-colours the cards, and
// every sheet, dialog and menu opened from inside the room inherits that theme. Its colours used to
// be mixed: the palette's text colour on the app theme's (opposite) surface. These tests open the
// overlays under every room look in the dark and the light app theme and demand AA contrast.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/dashboard/dash_style.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_look.dart';
import 'package:molaplan/ui/tile_visuals.dart' show onImageTheme;
import 'package:molaplan/ui/tile_widget.dart' show showAwaySheet;

import 'support/contrast.dart';

Future<AppState> _state() async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await st.load();
  await st.setOnboardingDone(true);
  return st;
}

final looks = <String?>[null, for (final p in dashPalettes) p.id];

void main() {
  for (final app in Brightness.values) {
    for (final look in looks) {
      final name = 'app ${app.name}, room look ${look ?? 'none'}';
      group(name, () {
        late AppState st;
        late BuildContext inRoom;

        Future<void> pump(WidgetTester tester) async {
          st = await _state();
          tester.view.physicalSize = const Size(900, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            AppScope(
              state: st,
              child: MaterialApp(
                theme: molaplanTheme(brightness: Brightness.light),
                darkTheme: molaplanTheme(),
                themeMode: app == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
                home: Scaffold(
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
          );
        }

        void check(WidgetTester tester, String what) {
          final bad = lowContrast(tester);
          expect(bad, isEmpty, reason: '$name / $what:\n${bad.join('\n')}');
        }

        testWidgets('tile look sheet (Ulkoasu)', (tester) async {
          await pump(tester);
          final t = TileConfig(id: 'x', type: TileType.value, title: 'Lämpö');
          st.config.dashboards.first.tiles.add(t);
          showTileLook(inRoom, t);
          await tester.pumpAndSettle();
          expect(find.byType(TileLookSheet), findsOneWidget);
          check(tester, 'tile look sheet');
        });

        testWidgets('confirm dialog, prompt and popup menu', (tester) async {
          await pump(tester);
          confirmDialog(inRoom, 'Poistetaanko ruutu?', 'Lämpö', ok: 'Poista');
          await tester.pumpAndSettle();
          check(tester, 'confirm dialog');
          await tester.tap(find.text('Peruuta'));
          await tester.pumpAndSettle();
          promptText(inRoom, 'Nimeä paikka', initial: 'Koti', hint: 'esim. mökki');
          await tester.pumpAndSettle();
          check(tester, 'prompt dialog');
          await tester.tap(find.text('Peruuta'));
          await tester.pumpAndSettle();
          showMenu<int>(
            context: inRoom,
            position: const RelativeRect.fromLTRB(100, 100, 100, 100),
            items: const [
              PopupMenuItem(value: 1, child: Text('Nimeä paikka')),
              PopupMenuItem(value: 2, child: Text('Poista tyhjä paikka')),
            ],
          );
          await tester.pumpAndSettle();
          check(tester, 'popup menu');
        });

        testWidgets('snackbar and segmented button / chips on a sheet', (tester) async {
          await pump(tester);
          showSnack(inRoom, 'Ruutu poistettu');
          await tester.pumpAndSettle();
          check(tester, 'snackbar');
          ScaffoldMessenger.of(inRoom).removeCurrentSnackBar();
          showModalBottomSheet<void>(
            context: inRoom,
            builder: (_) => Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Koko', style: Theme.of(inRoom).textTheme.titleSmall),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('Pieni'), icon: Icon(Icons.crop_square)),
                      ButtonSegment(value: 2, label: Text('Iso'), icon: Icon(Icons.crop_din)),
                    ],
                    selected: const {2},
                    onSelectionChanged: (_) {},
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilterChip(label: const Text('Tila'), selected: true, onSelected: (_) {}),
                      ChoiceChip(label: const Text('Arvo'), selected: false, onSelected: (_) {}),
                    ],
                  ),
                  const TextField(
                    decoration: InputDecoration(labelText: 'Nimi', helperText: 'Ohje'),
                  ),
                  SwitchListTile(
                    value: true,
                    onChanged: (_) {},
                    title: const Text('Kytkin'),
                    subtitle: const Text('Selite'),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();
          check(tester, 'generic sheet widgets');
        });
      });
    }
  }

  // A tile with a background picture draws its content with white text; a sheet opened from inside it
  // must not inherit that (white text on the light theme's sheet).
  for (final app in Brightness.values) {
    testWidgets('sheets opened from a picture tile are readable (app ${app.name})', (tester) async {
      final st = await _state();
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext inTile;
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: MaterialApp(
            theme: molaplanTheme(brightness: Brightness.light),
            darkTheme: molaplanTheme(),
            themeMode: app == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            home: Scaffold(
              body: Builder(
                builder: (c) => Theme(
                  data: onImageTheme(Theme.of(c)),
                  child: Builder(
                    builder: (c2) {
                      inTile = c2;
                      return const SizedBox();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final t = TileConfig(id: 'x', type: TileType.toggle, title: 'Valo');
      showAwaySheet(
        inTile,
        t,
        ConnectionConfig(id: 'c', name: 'Lamppu', type: 'http'),
        lastValue: 'päällä',
      );
      await tester.pumpAndSettle();
      final bad = lowContrast(tester);
      expect(bad, isEmpty, reason: bad.join('\n'));
    });
  }
}
