/// R747 (t358u): cards made for dashboards and wall displays.
library;

import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';

/// A good-time-of-day greeting.
String dashGreeting(String lang, DateTime now) {
  final h = now.hour;
  if (h < 5) return tr(lang, 'Hyvää yötä', 'Good night');
  if (h < 10) return tr(lang, 'Huomenta', 'Good morning');
  if (h < 17) return tr(lang, 'Hyvää päivää', 'Good afternoon');
  if (h < 22) return tr(lang, 'Hyvää iltaa', 'Good evening');
  return tr(lang, 'Hyvää yötä', 'Good night');
}

/// A big clock that fills its card: greeting, time and date scale with the card size.
class BigClockCard extends StatefulWidget {
  const BigClockCard({
    super.key,
    this.title = '',
    this.showDate = true,
    this.showSeconds = false,
    this.greeting = false,
    this.lang = 'fi',
    this.now,
  });
  final String title;
  final bool showDate;
  final bool showSeconds;
  final bool greeting;
  final String lang;

  /// Fixed time (previews, tests); null = the live clock.
  final DateTime? now;

  @override
  State<BigClockCard> createState() => _BigClockCardState();
}

class _BigClockCardState extends State<BigClockCard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    if (widget.now != null) return;
    _timer = Timer.periodic(Duration(seconds: widget.showSeconds ? 1 : 10), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant BigClockCard old) {
    super.didUpdateWidget(old);
    if (old.showSeconds != widget.showSeconds || old.now != widget.now) _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = widget.now ?? DateTime.now();
    final lang = widget.lang;
    final fmt = widget.showSeconds ? DateFormat.Hms(lang) : DateFormat.Hm(lang);
    return LayoutBuilder(
      builder: (context, box) {
        final h = box.maxHeight.isFinite ? box.maxHeight : 160.0;
        final w = box.maxWidth.isFinite ? box.maxWidth : 320.0;
        final sub = widget.showDate || widget.greeting;
        // The time takes about half of the card's height (and at most ~28 % of its width).
        final timeSize = (sub ? h * 0.52 : h * 0.7).clamp(24.0, w * (widget.showSeconds ? 0.24 : 0.3));
        final small = (h * 0.12).clamp(12.0, 28.0);
        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.greeting)
                  Text(
                    dashGreeting(lang, now),
                    style: TextStyle(fontSize: small * 1.15, color: cs.primary, fontWeight: FontWeight.w600),
                  ),
                Text(
                  fmt.format(now),
                  key: const ValueKey('bigclock-time'),
                  style: TextStyle(
                    fontSize: timeSize,
                    height: 1.05,
                    fontWeight: FontWeight.w200,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (widget.showDate)
                  Text(
                    DateFormat.MMMMEEEEd(lang).format(now),
                    style: TextStyle(fontSize: small, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
