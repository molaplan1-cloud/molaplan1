// R830 (t410u/t411u): the user's Molaplan setup syncs between all clients, the last change wins, and a
// deleted card (also a Molaplan device card) never comes back from another client's older copy.
import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/owned/molaplan_product.dart';
import 'package:molaplan/state/account_state.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/stores.dart';

import 'support/fake_supabase.dart';

class Dev {
  Dev(this.sb, {MemoryConfigStore? cfg, MemorySecretStore? sec})
    : cfg = cfg ?? MemoryConfigStore(),
      sec = sec ?? MemorySecretStore();
  final FakeSupabase sb;
  final MemoryConfigStore cfg;
  final MemorySecretStore sec;
  late AppState st;
  Future<Dev> start() async {
    st = AppState(
      configStore: cfg,
      secretStore: sec,
      accountApi: sb.api(),
      kdfIterations: 1000,
    );
    await st.load();
    return this;
  }

  Set<String> get ids => {
    for (final d in st.config.dashboards)
      for (final t in d.tiles) molaplanTileDeviceId(t) ?? t.id,
  };
  Future<void> sync() => st.account.syncNow();
  Dashboard get room =>
      st.config.dashboards.firstWhere((d) => d.name == 'Autotalli');
}

TileConfig retitle(TileConfig t, String title) =>
    TileConfig.fromJson({...t.toJson(), 'title': title});

Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 15));

void main() {
  const email = 'user@example.com', pw = 'Hyva-Salasana1';

  Future<(FakeSupabase, Dev, Dev)> twoClients() async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await Dev(sb).start();
    final room = await a.st.addDashboard('Autotalli');
    await a.st.upsertTile(
      room,
      molaplanTileFor(id: 'dev-one', accountName: 'Autotalli ILP'),
    );
    await a.st.upsertTile(
      room,
      molaplanTileFor(id: 'dev-two', accountName: 'Sauna ILP'),
    );
    await a.st.account.signUp(email, pw);
    await a.st.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await a.sync();
    final b = await Dev(sb).start();
    await b.st.account.signIn(email, pw);
    expect(b.ids, containsAll(['dev-one', 'dev-two']));
    return (sb, a, b);
  }

  Future<void> deleteCard(Dev d, String deviceId) async {
    for (final room in d.st.config.dashboards) {
      for (final t in List.of(room.tiles)) {
        if (molaplanTileDeviceId(t) == deviceId)
          await d.st.deleteTile(room, t.id);
      }
    }
  }

  test('delete on A: client B with a stale cache syncs and the card stays deleted on both', () async {
    final (_, a, b) = await twoClients();
    await deleteCard(a, 'dev-one');
    await a.sync();
    await tick();
    await b.st.addPlace(
      'Mökki',
    ); // B has an unsynced edit of its own and the old copy of the card
    await b.sync();
    await a.sync();
    expect(a.ids, {'dev-two'});
    expect(b.ids, {'dev-two'});
    await b.sync();
    await a.sync();
    expect(a.ids, {'dev-two'}, reason: 'never resurrected on later rounds');
  });

  test('B edited the card while offline: the delete still wins and B restarts from its cache', () async {
    final (sb, a, b) = await twoClients();
    await deleteCard(a, 'dev-one');
    await a.sync();
    final room = b.room;
    final tile = room.tiles.firstWhere(
      (t) => molaplanTileDeviceId(t) == 'dev-one',
    );
    await b.st.upsertTile(room, retitle(tile, 'Uusi nimi'));
    final b2 = await Dev(
      sb,
      cfg: b.cfg,
      sec: b.sec,
    ).start(); // app restarted with the old cache
    await b2.sync();
    await a.sync();
    expect(b2.ids, {'dev-two'});
    expect(a.ids, {'dev-two'});
  });

  test(
    'a rename on one client reaches the other and the later change wins',
    () async {
      final (_, a, b) = await twoClients();
      final ra = a.room;
      await a.st.upsertTile(ra, retitle(ra.tiles.first, 'Nimi A'));
      await a.sync();
      await b.sync();
      expect(b.room.tiles.first.title, 'Nimi A');
      await tick();
      final rb = b.room;
      await b.st.upsertTile(rb, retitle(rb.tiles.first, 'Nimi B'));
      await b.sync();
      await a.sync();
      expect(a.room.tiles.first.title, 'Nimi B');
    },
  );
}
