/// R744–R749 (t358u): the look of one dashboard (room) – colour palette, card style, corner
/// radius, text size, background and placement – kept as a small JSON map in `Dashboard.style`
/// so it syncs with the account like the rest of the settings. An empty map = the app's look.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/models.dart';
import '../ui/tile_grid.dart';
import '../ui/theme.dart' show contrastRatio, molaplanThemeFromScheme, readableOn;

/// A ready colour palette: one tap changes the whole dashboard's colours.
class DashPalette {
  const DashPalette(this.id, this.fi, this.en, this.dark, this.accent, this.bg1, this.bg2, this.card);
  final String id;
  final String fi;
  final String en;
  final bool dark;
  final Color accent;

  /// Background gradient (top-left → bottom-right); equal colours = a plain background.
  final Color bg1;
  final Color bg2;

  /// Base colour of a flat card.
  final Color card;

  String name(String lang) => tr(lang, fi, en);
}

const dashPalettes = <DashPalette>[
  DashPalette(
    'night',
    'Tumma yö',
    'Dark night',
    true,
    Color(0xFF7AA2F7),
    Color(0xFF0B1020),
    Color(0xFF151C36),
    Color(0xFF1B2340),
  ),
  DashPalette(
    'light',
    'Vaalea',
    'Light',
    false,
    Color(0xFF2F6FED),
    Color(0xFFF4F6FB),
    Color(0xFFE6ECF8),
    Color(0xFFFFFFFF),
  ),
  DashPalette(
    'forest',
    'Metsä',
    'Forest',
    true,
    Color(0xFF5FD38D),
    Color(0xFF0B1913),
    Color(0xFF15291F),
    Color(0xFF1C3328),
  ),
  DashPalette(
    'sunset',
    'Auringonlasku',
    'Sunset',
    true,
    Color(0xFFFFA14A),
    Color(0xFF1E1020),
    Color(0xFF3B1F2C),
    Color(0xFF3A2431),
  ),
  DashPalette(
    'ocean',
    'Meri',
    'Ocean',
    true,
    Color(0xFF4FD6E8),
    Color(0xFF06212C),
    Color(0xFF0E4A5E),
    Color(0xFF0F3948),
  ),
  DashPalette(
    'violet',
    'Violetti',
    'Violet',
    true,
    Color(0xFFB794F6),
    Color(0xFF150F26),
    Color(0xFF2A1A4A),
    Color(0xFF2B2046),
  ),
  DashPalette(
    'oled',
    'Musta (OLED)',
    'Black (OLED)',
    true,
    Color(0xFFE0E0E0),
    Color(0xFF000000),
    Color(0xFF000000),
    Color(0xFF141414),
  ),
  DashPalette(
    'paper',
    'Paperi',
    'Paper',
    false,
    Color(0xFFC2571A),
    Color(0xFFF8F2E8),
    Color(0xFFF1E7D6),
    Color(0xFFFFFBF4),
  ),
];

DashPalette? dashPalette(String? id) {
  for (final p in dashPalettes) {
    if (p.id == id) return p;
  }
  return null;
}

const dashCardStyles = ['flat', 'glass', 'accent', 'outline'];
const dashBackgrounds = ['palette', 'color', 'gradient', 'none'];
const dashAligns = ['start', 'center', 'end', 'spread'];

String dashCardLabel(String lang, String id) => switch (id) {
  'glass' => tr(lang, 'Lasi', 'Glass'),
  'accent' => tr(lang, 'Korostettu', 'Accent'),
  'outline' => tr(lang, 'Reunaviiva', 'Outline'),
  _ => tr(lang, 'Tasainen', 'Flat'),
};

String dashAlignLabel(String lang, String id) => switch (id) {
  'center' => tr(lang, 'Keskitetty', 'Centered'),
  'end' => tr(lang, 'Oikealle', 'Right'),
  'spread' => tr(lang, 'Tasaa väleillä', 'Spread out'),
  _ => tr(lang, 'Vasemmalle', 'Left'),
};

String dashBackgroundLabel(String lang, String id) => switch (id) {
  'color' => tr(lang, 'Väri', 'Colour'),
  'gradient' => tr(lang, 'Liukuväri', 'Gradient'),
  'none' => tr(lang, 'Ei taustaa', 'None'),
  _ => tr(lang, 'Paletin tausta', 'Palette'),
};

/// Everything that changes the look of one dashboard. Defaults = "nothing changed".
class DashStyle {
  DashStyle({
    this.palette,
    this.card = 'flat',
    this.radius = 20,
    this.fontScale = 1,
    this.bg = 'palette',
    this.bgColor,
    this.bgColor2,
    this.accent,
    this.cols = 0,
    this.gap = 0,
    this.align = 'start',
    this.maxWidth = 0,
    this.density,
  });

  /// [dashPalettes] id; null = the app's own colours.
  String? palette;

  /// flat | glass | accent | outline
  String card;

  /// Card corner radius 0–32 (the app's own is 20).
  double radius;

