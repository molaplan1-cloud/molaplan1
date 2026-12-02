// R765 (t363u): the sync state is visible in Settings, with a "Synkronoi nyt" button and plain errors.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/account_state.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/stores.dart';
import 'package:molaplan/ui/app_scope.dart';
import 'package:molaplan/ui/sync_status.dart';

import 'support/fake_supabase.dart';

Future<AppState> device(FakeSupabase sb) async {
  final st = AppState(configStore: MemoryConfigStore(), secretStore: MemorySecretStore(), accountApi: sb.api(), kdfIterations: 1000);
  await st.load();
  return st;
}

Widget host(AppState st) => AppScope(
  state: st,
  child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SyncStatusCard()))),
);

void main() {
  const email = 'enn@example.com', pw = 'Hyva-Salasana1';

  testWidgets('signed out: says that nothing syncs and what to do', (tester) async {
    final st = await device(FakeSupabase());
    await tester.pumpWidget(host(st));
    expect(find.byKey(const ValueKey('sync-card-out')), findsOneWidget);
    expect(find.textContaining('Ei synkronointia'), findsOneWidget);
    st.dispose();
  });

  testWidgets('signed out after having been signed in: says the sign-in is gone', (tester) async {
    final st = await device(FakeSupabase());
    st.config.accountSignedBefore = true;
    await tester.pumpWidget(host(st));
    expect(find.textContaining('Kirjautumisesi on poistunut'), findsOneWidget);
    st.dispose();
  });

  testWidgets('signed in: times, counts, LAN note; Synkronoi nyt works; an error is shown in words', (tester) async {
    final sb = FakeSupabase(autoconfirm: true);
    final st = await device(sb);
    await st.upsertConnection(ConnectionConfig(id: 'l', name: 'Valo', type: 'http', settings: {'baseUrl': 'http://192.168.1.9'}));
    await st.upsertTile(st.config.dashboards.first, TileConfig(type: TileType.value, title: 'Lämpö', connectionId: 'l'));
    await st.account.signUp(email, pw);
    await st.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await st.account.syncNow();
    await tester.pumpWidget(host(st));
    expect(find.byKey(const ValueKey('sync-card')), findsOneWidget);
    expect(find.text('Synkronointi toimii'), findsOneWidget);
    expect(find.textContaining('1 korttia'), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-lan-note')), findsOneWidget);
    expect(find.textContaining(email), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sync-now')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Synkronointi toimii'), findsOneWidget);
    // Offline: the reason is shown, no crash.
    sb.offline = true;
    await tester.tap(find.byKey(const ValueKey('sync-now')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('sync-error')), findsOneWidget);
    expect(tester.takeException(), isNull);
    st.dispose();
  });
}
