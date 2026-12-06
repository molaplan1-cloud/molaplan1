// MPL-40: who runs a heating program – shown on the program list and the program page, with the
// one-tap fixes when the runner cannot reach the device (another place, no bridge in the place).
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../energy/heat_runner.dart';
import '../energy/smart_heating.dart';
import '../state/app_state.dart';
import 'app_scope.dart';

String _placeLabel(AppState st, String? id) {
  final p = st.place(id);
  return p == null ? '' : st.placeName(p);
}

/// `Ajaa: runner (place)`.
String heatRunnerLabel(BuildContext context, AppState st, HeatRunnerChoice r) {
  final name = st.heatRunnerName(r);
  final where = _placeLabel(st, r.runnerPlaceId);
  final dev = _placeLabel(st, r.devicePlaceId);
  switch (r.kind) {
    case HeatRunnerKind.bridge:
      final n = name.isEmpty ? tx(context, 'kotisilta', 'home bridge') : name;
      return where.isEmpty
          ? tx(context, 'Ajaa: $n', 'Runs on: $n')
          : tx(context, 'Ajaa: $n ($where)', 'Runs on: $n ($where)');
    case HeatRunnerKind.app:
      if (r.home == st.appRunnerHome) {
        return tx(context, 'Ajaa: tämä sovellus (vain kun se on auki)', 'Runs on: this app (only while it is open)');
      }
      return tx(
        context,
        'Ajaa: sovellus laitteella $name (vain kun se on auki)',
        'Runs on: the app on $name (only while it is open)',
      );
    case HeatRunnerKind.none:
      return dev.isEmpty
          ? tx(context, 'Ei ajajaa – ohjelma ei ole käynnissä', 'No runner – the program is not running')
          : tx(
              context,
              'Ei ajajaa: paikalla $dev ei ole kotisiltaa – ohjelma ei ole käynnissä',
              'No runner: $dev has no home bridge – the program is not running',
            );
  }
}

/// The red warning under the runner line (null = all good).
String? heatRunnerWarning(BuildContext context, AppState st, HeatRunnerChoice r) {
  final where = _placeLabel(st, r.runnerPlaceId);
  final dev = _placeLabel(st, r.devicePlaceId);
  switch (r.problem) {
    case HeatRunnerProblem.none:
      return null;
    case HeatRunnerProblem.otherPlace:
      return tx(
        context,
        'Ajaja on eri paikassa ($where) kuin laite ($dev), joten se ei tavoita laitetta lähiverkossa.',
        'The runner is in another place ($where) than the device ($dev), so it cannot reach the device on its local network.',
      );
    case HeatRunnerProblem.noBridgeInPlace:
      return tx(
        context,
        'Paikalla $dev ei ole kotisiltaa. Valitse alta, kuka ajaa ohjelman.',
        '$dev has no home bridge. Choose below who runs the program.',
      );
    case HeatRunnerProblem.unreachable:
      return tx(
        context,
        'Ajaja ei tavoita laitetta. Ajajan pitää olla samassa verkossa kuin laite.',
        'The runner cannot reach the device. The runner must be on the same network as the device.',
      );
  }
}

/// Whether the program card names the runner: always when there is more than one bridge or place,
/// the program is bound to one, or a bridge exists but cannot run it. A lone place without any bridge
/// gets the page's own "needs a bridge" notice instead.
bool heatShowRunnerLine(AppState st, HeatLoad l) {
  if (st.ownBridges.length >= 2 || st.config.places.length >= 2 || l.home != null) return true;
  return st.ownBridges.isNotEmpty && !st.heatRunnerOf(l, live: true).ok;
}