  /// Text size multiplier 0,8–1,6.
  double fontScale;

  /// palette | color | gradient | none
  String bg;
  int? bgColor;
  int? bgColor2;

  /// Accent colour override (ARGB); null = the palette's.
  int? accent;

  /// Placement: columns (0 = automatic from the screen width), gap in px (0 = automatic),
  /// alignment of a short last row, widest content in px (0 = the whole screen) and density
  /// (null = the app setting).
  int cols;
  double gap;
  String align;
  double maxWidth;
  String? density;

  bool get isDefault => toJson().isEmpty;
  bool get hasPlacement => cols > 0 || gap > 0 || maxWidth > 0 || align != 'start' || density != null;

  DashStyle copy() => DashStyle.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'palette': ?palette,
    if (card != 'flat') 'card': card,
    if (radius != 20) 'radius': radius,
    if (fontScale != 1) 'font': fontScale,
    if (bg != 'palette') 'bg': bg,
    'bgColor': ?bgColor,
    'bgColor2': ?bgColor2,
    'accent': ?accent,
    if (cols > 0) 'cols': cols,
    if (gap > 0) 'gap': gap,
    if (align != 'start') 'align': align,
    if (maxWidth > 0) 'maxWidth': maxWidth,
    'density': ?density,
  };

  factory DashStyle.fromJson(Map<String, dynamic>? j) {
    j ??= const {};
    String pick(Object? v, List<String> ok, String def) => ok.contains(v) ? v as String : def;
    double num0(Object? v, double def, double lo, double hi) =>
        ((v as num?)?.toDouble() ?? def).clamp(lo, hi).toDouble();
    return DashStyle(
      palette: dashPalette(j['palette'] as String?)?.id,
      card: pick(j['card'], dashCardStyles, 'flat'),
      radius: num0(j['radius'], 20, 0, 36),
      fontScale: num0(j['font'], 1, 0.7, 1.8),
      bg: pick(j['bg'], dashBackgrounds, 'palette'),
      bgColor: (j['bgColor'] as num?)?.toInt(),
      bgColor2: (j['bgColor2'] as num?)?.toInt(),
      accent: (j['accent'] as num?)?.toInt(),
      cols: ((j['cols'] as num?)?.toInt() ?? 0).clamp(0, 14),
      gap: num0(j['gap'], 0, 0, 40),
      align: pick(j['align'], dashAligns, 'start'),
      maxWidth: num0(j['maxWidth'], 0, 0, 4000),
      density: const ['small', 'normal', 'large'].contains(j['density']) ? j['density'] as String : null,
    );
  }

  /// The two background colours, or null for "no own background".
  (Color, Color)? backgroundColors() {
    final p = dashPalette(palette);
    switch (bg) {
      case 'none':
        return null;
      case 'color':
        final c = Color(bgColor ?? p?.bg1.toARGB32() ?? 0xFF101418);
        return (c, c);
      case 'gradient':
        final a = Color(bgColor ?? p?.bg1.toARGB32() ?? 0xFF101418);
        return (a, Color(bgColor2 ?? p?.bg2.toARGB32() ?? 0xFF1E2A44));
      default:
        return p == null ? null : (p.bg1, p.bg2);
    }
  }
}

/// A dashboard's own [DashStyle] (empty = default).
DashStyle dashStyleOf(Dashboard d) => DashStyle.fromJson(d.style);

/// Text/icon colour for a fill of [c]: whichever of near-black and white has the better contrast (a
/// luminance cut-off at 0.5 gave white on mid-tone accents such as #7AA2F7: 2.5:1, t374).
Color _onFor(Color c) {
  const ink = Color(0xFF111111);
  return contrastRatio(ink, c) >= contrastRatio(Colors.white, c) ? ink : Colors.white;
}

