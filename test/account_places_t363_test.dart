// R762–R766 (t363u): places ("kohteet"), rooms, devices and cards follow the account to every device.
import 'package:flutter_test/flutter_test.dart';
import 'package:molaplan/models/models.dart';
import 'package:molaplan/state/account_state.dart';
import 'package:molaplan/state/app_state.dart';
import 'package:molaplan/state/stores.dart';

import 'support/fake_supabase.dart';

Future<AppState> device(FakeSupabase sb) async {
  final st = AppState(
    configStore: MemoryConfigStore(),
    secretStore: MemorySecretStore(),
    accountApi: sb.api(),
    kdfIterations: 1000,
  );
  await st.load();
  return st;
}

void main() {
  const email = 'enn@example.com', pw = 'Hyva-Salasana1';

  /// A: two places with rooms and cards, one LAN device.
  Future<AppState> built(FakeSupabase sb) async {
    final a = await device(sb);
    final home = a.config.places.isNotEmpty ? a.config.places.first : await a.addPlace('Koti');
    final shed = await a.addPlace('Varasto');
    a.config.dashboards.first
      ..name = 'Olohuone'
      ..placeId = home.id;
    final room = await a.addDashboard('Varasto sisällä', placeId: shed.id);
    final c = ConnectionConfig(id: 'lan1', name: 'Valo', type: 'http', settings: {'baseUrl': 'http://192.168.1.20'});
    await a.upsertConnection(c);
    await a.upsertTile(room, TileConfig(type: TileType.toggle, title: 'Sisävalo', connectionId: c.id));
    await a.upsertTile(a.config.dashboards.first, TileConfig(type: TileType.value, title: 'Lämpö'));
    await a.account.signUp(email, pw);
    await a.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await a.account.syncNow();
    return a;
  }

  test('places arrive on the second device with their rooms and cards', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    final b = await device(sb);
    await b.account.signIn(email, pw);
    expect({for (final p in b.config.places) p.name}, {'Koti', 'Varasto'});
    for (final d in b.config.dashboards.where((d) => d.tiles.isNotEmpty)) {
      expect(b.place(d.placeId), isNotNull, reason: 'room ${d.name} must belong to a known place');
    }
    final shedRoom = b.config.dashboards.firstWhere((d) => d.name == 'Varasto sisällä');
    expect(b.placeName(b.place(shedRoom.placeId)!), 'Varasto');
    expect(shedRoom.tiles.single.title, 'Sisävalo');
    expect(b.connection('lan1')!.name, 'Valo');
    a.dispose();
    b.dispose();
  });

  test('a change on the second device never removes the places from the account (no ping-pong)', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    final b = await device(sb);
    await b.account.signIn(email, pw);
    await b.upsertTile(b.config.dashboards.first, TileConfig(type: TileType.value, title: 'Kosteus'));
    await b.account.syncNow();
    expect(((sb.rows.values.single['config'] as Map)['places'] as List).length, 2);
    await a.account.syncNow();
    expect({for (final p in a.config.places) p.name}, {'Koti', 'Varasto'});
    expect([for (final d in a.config.dashboards) ...d.tiles.map((t) => t.title)], contains('Kosteus'));
    // And a place added on B reaches A.
    await b.addPlace('Mökki');
    await b.account.syncNow();
    await a.account.syncNow();
    expect({for (final p in a.config.places) p.name}, {'Koti', 'Varasto', 'Mökki'});
    a.dispose();
    b.dispose();
  });

  test('an account whose rooms point at places it never stored is repaired on the receiving device', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    // The damaged state: rooms carry placeIds, the stored places are gone.
    (sb.rows.values.single['config'] as Map).remove('places');
    final b = await device(sb);
    await b.account.signIn(email, pw);
    final rooms = b.config.dashboards.where((d) => d.tiles.isNotEmpty).toList();
    expect(rooms, isNotEmpty);
    for (final d in rooms) {
      expect(b.place(d.placeId), isNotNull);
    }
    expect(b.config.places, isNotEmpty);
    a.dispose();
    b.dispose();
  });

  test('two places with the same name and no bridge collapse into one; their rooms follow', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final b = await device(sb);
    final p1 = await b.addPlace('Koti');
    final p2 = PlaceConfig(name: 'koti');
    b.config.places.add(p2);
    final r1 = await b.addDashboard('Olohuone', placeId: p1.id);
    final r2 = await b.addDashboard('Keittiö', placeId: p2.id);
    await b.upsertTile(r1, TileConfig(type: TileType.value, title: 'A'));
    await b.upsertTile(r2, TileConfig(type: TileType.value, title: 'B'));
    b.normalizePlaces();
    expect(b.config.places.where((p) => p.name.toLowerCase() == 'koti').length, 1);
    expect(r1.placeId, r2.placeId);
    b.dispose();
  });

  test('first sign-in "combine both" brings the account\'s places too', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    final b = await device(sb);
    final own = await b.addPlace('Toimisto');
    final r = await b.addDashboard('Työhuone', placeId: own.id);
    await b.upsertTile(r, TileConfig(type: TileType.value, title: 'CO2'));
    await b.account.signIn(email, pw);
    await b.account.resolveFirstSync(FirstSyncChoice.merge);
    expect({for (final p in b.config.places) p.name}, containsAll(['Koti', 'Varasto', 'Toimisto']));
    a.dispose();
    b.dispose();
  });

  test('device preferences are not synced: card density, away-hiding; shared lists are', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    a.config.tileDensity = 'large';
    a.config.hideAwayTiles = true;
    a.config.favoriteColors = ['#112233'];
    await a.save();
    await a.account.syncNow();
    final cfg = sb.rows.values.single['config'] as Map;
    expect(cfg.containsKey('tileDensity'), isFalse);
    expect(cfg.containsKey('hideAwayTiles'), isFalse);
    final b = await device(sb);
    b.config.tileDensity = 'small';
    await b.account.signIn(email, pw);
    expect(b.config.tileDensity, 'small', reason: 'this device keeps its own density');
    expect(b.config.favoriteColors, ['#112233']);
    a.dispose();
    b.dispose();
  });

  test('sync summary: what the account holds, who wrote last, and how many devices only work on the home network', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    final s = a.syncSummary();
    expect(s.places, 2);
    expect(s.rooms, greaterThanOrEqualTo(2));
    expect(s.cards, 2);
    expect(s.devices, 1);
    expect(s.localNetworkDevices, 1, reason: '192.168.x.x only works on the home network');
    expect(a.account.lastSync, isNotNull);
    a.dispose();
  });

  test('the device that still has the places puts them back after an older app dropped them from the account', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final cs = MemoryConfigStore(), ss = MemorySecretStore();
    AppState open() => AppState(configStore: cs, secretStore: ss, accountApi: sb.api(), kdfIterations: 1000);
    final a = open();
    await a.load();
    final shed = await a.addPlace('Varasto');
    final room = await a.addDashboard('Varasto sisällä', placeId: shed.id);
    await a.upsertTile(room, TileConfig(type: TileType.value, title: 'Lämpö'));
    await a.account.signUp(email, pw);
    await a.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await a.account.syncNow();
    expect(((sb.rows.values.single['config'] as Map)['places'] as List).length, 2);
    // An older app's merge removed the places from the account (same revision, so this device is level).
    (sb.rows.values.single['config'] as Map).remove('places');
    final restarted = open();
    await restarted.load();
    restarted.account.autoSync = false;
    await restarted.account.syncNow();
    final places = ((sb.rows.values.single['config'] as Map)['places'] as List?) ?? const [];
    expect(places.map((p) => (p as Map)['name']), contains('Varasto'));
    // A fresh device only receives them.
    final b = await device(sb);
    await b.account.signIn(email, pw);
    expect(b.place(b.config.dashboards.firstWhere((d) => d.name == 'Varasto sisällä').placeId)?.name, 'Varasto');
    a.dispose();
    restarted.dispose();
    b.dispose();
  });

  test('writer and time of the last account change are known after a sync', () async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await built(sb);
    expect(a.account.lastWriter, isNotNull);
    expect(a.account.lastWriterAt, isNotNull);
    a.dispose();
  });
}
