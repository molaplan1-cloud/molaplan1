import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/l10n/l10n.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/add_sheet.dart' show showServiceTileSheet;
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_widget.dart';

void main() {
  late AppState state;

  setUp(() async {
    state = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await state.load();
  });

  Widget wrap(Widget child) => AppScope(
    state: state,
    child: MaterialApp(theme: molaplanTheme(), home: child),
  );

  testWidgets('picture card is available from add menu and editor previews/saves fields', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    dashboard.tiles.clear();
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showServiceTileSheet(context, dashboard),
            child: const Text('Add card'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add card'));
    await tester.pumpAndSettle();
    final imageChoice = find.byKey(const ValueKey('add-tile-image'));
    await tester.ensureVisible(imageChoice);
    await tester.tap(imageChoice);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('picture-url')), findsOneWidget);
    expect(find.text('Lisää kuvan URL-osoite esikatselua varten.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('picture-url')), 'ftp://invalid/image.jpg');
    await tester.enterText(find.byKey(const ValueKey('picture-link')), 'https://example.com/details');
    await tester.enterText(find.byKey(const ValueKey('picture-alt')), 'Varaston sisäänkäynti');
    await tester.enterText(find.byKey(const ValueKey('content-card-title')), 'Varaston kuva');
    await tester.pumpAndSettle();
    expect(find.text('Kuvan URL-osoite ei kelpaa.'), findsOneWidget);

    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    expect(dashboard.tiles, isEmpty, reason: 'an invalid image URL must not be saved');
    await tester.enterText(find.byKey(const ValueKey('picture-url')), 'https://example.com/image.jpg');
    await tester.pumpAndSettle();
    expect(find.text('Kuvan URL-osoite ei kelpaa.'), findsNothing);
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    final image = dashboard.tiles.single;
    expect(image.read['card'], 'image');
    expect(image.read['imageUrl'], 'https://example.com/image.jpg');
    expect(image.read['linkUrl'], 'https://example.com/details');
    expect(image.read['alt'], 'Varaston sisäänkäynti');
  });

  testWidgets('picture card shows a useful empty state and accessible name', (tester) async {
    tester.view.physicalSize = const Size(600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    dashboard.tiles.clear();
    final picture = TileConfig(
      type: TileType.value,
      title: 'Etupiha',
      read: {'card': 'image', 'imageUrl': '', 'alt': 'Etupihan näkymä'},
    );
    dashboard.tiles.add(picture);

    await tester.pumpWidget(
      wrap(
        SizedBox(
          width: 500,
          height: 320,
          child: TileWidget(tile: picture, dashboard: dashboard),
        ),
      ),
    );
    final semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);
    await tester.pumpAndSettle();

    expect(
      find.text(tr(state.lang, 'Lisää kuvan URL muokkaamalla korttia.', 'Edit the card to add an image URL.')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Etupihan näkymä'), findsOneWidget);
  });
}
