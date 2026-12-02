// t358u: dashboard builder – looks, templates that fill themselves, new cards, copy/export/import.
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/dashboard/dash_cards.dart';
import 'package:molaplan/dashboard/dash_io.dart';
import 'package:molaplan/energy/weather.dart' show HomeLocation;
import 'package:molaplan/ui/tile_grid.dart';
import 'package:molaplan/dashboard/dash_preview.dart';
import 'package:molaplan/dashboard/dash_style.dart';
import 'package:molaplan/dashboard/dash_templates.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/storage.dart';
import 'package:molaplan/ui/dash_pages.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/measure_view.dart';

TileConfig _v(String id, String title, String unit, {String icon = 'auto'}) => TileConfig(
  id: id,
  type: TileType.value,
  title: title,
  unit: unit,
  icon: icon,
  connectionId: 'c1',
  read: {'field': id},
);

TileConfig _t(String id, String title, {String icon = 'auto'}) => TileConfig(
  id: id,
  type: TileType.toggle,
  title: title,
  icon: icon,
  connectionId: 'c1',
  read: {'field': id},
);

Future<AppState> _state({bool devices = true}) async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await st.load();
  await st.setOnboardingDone(true);
  if (devices) {
    st.config.connections.add(ConnectionConfig(id: 'c1', name: 'Laite', type: 'http', settings: {'baseUrl': 'http://127.0.0.1:9'}));
    st.config.dashboards.first.tiles.addAll([
      _v('t1', 'Olohuone', '°C'),
      _v('t2', 'Kosteus', '%'),
      _v('t3', 'Ilma', 'ppm'),
      _v('p1', 'Teho', 'W'),
      _t('l1', 'Valo', icon: 'lightbulb'),
      _t('l2', 'Keittiö', icon: 'lightbulb'),
      _t('s1', 'Pistorasia'),
      TileConfig(id: 'cam', type: TileType.camera, title: 'Kamera', connectionId: 'c1'),
    ]);
  }
  return st;
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fi');
    await initializeDateFormatting('en');
  });
  group('look (DashStyle)', () {
    test('an empty map is the app look and round-trips; bad values fall back', () {
      expect(DashStyle().isDefault, isTrue);
      expect(DashStyle.fromJson(null).isDefault, isTrue);
      final s = DashStyle(palette: 'forest', card: 'glass', radius: 30, fontScale: 1.2, cols: 6, gap: 12, align: 'center', maxWidth: 900);
      final back = DashStyle.fromJson(s.toJson());
      expect(back.toJson(), s.toJson());
      expect(back.hasPlacement, isTrue);
      final bad = DashStyle.fromJson({'palette': 'nope', 'card': 'x', 'radius': 999, 'font': 0, 'cols': 99, 'align': 'x'});
      expect(bad.palette, isNull);
      expect(bad.card, 'flat');
      expect(bad.radius, 36);
      expect(bad.fontScale, 0.7);
      expect(bad.cols, 14);
      expect(bad.align, 'start');
    });

    test('Dashboard keeps its look in JSON; old data without a look still loads', () {
      final d = Dashboard(name: 'X', style: DashStyle(palette: 'night', card: 'glass').toJson());
      final j = d.toJson();
      expect(j['style'], isNotEmpty);
      expect(Dashboard.fromJson(j).style['palette'], 'night');
      expect(Dashboard(name: 'Y').toJson().containsKey('style'), isFalse);
      expect(Dashboard.fromJson({'name': 'Z', 'tiles': []}).style, isEmpty);
    });

    test('palette + card style change the card colours and radius of the theme', () {
      final base = ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF3F7CE0));
      final glass = dashTheme(base, DashStyle(palette: 'night', card: 'glass', radius: 8));
      expect(glass.colorScheme.brightness, Brightness.dark);
      expect(glass.cardTheme.color!.a, lessThan(0.3));
      final shape = glass.cardTheme.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(8));
      final light = dashTheme(base, DashStyle(palette: 'light'));
      expect(light.colorScheme.brightness, Brightness.light);
      expect(light.cardTheme.color, const Color(0xFFFFFFFF));
    });

    test('placement: forced columns, gap and widest content – tiny cells fall back to automatic', () {
      final auto = dashMetrics(1000, 'normal', DashStyle());
      expect(auto.cols, tileGridFor(1000, 'normal').cols);
      final six = dashMetrics(1000, 'normal', DashStyle(cols: 6, gap: 12));
      expect(six.cols, 6);
      expect(six.gap, 12);
      final narrow = dashMetrics(1000, 'normal', DashStyle(maxWidth: 600));
      expect(narrow.rowWidth, lessThanOrEqualTo(600.5));
      final phone = dashMetrics(380, 'normal', DashStyle(cols: 12));
      expect(phone.cols, lessThan(12), reason: 'twelve columns on a phone would make tiny cards');
    });
  });

  group('templates fill from the user\'s own devices', () {
    test('capabilities are recognised from the card, never from a brand', () {
      expect(dashCapOf(_v('a', 'x', '°C')), 'temp');
      expect(dashCapOf(_v('a', 'Kosteus', '%')), 'humidity');
      expect(dashCapOf(_v('a', 'Akku', '%')), 'battery');
      expect(dashCapOf(_v('a', 'x', 'ppm')), 'air');
      expect(dashCapOf(_v('a', 'x', 'kW')), 'power');
      expect(dashCapOf(_v('a', 'x', 'kWh')), 'energy');
      expect(dashCapOf(_t('a', 'x', icon: 'lightbulb')), 'light');
      expect(dashCapOf(_t('a', 'x')), 'switch');
      expect(dashCapOf(TileConfig(type: TileType.camera)), 'camera');
      expect(dashCapOf(TileConfig(type: TileType.value, read: {'card': 'heading'})), isNull);
      expect(dashCapOf(TileConfig(type: TileType.value, read: {'kind': 'weather'})), 'weather');
    });

    test('there are at least 8 templates with unique ids and every slot has a known kind', () {
      expect(dashTemplates.length, greaterThanOrEqualTo(8));
      expect({for (final t in dashTemplates) t.id}.length, dashTemplates.length);
      for (final id in ['home', 'energy', 'wallpanel', 'cameras', 'climate', 'minimal', 'night', 'light']) {
        expect(dashTemplateById(id), isNotNull, reason: id);
      }
      for (final t in dashTemplates) {
        for (final s in t.slots) {
          expect(s.isContent || s.isGroup || dashCaps.contains(s.kind), isTrue, reason: '${t.id}: ${s.kind}');
        }
        expect(DashStyle.fromJson(t.style).toJson(), isNotNull);
      }
    });

    test('a filled template copies the devices (new ids), sizes them and reports what is missing', () async {
      final st = await _state();
      final t = dashTemplateById('home')!;
      final fill = fillTemplate(t, dashPoolFor(st), 'fi');
      final originals = st.config.dashboards.first.tiles.map((x) => x.id).toSet();
      expect(fill.found, greaterThan(4));
      // Copies, never the originals.
      for (final c in fill.tiles.where((x) => x.read['card'] == null)) {
        expect(originals.contains(c.id), isFalse);
      }
      expect(fill.tiles.any((x) => x.read['card'] == 'bigclock'), isTrue);
      final row = fill.tiles.firstWhere((x) => x.read['card'] == 'status_row');
      final kids = layoutGroupChildren(row);
      expect(kids, isNotEmpty);
      for (final id in kids) {
        expect(fill.tiles.any((x) => x.id == id), isTrue, reason: 'children exist in the room');
      }
      final quick = fill.tiles.firstWhere((x) => x.read['card'] == 'quick_buttons');
      expect(layoutGroupChildren(quick).length, 3, reason: 'two lights and one switch');
      // This user has no thermostat / price / weather: listed, and no empty cards left behind.
      expect(fill.missing, containsAll(['climate', 'price']));
      expect(fill.tiles.where((x) => x.read['kind'] == 'weather'), isEmpty);
    });

    test('a user with no devices still gets a tidy template (clock + headings), all slots listed as missing', () async {
      final st = await _state(devices: false);
      final fill = fillTemplate(dashTemplateById('energy')!, dashPoolFor(st), 'fi');
      expect(fill.found, 0);
      expect(fill.tiles.single.read['card'], 'heading');
      expect(fill.missing, isNotEmpty);
      final home = fillTemplate(dashTemplateById('wallpanel')!, dashPoolFor(st), 'fi');
      expect(home.tiles.single.read['card'], 'bigclock');
    });

    test('with a home location a weather card is made without any device', () async {
      final st = await _state(devices: false);
      st.config.energy.home = HomeLocation(lat: 60.17, lon: 24.94, name: 'Koti');
      final fill = fillTemplate(dashTemplateById('home')!, dashPoolFor(st), 'fi');
      expect(fill.tiles.where((x) => x.read['kind'] == 'weather').length, 1);
    });

    test('ring / big-number displays are only set on numeric value cards', () async {
      final st = await _state();
      final fill = fillTemplate(dashTemplateById('climate')!, dashPoolFor(st), 'fi');
      final ring = fill.tiles.where((x) => x.display == 'ring').toList();
      expect(ring, isNotEmpty);
      expect(ring.every((x) => x.type == TileType.value && x.unit.isNotEmpty), isTrue);
      expect(TileConfig.fromJson(ring.first.toJson()).display, 'ring');
    });

    test('applying a template adds a NEW room next to the old ones and asks the home page to open it', () async {
      final st = await _state();
      final before = [for (final d in st.config.dashboards) d.tiles.length];
      final target = st.config.dashboards.first;
      final d = await applyDashTemplate(st, dashTemplateById('night')!, DashStyle.fromJson(dashTemplateById('night')!.style), target: target);
      expect(st.config.dashboards.length, before.length + 1);
      expect([for (final x in st.config.dashboards.take(before.length)) x.tiles.length], before, reason: 'old rooms untouched');
      expect(d.style['palette'], 'violet');
      expect(d.tiles, isNotEmpty);
      expect(dashOpenRequest.value, d.id);
      dashOpenRequest.value = null;
      // The same name twice gets a number.
      final d2 = await applyDashTemplate(st, dashTemplateById('night')!, DashStyle(), target: target);
      expect(d2.name, '${d.name} 2');
    });
  });

  group('copy, export, import', () {
    test('cloneTiles gives fresh ids and keeps group children and conditions pointing at the copies', () {
      final a = _t('a', 'A');
      final g = TileConfig(id: 'g', type: TileType.value, read: {'card': 'quick_buttons', 'children': ['a']});
      final c = cloneTiles([a, g]);
      expect(c[0].id, isNot('a'));
      expect(layoutGroupChildren(c[1]), [c[0].id]);
    });

    test('export never contains secrets; import of a whole room becomes a new room, a look replaces the look', () async {
      final st = await _state();
      final d = st.config.dashboards.first;
      d.style = DashStyle(palette: 'ocean').toJson();
      final text = exportDashboardJson(d, withCards: true);
      expect(text, contains('molaplan-dashboard'));
      expect(text, isNot(contains('secrets')));
      final r = await importDashboardJson(st, text, d);
      expect(r.ok, isTrue);
      expect(r.created!.tiles.length, d.tiles.length);
      expect(r.created!.style['palette'], 'ocean');
      expect(r.created!.tiles.first.id, isNot(d.tiles.first.id));
      final other = st.config.dashboards.last;
      final r2 = await importDashboardJson(st, exportDashboardJson(d), other);
      expect(r2.ok && r2.created == null, isTrue);
      expect(other.style['palette'], 'ocean');
      expect((await importDashboardJson(st, 'not json', d)).ok, isFalse);
      final copy = await duplicateDashboard(st, d, '(kopio)');
      expect(copy.name, '${d.name} (kopio)');
      expect(copy.tiles.length, d.tiles.length);
    });

    test('start room is device-local (not in the synced config)', () async {
      final st = await _state();
      await st.setStartView(st.config.dashboards.first.id);
      expect(st.config.startView, isNotNull);
      expect(st.syncConfig().containsKey('startView'), isFalse);
    });
  });

  group('screens', () {
    void size(WidgetTester tester, Size s) {
      tester.view.physicalSize = s;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> reveal(WidgetTester tester, String key) async {
      final f = find.byKey(ValueKey(key));
      await tester.dragUntilVisible(f, find.byType(ListView).last, const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 100));
    }

    Future<void> pumpPage(WidgetTester tester, AppState st, Widget page) async {
      await tester.pumpWidget(AppScope(state: st, child: MaterialApp(home: page)));
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('gallery lists all templates with a live preview; one tap on Käytä creates the room', (tester) async {
      size(tester, const Size(1200, 4000));
      final st = await _state();
      await pumpPage(tester, st, DashGalleryPage(target: st.config.dashboards.first));
      for (final t in dashTemplates) {
        expect(find.byKey(ValueKey('dash-template-${t.id}')), findsOneWidget, reason: t.id);
      }
      expect(find.byType(DashPreview), findsNWidgets(dashTemplates.length));
      final n = st.config.dashboards.length;
      await tester.tap(find.byKey(const ValueKey('dash-use-minimal')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(st.config.dashboards.length, n + 1);
      expect(st.config.dashboards.last.style['card'], 'outline');
      dashOpenRequest.value = null;
      st.dispose();
    });

    for (final s in [const Size(390, 844), const Size(1280, 800)]) {
      testWidgets('template page previews at ${s.width.toInt()} px and the look changes live', (tester) async {
        size(tester, s);
        final st = await _state();
        await pumpPage(tester, st, DashTemplatePage(template: dashTemplateById('home')!, target: st.config.dashboards.first));
        expect(find.byType(DashPreview), findsOneWidget);
        await reveal(tester, 'dash-card-glass');
        await tester.tap(find.byKey(const ValueKey('dash-card-glass')));
        await tester.pump(const Duration(milliseconds: 200));
        final preview = tester.widget<DashPreview>(find.byType(DashPreview));
        expect(preview.style.card, 'glass');
        await reveal(tester, 'dash-palette-forest');
        await tester.tap(find.byKey(const ValueKey('dash-palette-forest')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.widget<DashPreview>(find.byType(DashPreview)).style.palette, 'forest');
        await reveal(tester, 'dash-template-use');
        await tester.tap(find.byKey(const ValueKey('dash-template-use')));
        await tester.pump(const Duration(milliseconds: 300));
        final d = st.config.dashboards.last;
        expect(d.style['palette'], 'forest');
        expect(d.style['card'], 'glass');
        dashOpenRequest.value = null;
        st.dispose();
      });
    }

    testWidgets('look page saves the choice on the room; Edistyneet is folded by default', (tester) async {
      size(tester, const Size(1280, 800));
      final st = await _state();
      final d = st.config.dashboards.first;
      await pumpPage(tester, st, DashStylePage(dashboard: d));
      await reveal(tester, 'dash-advanced');
      expect(find.text('Edistyneet'), findsOneWidget);
      expect(find.byKey(const ValueKey('dash-cols')), findsNothing, reason: 'advanced settings are folded');
      await tester.drag(find.byType(ListView).last, const Offset(0, 5000));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('dash-palette-ocean')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(d.style['palette'], 'ocean');
      await reveal(tester, 'dash-advanced');
      await tester.tap(find.text('Edistyneet'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dash-cols')), findsOneWidget);
      st.dispose();
    });

    testWidgets('the control view applies the room\'s look and placement; a default room is untouched', (tester) async {
      size(tester, const Size(1280, 800));
      final st = await _state();
      final d = st.config.dashboards.first;
      await tester.pumpWidget(MolaplanApp(state: st));
      await tester.pumpAndSettle();
      final plain = tester.widget<Card>(find.byType(Card).first).color;
      d.style = DashStyle(palette: 'light', card: 'accent', radius: 4, cols: 5, maxWidth: 800).toJson();
      await st.setDashboardStyle(d, d.style);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('control-view')), findsOneWidget);
      expect(tester.widget<Card>(find.byType(Card).first).color, isNot(plain));
      st.dispose();
    });
  });

  group('new cards', () {
    testWidgets('big clock shows greeting, time and date and scales to its card', (tester) async {
      for (final s in [const Size(200, 120), const Size(600, 300)]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox.fromSize(
                size: s,
                child: BigClockCard(greeting: true, lang: 'fi', now: DateTime(2026, 12, 2, 19, 42)),
              ),
            ),
          ),
        );
        expect(find.text('19.42'), findsOneWidget);
        expect(find.text('Hyvää iltaa'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(dashGreeting('en', DateTime(2026, 1, 1, 8)), 'Good morning');
    });

    testWidgets('ring and big-number displays draw a value', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(width: 200, height: 200, child: RingGauge(value: 60, min: 0, max: 100, color: Colors.teal, label: '60', unit: '%')),
        ),
      );
      expect(find.text('60'), findsOneWidget);
    });
  });
  group('account look and phone UI (t360u)', () {
    test('lookFor: a room look wins, then the account look, then this device look when it does not follow', () async {
      final st = await _state();
      final d = st.config.dashboards.first;
      expect(st.lookFor(d).isDefault, isTrue);
      await st.setDefaultLook(DashStyle(palette: 'forest', card: 'glass').toJson());
      expect(st.config.accountStyle['palette'], 'forest');
      expect(st.lookFor(d).palette, 'forest');
      d.style = DashStyle(palette: 'light').toJson();
      expect(st.lookFor(d).palette, 'light', reason: 'a room with its own look keeps it');
      d.style = {};
      await st.setFollowAccountStyle(false);
      expect(st.lookFor(d).isDefault, isTrue, reason: 'the device does not follow the account');
      await st.setDefaultLook(DashStyle(palette: 'sunset').toJson());
      expect(st.config.deviceStyle['palette'], 'sunset');
      expect(st.config.accountStyle['palette'], 'forest', reason: 'the account look is untouched');
      await st.setFollowAccountStyle(true);
      expect(st.lookFor(d).palette, 'forest');
    });

    test('the account look is synced; the device override is not; a reset reaches other devices', () async {
      final st = await _state();
      await st.setDefaultLook(DashStyle(palette: 'ocean').toJson());
      await st.setFollowAccountStyle(false);
      st.config.deviceStyle = DashStyle(palette: 'oled').toJson();
      final sync = st.syncConfig();
      expect(sync['accountStyle'], isA<Map>());
      expect((sync['accountStyle'] as Map)['palette'], 'ocean');
      expect(sync.containsKey('followAccountStyle'), isFalse);
      expect(sync.containsKey('deviceStyle'), isFalse);
      // Another device applies it.
      final other = await _state(devices: false);
      await other.applySynced(Map<String, dynamic>.from(sync), null);
      expect(other.config.accountStyle['palette'], 'ocean');
      expect(other.config.followAccountStyle, isTrue);
      expect(other.lookFor(other.config.dashboards.first).palette, 'ocean');
      // A reset keeps the key (so it syncs) and means "the app's look".
      await st.setFollowAccountStyle(true);
      await st.setDefaultLook({});
      final cleared = st.syncConfig();
      expect(cleared.containsKey('accountStyle'), isTrue);
      await other.applySynced(Map<String, dynamic>.from(cleared), null);
      expect(other.lookFor(other.config.dashboards.first).isDefault, isTrue);
      // An older app that does not send the key leaves it alone.
      await other.setDefaultLook(DashStyle(palette: 'violet').toJson());
      final old = Map<String, dynamic>.from(other.syncConfig())..remove('accountStyle');
      await other.applySynced(old, null);
      expect(other.config.accountStyle['palette'], 'violet');
    });

    test('phone grid: full-row weather / clock cards are at most 1,5 units tall, pictures and charts are not', () {
      final g = tileGridFor(360, 'normal');
      expect(g.cols, 2);
      TileConfig c(String kind, {int h2 = 4, int w2 = 4}) => TileConfig(id: kind, type: TileType.value, title: kind, read: {'kind': kind}, w2: w2, h2: h2);
      expect(g.heightUnitsOf(c('weather')), 1.5);
      expect(g.heightUnitsOf(TileConfig(id: 'k', type: TileType.value, title: 'k', read: {'card': 'bigclock'}, w2: 4, h2: 4)), 1.5);
      expect(g.heightUnitsOf(TileConfig(id: 'c', type: TileType.camera, title: 'c', w2: 4, h2: 4)), 2);
      expect(g.heightUnitsOf(c('weather', h2: 2)), 1);
      expect(tileGridFor(1280, 'normal').heightUnitsOf(c('weather')), 2, reason: 'tablets and desktops are unchanged');
    });

    testWidgets('account look page: edits save to the account; Edistyneet has the "follow" switch', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await _state();
      await tester.pumpWidget(AppScope(state: st, child: MaterialApp(home: DashStylePage(dashboard: st.config.dashboards.first, account: true))));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.widget<DashPreview>(find.byType(DashPreview)).device, DashDevice.phone, reason: 'phone-size preview on a phone');
      await tester.dragUntilVisible(find.byKey(const ValueKey('dash-palette-ocean')), find.byType(ListView).last, const Offset(0, -80));
      await tester.tap(find.byKey(const ValueKey('dash-palette-ocean')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(st.config.accountStyle['palette'], 'ocean');
      expect(find.byKey(const ValueKey('dash-follow-account')), findsNothing, reason: 'folded under Edistyneet');
      await tester.dragUntilVisible(find.byKey(const ValueKey('dash-advanced')), find.byType(ListView).last, const Offset(0, -120));
      await tester.tap(find.text('Edistyneet'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('dash-follow-account')));
      await tester.pumpAndSettle();
      expect(st.config.followAccountStyle, isFalse);
      expect(st.config.accountStyle['palette'], 'ocean', reason: 'the account look is not touched by this device');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('phone: bottom bar and one-button card actions (size, order); no overflow at 360 and 420', (tester) async {
      for (final w in [360.0, 420.0]) {
        tester.view.physicalSize = Size(w, 800);
        tester.view.devicePixelRatio = 1;
        final st = await _state();
        final t = dashTemplateById('home')!;
        final d = await applyDashTemplate(st, t, DashStyle.fromJson(t.style), target: st.config.dashboards.first);
        dashOpenRequest.value = null;
        await st.setStartView(d.id);
        await tester.pumpWidget(MolaplanApp(state: st));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.byKey(const ValueKey('phone-bar')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('phone-bar-edit')));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        final first = st.config.dashboards.firstWhere((x) => x.id == d.id).tiles.first;
        await tester.tap(find.byKey(ValueKey('tile-actions-${first.id}')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 900));
        await tester.tap(find.byKey(const ValueKey('tile-act-size-L')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 900));
        final after = st.config.dashboards.firstWhere((x) => x.id == d.id).tiles.firstWhere((x) => x.id == first.id);
        expect((after.w2, after.h2), (4, 4));
        final second = st.config.dashboards.firstWhere((x) => x.id == d.id).tiles[1].id;
        await tester.tap(find.byKey(ValueKey('tile-actions-${first.id}')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 900));
        await tester.tap(find.byKey(const ValueKey('tile-act-down')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 900));
        expect(st.config.dashboards.firstWhere((x) => x.id == d.id).tiles[1].id, first.id);
        expect(st.config.dashboards.firstWhere((x) => x.id == d.id).tiles[0].id, second);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      }
    });

    testWidgets('wide screens have no phone bar', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final st = await _state();
      await tester.pumpWidget(MolaplanApp(state: st));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('phone-bar')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

}
