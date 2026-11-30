import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/drivers/driver.dart';
import 'package:molaplan/drivers/ha_catalog.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/control_view.dart';
import 'package:molaplan/ui/ha_picker.dart';
import 'package:molaplan/ui/theme.dart';

class _QuietHaDriver extends Driver {
  _QuietHaDriver(super.config);

  @override
  Future<Object?> read(Map<String, dynamic> spec) async => null;

  @override
  Future<Object?> send(Map<String, dynamic> spec, {Object? value}) async => null;

  @override
  Future<String> test() async => 'ok';
}

void main() {
  test('domain-appropriate tiles', () {
    HaEntity e(
      String id, [
      Map<String, dynamic> attr = const {},
      String unit = '',
      String dc = '',
    ]) => HaEntity(
      entityId: id,
      name: id,
      unit: unit,
      deviceClass: dc,
      attributes: attr,
    );
    expect(haTilesFor(e('light.a'), 'c', 'fi').single.type, TileType.toggle);
    expect(
      haTilesFor(e('light.a'), 'c', 'fi').single.onCommand!.spec['service'],
      'homeassistant.turn_on',
    );
    expect(
      haTilesFor(e('cover.a'), 'c', 'fi').single.onCommand!.spec['service'],
      'cover.open_cover',
    );
    final lock = haTilesFor(e('lock.a'), 'c', 'fi').single;
    expect(lock.confirm, isTrue);
    expect(lock.onValue, 'locked');
    expect(haTilesFor(e('scene.a'), 'c', 'fi').single.type, TileType.button);
    expect(
      haTilesFor(e('climate.a'), 'c', 'fi').single.read['kind'],
      'climate',
    ); // t137u: one thermostat tile
    final temp = haTilesFor(
      e('sensor.t', {}, '°C', 'temperature'),
      'c',
      'fi',
    ).single;
    expect((temp.type, temp.unit), (TileType.value, '°C'));
    final cam = haTilesFor(
      e('camera.piha'),
      'c',
      'fi',
      cameraConnId: 'cam',
    ).single;
    expect(cam.read['path'], '/api/camera_proxy_stream/camera.piha');
    expect(cam.connectionId, 'cam');
    final humidifier = haTilesFor(
      e('humidifier.bedroom', {'min_humidity': 20, 'max_humidity': 80, 'humidity': 45}),
      'c',
      'fi',
    );
    expect(humidifier.map((tile) => tile.type), [TileType.toggle, TileType.slider]);
    expect(humidifier.last.read['attribute'], 'humidity');
    expect(humidifier.last.commands.single.spec['service'], 'humidifier.set_humidity');
    expect(
      haTilesFor(e('media_player.tv'), 'c', 'fi').map((tile) => tile.type),
      [TileType.value],
      reason: 'unknown feature masks must not invent unsupported controls',
    );
    final media = haTilesFor(
      e('media_player.tv', {'supported_features': 1 | 4 | 128 | 256}),
      'c',
      'fi',
    );
    expect(media.where((tile) => tile.type == TileType.slider), hasLength(1));
    expect(
      media.where((tile) => tile.type == TileType.button),
      hasLength(1),
      reason: 'only play/pause has a supported feature bit in this mask',
    );
    final num = haTilesFor(
      e('number.x', {'min': 5, 'max': 30, 'step': 0.5}),
      'c',
      'fi',
    ).single;
    expect(
      (num.type, num.min, num.max, num.step),
      (TileType.slider, 5.0, 30.0, 0.5),
    );
    for (final (presentation, display) in [
      ('value', 'value'),
      ('gauge', 'gauge'),
      ('trend', 'trend'),
      ('gauge_trend', 'gauge_trend'),
    ]) {
      final presented = haTilesForPicked(
        [e('number.x', {'min': 5, 'max': 30, 'step': 0.5}, 'W')],
        'c',
        'fi',
        presentationByEntity: {'number.x': presentation},
      ).single;
      expect(presented.type, TileType.value, reason: presentation);
      expect(presented.display, display, reason: presentation);
      expect(presented.commands, isEmpty, reason: presentation);
      expect((presented.min, presented.max, presented.step), (5.0, 30.0, 0.5));
    }
    final fan = haTilesForPicked(
      [e('fan.ventilation', {'percentage': 35, 'percentage_step': 5})],
      'c',
      'fi',
      presentationByEntity: {'fan.ventilation': 'slider'},
    ).single;
    expect(fan.type, TileType.slider);
    expect(fan.read['attribute'], 'percentage');
    expect(fan.commands.single.spec['service'], 'fan.set_percentage');
    final cover = haTilesForPicked(
      [e('cover.blinds', {'current_position': 65})],
      'c',
      'fi',
      presentationByEntity: {'cover.blinds': 'slider'},
    ).single;
    expect(cover.type, TileType.slider);
    expect(cover.read['attribute'], 'current_position');
    expect(cover.commands.single.spec['service'], 'cover.set_cover_position');
  });

  testWidgets(
    'picker: 600 entities, search, room/type filters, multi-select -> tiles per room; reopen marks added',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = AppState(
        configStore: MemoryConfigStore(),
        secretStore: MemorySecretStore(),
      );
      await s.load();
      await s.setOnboardingDone(true);
      final conn = ConnectionConfig(
        name: 'Home Assistant',
        type: 'homeassistant',
        settings: {'baseUrl': 'http://ha:8123'},
        secrets: {'token': 't'},
      );
      s.config.connections.add(conn);
      final areas = [
        const HaArea('olohuone', 'Olohuone'),
        const HaArea('keittio', 'Keittiö'),
      ];
      final entities = [
        HaEntity(
          entityId: 'light.olohuone',
          name: 'Olohuoneen valo',
          areaId: 'olohuone',
          areaName: 'Olohuone',
        ),
        HaEntity(
          entityId: 'switch.kahvinkeitin',
          name: 'Kahvinkeitin',
          areaId: 'keittio',
          areaName: 'Keittiö',
        ),
        HaEntity(
          entityId: 'sensor.rssi',
          name: 'RSSI',
          entityCategory: 'diagnostic',
        ),
        for (var i = 0; i < 600; i++)
          HaEntity(entityId: 'sensor.s$i', name: 'Anturi $i', state: '$i'),
      ];
      final cat = HaCatalog(entities, areas);
      Future<void> open() async {
        await tester.pumpWidget(
          AppScope(
            state: s,
            child: MaterialApp(
              theme: molaplanTheme(),
              home: Builder(
                builder: (c) => TextButton(
                  onPressed: () => Navigator.push(
                    c,
                    MaterialPageRoute(
                      builder: (_) => HaEntityPickerPage(
                        connection: conn,
                        loader: () async => cat,
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open();
      // Suggestions first, nothing pre-selected, technical items hidden.
      expect(find.text('Olohuoneen valo'), findsOneWidget);
      expect(find.text('RSSI'), findsNothing);
      expect(
        find.textContaining('1 teknistä kohdetta piilotettu'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('ha-add')))
            .onPressed,
        isNull,
      );
      // Search through 600+ quickly.
      await tester.enterText(
        find.byKey(const ValueKey('ha-search')),
        'anturi 599',
      );
      await tester.pumpAndSettle();
      expect(find.text('Anturi 599'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ha-sensor.s599')));
      await tester.enterText(find.byKey(const ValueKey('ha-search')), '');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ha-light.olohuone')));
      await tester.tap(find.byKey(const ValueKey('ha-switch.kahvinkeitin')));
      await tester.pumpAndSettle();
      // Domain filter.
      await tester.tap(find.byKey(const ValueKey('ha-domain-switch')));
      await tester.pumpAndSettle();
      expect(find.text('Olohuoneen valo'), findsNothing);
      expect(find.text('Kahvinkeitin'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ha-show-all')));
      await tester.pumpAndSettle();
      expect(find.text('Lisää 3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ha-destination')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HA-alueen mukaan'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ha-add')));
      await tester.pumpAndSettle();
      if (find.byKey(const ValueKey('ha-presentation-continue')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const ValueKey('ha-presentation-continue')));
        await tester.pumpAndSettle();
      }
      // Rooms became views: the empty default view was renamed to the first room.
      final names = s.config.dashboards.map((d) => d.name).toList();
      expect(names, containsAll(['Olohuone', 'Keittiö']));
      final all = [for (final d in s.config.dashboards) ...d.tiles];
      expect(all, hasLength(3));
      expect(
        s.config.dashboards
            .firstWhere((d) => d.name == 'Keittiö')
            .tiles
            .single
            .title,
        'Kahvinkeitin',
      );
      expect(
        all.where((t) => t.read['entityId'] == 'sensor.s599').single.type,
        TileType.value,
      );
      // Reopen: already added ones are hidden; the toggle reveals them, labelled and unchecked.
      await open();
      expect(find.byKey(const ValueKey('show-already-added')), findsOneWidget);
      expect(find.text('Olohuoneen valo'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('show-already-added')));
      await tester.pumpAndSettle();
      expect(find.text('Olohuoneen valo'), findsOneWidget);
      expect(find.textContaining('Lisätty'), findsWidgets);
      final added = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('ha-light.olohuone')),
      );
      expect(
        added.value,
        isFalse,
        reason: 'already-added must not be pre-checked',
      );
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('picker can add into an existing room and offers numeric displays for generic sensors', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await s.load();
    await s.setOnboardingDone(true);
    final place = await s.addPlace('Koti');
    final room = await s.addDashboard('Varasto', placeId: place.id);
    final conn = ConnectionConfig(
      name: 'Home Assistant',
      type: 'homeassistant',
      settings: {'baseUrl': 'http://ha:8123'},
      secrets: {'token': 't'},
    );
    s.config.connections.add(conn);
    final cat = HaCatalog([
      HaEntity(
        entityId: 'sensor.phase_a_power',
        name: 'Vaihe A teho',
        unit: 'W',
        state: '248.8',
      ),
    ], const []);
    await tester.pumpWidget(AppScope(
      state: s,
      child: MaterialApp(
        theme: molaplanTheme(),
        home: HaEntityPickerPage(connection: conn, loader: () async => cat),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('ha-destination')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Koti · Varasto').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-sensor.phase_a_power')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-add')));
    await tester.pumpAndSettle();
    // A generic HA sensor with a unit is numeric and must offer its measurement card styles.
    await tester.tap(find.byKey(const ValueKey('ha-presentation-sensor.phase_a_power')));
    await tester.pumpAndSettle();
    expect(find.text('Mittari'), findsOneWidget);
    await tester.tap(find.text('Mittari').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-presentation-continue')));
    await tester.pumpAndSettle();

    expect(s.config.dashboards, hasLength(2));
    expect(room.tiles, hasLength(1));
    expect(room.tiles.single.read['entityId'], 'sensor.phase_a_power');
    expect(room.tiles.single.display, 'gauge');
  });

  testWidgets(
    'picker opened from a Molaplan room keeps HA devices there by default',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = AppState(
        configStore: MemoryConfigStore(),
        secretStore: MemorySecretStore(),
      );
      await s.load();
      await s.setOnboardingDone(true);
      final place = await s.addPlace('Varasto');
      final room = await s.addDashboard('Piha', placeId: place.id);
      final existingDashboardCount = s.config.dashboards.length;
      final conn = ConnectionConfig(
        name: 'Home Assistant',
        type: 'homeassistant',
        settings: {'baseUrl': 'http://ha:8123'},
        secrets: {'token': 't'},
      );
      s.config.connections.add(conn);
      // The view mounts imported tiles; use a quiet fake so this UI test never opens a real HA WS.
      s.debugSetDriver(conn.id, _QuietHaDriver(conn));
      final cat = HaCatalog([
        HaEntity(
          entityId: 'switch.pihavalo',
          name: 'Pihavalo',
          areaId: 'ha-yard',
          areaName: 'HA:n piha',
        ),
      ], const [HaArea('ha-yard', 'HA:n piha')]);

      await tester.pumpWidget(
        AppScope(
          state: s,
          child: MaterialApp(
            theme: molaplanTheme(),
            home: HaEntityPickerPage(
              connection: conn,
              dashboard: room,
              loader: () async => cat,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ha-switch.pihavalo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ha-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ha-presentation-continue')));
      await tester.pumpAndSettle();

      expect(s.config.dashboards, hasLength(existingDashboardCount));
      expect(room.placeId, place.id);
      expect(room.tiles, hasLength(1));
      expect(room.tiles.single.title, 'Pihavalo');
      expect(room.tiles.single.read['entityId'], 'switch.pihavalo');

      Widget controlView(String? only) => AppScope(
        state: s,
        child: MaterialApp(
          theme: molaplanTheme(),
          home: ControlView(
            only: only,
            onAddDevice: () {},
            onEdit: (_) {},
            onSettings: () {},
          ),
        ),
      );

      await tester.pumpWidget(controlView(null));
      await tester.pumpAndSettle();
      expect(find.text('Pihavalo'), findsOneWidget);
      await tester.pumpWidget(controlView('place:${place.id}'));
      await tester.pumpAndSettle();
      expect(find.text('Pihavalo'), findsOneWidget);
    },
  );

  testWidgets('moving an HA tile out of a stack removes the stale source group', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await s.load();
    await s.setOnboardingDone(true);
    final place = await s.addPlace('Varasto');
    final source = await s.addDashboard('Varasto', placeId: place.id);
    final destination = await s.addDashboard('Piha', placeId: place.id);
    final conn = ConnectionConfig(
      name: 'Home Assistant',
      type: 'homeassistant',
      settings: {'baseUrl': 'http://ha:8123'},
      secrets: {'token': 't'},
    );
    s.config.connections.add(conn);
    final device = haTilesFor(
      HaEntity(entityId: 'switch.pihavalo', name: 'Pihavalo'),
      conn.id,
      'fi',
    ).single;
    final stack = TileConfig(
      type: TileType.value,
      title: 'Pihavalot',
      read: {'card': 'vertical_stack', 'children': [device.id]},
    );
    source.tiles.addAll([device, stack]);
    final cat = HaCatalog([HaEntity(entityId: 'switch.pihavalo', name: 'Pihavalo')], const []);

    await tester.pumpWidget(AppScope(
      state: s,
      child: MaterialApp(
        theme: molaplanTheme(),
        home: HaEntityPickerPage(connection: conn, loader: () async => cat),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('show-already-added')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-switch.pihavalo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-destination')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Varasto · Piha').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-add')));
    await tester.pumpAndSettle();
    if (find.byKey(const ValueKey('ha-presentation-continue')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('ha-presentation-continue')));
      await tester.pumpAndSettle();
    }

    expect(source.tiles, hasLength(0), reason: 'the now-empty source stack should be removed');
    expect(destination.tiles, hasLength(1));
    expect(destination.tiles.single.read['entityId'], 'switch.pihavalo');
  });

  testWidgets(
    'picker: 30 Hue lights via HA → offer the direct Hue Bridge (t140u)',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = AppState(
        configStore: MemoryConfigStore(),
        secretStore: MemorySecretStore(),
      );
      await s.load();
      await s.setOnboardingDone(true);
      final conn = ConnectionConfig(
        name: 'Home Assistant',
        type: 'homeassistant',
        settings: {'baseUrl': 'http://ha:8123'},
        secrets: {'token': 't'},
      );
      s.config.connections.add(conn);
      final cat = HaCatalog([
        for (var i = 0; i < 30; i++)
          HaEntity(
            entityId: 'light.k$i',
            name: 'Keittiö katto $i',
            platform: 'hue',
            attributes: const {'brightness': 128},
          ),
      ], const []);
      await tester.pumpWidget(
        AppScope(
          state: s,
          child: MaterialApp(
            theme: molaplanTheme(),
            home: HaEntityPickerPage(connection: conn, loader: () async => cat),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ha-hue-direct')), findsOneWidget);
      expect(find.text('30 valoa on Philips Hue -valoja'), findsOneWidget);
      // Every light is one tile – no "– kirkkaus" companions.
      final tiles = [for (final e in cat.entities) ...haTilesFor(e, 'c', 'fi')];
      expect(tiles.length, 30);
      expect(tiles.any((t) => t.title.contains('kirkkaus')), isFalse);
    },
  );
}
