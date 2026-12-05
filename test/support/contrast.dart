// t374: a generic readability check for a rendered screen: walks every visible Text and Icon, works out
// the colour it is really drawn with (DefaultTextStyle / IconTheme / explicit style) and the colour of
// the nearest surface behind it (Material, Container/DecoratedBox, ColoredBox, Scaffold …) and reports
// everything below WCAG AA (4.5:1 for text, 3:1 for icons).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class LowContrast {
  LowContrast(this.what, this.ratio, this.fg, this.bg);
  final String what;
  final double ratio;
  final Color fg, bg;
  @override
  String toString() =>
      '$what  ${ratio.toStringAsFixed(2)}:1  fg=#${fg.toARGB32().toRadixString(16)} bg=#${bg.toARGB32().toRadixString(16)}';
}

double ratioOf(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// The colour behind [e]: the translucent layers above the first opaque one are blended onto it.
Color surfaceBehind(Element e) {
  final layers = <Color>[];
  var opaque = const Color(0xFFFFFFFF);
  var found = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    Color? c;
    if (w is Material) {
      if (w.type == MaterialType.canvas) {
        // A shaped Material without a colour is drawn by its parent (a chip paints its own fill).
        c = w.color ?? (w.shape != null ? null : Theme.of(a).canvasColor);
      } else if (w.type == MaterialType.card) {
        c = w.color ?? Theme.of(a).cardColor;
      } else {
        c = w.color;
      }
    } else if (w is DecoratedBox) {
      final d = w.decoration;
      if (d is BoxDecoration) {
        c = d.color ?? (d.gradient is LinearGradient ? (d.gradient as LinearGradient).colors.first : null);
      }
    } else if (w is RawChip) {
      final ct = ChipTheme.of(a);
      c = w.selected == true ? (w.selectedColor ?? ct.selectedColor) : (w.backgroundColor ?? ct.backgroundColor);
    } else if (w is ColoredBox) {
      c = w.color;
    } else if (w is Scaffold) {
      c = w.backgroundColor ?? Theme.of(a).scaffoldBackgroundColor;
    } else if (w is PhysicalModel) {
      c = w.color;
    } else if (w is PhysicalShape) {
      c = w.color;
    }
    if (c != null && c.a > 0) {
      if (c.a >= 0.999) {
        opaque = c;
        found = true;
        return false;
      }
      layers.add(c);
    }
    return true;
  });
  if (!found) opaque = const Color(0xFF000000);
  var out = opaque;
  for (final l in layers.reversed) {
    out = Color.alphaBlend(l, out);
  }
  return out;
}

bool _hidden(Element e) {
  var hidden = false;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is Offstage && w.offstage) hidden = true;
    if (w is Visibility && !w.visible) hidden = true;
    if (w is Opacity && w.opacity < 0.05) hidden = true;
    return !hidden;
  });
  return hidden;
}

List<LowContrast> lowContrast(
  WidgetTester tester, {
  double text = 4.5,
  double icon = 3.0,
  bool Function(Element, String)? skip,
}) {
  final out = <LowContrast>[];
  for (final e in find.byType(Text).evaluate()) {
    final w = e.widget as Text;
    final data = w.data ?? w.textSpan?.toPlainText() ?? '';
    if (data.trim().isEmpty || _hidden(e)) {
      continue;
    }
    if (skip != null && skip(e, data)) {
      continue;
    }
    final base = DefaultTextStyle.of(e).style;
    final s = (w.style == null || w.style!.inherit) ? base.merge(w.style) : w.style!;
    final fg0 = s.color ?? const Color(0xFF000000);
    final bg = surfaceBehind(e);
    final fg = Color.alphaBlend(fg0, bg);
    final r = ratioOf(fg, bg);
    if (r < text) out.add(LowContrast('Text "$data"', r, fg, bg));
  }
  for (final e in find.byType(Icon).evaluate()) {
    final w = e.widget as Icon;
    if (_hidden(e) || w.icon == null) {
      continue;
    }
    final t = IconTheme.of(e);
    final fg0 = w.color ?? t.color ?? const Color(0xFF000000);
    final bg = surfaceBehind(e);
    final fg = Color.alphaBlend(fg0.withValues(alpha: fg0.a * (t.opacity ?? 1)), bg);
    final r = ratioOf(fg, bg);
    if (r < icon && !(skip?.call(e, 'icon') ?? false)) {
      out.add(LowContrast('Icon 0x${w.icon!.codePoint.toRadixString(16)}', r, fg, bg));
    }
  }
  return out;
}
