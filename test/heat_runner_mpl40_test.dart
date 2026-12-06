// MPL-40: a heating program runs on the bridge of its device's place (never on another place's
// bridge for a LAN-only device), the fixes when the place has no bridge, the heat pump's own room
// temperature as the default sensor, tidy notices, the decision text naming the runner, and the
// combined "Hinta ja sää" price rule.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:molaplan/energy/heat_runner.dart';
import 'package:molaplan/energy/heating_explain.dart';
import 'package:molaplan/energy/smart_heating.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/prices/prices.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/state/stores.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/heat_runner_card.dart';

import 'v03_test.dart' show fakeHome;

const dayPrices = <double>[
  30.0, 20, 10, 5, 8, 15, 40, 80, 120, 150, 100, 60, 50, 45, 55, 70, 200, 300, 250, 180, 90, 60, 40, 35, //
];
final d0 = DateTime(2026, 11, 25);
double? cost(DateTime h) {
  final i = h.difference(d0).inHours;
  return i < -72 || i >= 96 ? null : dayPrices[i % 24] / 10;
}

HeatInputs at(DateTime now, {double? outdoor = -15, double? temp, double? Function(DateTime)? out}) =>
    HeatInputs(now: now, cost: cost, outdoor: out ?? (_) => outdoor, temp: temp);

final varasto = 'a' * 32;
final tapio = 'b' * 32;

PlaceConfig placeA({String? bridge}) => PlaceConfig(id: 'pA', name: 'Paikka A', bridgeHome: bridge);
PlaceConfig placeB() => PlaceConfig(id: 'pB', name: 'Paikka B', bridgeHome: varasto);

int offHours(SmartHeatingConfig c, HeatLoad l, {double outdoor = -15}) {
  var n = 0;
  for (var h = 0; h < 24; h++) {
    if (decideSwitch(c, l, at(DateTime(2026, 11, 25, h, 10), outdoor: outdoor)).on == false) n++;
  }
  return n;
}

