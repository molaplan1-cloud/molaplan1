import 'package:material_ui/material_ui.dart';

import '../state/account_state.dart';
import '../state/app_state.dart';
import 'account_page.dart';
import 'app_scope.dart';

/// R765 (t363u): the account sync state where the user looks for it (Settings): signed in or not,
/// when this device last synced, which device wrote the account's setup last, what this device
/// holds, any error in plain words, and a "Synkronoi nyt" button.
class SyncStatusCard extends StatefulWidget {
  const SyncStatusCard({super.key});
  @override
  State<SyncStatusCard> createState() => _SyncStatusCardState();
}

String syncTimeText(BuildContext context, DateTime? t) {
  if (t == null) return tx(context, 'ei vielä', 'not yet');
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  final today = t.year == now.year && t.month == now.month && t.day == now.day;
  return today
      ? tx(context, 'tänään $hm', 'today $hm')
      : '${t.day}.${t.month}. $hm';
}

class _SyncStatusCardState extends State<SyncStatusCard> {
  bool _busy = false;
  Object? _error;

  Future<void> _run(AppState st) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.account.syncNow();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final acc = st.account;
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    if (!acc.signedIn) {
      return Card(
        key: const ValueKey('sync-card-out'),
        child: ListTile(
          leading: Icon(Icons.cloud_off_outlined, color: cs.error),
          title: Text(
            tx(
              context,
              'Ei synkronointia: et ole kirjautunut',
              'Not syncing: you are not signed in',
            ),
          ),
          subtitle: Text(
            st.config.accountSignedBefore
                ? tx(
                    context,
                    'Kirjautumisesi on poistunut tältä laitteelta (selaimen tai kotivalikon sovelluksen tiedot tyhjentyivät tai istunto vanheni). Kirjaudu uudelleen samalle tilille, niin tiedot palaavat.',
                    'Your sign-in is gone from this device (the browser or home-screen app data was cleared, or the session expired). Sign in again to the same account to get your data back.',
                  )
                : tx(
                    context,
                    'Kirjaudu samalle tilille jokaisella laitteella (myös kotivalikon sovellukseen erikseen), niin paikat, huoneet, laitteet ja ruudut ovat samat kaikkialla.',
                    'Sign in to the same account on every device (the home-screen app separately too) to get the same places, rooms, devices and cards everywhere.',
                  ),
          ),
        ),
      );
    }
    final summary = st.syncSummary();
    final err =
        _error ??
        (acc.status == SyncStatus.error || acc.status == SyncStatus.offline
            ? acc.lastError
            : null);
    final (icon, label) = switch (acc.status) {
      SyncStatus.syncing => (
        Icons.sync,
        tx(context, 'Synkronoidaan…', 'Syncing…'),
      ),
      SyncStatus.ok => (
        Icons.cloud_done_outlined,
        tx(context, 'Synkronointi toimii', 'Sync is working'),
      ),
      SyncStatus.offline => (
        Icons.cloud_off_outlined,
        tx(context, 'Ei nettiä', 'Offline'),
      ),
      SyncStatus.error => (
        Icons.error_outline,
        tx(context, 'Synkronointi epäonnistui', 'Sync failed'),
      ),
      SyncStatus.off => (
        Icons.cloud_outlined,
        tx(context, 'Ei synkronoitu vielä', 'Not synced yet'),
      ),
    };
    final bad = err != null && acc.status != SyncStatus.syncing;
    return Card(
      key: const ValueKey('sync-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: bad ? cs.error : cs.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(label, style: text.titleSmall)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${tx(context, 'Tili', 'Account')}: ${acc.email ?? ''}\n'
              '${tx(context, 'Tämä laite synkattu viimeksi', 'This device last synced')}: ${syncTimeText(context, acc.lastSync)}\n'
              '${tx(context, 'Tilin tiedot tallensi viimeksi', 'The account was last saved by')}: '
              '${acc.lastWriter ?? '–'}${acc.lastWriterAt == null ? '' : ', ${syncTimeText(context, acc.lastWriterAt)}'}',
              key: const ValueKey('sync-times'),
              style: text.bodySmall,
            ),
            const SizedBox(height: 6),
            Text(
              tx(
                context,
                'Tällä laitteella: ${summary.places} paikkaa · ${summary.rooms} huonetta · ${summary.cards} korttia · ${summary.devices} laitetta',
                'On this device: ${summary.places} places · ${summary.rooms} rooms · ${summary.cards} cards · ${summary.devices} devices',
              ),
              key: const ValueKey('sync-counts'),
              style: text.bodyMedium,
            ),
            if (summary.localNetworkDevices > 0) ...[
              const SizedBox(height: 6),
              Text(
                tx(
                  context,
                  '${summary.localNetworkDevices} laitetta käyttää kotiverkon osoitetta (esim. 192.168.x.x). Laitteen määritys synkataan, mutta osoite toimii vain kotiverkossa – muualla tarvitaan kotisilta. Salasanat synkataan salattuina.',
                  '${summary.localNetworkDevices} devices use a home-network address (e.g. 192.168.x.x). The device setup syncs, but the address only works on the home network – elsewhere you need a home bridge. Passwords sync encrypted.',
                ),
                key: const ValueKey('sync-lan-note'),
                style: text.bodySmall,
              ),
            ],
            if (acc.pendingFirstSync != null) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                key: const ValueKey('sync-first'),
                onPressed: () => askFirstSync(context),
                child: Text(
                  tx(
                    context,
                    'Valitse, miten tämän laitteen asetukset yhdistetään',
                    'Choose how to combine this device\'s setup',
                  ),
                ),
              ),
            ],
            if (acc.needsUnlock) ...[
              const SizedBox(height: 6),
              Text(
                tx(
                  context,
                  'Laitteiden salasanat ovat lukittuina tällä laitteella: avaa ne Tili-sivulla.',
                  'Device passwords are locked on this device: open them on the Account page.',
                ),
                style: text.bodySmall?.copyWith(color: cs.error),
              ),
            ],
            if (bad) ...[
              const SizedBox(height: 6),
              Text(
                accountErrorText(context, err),
                key: const ValueKey('sync-error'),
                style: text.bodySmall?.copyWith(color: cs.error),
              ),
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const ValueKey('sync-now'),
              onPressed: _busy || acc.status == SyncStatus.syncing
                  ? null
                  : () => _run(st),
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync),
              label: Text(tx(context, 'Synkronoi nyt', 'Sync now')),
            ),
          ],
        ),
      ),
    );
  }
}

/// R765 (t363u): a failing sync is not silent: a strip above the cards with the reason and a retry
/// (offline is normal and stays quiet; the Settings card still shows it).
class SyncErrorBanner extends StatelessWidget {
  const SyncErrorBanner({super.key});
  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final acc = st.account;
    if (!acc.signedIn ||
        acc.status != SyncStatus.error ||
        acc.lastError == null) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('sync-error-banner'),
      color: cs.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(Icons.sync_problem, color: cs.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${tx(context, 'Tilin synkronointi ei toimi', 'Account sync is not working')}: ${accountErrorText(context, acc.lastError!)}',
                style: TextStyle(color: cs.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: () => acc.syncNow(quiet: true),
              child: Text(tx(context, 'Yritä uudelleen', 'Try again')),
            ),
          ],
        ),
      ),
    );
  }
}
