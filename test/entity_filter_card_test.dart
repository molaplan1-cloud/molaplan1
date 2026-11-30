import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/state/tile_runtime.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/theme.dart';
import 'package:molaplan/ui/tile_widget.dart';

void main() {
  test('entity filter matches all, on and off states', () {
    final card = TileConfig(type: TileType.value, read: {'card': 'entity_filter'});
    expect(entityFilterCardMatches(card, true), isTrue);
    expect(entityFilterCardMatches(card, null), isTrue);

    card.read['stateFilter'] = 'on';
    expect(entityFilterCardMatches(card, true), isTrue);
    expect(entityFilterCardMatches(card, 'occupied', onValue: 'occupied, motion'), isTrue);
    expect(entityFilterCardMatches(card, false), isFalse);
    expect(entityFilterCardMatches(card, null), isFalse);
    expect(entityFilterCardMatches(card, 'unavailable'), isFalse);

    card.read['stateFilter'] = 'off';
    expect(entityFilterCardMatches(card, false), isTrue);
    expect(entityFilterCardMatches(card, 'clear', onValue: 'occupied, motion'), isTrue);
    expect(entityFilterCardMatches(card, true), isFalse);
  });

  testWidgets('entity filter updates visible child tiles as state changes', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await state.load();
    final room = state.config.dashboards.first;
    room.tiles.addAll([
      TileConfig(id: 'filter-on', type: TileType.toggle, title: 'On lamp', read: {'entityId': 'switch.on_lamp'}),
      TileConfig(id: 'filter-off', type: TileType.toggle, title: 'Off lamp', read: {'entityId': 'switch.off_lamp'}),
      TileConfig(id: 'filter-card', type: TileType.value, title: 'Active devices', read: {
        'card': 'entity_filter',
        'stateFilter': 'on',
        'children': ['filter-on', 'filter-off'],
      }),
    ]);
    TileRuntime.valueSignal('filter-on').value = true;
    TileRuntime.valueSignal('filter-off').value = false;

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: SizedBox(
            width: 400,
            height: 260,
            child: TileWidget(tile: room.tiles.last, dashboard: room),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('On lamp'), findsOneWidget);
    expect(find.text('Off lamp'), findsNothing);

    TileRuntime.valueSignal('filter-on').value = false;
    TileRuntime.valueSignal('filter-off').value = true;
    await tester.pumpAndSettle();
    expect(find.text('On lamp'), findsNothing);
    expect(find.text('Off lamp'), findsOneWidget);
  });

  testWidgets('entity filter gives a clear empty state when no device matches', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await state.load();
    final room = state.config.dashboards.first;
    room.tiles.addAll([
      TileConfig(id: 'filter-off-state', type: TileType.toggle, title: 'Window', read: {'entityId': 'binary_sensor.window'}),
      TileConfig(id: 'filter-empty', type: TileType.value, title: 'Active devices', read: {
        'card': 'entity_filter',
        'stateFilter': 'on',
        'children': ['filter-off-state'],
      }),
    ]);
    TileRuntime.valueSignal('filter-off-state').value = false;

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: SizedBox(
            width: 400,
            height: 260,
            child: TileWidget(tile: room.tiles.last, dashboard: room),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('None of the selected devices are on.'), findsOneWidget);
  });
}