/// One line on the program card: runner and, when wrong, the red warning.
class HeatRunnerLine extends StatelessWidget {
  const HeatRunnerLine({super.key, required this.load, this.offline = false, this.offlineText});
  final HeatLoad load;
  final bool offline;
  final String? offlineText;

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final r = st.heatRunnerOf(load, live: true);
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final bad = !r.ok;
    final warn = heatRunnerWarning(context, st, r);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                r.kind == HeatRunnerKind.app ? Icons.phone_android : Icons.router_outlined,
                size: 14,
                color: bad || offline ? cs.error : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  offline && offlineText != null ? offlineText! : heatRunnerLabel(context, st, r),
                  key: ValueKey('program-bridge-${load.id}'),
                  style: text.bodySmall?.copyWith(color: bad || offline ? cs.error : cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
          if (warn != null)
            Text(
              warn,
              key: ValueKey('program-runner-warn-${load.id}'),
              style: text.bodySmall?.copyWith(color: cs.error),
            ),
        ],
      ),
    );
  }
}

/// The program page's "Ajaja" card: who runs the program, and the fixes.
class HeatRunnerCard extends StatefulWidget {
  const HeatRunnerCard({super.key, required this.loadId});
  final String loadId;

  @override
  State<HeatRunnerCard> createState() => _HeatRunnerCardState();
}

class _HeatRunnerCardState extends State<HeatRunnerCard> {
  bool busy = false;
  String? checkResult;
  bool? checkOk;

