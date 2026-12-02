// R767–R769 (t364u): two devices on one account – a place added on one reaches the other, also when
// the other device wrote to the account in between (an edit made before the account's newest write
// is not thrown away, whatever the device clocks say), and a restart keeps the sign-in.
import 'package:flutter_test/flutter_test.dart';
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

  Set<String> get places => {for (final p in st.config.places) p.name};
}

Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 15));

void main() {
  const email = 'enn@example.com', pw = 'Hyva-Salasana1';

  Future<(FakeSupabase, Dev, Dev)> twoDevices() async {
    final sb = FakeSupabase(autoconfirm: true);
    final a = await Dev(sb).start();
    await a.st.account.signUp(email, pw);
    await a.st.account.resolveFirstSync(FirstSyncChoice.uploadLocal);
    await a.st.account.syncNow();
    final b = await Dev(sb).start();
    await b.st.account.signIn(email, pw);
    return (sb, a, b);
  }

  test('a place added on A reaches B and one added on B reaches A', () async {
    final (_, a, b) = await twoDevices();
    await a.st.addPlace('Mökki');
    await a.st.account.syncNow();
    await b.st.account.syncNow();
    expect(b.places, contains('Mökki'));
    await b.st.addPlace('Varasto');
    await b.st.account.syncNow();
    await a.st.account.syncNow();
    expect(a.places, containsAll(['Mökki', 'Varasto']));
    expect(a.places, b.places);
  });

  test('an edit made before the account\'s newest write is merged, not thrown away (phone paused before it synced)', () async {
    final (sb, a, b) = await twoDevices();
    await a.st.addPlace('Mökki'); // A: edit, not synced yet (app paused / offline)
    await tick();
    await b.st.addPlace('Varasto'); // B writes to the account later
    await b.st.account.syncNow();
    await a.st.account.syncNow(); // A comes back: its edit is older than the account's write
    expect(a.places, containsAll(['Mökki', 'Varasto']));
    final stored = {for (final p in (sb.rows.values.single['config'] as Map)['places'] as List) (p as Map)['name']};
    expect(stored, containsAll(['Mökki', 'Varasto']));
    await b.st.account.syncNow();
    expect(b.places, containsAll(['Mökki', 'Varasto']));
  });

  test('the same with a device clock that is far behind', () async {
    final (_, a, b) = await twoDevices();
    await a.st.addPlace('Mökki');
    a.st.account.localChangedAt = 1; // clock of this device runs far behind the account's
    await tick();
    await b.st.addPlace('Varasto');
    await b.st.account.syncNow();
    await a.st.account.syncNow();
    expect(a.places, containsAll(['Mökki', 'Varasto']));
  });

  test('restart: the sign-in and the places stay, and sync continues', () async {
    final (_, a, b) = await twoDevices();
    await a.st.addPlace('Mökki');
    await a.st.account.syncNow();
    final a2 = await Dev(a.sb, cfg: a.cfg, sec: a.sec).start();
    expect(a2.st.account.signedIn, isTrue);
    expect(a2.places, contains('Mökki'));
    await b.st.addPlace('Varasto');
    await b.st.account.syncNow();
    await a2.st.account.syncNow();
    expect(a2.places, containsAll(['Mökki', 'Varasto']));
  });

  test('a device that lost its sign-in (browser data cleared) knows it was signed in', () async {
    final (_, a, _) = await twoDevices();
    expect(a.st.config.accountSignedBefore, isTrue);
    final lost = await Dev(a.sb, cfg: a.cfg).start(); // secret store gone, config stays
    expect(lost.st.account.signedIn, isFalse);
    expect(lost.st.config.accountSignedBefore, isTrue);
    // A deliberate sign-out is not "lost".
    await a.st.account.signOut();
    expect(a.st.config.accountSignedBefore, isFalse);
  });
}
