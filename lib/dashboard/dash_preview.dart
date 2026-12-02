/// R745 (t358u): the live preview of a template or a look. The same grid maths as the real
/// dashboard, with sample cards (sample data – never a real device), drawn in the chosen look.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/models.dart';
import '../ui/measure_view.dart' show RingGauge, Gauge;
import 'dash_cards.dart';
import 'dash_style.dart';
import 'dash_templates.dart';

/// The screens a template can be previewed on.
enum DashDevice { phone, tablet, desktop }

Size dashDeviceSize(DashDevice d) => switch (d) {
  DashDevice.phone => const Size(400, 820),
  DashDevice.tablet => const Size(1100, 700),
  DashDevice.desktop => const Size(1440, 900),
};

String dashDeviceLabel(String lang, DashDevice d) => switch (d) {
  DashDevice.phone => tr(lang, 'Puhelin', 'Phone'),
  DashDevice.tablet => tr(lang, 'Tabletti', 'Tablet'),
  DashDevice.desktop => tr(lang, 'Tietokone', 'Computer'),
};

/// A generic sample set for previewing a look on its own.
const dashSampleSlots = <DashSlot>[
  DashSlot('bigclock', w2: 4, h2: 4, opts: {'greeting': true, 'showDate': true}),
  DashSlot('weather', w2: 4, h2: 4),
  DashSlot('status_row', w2: fullWidthW2, h2: 3, count: 3, caps: ['temp', 'humidity', 'power']),
  DashSlot('power', w2: 2, h2: 4, display: 'ring'),
  DashSlot('temp', w2: 2, h2: 4, display: 'ring'),
  DashSlot('light', w2: 2, h2: 2, count: 2),
  DashSlot('climate', w2: 4, h2: 4),
  DashSlot('price', w2: 4, h2: 4),
];

/// A template or sample set drawn at [device] size inside a box of any size (scaled to fit).
class DashPreview extends StatelessWidget {
  const DashPreview({
    super.key,
    required this.slots,
    required this.style,
    this.device = DashDevice.tablet,
    this.size,
    this.density = 'normal',
    this.lang = 'fi',
    this.interactive = false,
  });
  final List<DashSlot> slots;
  final DashStyle style;
  final DashDevice device;

  /// Virtual screen size; null = [device]'s.
  final Size? size;
  final String density;
  final String lang;

  /// Scrollable (full preview) or a static thumbnail.
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final screen = size ?? dashDeviceSize(device);
    final g = dashMetrics(screen.width, density, style);
    final cards = <Widget>[];
    var n = 0;
    for (final s in slots) {
      final count = s.isDevice ? s.count : 1;
      for (var i = 0; i < count; i++) {
        final w = g.widthOf(s.w2);
        final h = g.height(s.h2 / 2);
        cards.add(SizedBox(width: w, height: h, child: DashMockCard(slot: s, index: n++, lang: lang)));
      }
    }
    final content = Padding(
      padding: EdgeInsets.fromLTRB(g.gap, g.gap, g.gap, g.gap * 2),
      child: Center(
        child: SizedBox(
          width: g.rowWidth,
          child: Wrap(
            spacing: g.gap,
            runSpacing: g.gap,
            alignment: dashWrapAlignment(style.align),
            children: cards,
          ),
        ),
      ),
    );
    final scroll = interactive
        ? SingleChildScrollView(child: content)
        : ClipRect(
            child: OverflowBox(alignment: Alignment.topCenter, maxHeight: double.infinity, child: content),
          );
    final screenWidget = SizedBox(
      width: screen.width,
      height: screen.height,
      child: DashStyled(
        style: style,
        child: Builder(
          builder: (context) => DashBackdrop(
            style: style,
            child: Container(
              color: style.backgroundColors() == null ? Theme.of(context).scaffoldBackgroundColor : null,
              child: scroll,
            ),
          ),
        ),
      ),
    );
    return ClipRect(
      child: FittedBox(fit: BoxFit.contain, alignment: Alignment.topCenter, child: screenWidget),
    );
  }
}

/// One sample card.
class DashMockCard extends StatelessWidget {
  const DashMockCard({super.key, required this.slot, required this.index, required this.lang});
  final DashSlot slot;
  final int index;
  final String lang;