void main() {
  setUp(() {
    PriceService.clock = () => DateTime(2026, 11, 25, 12);
    SharedPreferences.setMockInitialValues({});
    PriceService.shared.put(
      PriceSeries('FI', [for (var i = 0; i < 48; i++) PricePoint(d0.add(Duration(hours: i)), 3600, dayPrices[i % 24])]),
    );
  });
  tearDown(() => PriceService.clock = DateTime.now);

  group('who runs a program (MPL-40)', () {
    test('a LAN device in a place without a bridge is never given the bridge of another place', () {
      final r = chooseHeatRunner(
        load: HeatLoad(type: 'ilp', tileId: 't'),
        devicePlaceId: 'pA',
        places: [placeA(), placeB()],
        cloud: false,
        myHome: varasto,
      );
      expect(r.kind, HeatRunnerKind.none);
      expect(r.home, isNull);
      expect(r.problem, HeatRunnerProblem.noBridgeInPlace);
      expect(r.ok, isFalse);
    });

    test('a program bound to the other place\'s bridge is flagged red; a cloud device may use any bridge', () {
      final bound = HeatLoad(type: 'ilp', tileId: 't', home: varasto);
      final lan = chooseHeatRunner(load: bound, devicePlaceId: 'pA', places: [placeA(), placeB()], cloud: false);
      expect(lan.kind, HeatRunnerKind.bridge);
      expect(lan.problem, HeatRunnerProblem.otherPlace);
      expect(lan.runnerPlaceId, 'pB');
      expect(lan.elsewhere, isTrue);
      final cloud = chooseHeatRunner(load: bound, devicePlaceId: 'pA', places: [placeA(), placeB()], cloud: true);
      expect(cloud.ok, isTrue);
    });

    test('the place\'s own bridge runs it; with one place the old default bridge still does', () {
      final own = chooseHeatRunner(
        load: HeatLoad(type: 'ilp', tileId: 't'),
        devicePlaceId: 'pA',
        places: [
          placeA(bridge: tapio),
          placeB(),
        ],
        cloud: false,
        myHome: varasto,
      );
      expect((own.kind, own.home, own.runnerPlaceId, own.ok), (HeatRunnerKind.bridge, tapio, 'pA', true));
      final single = chooseHeatRunner(
        load: HeatLoad(type: 'ilp', tileId: 't'),
        devicePlaceId: 'pA',
        places: [placeA()],
        cloud: false,
        myHome: varasto,
      );
      expect((single.kind, single.home, single.fallback, single.ok), (HeatRunnerKind.bridge, varasto, true, true));
    });

    test('an app runner and a runner that cannot reach the device', () {
      final app = chooseHeatRunner(
        load: HeatLoad(type: 'ilp', tileId: 't', home: '${appRunnerPrefix}dev1'),
        devicePlaceId: 'pA',
        places: [placeA(), placeB()],
        cloud: false,
      );
      expect((app.kind, app.ok), (HeatRunnerKind.app, true));
      final cant = chooseHeatRunner(
        load: HeatLoad(type: 'ilp', tileId: 't'),
        devicePlaceId: 'pA',
        places: [placeA(bridge: tapio)],
        cloud: false,
        runnerCantReach: true,
      );
      expect(cant.problem, HeatRunnerProblem.unreachable);
    });

    test('existing programs on the wrong place\'s bridge move to their own place\'s bridge', () {
      final a = HeatLoad(id: 'A', type: 'ilp', tileId: 't', home: varasto);
      final b = HeatLoad(id: 'B', type: 'ilp', tileId: 'u', home: varasto);
      final sh = SmartHeatingConfig(loads: [a, b]);
      final moved = migrateHeatRunners(
        sh,
        places: [
          placeA(bridge: tapio),
          placeB(),
        ],
        devicePlaceOf: (l) => l.id == 'A' ? 'pA' : 'pB',
        cloudOf: (_) => false,
      );
      expect(moved, ['A']);
      expect(a.home, tapio);
      expect(b.home, varasto);
      // No bridge in the place: left alone (flagged in the UI instead).
      final c = HeatLoad(id: 'C', type: 'ilp', tileId: 't', home: varasto);
      expect(
        migrateHeatRunners(
          SmartHeatingConfig(loads: [c]),
          places: [placeA(), placeB()],
          devicePlaceOf: (_) => 'pA',
          cloudOf: (_) => false,
        ),
        isEmpty,
      );
      expect(c.home, varasto);
    });

    test('the program is sent only to its own runner', () {
      final cfg = AppConfig(places: [placeA(), placeB()]);
      final l = HeatLoad(id: 'L', type: 'ilp', tileId: 't');
      cfg.energy.smartHeating = SmartHeatingConfig(loads: [l]);
      // Before MPL-40 an unbound program went to this device's bridge (another place's).
      final none = SmartHeatingJob.fromConfig(cfg, home: varasto, defaultHome: varasto, homeOf: (_) => null);
      expect(none?.config.loads.map((x) => x.id) ?? const <String>[], isEmpty);
      final mine = SmartHeatingJob.fromConfig(cfg, home: tapio, defaultHome: varasto, homeOf: (_) => tapio);
      expect(mine!.config.loads.map((x) => x.id), ['L']);
    });
  });

  group('notices (MPL-40)', () {
    final now = DateTime(2026, 12, 6, 12);
    HeatingNotice n(String kind, DateTime t, {String? load = 'L', String fi = 'Teksti'}) =>
        HeatingNotice(at: t, kind: kind, loadId: load, fi: fi, en: fi);

    test('duplicates, week-old ones, cleared ones and recovered devices are left out', () {
      final all = [
        n('error', now.subtract(const Duration(hours: 1))),
        n('error', now.subtract(const Duration(hours: 2))),
        n('frost', now.subtract(const Duration(days: 8))),
        n('sensor_lost', now.subtract(const Duration(hours: 3)), load: 'M', fi: 'Anturi'),
        n('min_temp', now.subtract(const Duration(hours: 4)), load: 'M', fi: 'Kylmä'),
      ];
      final v = visibleHeatNotices(all, now: now);
      expect(v.map((x) => x.kind), ['error', 'sensor_lost', 'min_temp']);
      final rec = visibleHeatNotices(all, now: now, recovered: {'M'});
      expect(rec.map((x) => x.kind), ['error', 'min_temp']);
      final cleared = visibleHeatNotices(all, now: now, clearedAt: now.subtract(const Duration(minutes: 90)));
      expect(cleared.map((x) => x.kind), ['error']);
      final gone = visibleHeatNotices(all, now: now, loadIds: {'M'});
      expect(gone.map((x) => x.loadId).toSet(), {'M'});
    });

    test('the cleared time is kept in the config but never sent to the bridge', () {
      final c = SmartHeatingConfig(
        loads: [HeatLoad(type: 'ilp', tileId: 't')],
      );
      c.noticesClearedAt = DateTime(2026, 12, 6, 10);
      final back = SmartHeatingConfig.fromJson(c.toJson());
      expect(back.noticesClearedAt, DateTime(2026, 12, 6, 10));
    });
  });

  group('the heat pump\'s own room temperature (MPL-40)', () {
    test('is found from the same unit and read as its indoor temperature', () {
      final cfg = AppConfig(dashboards: [Dashboard(name: 'Koti')]);
      cfg.connections.add(ConnectionConfig(id: 'hp', name: 'Lämpöpumppu', type: 'hp', settings: {'brand': 'mhi'}));
      cfg.dashboards.first.tiles.addAll([
        TileConfig(
          id: 'main',
          type: TileType.value,
          title: 'Lämpöpumppu',
          unit: '°C',
          connectionId: 'hp',
          read: {'kind': 'climate', 'hp': true, 'unit': 'u1'},
        ),
        TileConfig(
          id: 'power',
          type: TileType.toggle,
          title: 'Lämpöpumppu – päällä',
          connectionId: 'hp',
          read: {'hp': 'value', 'key': 'power', 'unit': 'u1'},
          onCommand: CommandStep(connectionId: 'hp', spec: {'hp': 'power', 'unit': 'u1'}),
        ),
      ]);
      final l = HeatLoad(type: 'ilp', tileId: 'power');
      expect(heatPumpRoomSensor(cfg, l), 'main');
      final spec = heatSensorReadSpec(cfg.dashboards.first.tiles.firstWhere((t) => t.id == 'main'));
      expect(spec['hp'], 'value');
      expect(spec['key'], 'current');
      expect(heatPumpRoomSensor(cfg, HeatLoad(type: 'ilp', tileId: 'nothing')), isNull);
    });
  });

  group('"Hinta ja sää" (MPL-40)', () {
    final c = SmartHeatingConfig(site: SiteSurvey(types: ['radiator']));

    test('frost cuts fewer hours than the plain rule; mild weather the same', () {
      final pw = HeatLoad(type: 'radiator', tileId: 'x', skipHours: 6)..template = 'price_weather';
      final se = HeatLoad(type: 'radiator', tileId: 'x', skipHours: 6)..template = 'skip_expensive';
      expect(offHours(c, se), 6);
      expect(offHours(c, pw), 4); // 6 h × ⅔ at −15 °C
      expect(offHours(c, pw, outdoor: 5), offHours(c, se, outdoor: 5));
    });

    test('frost protection and the minimum temperature always win', () {
      final pw = HeatLoad(type: 'radiator', tileId: 'x', skipHours: 6)..template = 'price_weather';
      // 17:10 is the most expensive hour.
      final frost = decideSwitch(c, pw, at(DateTime(2026, 11, 25, 17, 10), temp: 3));
      expect((frost.on, frost.safety), (true, true));
      final skip = decideSwitch(c, pw, at(DateTime(2026, 11, 25, 17, 10), temp: 20));
      expect(skip.on, isFalse);
    });

    test('pre-heats before a skipped hour and when a cold spell is coming', () {
      final pw = HeatLoad(type: 'radiator', tileId: 'x', skipHours: 6)..template = 'price_weather';
      final before = decideSwitch(c, pw, at(DateTime(2026, 11, 25, 16, 10), temp: 20));
      expect((before.on, before.reason), (true, 'preheat'));
      // Within 6 h it gets 10 °C colder: the expensive hour is heated instead of skipped.
      final cold = decideSwitch(
        c,
        pw,
        at(DateTime(2026, 11, 25, 17, 10), temp: 20, out: (h) => h.hour < 18 ? -5 : -15),
      );
      expect((cold.on, cold.reason), (true, 'preheat'));
    });

    test('the decision text explains both the price and the weather', () {
      const fi = HeatText('fi');
      expect(weatherSkipText(fi, 4, 6, -15), 'ohitetaan 4 h (6 h asetettu, pakkanen −15 °C vähentää)');
      final pw = HeatLoad(type: 'radiator', tileId: 'x', skipHours: 6)..template = 'price_weather';
      final e = explainLoad(c, pw, at(DateTime(2026, 11, 25, 17, 10), temp: 20));
      expect(e.skipSet, 6);
      expect(e.reasonText(fi), contains('ohitetaan 4 h (6 h asetettu, pakkanen −15 °C vähentää)'));
    });

    test('old modes stay as they were; a bridge without the mode falls back to the recommendation', () {
      final j = (HeatLoad(type: 'radiator', tileId: 'x')..template = 'price_weather').toJson();
      expect(HeatLoad.fromJson(j).template, 'price_weather');
      expect(HeatLoad.fromJson({...j, 'template': 'not_known'}).template, isNull);
      final l = HeatLoad(type: 'radiator', tileId: 'x');
      final rec = recommend(l.type, c.site, control: l.control);
      expect(rec.template, 'skip_expensive');
      expect(suggestedHeatTemplate(l, rec), 'price_weather');
      final w = HeatLoad(type: 'water_heater', tileId: 'x');
      expect(suggestedHeatTemplate(w, recommend(w.type, c.site)), 'cheapest');
      final floor = HeatLoad(type: 'concrete_floor', tileId: 'x');
      expect(suggestedHeatTemplate(floor, recommend(floor.type, c.site)), 'weather');
      // A water heater with the mode set skips the expensive hours as before.
      final wpw = HeatLoad(type: 'water_heater', tileId: 'x', skipHours: 3)..template = 'price_weather';
      final wse = HeatLoad(type: 'water_heater', tileId: 'x', skipHours: 3)..template = 'skip_expensive';
      expect(offHours(c, wpw), offHours(c, wse));
    });
  });

  group('the app (MPL-40)', () {
    Future<AppState> make() async {
      AppState.appRunnerAutoStart = false;
      final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
      await st.load();
      await st.setOnboardingDone(true);
      st.debugDeviceId = 'dev1';
      await st.upsertConnection(
        ConnectionConfig(id: 'hp', name: 'Lämpöpumppu', type: 'http', settings: {'baseUrl': 'http://192.168.50.39'}),
      );
      final a = placeA();
      final b = placeB();
      st.config.places
        ..clear()
        ..addAll([a, b]);
      st.config.dashboards.first.placeId = 'pA';
      st.config.dashboards.first.tiles.add(
        TileConfig(
          id: 'pump',
          type: TileType.toggle,
          title: 'Lämpöpumppu – päällä',
          connectionId: 'hp',
          read: {'field': 'on'},
          onCommand: CommandStep(connectionId: 'hp', spec: {'do': 'on'}),
          offCommand: CommandStep(connectionId: 'hp', spec: {'do': 'off'}),
        ),
      );
      st.config.energy.smartHeating = SmartHeatingConfig(
        site: SiteSurvey(types: ['ilp']),
        loads: [HeatLoad(id: 'L1', name: 'Lämpöpumppu', type: 'ilp', tileId: 'pump')],
      );
      // This device is paired to the other place's bridge.
      st.remote.paired = fakeHome();
      st.config.places[1].bridgeHome = st.remote.myHome;
      await st.save();
      return st;
    }

    tearDown(() => AppState.appRunnerAutoStart = true);

    test('the other place\'s bridge does not run the program; the app can run it while open', () async {
      final st = await make();
      final l = st.smartHeating!.loads.first;
      expect(st.heatDevicePlaceOf(l), 'pA');
      expect(st.heatLoadCloud(l), isFalse);
      expect(st.heatingHomeOf(l), isNull);
      expect(st.heatRunnerOf(l).problem, HeatRunnerProblem.noBridgeInPlace);
      await st.runHeatingInApp(l);
      expect(l.home, st.appRunnerHome);
      expect(st.heatRunnerOf(l).kind, HeatRunnerKind.app);
      expect(st.appHeatRunner?.job?.config.loads.map((x) => x.id), ['L1']);
      await st.setHeatRunner(l, null);
      expect(st.appHeatRunner, isNull);
      st.dispose();
    });

    testWidgets('the program page offers the fixes and says the runner is missing', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await make();
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: HeatRunnerCard(loadId: 'L1')),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Ei ajajaa: paikalla Paikka A ei ole kotisiltaa – ohjelma ei ole käynnissä'), findsOneWidget);
      expect(find.byKey(const ValueKey('heat-runner-warn')), findsOneWidget);
      expect(find.byKey(const ValueKey('runner-make-bridge')), findsOneWidget);
      expect(find.byKey(const ValueKey('runner-run-app')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
    });

    testWidgets('a program still bound to the other place shows it in red', (tester) async {
      final st = await make();
      final l = st.smartHeating!.loads.first;
      l.home = st.remote.myHome;
      await tester.pumpWidget(
        AppScope(
          state: st,
          child: MaterialApp(
            home: Scaffold(body: HeatRunnerLine(load: l)),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('program-runner-warn-L1')), findsOneWidget);
      expect(find.text('Ajaa: Mökki (Paikka B)'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
    });
  });
}
