// R770 (t366u): renaming a PLACE ("Koti" → "Varasto") is the obvious action in the sidebar and syncs; the
// home bridge has its own, clearly separate rename.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/main.dart';
import 'package:molaplan/state/account_state.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/stores.dart';

import 'support/fake_supabase.dart';

const home = 'test-home-bridge';

Future<AppState> device(FakeSupabase sb) async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore(), accountApi: sb.api(), kdfIterations: 1000);
  await st.load();
  return st;
}

void main() {
  const email = 'enn@example.com', pw = 'Hyva-Salasana1';

  Future<(FakeSupabase, AppState, AppState)> twoDevices({String bridgeName = 'Vrasto'}) async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await device(sb);
    a.config.places.first.bridgeHome = home;
    a.account.vaultBridges[home] = {'home': home, 'name': bridgeName};
    await a.save();
    await a.account.signUp(email, pw);
    await a.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await a.account.syncNow();
    final b = await device(sb);
    await b.account.signIn(email, pw);
    b.account.vaultBridges[home] = {'home': home, 'name': bridgeName};
    return (sb, a, b);
  }

  test('rename Vrasto → Varasto persists locally, after sync, and on the other device', () async {
    final (_, a, b) = await twoDevices();
    expect(a.ownBridges.single.name, 'Vrasto');
    await a.renameBridge(a.ownBridges.single, 'Varasto');
    expect(a.ownBridges.single.name, 'Varasto');
    await a.account.syncNow();
    expect(a.ownBridges.single.name, 'Varasto', reason: 'a sync must not bring the old name back');
    await a.account.syncNow();
    expect(a.ownBridges.single.name, 'Varasto');
    await b.account.syncNow();
    expect(b.ownBridges.single.name, 'Varasto');
    // B syncing again and a later change on B keep it.
    await b.addPlace('Mökki');
    await b.account.syncNow();
    await a.account.syncNow();
    expect(a.ownBridges.single.name, 'Varasto');
    expect(b.ownBridges.single.name, 'Varasto');
  });

  test('a rename survives an older device that still has the old name and syncs afterwards', () async {
    final (_, a, b) = await twoDevices();
    b.config.bridgeNames[home] = 'Vrasto'; // B has the old alias
    await b.save();
    await b.account.syncNow();
    await a.account.syncNow();
    await a.renameBridge(a.ownBridges.single, 'Varasto');
    await a.account.syncNow();
    await b.account.syncNow();
    await b.account.syncNow();
    await a.account.syncNow();
    expect(a.ownBridges.single.name, 'Varasto');
    expect(b.ownBridges.single.name, 'Varasto');
  });

  test('renaming the place syncs to the other device and does not touch the bridge link or name', () async {
    final (_, a, b) = await twoDevices();
    final id = a.config.places.first.id;
    await a.renamePlace(a.config.places.first, 'Varasto');
    await a.account.syncNow();
    await b.account.syncNow();
    expect(b.place(id)!.name, 'Varasto');
    expect(b.place(id)!.bridgeHome, home);
    expect(b.ownBridges.single.name, 'Vrasto', reason: 'the bridge keeps its own name');
    // B (older view) syncs again and a later edit elsewhere does not bring "Koti" back.
    await b.addPlace('Mökki');
    await b.account.syncNow();
    await a.account.syncNow();
    expect({for (final p in a.config.places) p.name}, {'Varasto', 'Mökki'});
  });

  testWidgets('sidebar: the pencil renames the place (Koti → Varasto); the bridge dialog says it is only the bridge', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await st.load();
    await st.setOnboardingDone(true);
    final place = st.config.places.first;
    place.name = 'Koti';
    place.bridgeHome = home;
    st.account.vaultBridges[home] = {'home': home, 'name': 'Vrasto'};
    await st.save();
    await tester.pumpWidget(MolaplanApp(state: st));
    await tester.pumpAndSettle();
    // The bridge dialog explains itself and renames only the bridge.
    await tester.tap(find.byKey(ValueKey('nav-place-menu-${place.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('rename-place-bridge-${place.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('vaihtaa vain kotisillan nimen'), findsOneWidget);
    await tester.tap(find.text('Peruuta'));
    await tester.pumpAndSettle();
    // The pencil renames the place.
    await tester.tap(find.byKey(ValueKey('nav-place-rename-${place.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Nimeä paikka'), findsWidgets);
    await tester.enterText(find.byType(TextField), 'Varasto');
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(st.config.places.first.name, 'Varasto');
    expect(st.config.places.first.bridgeHome, home);
    expect(find.text('Varasto'), findsWidgets);
    expect(find.textContaining('Varasto · Kotisilta: Vrasto'), findsOneWidget);
    expect(find.textContaining('Paikan nimi on nyt: Varasto'), findsOneWidget);
  });

  testWidgets('dialog: type Varasto, press OK → place summary shows Varasto', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore());
    await st.load();
    await st.setOnboardingDone(true);
    final place = st.config.places.first;
    place.bridgeHome = home;
    st.account.vaultBridges[home] = {'home': home, 'name': 'Vrasto'};
    await st.save();
    await tester.pumpWidget(MolaplanApp(state: st));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kotisilta: Vrasto'), findsWidgets);
    await tester.tap(find.byKey(ValueKey('nav-place-menu-${place.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('rename-place-bridge-${place.id}')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Vrasto'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Varasto');
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kotisilta: Varasto'), findsWidgets);
    expect(find.textContaining('Kotisilta: Vrasto'), findsNothing);
  });
}