/// The theme the cards of a dashboard are drawn with.
ThemeData dashTheme(ThemeData base, DashStyle s) {
  final p = dashPalette(s.palette);
  var cs = base.colorScheme;
  var cardBase = cs.surfaceContainer;
  if (p != null) {
    final accent = s.accent != null ? Color(s.accent!) : p.accent;
    cs = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: p.dark ? Brightness.dark : Brightness.light,
    ).copyWith(primary: accent, onPrimary: _onFor(accent), surface: p.bg1);
    cardBase = p.card;
  } else if (s.accent != null) {
    final accent = Color(s.accent!);
    cs = cs.copyWith(primary: accent, onPrimary: _onFor(accent));
  }
  final dark = cs.brightness == Brightness.dark;
  final ink = dark ? Colors.white : Colors.black;
  // t374: the accent is used as text (text buttons, links) on the dialog/sheet surface and carries the
  // label of filled buttons: pull it to AA (4.5:1) on that surface, then pick the better label colour.
  final accentSurface = Color.alphaBlend(ink.withValues(alpha: 0.05), cardBase);
  final readablePrimary = readableOn(cs.primary, accentSurface);
  if (readablePrimary != cs.primary) cs = cs.copyWith(primary: readablePrimary, onPrimary: _onFor(readablePrimary));
  late final Color card;
  var side = BorderSide.none;
  switch (s.card) {
    case 'glass':
      card = dark ? Colors.white.withValues(alpha: 0.09) : Colors.white.withValues(alpha: 0.62);
      side = BorderSide(color: ink.withValues(alpha: dark ? 0.16 : 0.10));
    case 'accent':
      card = Color.alphaBlend(cs.primary.withValues(alpha: dark ? 0.20 : 0.13), cardBase);
      side = BorderSide(color: cs.primary.withValues(alpha: 0.5));
    case 'outline':
      card = Colors.transparent;
      side = BorderSide(color: cs.onSurface.withValues(alpha: 0.3), width: 1.2);
    default:
      card = cardBase;
  }
  Color lift(double a) => s.card == 'flat' || s.card == 'accent'
      ? Color.alphaBlend(ink.withValues(alpha: a), card)
      : ink.withValues(alpha: dark ? 0.06 + a : 0.04 + a);
  cs = cs.copyWith(
    surfaceContainerLowest: s.card == 'flat' || s.card == 'accent'
        ? Color.alphaBlend(ink.withValues(alpha: 0.0), card)
        : card,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHigh: lift(0.05),
    surfaceContainerHighest: lift(0.09),
  );
  // t374: sheets, dialogs, menus, snackbars and chips opened from a room inherit this theme. Their
  // component themes are rebuilt from the room's colour scheme (with opaque surfaces – the card
  // surfaces above can be translucent), so the text colour and the surface always belong together.
  final surfaces = cs.copyWith(
    surfaceContainerLowest: cardBase,
    surfaceContainerLow: cardBase,
    surfaceContainer: cardBase,
    surfaceContainerHigh: Color.alphaBlend(ink.withValues(alpha: 0.05), cardBase),
    surfaceContainerHighest: Color.alphaBlend(ink.withValues(alpha: 0.09), cardBase),
  );
  final parts = molaplanThemeFromScheme(surfaces, background: p?.bg1 ?? base.scaffoldBackgroundColor);
  // `parts` carries the legacy colours too (canvasColor, cardColor, dividerColor …): ThemeData.copyWith
  // keeps those from the old scheme, and a chip's Material is painted with canvasColor.
  return parts.copyWith(
    colorScheme: cs,
    textTheme: base.textTheme.apply(bodyColor: cs.onSurface, displayColor: cs.onSurface),
    iconTheme: IconThemeData(color: cs.onSurface),
    extensions: base.extensions.values,
    cardTheme: CardThemeData(
      color: card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(s.radius), side: side),
    ),
  );
}

/// Applies a dashboard's look (theme + text size) to its cards.
class DashStyled extends StatelessWidget {
  const DashStyled({super.key, required this.style, required this.child});
  final DashStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!style.hasLook) return child;
    final mq = MediaQuery.of(context);
    return Theme(
      data: dashTheme(Theme.of(context), style),
      child: style.fontScale == 1
          ? child
          : MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear(mq.textScaler.scale(1) * style.fontScale)),
              child: child,
            ),
    );
  }
}

extension on DashStyle {
  /// Any visual change (placement alone needs no theme).
  bool get hasLook => palette != null || card != 'flat' || radius != 20 || fontScale != 1 || accent != null;
}

/// The background of a dashboard: the palette's (gradient) colours or the user's own.
class DashBackdrop extends StatelessWidget {
  const DashBackdrop({super.key, required this.style, required this.child, this.radius = 0});
  final DashStyle style;
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = style.backgroundColors();
    if (c == null) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius > 0 ? BorderRadius.circular(radius) : null,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.$1, c.$2]),
      ),
      child: child,
    );
  }
}

WrapAlignment dashWrapAlignment(String align) => switch (align) {
  'center' => WrapAlignment.center,
  'end' => WrapAlignment.end,
  'spread' => WrapAlignment.spaceBetween,
  _ => WrapAlignment.start,
};

/// The grid metrics of a dashboard with its placement settings applied. [outerWidth] is the
/// width the app's own metrics are computed for (cards + gaps + the outer gap on both sides).
TileGridMetrics dashMetrics(double outerWidth, String appDensity, DashStyle s) {
  final app = tileGridFor(outerWidth, appDensity);
  if (!s.hasPlacement) return app;
  var content = outerWidth - 2 * app.gap;
  if (s.maxWidth > 0) content = math.min(content, s.maxWidth);
  final density = s.density ?? appDensity;
  final gap = s.gap > 0 ? s.gap : tileGridFor(outerWidth, density).gap;
  final forced = tileGridFor(content + 2 * gap, density, cols: s.cols, gap: s.gap);
  // A fixed column count that would make the cards tiny (a phone) falls back to automatic.
  if (s.cols > 0 && forced.cell < 72) return tileGridFor(content + 2 * gap, density, gap: s.gap);
  return forced;
}
