// R771–R773 (t368u): a home bridge is not a place – the app says which bridges exist, how many, which
// place each is assigned to; devices are added to a place with that place's bridge (and cloud services
// that need no bridge) in view.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/stores.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/remote_pages.dart';
import 'package:molaplan/ui/template_gallery.dart';

const home = 'test-home-bridge';

Future<AppState> state({bool assigned = true}) async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
  await st.load();
  await st.setOnboardingDone(true);
  final p = st.config.places.first;
  p.name = 'Varasto';
  if (assigned) p.bridgeHome = home;
  st.account.vaultBridges[home] = {'home': home, 'name': 'Vrasto', 'model': 'ESP32'};
  await st.save();
  return st;
}

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  test('helpers: places of a bridge, and the bridge a room is searched through', () async {
    final st = await state();
    expect(st.placesOfBridge(home).single.name, 'Varasto');
    expect(st.bridgeForRoom(st.config.dashboards.first), home);
    final other = await st.addPlace('Mökki');
    final room = await st.addDashboard('Sauna', placeId: other.id);
    expect(st.bridgeForRoom(room), isNull, reason: 'a place without a bridge does not borrow another place\'s bridge');
    expect(st.placesOfBridge('nope'), isEmpty);
  });

  testWidgets('sidebar summary: places and bridges are separate lists with the assignment', (tester) async {
    _size(tester, const Size(1280, 900));
    final st = await state();
    await st.addPlace('Mökki');
    await tester.pumpWidget(MolaplanApp(state: st));
    await tester.pumpAndSettle();
    final places = tester.widget<Text>(find.byKey(const ValueKey('summary-places'))).data!;
    expect(places, contains('Varasto:'));
    expect(places, contains('kotisilta Vrasto'));
    expect(places, contains('Mökki:'));
    expect(places, contains('ei kotisiltaa'));
    expect(places, isNot(contains('Kotisillan kautta')));
    final bridges = tester.widget<Text>(find.byKey(const ValueKey('summary-bridges'))).data!;
    expect(bridges, 'Vrasto → Varasto');
    expect(find.textContaining('KOTISILLAT: 1'), findsOneWidget);
  });

  testWidgets('an unassigned bridge says so', (tester) async {
    _size(tester, const Size(1280, 900));
    final st = await state(assigned: false);
    await tester.pumpWidget(MolaplanApp(state: st));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('summary-bridges'))).data, 'Vrasto → ei paikkaa');
  });

  testWidgets('Remote access: the bridge card lists bridges with their place and can assign and rename', (tester) async {
    _size(tester, const Size(900, 1200));
    final st = await state(assigned: false);
    final mokki = await st.addPlace('Mökki');
    await tester.pumpWidget(
      AppScope(state: st, child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: OwnBridgesCard())))),
    );
    await tester.pump();
    expect(find.text('Kotisillat: 1'), findsOneWidget);
    expect(find.textContaining('Ei paikkaa'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('own-bridge-menu-$home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('own-bridge-assign-$home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('own-bridge-assign-place-${mokki.id}')));
    await tester.pumpAndSettle();
    expect(mokki.bridgeHome, home);
    expect(find.textContaining('Paikka: Mökki'), findsOneWidget);
    // Rename the bridge: the place keeps its name.
    await tester.tap(find.byKey(const ValueKey('own-bridge-menu-$home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('own-bridge-rename-$home')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Varaston silta');
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(st.ownBridges.single.name, 'Varaston silta');
    expect(mokki.name, 'Mökki');
  });

  testWidgets('place menu → add devices opens the add page for that place with its bridge and the cloud shortcut', (tester) async {
    _size(tester, const Size(1280, 900));
    final st = await state();
    final place = st.config.places.first;
    await tester.pumpWidget(MolaplanApp(state: st));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('nav-place-menu-${place.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('add-devices-place-${place.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(TemplateGalleryPage), findsOneWidget);
    expect(find.byKey(const ValueKey('add-target')), findsOneWidget);
    expect(find.textContaining('Lisätään: Varasto'), findsOneWidget);
    expect(find.textContaining('Kotisilta: Vrasto'), findsOneWidget);
    expect(find.byKey(const ValueKey('brand-shelly_cloud')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brand-cloud-chip')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('brand-shelly_cloud')), findsOneWidget);
    expect(find.byKey(const ValueKey('brand-hue')), findsNothing, reason: 'the cloud shortcut hides local-only brands');
  });
}
