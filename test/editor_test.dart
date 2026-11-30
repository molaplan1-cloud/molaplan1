import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/examples.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/add_sheet.dart' show showLayoutGroupSheet;
import 'package:molaplan/ui/connections_page.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_editor.dart';

void main() {
  late AppState st;
  setUp(() async {
    st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await st.load();
    await st.merge(exampleConfig('fi'));
  });

  Widget wrap(Widget child) => AppScope(
    state: st,
    child: MaterialApp(theme: molaplanTheme(), home: child),
  );

  for (var i = 0; i < 6; i++) {
    testWidgets('tile editor renders example tile #$i', (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final d = st.config.dashboards.last;
      await tester.pumpWidget(wrap(TileEditor(dashboard: d, initial: d.tiles[i].copy())));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Tallenna'), findsOneWidget);
      expect(find.byType(TextField), findsWidgets);
    });
  }

  testWidgets('connection editors render for every type', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final type in ['http', 'mqtt', 'modbus', 'homeassistant', 'camera', 'websocket', 'tcp', 'udp']) {
      await tester.pumpWidget(
        wrap(
          ConnectionEditor(
            key: ValueKey(type),
            initial: ConnectionConfig(name: type, type: type),
            isNew: true,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: type);
      expect(find.text('Testaa yhteys'), findsOneWidget);
    }
  });

  testWidgets('saving a new value tile adds it to the dashboard', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final d = st.config.dashboards.first;
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.push(
              c,
              MaterialPageRoute(
                builder: (_) => TileEditor(
                  dashboard: d,
                  initial: TileConfig(type: TileType.value),
                  isNew: true,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Otsikko'), 'Ulkolämpö');
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    expect(d.tiles.single.title, 'Ulkolämpö');
  });

  testWidgets('new layout group contains only the devices selected for it', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final d = st.config.dashboards.first;
    final devices = [
      TileConfig(type: TileType.toggle, title: 'Pihavalo'),
      TileConfig(type: TileType.value, title: 'Ulkolämpö'),
      TileConfig(type: TileType.toggle, title: 'Sisävalo'),
      TileConfig(type: TileType.value, title: 'Kosteus'),
      TileConfig(type: TileType.toggle, title: 'Sireeni'),
      TileConfig(type: TileType.value, title: 'Jätetään irralliseksi'),
    ];
    d.tiles
      ..clear()
      ..addAll(devices);

    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open-layout-group-flow'),
            onPressed: () => showLayoutGroupSheet(context, d),
            child: const Text('Lisää ryhmä'),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-layout-group-flow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-group-grid')));
    await tester.pumpAndSettle();

    expect(find.text('Valitse laitteet tai lisää uusi.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('layout-group-children')));
    await tester.pumpAndSettle();
    for (final device in devices.take(5)) {
      expect(find.byKey(ValueKey('pick-${device.id}')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('pick-${device.id}')));
    }
    await tester.tap(find.byKey(const ValueKey('pick-ok')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pihavalo'), findsOneWidget);

    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();
    final group = d.tiles.singleWhere((tile) => isLayoutGroupCard(tile));
    expect(layoutGroupChildren(group), devices.take(5).map((x) => x.id).toList());
    expect(group.rowSpan, 3);
    expect(d.tiles, containsAll(devices));
  });

  testWidgets('HA-style entities card groups chosen device states in a compact list', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final d = st.config.dashboards.first;
    final lamp = TileConfig(id: 'lamp-entity', type: TileType.toggle, title: 'Autotallin valo');
    d.tiles
      ..clear()
      ..add(lamp);

    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open-entities-group-flow'),
            onPressed: () => showLayoutGroupSheet(context, d),
            child: const Text('Lisää ryhmä'),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-entities-group-flow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-group-entities')));
    await tester.pumpAndSettle();
    expect(find.text('Näytä valitut laitteet ja niiden tilat tiiviinä listana.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('layout-group-children')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick-lamp-entity')));
    await tester.tap(find.byKey(const ValueKey('pick-ok')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();

    final list = d.tiles.singleWhere((tile) => tile.read['card'] == 'entities');
    expect(isLayoutGroupCard(list), isTrue);
    expect(layoutGroupChildren(list), ['lamp-entity']);
    expect(list.rowSpan, 1);
    expect(d.tiles.singleWhere((tile) => tile.id == lamp.id).title, 'Autotallin valo');
  });

  testWidgets('layout group editor can create a new value card directly inside the group', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final d = st.config.dashboards.first;
    final existing = TileConfig(id: 'existing-device', type: TileType.toggle, title: 'Existing light');
    d.tiles
      ..clear()
      ..add(existing);

    await tester.pumpWidget(
      wrap(
        TileEditor(
          dashboard: d,
          isNew: true,
          initial: TileConfig(
            type: TileType.value,
            title: 'Ruudukko',
            read: {'card': 'grid', 'children': <String>[]},
            colSpan: 2,
            rowSpan: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('layout-group-add-value-card')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('group-child-type-value')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Otsikko'), 'Uusi lämpötila');
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();

    expect(find.text('Uusi lämpötila'), findsOneWidget);
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();

    final group = d.tiles.singleWhere(isLayoutGroupCard);
    final childId = layoutGroupChildren(group).single;
    final child = d.tiles.singleWhere((tile) => tile.id == childId);
    expect((child.type, child.title), (TileType.value, 'Uusi lämpötila'));
    expect(d.tiles.singleWhere((tile) => tile.id == existing.id).title, 'Existing light');
  });
}