  String t(String fi, String en) => tr(lang, fi, en);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final kind = slot.kind;
    final bare = slot.opts['bare'] == true;
    final child = switch (kind) {
      'bigclock' => BigClockCard(
        showDate: slot.opts['showDate'] != false,
        greeting: slot.opts['greeting'] == true,
        lang: lang,
        now: DateTime.now(),
      ),
      'heading' => Align(
        alignment: Alignment.centerLeft,
        child: Text(
          t(slot.fi ?? 'Otsikko', slot.en ?? 'Heading'),
          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      'weather' => _weather(context),
      'camera' => _camera(context),
      'light' || 'switch' => _toggle(context, kind == 'light'),
      'scene' => _toggle(context, false, scene: true),
      'climate' => _climate(context),
      'energyflow' => _flow(context),
      'price' => _price(context),
      'heating' => _heating(context),
      'status_row' => _statusRow(context),
      'quick_buttons' => _quick(context),
      _ => _measure(context),
    };
    final isGroup = slot.isGroup;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: bare || kind == 'heading' ? Colors.transparent : null,
      shape: bare || kind == 'heading' ? const RoundedRectangleBorder(side: BorderSide.none) : null,
      child: Padding(
        padding: EdgeInsets.all(kind == 'camera' ? 0 : (isGroup ? 8 : 14)),
        child: DefaultTextStyle.merge(style: TextStyle(color: cs.onSurface), child: child),
      ),
    );
  }

  (double, String, String, double, double) _sample() {
    // value, unit, title, min, max
    return switch (slot.kind) {
      'temp' => (21.5, '°C', t('Olohuone', 'Living room'), 10, 30),
      'humidity' => (46, '%', t('Kosteus', 'Humidity'), 0, 100),
      'air' => (612, 'ppm', t('Ilmanlaatu', 'Air quality'), 400, 1400),
      'power' => (1840, 'W', t('Teho nyt', 'Power now'), 0, 5000),
      'energy' => (12.4, 'kWh', t('Kulutus tänään', 'Usage today'), 0, 30),
      'battery' => (78, '%', t('Akku', 'Battery'), 0, 100),
      _ => (42, '', t('Arvo', 'Value'), 0, 100),
    };
  }

