// R780 (t371): what the user deletes stays deleted – across a restart, an app update and a second
// device that has not synced yet, and discovery / "copy the home's views" never brings it back by itself.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/account/merge3.dart';
import 'package:molaplan/account/tombstones.dart';
import 'package:molaplan/models/models.dart';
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
    st = AppState(configStore: cfg, secretStore: sec, accountApi: sb.api(), kdfIterations: 1000);
    await st.load();
    return this;
  }

  Set<String> get connections => {for (final c in st.config.connections) c.name};
  Set<String> get tiles => {
    for (final d in st.config.dashboards) for (final t in d.tiles) t.title,
  };
  Set<String> get rooms => {for (final d in st.config.dashboards) d.name};
  Set<String> get places => {for (final p in st.config.places) p.name};
  Future<void> sync() => st.account.syncNow();
}

Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 15));

void main() {
  const email = 'enn@example.com', pw = 'Hyva-Salasana1';

  /// A builds two lamps (connection + tile each), one camera room and a place, uploads, B signs in.
  Future<(FakeSupabase, Dev, Dev)> twoDevices() async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await Dev(sb).start();
    final shed = await a.st.addPlace('Varasto');
    final room = await a.st.addDashboard('Pannuhuone', placeId: shed.id);
    for (final n in ['Lamppu 1', 'Lamppu 2']) {
      final c = ConnectionConfig(id: 'c-$n', name: n, type: 'http', settings: {'baseUrl': 'http://192.168.1.20'});
      await a.st.upsertConnection(c);
      await a.st.upsertTile(room, TileConfig(id: 't-$n', type: TileType.toggle, title: n, connectionId: c.id));
    }
    await a.st.account.signUp(email, pw);
    await a.st.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await a.sync();
    final b = await Dev(sb).start();
    await b.st.account.signIn(email, pw);
    expect(b.tiles, containsAll(['Lamppu 1', 'Lamppu 2']));
    return (sb, a, b);
  }

  Dashboard roomOf(Dev d) => d.st.config.dashboards.firstWhere((x) => x.name == 'Pannuhuone');
  Future<void> deleteLamp(Dev d, String n) async {
    await d.st.deleteTile(roomOf(d), 't-$n');
    await d.st.deleteConnection('c-$n');
  }

  group('delete on A, stale B syncs', () {
    test('B has not changed anything: the lamp is gone on B too (and stays gone)', () async {
      final (_, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1');
      await a.sync();
      await b.sync();
      expect(b.tiles, {'Lamppu 2'});
      expect(b.connections, {'Lamppu 2'});
      await b.sync();
      await a.sync();
      expect(a.tiles, {'Lamppu 2'});
      expect(a.connections, {'Lamppu 2'});
    });

    test('B changed the same lamp meanwhile (renamed, new IP …): the delete still wins', () async {
      final (sb, a, b) = await twoDevices();
      final tile = roomOf(b).tiles.firstWhere((t) => t.id == 't-Lamppu 1');
      await b.st.upsertTile(roomOf(b), tile.copy()..title = 'Lamppu 1 (olohuone)');
      final c = b.st.connection('c-Lamppu 1')!;
      c.settings['baseUrl'] = 'http://192.168.1.99'; // the IP moved (DHCP) and the device updated it
      await b.st.upsertConnection(c);
      await deleteLamp(a, 'Lamppu 1');
      await a.sync();
      await b.sync(); // B is dirty: its edit must not undo the deletion
      expect(b.tiles, {'Lamppu 2'});
      expect(b.connections, {'Lamppu 2'});
      await a.sync();
      expect(a.tiles, {'Lamppu 2'});
      expect(a.connections, {'Lamppu 2'});
      final stored = sb.rows.values.single['config'] as Map;
      expect(jsonEncode(stored['connections']), isNot(contains('Lamppu 1')));
      expect(jsonEncode(stored['dashboards']), isNot(contains('t-Lamppu 1')));
    });

    test('B has a different JSON shape for everything (it was updated): deleted lamps do not return', () async {
      final (_, a, b) = await twoDevices();
      // An app update changes how items are serialised: every item looks "changed here" to the merge.
      b.st.config.dashboards.expand((d) => d.tiles).forEach((t) => t.read = {...t.read, 'newInVersion': 1});
      for (final c in b.st.config.connections) {
        c.settings['newInVersion'] = true;
      }
      await b.st.save();
      await deleteLamp(a, 'Lamppu 2');
      await a.sync();
      await b.sync();
      await a.sync();
      expect(b.tiles, {'Lamppu 1'});
      expect(b.connections, {'Lamppu 1'});
      expect(a.tiles, {'Lamppu 1'});
      expect(a.connections, {'Lamppu 1'});
    });

    test('a deleted room and a deleted place stay deleted as well', () async {
      final (_, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1');
      await deleteLamp(a, 'Lamppu 2');
      await a.st.deleteDashboard(roomOf(a));
      final shed = a.st.config.places.firstWhere((p) => p.name == 'Varasto');
      expect(await a.st.removeEmptyPlace(shed), isTrue);
      await b.st.addPlace('Pihapiiri'); // B is dirty too
      await a.sync();
      await b.sync();
      await a.sync();
      expect(a.places, isNot(contains('Varasto')));
      expect(b.places, isNot(contains('Varasto')));
      expect(b.rooms, isNot(contains('Pannuhuone')));
      expect(a.places, contains('Pihapiiri'));
    });

    test('B was offline for a long time and syncs with the old base: nothing comes back', () async {
      final (_, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1');
      await a.sync();
      await tick();
      await a.st.addPlace('Muu');
      await a.sync();
      await b.st.addPlace('Toinen'); // dirty
      await b.sync();
      await a.sync();
      expect(a.tiles, {'Lamppu 2'});
      expect(b.tiles, {'Lamppu 2'});
      expect(a.places, containsAll(['Muu', 'Toinen']));
    });

    test('the user may add the same device again: it is back and stays', () async {
      final (_, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1');
      await a.sync();
      await b.sync();
      // A adds it again by hand (same id, e.g. from a template or the undo button).
      final c = ConnectionConfig(id: 'c-Lamppu 1', name: 'Lamppu 1', type: 'http', settings: {'baseUrl': 'http://192.168.1.20'});
      await a.st.upsertConnection(c);
      await a.st.upsertTile(roomOf(a), TileConfig(id: 't-Lamppu 1', type: TileType.toggle, title: 'Lamppu 1', connectionId: c.id));
      await a.sync();
      await b.sync();
      await a.sync();
      expect(a.tiles, {'Lamppu 1', 'Lamppu 2'});
      expect(b.tiles, {'Lamppu 1', 'Lamppu 2'});
      expect(b.connections, {'Lamppu 1', 'Lamppu 2'});
    });

    test('undo of a delete (the "Kumoa" button) removes the deletion mark', () async {
      final (_, a, b) = await twoDevices();
      final room = roomOf(a);
      final tile = room.tiles.firstWhere((t) => t.id == 't-Lamppu 1');
      final i = room.tiles.indexOf(tile);
      await a.st.deleteTile(room, tile.id);
      expect(a.st.config.deleted, contains('t:t-Lamppu 1'));
      await a.st.restoreTile(room, tile, i);
      expect(a.st.config.deleted, isNot(contains('t:t-Lamppu 1')));
      await a.sync();
      await b.sync();
      expect(b.tiles, containsAll(['Lamppu 1', 'Lamppu 2']));
    });

    test('a device with no base yet (first sync after an update) adopts the account but keeps its own deletion', () async {
      final (_, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1'); // not synced yet
      a.sec.data.remove(AccountState.baseKey); // …and the merge base is missing
      await tick();
      await b.st.addPlace('Toinen');
      await b.sync();
      await a.sync();
      await b.sync();
      expect(a.tiles, {'Lamppu 2'});
      expect(b.tiles, {'Lamppu 2'});
      expect(a.places, contains('Toinen'));
    });
  });

  group('restart / app update', () {
    test('delete, then restart before the sync ran: still deleted locally and in the account', () async {
      final (sb, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1'); // push is only scheduled
      final a2 = await Dev(sb, cfg: a.cfg, sec: a.sec).start(); // app closed / updated and started again
      expect(a2.tiles, {'Lamppu 2'});
      expect(a2.connections, {'Lamppu 2'});
      await a2.sync();
      await b.sync();
      expect(b.tiles, {'Lamppu 2'});
      await a2.sync();
      expect(a2.tiles, {'Lamppu 2'});
    });

    test('delete, restart, B (dirty) syncs first: still deleted', () async {
      final (_, a, b) = await twoDevices();
      await deleteLamp(a, 'Lamppu 1');
      await a.sync();
      final a2 = await Dev(a.sb, cfg: a.cfg, sec: a.sec).start();
      await b.st.addPlace('Toinen');
      await b.sync();
      await a2.sync();
      expect(a2.tiles, {'Lamppu 2'});
      expect(b.tiles, {'Lamppu 2'});
    });

    test('the deletion marks are saved with the config and survive a restart without an account', () async {
      final sb = FakeSupabase(autoconfirm: true);
      final a = await Dev(sb).start();
      await a.st.upsertConnection(ConnectionConfig(id: 'x', name: 'X', type: 'http', settings: {'baseUrl': 'http://1.2.3.4'}));
      await a.st.deleteConnection('x');
      final a2 = await Dev(sb, cfg: a.cfg, sec: a.sec).start();
      expect(a2.connections, isEmpty);
      expect(a2.st.config.deleted, contains('c:x'));
    });
  });

  group('discovery and the home\'s setup', () {
    test('"merge both" at the first sign-in does not bring back what this device deleted', () async {
      final (sb, a, _) = await twoDevices();
      // C: a fresh device that had Lamppu 2 once, deleted it, and signs in with a setup of its own.
      final c = await Dev(sb).start();
      await c.st.upsertConnection(ConnectionConfig(id: 'c-Lamppu 2', name: 'Lamppu 2', type: 'http', settings: {'baseUrl': 'http://192.168.1.20'}));
      await c.st.deleteConnection('c-Lamppu 2');
      await c.st.upsertConnection(ConnectionConfig(id: 'own', name: 'Oma', type: 'http', settings: {'baseUrl': 'http://192.168.1.30'}));
      await c.st.account.signIn(email, pw);
      expect(c.st.account.pendingFirstSync, isNotNull);
      await c.st.account.resolveFirstSync(FirstSyncChoice.merge);
      expect(c.connections, contains('Oma'));
      expect(c.connections, contains('Lamppu 1'));
      expect(c.connections, isNot(contains('Lamppu 2')));
    });

    test('adopting the home\'s setup again is the user\'s own choice: it restores deleted items', () async {
      final sb = FakeSupabase(autoconfirm: true);
      final a = await Dev(sb).start();
      final home = AppConfig(
        connections: [ConnectionConfig(id: 'h1', name: 'Kodin lamppu', type: 'http', settings: {'baseUrl': 'http://10.0.0.5'})],
        dashboards: [
          Dashboard(id: 'hd', name: 'Koti', tiles: [TileConfig(id: 'ht', type: TileType.toggle, title: 'Kodin lamppu', connectionId: 'h1')]),
        ],
      );
      await a.st.adoptHomeSetup(jsonEncode(home.toJson()));
      expect(a.connections, contains('Kodin lamppu'));
      await a.st.deleteTile(a.st.config.dashboards.firstWhere((d) => d.id == 'hd'), 'ht');
      await a.st.deleteConnection('h1');
      expect(a.tiles, isNot(contains('Kodin lamppu')));
      // Nothing re-adds it by itself: a save / restart / sync leaves it deleted.
      await a.st.save();
      final a2 = await Dev(sb, cfg: a.cfg, sec: a.sec).start();
      expect(a2.connections, isNot(contains('Kodin lamppu')));
      // The user copies the home's views again on purpose.
      await a2.st.adoptHomeSetup(jsonEncode(home.toJson()));
      expect(a2.connections, contains('Kodin lamppu'));
      expect(a2.tiles, contains('Kodin lamppu'));
      expect(a2.st.config.deleted, isNot(contains('c:h1')));
    });

    test('a setup that arrives from the account never re-adds a tombstoned id, whoever sends it', () {
      final cfg = {
        'connections': [
          {'id': 'k1', 'name': 'K'},
          {'id': 'k2', 'name': 'K2'},
        ],
        'dashboards': [
          {
            'id': 'd1',
            'name': 'R',
            'tiles': [
              {'id': 'tt1'},
              {'id': 'tt2'},
            ],
          },
          {'id': 'd2', 'name': 'R2', 'tiles': []},
        ],
        'places': [
          {'id': 'p1', 'name': 'P'},
        ],
        'deleted': {'c:k1': 5, 't:tt1': 5, 'd:d2': 5, 'p:p1': 5},
      };
      final r = applyTombstones(cfg);
      expect(r.removed, 4);
      expect([for (final c in r.config['connections'] as List) (c as Map)['id']], ['k2']);
      expect(((r.config['dashboards'] as List).single as Map)['id'], 'd1');
      expect([for (final t in ((r.config['dashboards'] as List).single as Map)['tiles'] as List) (t as Map)['id']], ['tt2']);
      expect(r.config['places'], isEmpty);
    });
  });

  group('tombstones themselves', () {
    test('old marks are pruned, new ones kept', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final old = now - tombstoneTtl.inMilliseconds - 1000;
      final kept = pruneTombstones({'c:a': old, 'c:b': now - 1000});
      expect(kept.keys, ['c:b']);
    });

    test('the number of marks is capped (oldest go first)', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final many = {for (var i = 0; i < tombstoneMax + 50; i++) 'c:$i': now - i};
      final kept = pruneTombstones(many);
      expect(kept.length, tombstoneMax);
      expect(kept.containsKey('c:0'), isTrue);
      expect(kept.containsKey('c:${tombstoneMax + 49}'), isFalse);
    });

    test('deleted items are not marked when they merely moved to another room', () async {
      final sb = FakeSupabase(autoconfirm: true);
      final a = await Dev(sb).start();
      final r2 = await a.st.addDashboard('Toinen');
      final t = TileConfig(id: 'mv', type: TileType.value, title: 'Siirtyvä');
      await a.st.upsertTile(a.st.config.dashboards.first, t);
      await a.st.moveTileToRoom(t, from: a.st.config.dashboards.first, to: r2);
      expect(a.st.config.deleted, isEmpty);
    });

    test('merge3 alone still keeps an edit over a delete (the tombstone is what makes the delete win)', () {
      final base = {'items': [{'id': 'x', 'v': 1}]};
      final local = {'items': [{'id': 'x', 'v': 2}]};
      final remote = {'items': <Object>[]};
      final merged = merge3(base, local, remote) as Map;
      expect(merged['items'], isNotEmpty);
    });
  });
}
