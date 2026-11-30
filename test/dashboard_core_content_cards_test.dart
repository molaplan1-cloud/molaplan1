import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_editor.dart';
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

  test('core content cards keep their data in the dashboard config', () {
    for (final card in [
      TileConfig(type: TileType.value, read: {'card': 'iframe', 'url': 'https://example.com'}),
      TileConfig(type: TileType.value, read: {'card': 'calendar', 'events': [{'date': '2099-01-02', 'title': 'Test'}]}),
      TileConfig(type: TileType.value, read: {'card': 'map', 'latitude': 60.1, 'longitude': 24.9}),
    ]) {
      expect(isLayoutGroupCard(card), isFalse);
      expect(tileHasRuntimeState(card), isFalse);
      expect(TileConfig.fromJson(card.toJson()).read['card'], card.read['card']);
    }
  });

  testWidgets('iframe only saves HTTP(S) URLs and offers browser fallback in apps', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    final card = TileConfig(type: TileType.value, title: 'Ohje', read: {'card': 'iframe', 'url': 'https://example.com'});
    await tester.pumpWidget(wrap(TileEditor(dashboard: dashboard, initial: card)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('iframe-url')), 'javascript:alert(1)');
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    expect(dashboard.tiles, isEmpty);
    await tester.enterText(find.byKey(const ValueKey('iframe-url')), 'https://example.com');
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    expect(dashboard.tiles.single.read['url'], 'https://example.com');
  });

  testWidgets('iframe shows browser fallback in apps', (tester) async {
    tester.view.physicalSize = const Size(600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    final card = TileConfig(type: TileType.value, title: 'Ohje', read: {'card': 'iframe', 'url': 'https://example.com'});
    await tester.pumpWidget(wrap(SizedBox(
      width: 400,
      height: 220,
      child: TileWidget(tile: card, dashboard: dashboard),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('iframe-open-${card.id}')), findsOneWidget);
  });

  testWidgets('calendar card displays only upcoming dated events', (tester) async {
    tester.view.physicalSize = const Size(600, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    final card = TileConfig(type: TileType.value, title: 'Tapahtumat', read: {
      'card': 'calendar',
      'events': [
        {'date': '2099-01-02', 'title': 'Uusi vuosi'},
        {'date': '2000-01-02', 'title': 'Menneisyydessä'},
      ],
    });
    dashboard.tiles.add(card);
    await tester.pumpWidget(wrap(SizedBox(width: 500, height: 320, child: TileWidget(tile: card, dashboard: dashboard))));
    await tester.pumpAndSettle();
    expect(find.text('Uusi vuosi'), findsOneWidget);
    expect(find.text('Menneisyydessä'), findsNothing);
    expect(find.text('Home Assistant calendars are not imported here automatically yet.'), findsNothing);
  });

  testWidgets('map rejects invalid coordinates and saves bounded coordinates', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    final card = TileConfig(type: TileType.value, title: 'Varasto', read: {'card': 'map', 'latitude': '', 'longitude': ''});
    await tester.pumpWidget(wrap(TileEditor(dashboard: dashboard, initial: card)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('map-latitude')), '91');
    await tester.enterText(find.byKey(const ValueKey('map-longitude')), '24');
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    expect(dashboard.tiles, isEmpty);
    await tester.enterText(find.byKey(const ValueKey('map-latitude')), '60,1699');
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    expect(dashboard.tiles.single.read['latitude'], 60.1699);
    expect(dashboard.tiles.single.read['longitude'], 24.0);
  });
}