  Widget _measure(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (v, unit, title, lo, hi) = _sample();
    final shown = v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1).replaceAll('.', lang == 'en' ? '.' : ',');
    final show = slot.display ?? 'value';
    Widget label() => Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant));
    if (show == 'ring') {
      return Column(
        children: [
          label(),
          const SizedBox(height: 4),
          Expanded(child: RingGauge(value: v, min: lo, max: hi, color: cs.primary, label: shown, unit: unit)),
        ],
      );
    }
    if (show == 'gauge' || show == 'gauge_trend') {
      return Column(
        children: [
          label(),
          Expanded(flex: 3, child: Gauge(value: v, min: lo, max: hi, color: cs.primary, label: shown, unit: unit)),
          if (show == 'gauge_trend') Expanded(flex: 2, child: CustomPaint(painter: _Spark(cs.primary), child: const SizedBox.expand())),
        ],
      );
    }
    if (show == 'trend') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label(),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('$shown $unit', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w600, color: cs.primary)),
          ),
          Expanded(child: CustomPaint(painter: _Spark(cs.primary), child: const SizedBox.expand())),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label(),
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: shown),
                  TextSpan(text: ' $unit', style: TextStyle(fontSize: 22, color: cs.onSurfaceVariant, fontWeight: FontWeight.w400)),
                ]),
                style: TextStyle(fontSize: 56, height: 1, fontWeight: FontWeight.w300, color: cs.primary),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _weather(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.wb_sunny_outlined, size: 44, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text('−2 °C', style: TextStyle(fontSize: 40, fontWeight: FontWeight.w300, color: cs.onSurface)),
              ),
            ),
          ],
        ),
        Text(t('Selkeää · tuuli 3 m/s', 'Clear · wind 3 m/s'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        const Spacer(),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final (d, ic, tmp) in [
              (t('Ma', 'Mon'), Icons.cloud_outlined, '0°'),
              (t('Ti', 'Tue'), Icons.grain, '1°'),
              (t('Ke', 'Wed'), Icons.wb_cloudy_outlined, '−1°'),
              (t('To', 'Thu'), Icons.wb_sunny_outlined, '−4°'),
            ])
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(d, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  Icon(ic, size: 22, color: cs.onSurfaceVariant),
                  Text(tmp, style: const TextStyle(fontSize: 13)),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _camera(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: index.isEven ? const [Color(0xFF2B3340), Color(0xFF445066)] : const [Color(0xFF1E252F), Color(0xFF3A4658)],
            ),
          ),
        ),
        const Center(child: Icon(Icons.videocam_outlined, size: 44, color: Colors.white38)),
        Positioned(
          left: 10,
          bottom: 8,
          child: Text(
            '${t('Kamera', 'Camera')} ${index % 4 + 1}',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
          ),
        ),
        Positioned(
          right: 10,
          top: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: const Color(0xFFD64545), borderRadius: BorderRadius.circular(4)),
            child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }

  Widget _toggle(BuildContext context, bool light, {bool scene = false}) {
    final cs = Theme.of(context).colorScheme;
    final on = !scene && index.isEven;
    final names = [t('Olohuone', 'Living room'), t('Keittiö', 'Kitchen'), t('Eteinen', 'Hall'), t('Makuuhuone', 'Bedroom'), t('Sauna', 'Sauna'), t('Piha', 'Yard')];
    final name = scene ? t('Hyvää yötä', 'Good night') : names[index % names.length];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          scene ? Icons.nightlight_outlined : (light ? Icons.lightbulb : Icons.power_settings_new),
          size: 30,
          color: on ? const Color(0xFFFFC857) : cs.onSurfaceVariant,
        ),
        const Spacer(),
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        Text(
          scene ? t('Suorita', 'Run') : (on ? t('Päällä', 'On') : t('Pois', 'Off')),
          style: TextStyle(fontSize: 12, color: on ? cs.primary : cs.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _climate(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(index.isEven ? t('Olohuone', 'Living room') : t('Makuuhuone', 'Bedroom'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        Expanded(
          child: Center(
            child: FittedBox(
              child: Text('21,5°', style: TextStyle(fontSize: 56, fontWeight: FontWeight.w300, color: cs.onSurface)),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _roundBtn(context, Icons.remove),
            Text('${t('Tavoite', 'Target')} 22 °C', style: TextStyle(fontSize: 13, color: cs.primary)),
            _roundBtn(context, Icons.add),
          ],
        ),
      ],
    );
  }

  Widget _roundBtn(BuildContext context, IconData icon) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(shape: BoxShape.circle, color: cs.onSurface.withValues(alpha: 0.1)),
      child: Icon(icon, size: 20),
    );
  }

  Widget _flow(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        Widget node(Offset p, IconData ic, String label, {bool big = false}) {
          final r = big ? 34.0 : 26.0;
          return Positioned(
            left: p.dx * w - r,
            top: p.dy * h - r - 6,
            child: SizedBox(
              width: r * 2,
              child: Column(
                children: [
                  Container(
                    width: r * 2 - 8,
                    height: r * 2 - 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: cs.primary.withValues(alpha: 0.7), width: 2),
                      color: cs.surface.withValues(alpha: 0.4),
                    ),
                    child: Icon(ic, size: big ? 30 : 22, color: cs.primary),
                  ),
                  Text(label, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          );
        }

        final home = Offset(0.5, 0.5);
        final pts = [Offset(0.14, 0.5), Offset(0.5, 0.14), Offset(0.86, 0.5), Offset(0.5, 0.86)];
        return Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: _FlowLines(home, pts, cs.primary))),
            node(home, Icons.home_outlined, '1,8 kW', big: true),
            node(pts[0], Icons.electrical_services, t('Verkko', 'Grid')),
            node(pts[1], Icons.wb_sunny_outlined, t('Aurinko', 'Solar')),
            node(pts[2], Icons.battery_charging_full, t('Akku', 'Battery')),
            node(pts[3], Icons.ev_station, t('Lataus', 'Charging')),
          ],
        );
      },
    );
  }

  Widget _price(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.bolt, size: 18, color: cs.primary),
            const SizedBox(width: 4),
            Expanded(
              child: Text(t('Sähkön hinta', 'Electricity price'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            ),
            Text('4,2 c', style: TextStyle(fontWeight: FontWeight.w700, color: cs.primary)),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(child: CustomPaint(painter: _Bars(cs.primary, cs.onSurface), child: const SizedBox.expand())),
      ],
    );
  }

  Widget _heating(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.local_fire_department_outlined, color: Color(0xFFE0703C), size: 26),
            const SizedBox(width: 6),
            Flexible(
              child: Text(t('Lämmitys päällä', 'Heating on'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(t('Halpa tunti · 3,1 c/kWh', 'Cheap hour · 3.1 c/kWh'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        Expanded(child: CustomPaint(painter: _Hours(cs.primary, cs.onSurface), child: const SizedBox.expand())),
      ],
    );
  }

  Widget _statusRow(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = [
      (Icons.thermostat, '21,5 °C', t('Lämpö', 'Temp')),
      (Icons.water_drop_outlined, '46 %', t('Kosteus', 'Humidity')),
      (Icons.bolt, '1,8 kW', t('Teho', 'Power')),
      (Icons.air, '612 ppm', 'CO₂'),
      (Icons.door_front_door_outlined, t('Kiinni', 'Closed'), t('Ovi', 'Door')),
    ].take(slot.count.clamp(2, 5)).toList();
    return Row(
      children: [
        for (final (ic, v, l) in items)
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(ic, size: 22, color: cs.primary),
                FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18))),
                Text(l, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _quick(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final icons = [Icons.lightbulb, Icons.power_settings_new, Icons.nightlight_outlined, Icons.lock_outline, Icons.local_fire_department_outlined, Icons.garage_outlined];
    return Center(
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (var i = 0; i < slot.count.clamp(2, 6); i++)
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i.isEven ? cs.primary.withValues(alpha: 0.28) : cs.onSurface.withValues(alpha: 0.1),
              ),
              child: Icon(icons[i % icons.length], color: i.isEven ? cs.primary : cs.onSurfaceVariant, size: 24),
            ),
        ],
      ),
    );
  }
}

