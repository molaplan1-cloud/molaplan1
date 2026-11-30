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
  late MemoryConfigStore store;

  setUp(() async {
    store = MemoryConfigStore();
    state = AppState(configStore: store, secretStore: MemorySecretStore());
    await state.load();
  });

  Widget wrap(Widget child) => AppScope(
    state: state,
    child: MaterialApp(theme: molaplanTheme(), home: child),
  );

  test('task list is a content card, not a device or group', () {
    final card = TileConfig(
      type: TileType.value,
      read: {'card': 'task_list', 'tasks': [{'id': 'a', 'text': 'Check', 'done': false}]},
    );

    expect(isLayoutGroupCard(card), isFalse);
    expect(tileHasRuntimeState(card), isFalse);
    expect(TileConfig.fromJson(card.toJson()).read['tasks'], card.read['tasks']);
  });

  testWidgets('checking a task saves the state in the dashboard config', (tester) async {
    tester.view.physicalSize = const Size(600, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    final card = TileConfig(
      id: 'tasks',
      type: TileType.value,
      title: 'Lista',
      read: {
        'card': 'task_list',
        'tasks': [
          {'id': 'door', 'text': 'Tarkista ovi', 'done': false},
        ],
      },
    );
    dashboard.tiles.add(card);

    await tester.pumpWidget(wrap(SizedBox(width: 360, height: 220, child: TileWidget(tile: card, dashboard: dashboard))));
    await tester.pumpAndSettle();
    expect(find.text('Tarkista ovi'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('task-check-door')));
    await tester.pumpAndSettle();

    expect(card.read['tasks'], [
      {'id': 'door', 'text': 'Tarkista ovi', 'done': true},
    ]);
    expect(store.data, contains('"done":true'));
  });

  testWidgets('task labels can be added and removed in the card editor', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dashboard = state.config.dashboards.first;
    final card = TileConfig(
      id: 'tasks',
      type: TileType.value,
      title: 'Lista',
      read: {
        'card': 'task_list',
        'tasks': [
          {'id': 'old', 'text': 'Poistettava', 'done': true},
        ],
      },
    );

    await tester.pumpWidget(wrap(TileEditor(dashboard: dashboard, initial: card)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('task-add')));
    await tester.pumpAndSettle();
    final newTaskField = find.byType(TextFormField).last;
    await tester.enterText(newTaskField, 'Uusi tehtävä');
    await tester.tap(find.byKey(const ValueKey('task-remove-old')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tallenna'));
    await tester.pumpAndSettle();

    expect(dashboard.tiles.single.read['tasks'], hasLength(1));
    expect(dashboard.tiles.single.read['tasks'].single['text'], 'Uusi tehtävä');
    expect(dashboard.tiles.single.read['tasks'].single['done'], isFalse);
  });
}
