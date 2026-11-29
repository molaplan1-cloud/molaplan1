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
  test('conditional card supports active, clear and exact-value conditions', () {
    final card = TileConfig(
      type: TileType.value,
      read: {'card': 'conditional'},
    );
    expect(isLayoutGroupCard(card), isTrue);
    expect(conditionalCardMatches(card, true), isTrue);
    expect(conditionalCardMatches(card, 'open'), isTrue);
    expect(conditionalCardMatches(card, false), isFalse);
    expect(conditionalCardMatches(card, 'occupied', onValue: 'occupied, motion'), isTrue);

    card.read['conditionOp'] = 'off';
    expect(conditionalCardMatches(card, false), isTrue);
    expect(conditionalCardMatches(card, true), isFalse);
    expect(conditionalCardMatches(card, 'occupied', onValue: 'occupied, motion'), isFalse);

    card.read['conditionOp'] = 'equals';
    card.read['conditionValue'] = 'armed_away';
    expect(conditionalCardMatches(card, 'ARMED_AWAY'), isTrue);
    expect(conditionalCardMatches(card, 'armed_home'), isFalse);
    expect(conditionalCardMatches(card, null), isFalse);
  });

  test('only tiles with a live runtime state can drive conditional cards', () {
    expect(tileHasRuntimeState(TileConfig(type: TileType.toggle, read: {'entity': 'light.kitchen'})), isTrue);
    expect(tileHasRuntimeState(TileConfig(type: TileType.camera, read: {'url': 'rtsp://camera'})), isFalse);
    expect(tileHasRuntimeState(TileConfig(type: TileType.value, read: {'kind': 'energyflow'})), isFalse);
    expect(tileHasRuntimeState(TileConfig(type: TileType.value, read: {})), isFalse);
  });

  testWidgets('conditional card hides and shows its selected child as state changes', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await st.load();
    final room = st.config.dashboards.first;
    room.tiles.addAll([
      TileConfig(id: 'motion', type: TileType.toggle, title: 'Liiketunnistin', onValue: 'occupied', read: {'entityId': 'binary_sensor.motion'}),
      TileConfig(id: 'conditional', type: TileType.value, title: 'Only when moving', read: {
        'card': 'conditional',
        'children': ['notice'],
        'conditionTile': 'motion',
        'conditionOp': 'on',
      }),
      TileConfig(id: 'notice', type: TileType.value, title: 'Motion detected', read: {'card': 'heading'}),
    ]);
    final source = TileRuntime.valueSignal('motion');
    source.value = 'clear';

    await tester.pumpWidget(
      AppScope(
        state: st,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: SizedBox(
            width: 400,
            height: 240,
            child: TileWidget(tile: room.tiles.first, dashboard: room),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Motion detected'), findsNothing);

    source.value = 'occupied';
    await tester.pumpAndSettle();
    expect(find.text('Motion detected'), findsOneWidget);

    source.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Motion detected'), findsNothing);
  });
}