class _Spark extends CustomPainter {
  _Spark(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    final fill = Path();
    const n = 24;
    for (var i = 0; i < n; i++) {
      final x = size.width * i / (n - 1);
      final y = size.height * (0.55 - 0.3 * math.sin(i / 3.2) - 0.1 * math.sin(i / 1.3));
      if (i == 0) {
        path.moveTo(x, y);
        fill.moveTo(x, size.height);
        fill.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fill.lineTo(x, y);
      }
    }
    fill
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_Spark o) => o.color != color;
}

class _Bars extends CustomPainter {
  _Bars(this.color, this.ink);
  final Color color;
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    const v = [0.3, 0.25, 0.2, 0.22, 0.35, 0.55, 0.8, 0.9, 0.7, 0.5, 0.4, 0.35, 0.3, 0.28, 0.32, 0.45, 0.75, 0.95, 0.85, 0.6, 0.45, 0.35, 0.3, 0.25];
    final w = size.width / v.length;
    for (var i = 0; i < v.length; i++) {
      final now = i == 9;
      final c = now ? color : (v[i] > 0.7 ? const Color(0xFFCF7F78) : (v[i] < 0.33 ? const Color(0xFF6FB08C) : const Color(0xFFD0B06A)));
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(i * w + 1, size.height * (1 - v[i]), w - 2, size.height * v[i]),
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        ),
        Paint()..color = c.withValues(alpha: now ? 1 : 0.8),
      );
    }
    canvas.drawLine(
      Offset(9.5 * w, 0),
      Offset(9.5 * w, size.height),
      Paint()
        ..color = ink.withValues(alpha: 0.6)
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(_Bars o) => o.color != color;
}

class _Hours extends CustomPainter {
  _Hours(this.color, this.ink);
  final Color color;
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    const on = [1, 1, 1, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 1, 1, 1];
    final w = size.width / on.length;
    final h = math.min(size.height, 26.0);
    for (var i = 0; i < on.length; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * w + 1, size.height - h, w - 2, h), const Radius.circular(3)),
        Paint()..color = on[i] == 1 ? color.withValues(alpha: 0.85) : ink.withValues(alpha: 0.14),
      );
    }
  }

  @override
  bool shouldRepaint(_Hours o) => o.color != color;
}

class _FlowLines extends CustomPainter {
  _FlowLines(this.home, this.pts, this.color);
  final Offset home;
  final List<Offset> pts;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    Offset at(Offset o) => Offset(o.dx * size.width, o.dy * size.height - 6);
    for (final o in pts) {
      canvas.drawLine(at(home), at(o), p);
      final mid = Offset.lerp(at(home), at(o), 0.5)!;
      canvas.drawCircle(mid, 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_FlowLines o) => o.color != color;
}
