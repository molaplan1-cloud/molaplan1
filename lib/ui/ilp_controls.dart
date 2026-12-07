/// Shared heat pump controls (t409u): used by the dashboard tile and the full view. Mode colours,
/// the compact arc gauge, mode / fan selectors and the louver menus.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../owned/ilp_model.dart';
import 'app_scope.dart';

Color ilpModeColor(String mode) => switch (mode) {
  'heat' => const Color(0xFFFF8A3D),
  'cool' => const Color(0xFF3FA7FF),
  'dry' => const Color(0xFF2CC5B0),
  'fan' => const Color(0xFF8FA3B8),
  'auto' => const Color(0xFFB07CFF),
  _ => const Color(0xFF8FA3B8),
};

IconData ilpModeIcon(String mode) => switch (mode) {
  'heat' => Icons.wb_sunny_outlined,
  'cool' => Icons.ac_unit,
  'dry' => Icons.water_drop_outlined,
  'fan' => Icons.air,
  'auto' => Icons.autorenew,
  _ => Icons.device_thermostat,
};

String ilpTemp(double v) =>
    v.toStringAsFixed(v.truncateToDouble() == v ? 0 : 1).replaceAll('.', ',');

/// Arc gauge 16–31 °C with [child] (set / room temperature) inside.
class IlpGauge extends StatelessWidget {
  const IlpGauge({
    super.key,
    required this.setpoint,
    required this.color,
    required this.size,
    required this.child,
    this.stroke = 9,
  });
  final double? setpoint;
  final Color color;
  final double size, stroke;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final track = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.12);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _GaugePainter(
          setpoint == null ? 0 : (setpoint! - 16) / 15,
          color,
          track,
          stroke,
        ),
        child: Center(child: child),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter(this.f, this.color, this.track, this.stroke);
  final double f, stroke;
  final Color color, track;
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(
      stroke,
      stroke,
      size.width - 2 * stroke,
      size.height - 2 * stroke,
    );
    const start = math.pi * 0.75, sweep = math.pi * 1.5;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, start, sweep, false, p..color = track);
    canvas.drawArc(
      r,
      start,
      sweep * f.clamp(0.0, 1.0),
      false,
      p..color = color,
    );
  }

  @override
  bool shouldRepaint(_GaugePainter o) =>
      o.f != f || o.color != color || o.track != track;
}

/// Round − / + (or any icon) button of the tile.
class IlpRoundButton extends StatelessWidget {
  const IlpRoundButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.size = 36,
    this.color,
  });
  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    final on = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: on
            ? c.withValues(alpha: 0.16)
            : cs.onSurface.withValues(alpha: 0.06),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: size * 0.55,
              color: on ? c : cs.onSurface.withValues(alpha: 0.35),
            ),
          ),
        ),
      ),
    );
  }
}

/// The five modes as icon buttons (selected = filled with the mode colour).
class IlpModeBar extends StatelessWidget {
  const IlpModeBar({
    super.key,
    required this.mode,
    required this.power,
    required this.enabled,
    required this.onMode,
    this.height = 38,
  });
  final String mode;
  final bool power, enabled;
  final ValueChanged<String> onMode;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (final m in ilpModes)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Tooltip(
                  message: tx(context, ilpModeText(m).$1, ilpModeText(m).$2),
                  child: Material(
                    key: ValueKey('ilp-tile-mode-$m'),
                    color: power && mode == m
                        ? ilpModeColor(m)
                        : cs.onSurface.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: enabled ? () => onMode(m) : null,
                      child: Center(
                        child: Icon(
                          ilpModeIcon(m),
                          size: 18,
                          color: power && mode == m
                              ? Colors.white
                              : cs.onSurface.withValues(
                                  alpha: enabled ? 0.75 : 0.35,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Fan speed as a row of small pills: auto, then 1…5 bars.
class IlpFanBar extends StatelessWidget {
  const IlpFanBar({
    super.key,
    required this.fan,
    required this.enabled,
    required this.onFan,
    required this.color,
    this.height = 32,
  });
  final String fan;
  final bool enabled;
  final ValueChanged<String> onFan;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          Icon(Icons.air, size: 16, color: cs.onSurface.withValues(alpha: 0.6)),
          const SizedBox(width: 4),
          for (var i = 0; i < ilpFans.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: Tooltip(
                  message: tx(
                    context,
                    ilpFanText(ilpFans[i]).$1,
                    ilpFanText(ilpFans[i]).$2,
                  ),
                  child: Material(
                    key: ValueKey('ilp-tile-fan-${ilpFans[i]}'),
                    color: fan == ilpFans[i]
                        ? color
                        : cs.onSurface.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: enabled ? () => onFan(ilpFans[i]) : null,
                      child: Center(
                        child: Text(
                          i == 0 ? 'A' : '$i',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: fan == ilpFans[i]
                                ? Colors.white
                                : cs.onSurface.withValues(
                                    alpha: enabled ? 0.75 : 0.35,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Louver menu: a compact pill that opens the list of positions. [horizontal] = left / right.
class IlpVaneMenu extends StatelessWidget {
  const IlpVaneMenu({
    super.key,
    required this.horizontal,
    required this.value,
    required this.options,
    required this.enabled,
    required this.onSelected,
    this.height = 32,
  });
  final bool horizontal;
  final String value;
  final List<String> options;
  final bool enabled;
  final ValueChanged<String> onSelected;
  final double height;

  (String, String) _text(String v) =>
      horizontal ? ilpHVaneText(v) : ilpVaneText(v);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final known = options.contains(value);
    final label = known ? tx(context, _text(value).$1, _text(value).$2) : '–';
    final fg = cs.onSurface.withValues(alpha: enabled ? 0.8 : 0.35);
    return PopupMenuButton<String>(
      enabled: enabled,
      tooltip: horizontal
          ? tx(
              context,
              'Ilmavirran suunta vaakasuunnassa',
              'Airflow direction (left / right)',
            )
          : tx(
              context,
              'Ilmavirran suunta pystysuunnassa',
              'Airflow direction (up / down)',
            ),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final o in options)
          CheckedPopupMenuItem<String>(
            value: o,
            checked: o == value,
            child: Text(tx(context, _text(o).$1, _text(o).$2)),
          ),
      ],
      child: Container(
        key: ValueKey(horizontal ? 'ilp-tile-hvane' : 'ilp-tile-vane'),
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              horizontal ? Icons.swap_horiz : Icons.swap_vert,
              size: 16,
              color: fg,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: fg),
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 18, color: fg),
          ],
        ),
      ),
    );
  }
}

/// Vertical options this unit offers (`swing` = on / off only), horizontal ones when supported.
List<String> ilpVaneOptions(IlpStatus s) => switch (s.vaneCap) {
  'none' => const [],
  'swing' => const ['auto', 'off'],
  _ => ilpVanes,
};

List<String> ilpHVaneOptions(IlpStatus s) => s.hvaneCap ? ilpHVanes : const [];