  Future<void> _do(Future<void> Function() f, String done) async {
    if (busy) return;
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await f();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final l = st.smartHeating?.loads.where((x) => x.id == widget.loadId).firstOrNull;
    if (l == null) return const SizedBox.shrink();
    final r = st.heatRunnerOf(l, live: true);
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final warn = heatRunnerWarning(context, st, r);
    final p = st.place(r.devicePlaceId);
    final pName = p == null ? '' : st.placeName(p);
    final here = p != null && st.currentPlace?.id == p.id;
    final clouds = <String>{
      for (final id in heatDeviceConnections(st.config, l))
        if (st.connection(id) case final c?) ?heatCloudOption(c),
    };
    final placeBridge = r.placeBridge;
    final appHere = r.kind == HeatRunnerKind.app && r.home == st.appRunnerHome;
    return Card(
      key: const ValueKey('heat-runner'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tx(context, 'Kuka ajaa ohjelman', 'Who runs the program'), style: text.titleSmall),
            const SizedBox(height: 6),
            Text(
              heatRunnerLabel(context, st, r),
              key: const ValueKey('heat-runner-line'),
              style: TextStyle(color: r.ok ? null : cs.error),
            ),
            if (warn != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  warn,
                  key: const ValueKey('heat-runner-warn'),
                  style: text.bodySmall?.copyWith(color: cs.error),
                ),
              ),
            if (r.kind == HeatRunnerKind.app)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  tx(
                    context,
                    'Ohjaus toimii vain, kun sovellus on auki tällä laitteella. Kun sovellus suljetaan, ohjaus pysähtyy. Kotisilta ajaa ohjelmaa myös sovelluksen ollessa kiinni.',
                    'Control only works while the app is open on that device. When the app is closed, control stops. A home bridge runs the program even with the app closed.',
                  ),
                  style: text.bodySmall,
                ),
              ),
            if (!r.ok || r.kind == HeatRunnerKind.app) ...[
              const SizedBox(height: 8),
              if (placeBridge != null && placeBridge != r.home)
                FilledButton.icon(
                  key: const ValueKey('runner-place-bridge'),
                  icon: const Icon(Icons.router_outlined),
                  label: Text(tx(context, 'Käytä paikan omaa kotisiltaa', "Use the place's own home bridge")),
                  onPressed: busy
                      ? null
                      : () => _do(() => st.setHeatRunner(l, null), tx(context, 'Ajaja vaihdettu', 'Runner changed')),
                )
              else if (p != null && !kIsWeb && placeBridge == null) ...[
                FilledButton.icon(
                  key: const ValueKey('runner-make-bridge'),
                  icon: const Icon(Icons.router),
                  label: Text(
                    tx(
                      context,
                      'Käytä tätä laitetta kotisiltana tälle paikalle',
                      'Use this device as the home bridge for this place',
                    ),
                  ),
                  onPressed: busy
                      ? null
                      : () => _do(
                          () => st.makeThisDeviceBridgeFor(p),
                          tx(
                            context,
                            'Tämä laite on nyt paikan $pName kotisilta',
                            'This device is now the home bridge of $pName',
                          ),
                        ),
                ),
                const SizedBox(height: 4),
                Text(
                  here
                      ? tx(
                          context,
                          'Tämä laite on nyt paikassa $pName. Pidä se päällä ja Molaplan käynnissä. Muita laitteita ei tarvitse pariuttaa uudelleen, kun ne ovat samalla Molaplan-tilillä.',
                          'This device is at $pName now. Keep it on with Molaplan running. Other devices do not need to be paired again when they use the same Molaplan account.',
                        )
                      : tx(
                          context,
                          'Paina tätä laitteella, joka on aina päällä paikassa $pName ja samassa verkossa kuin laite. Muita laitteita ei tarvitse pariuttaa uudelleen, kun ne ovat samalla Molaplan-tilillä.',
                          'Press this on a device that is always on at $pName, on the same network as the device. Other devices do not need to be paired again when they use the same Molaplan account.',
                        ),
                  key: const ValueKey('runner-make-bridge-hint'),
                  style: text.bodySmall,
                ),
              ] else if (p != null && placeBridge == null)
                Text(
                  tx(
                    context,
                    'Avaa Molaplan aina päällä olevalla laitteella paikassa $pName ja paina siellä ohjelman kohdalla "Käytä tätä laitetta kotisiltana tälle paikalle".',
                    'Open Molaplan on an always-on device at $pName and press "Use this device as the home bridge for this place" on the program there.',
                  ),
                  style: text.bodySmall,
                ),
              if (!kIsWeb && !appHere) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('runner-run-app'),
                  icon: const Icon(Icons.phone_android),
                  label: Text(tx(context, 'Aja tässä sovelluksessa', 'Run in this app')),
                  onPressed: busy
                      ? null
                      : () => _do(
                          () => st.runHeatingInApp(l),
                          tx(context, 'Ohjelma ajetaan tässä sovelluksessa', 'The program runs in this app'),
                        ),
                ),
                Text(
                  tx(
                    context,
                    'Toimii vain, kun sovellus on auki tällä laitteella ja laite on samassa verkossa kuin ohjattava laite.',
                    'Only works while the app is open on this device and the device is on the same network as the controlled device.',
                  ),
                  style: text.bodySmall,
                ),
              ],
              for (final cloud in clouds) ...[
                const SizedBox(height: 8),
                Text(
                  tx(
                    context,
                    'Pilvi: lisää laite valmistajan pilven ($cloud) kautta ja valitse se ohjelman laitteeksi. Pilven kautta laitetta voi ajaa mikä tahansa kotisilta.',
                    'Cloud: add the device through the manufacturer cloud ($cloud) and choose it as the program device. Through the cloud any home bridge can run it.',
                  ),
                  key: const ValueKey('runner-cloud'),
                  style: text.bodySmall,
                ),
              ],
            ],
            if (r.home != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  TextButton.icon(
                    key: const ValueKey('runner-check'),
                    icon: const Icon(Icons.network_check),
                    label: Text(tx(context, 'Tarkista yhteys', 'Check connection')),
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() {
                              busy = true;
                              checkResult = null;
                            });
                            final err = await st.checkHeatRunnerReach(l);
                            if (!mounted) return;
                            setState(() {
                              busy = false;
                              checkOk = err == null;
                              checkResult = err;
                            });
                          },
                  ),
                  if (busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              if (checkOk != null)
                Text(
                  checkOk!
                      ? tx(context, 'Ajaja tavoittaa laitteen.', 'The runner reaches the device.')
                      : tx(
                          context,
                          'Ajaja ei tavoita laitetta: $checkResult',
                          'The runner cannot reach the device: $checkResult',
                        ),
                  key: const ValueKey('runner-check-result'),
                  style: text.bodySmall?.copyWith(color: checkOk! ? null : cs.error),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
