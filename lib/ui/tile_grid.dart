/// One responsive tile grid for the control view and edit mode.
/// Columns come from a target 1×1 tile width, so a portrait tablet (600 dp) gets
/// 4 columns at "normal", landscape and PCs more; 2×1 / 2×2 tiles stay proportional.
library;

import '../l10n/l10n.dart';
import '../models/models.dart';

class TileGridMetrics {
  const TileGridMetrics(this.cols, this.cell, this.cellH, this.gap);
  final int cols;
  final double cell;
  final double cellH;
  final double gap;

  bool get compact => cellH < 150;

  /// [units] may be a half step (t144u): two 0,5 tiles + one gap = one 1×1 tile.
  double width(num units) {
    final s = units.clamp(0.5, cols).toDouble();
    return s * cell + (s - 1) * gap;
  }

  double height(num units) {
    final s = units.clamp(0.5, 8).toDouble();
    return s * cellH + (s - 1) * gap;
  }

  /// R753 (t360u): on a phone (one or two columns) a full-row card that is "XL" on a tablet
  /// (weather, big clock, thermostat …) is at most 1,5 units tall, so a screen is not three
  /// cards. Pictures, maps, charts and the energy flow keep their height.
  double heightUnitsOf(TileConfig t) {
    if (cols > 2 || t.h2 <= 3 || t.w2 < 4) return t.hUnits;
    final card = t.read['card'];
    final soft = const {'bigclock', 'heading', 'status_row', 'quick_buttons'}.contains(card) ||
        t.read['kind'] == 'weather' ||
        t.type == TileType.thermostat ||
        t.read['kind'] == 'climate';
    return soft ? 1.5 : t.hUnits;
  }

  /// t169u: the whole row (what "Koko leveys" uses), whatever the window width.
  double get rowWidth => width(cols);

  /// Width for half-units [w2] ([fullWidthW2] = the whole row).
  double widthOf(int w2) => w2 == fullWidthW2 ? rowWidth : width(w2 / 2);
}

const tileDensities = ['small', 'normal', 'large'];

/// [cols] > 0 and [gap] > 0 override the automatic values (a dashboard's placement settings).
TileGridMetrics tileGridFor(double width, String density, {int cols = 0, double gap = 0}) {
  final (target, gap0) = switch (density) {
    'small' => (100.0, 8.0),
    'large' => (175.0, 12.0),
    _ => (130.0, 10.0),
  };
  gap = gap > 0 ? gap : gap0;
  cols = cols > 0 ? cols : ((width - gap) / (target + gap)).floor().clamp(2, 14);
  final cell = (width - gap * (cols + 1)) / cols;
  // R756 (t361u): on a phone the cards are compact (about 110 px) instead of near-square; the
  // 0,5/1-unit cards were mostly empty space there. Tablets and desktops keep the roomier cells.
  final cellH = width < 600 ? (cell * 0.6).clamp(100.0, 116.0) : (cell * 0.82).clamp(100.0, 190.0);
  return TileGridMetrics(cols, cell, cellH, gap);
}

bool _isLargeContentTile(TileConfig tile) {
  final card = tile.read['card'];
  return tile.type == TileType.camera ||
      tile.type == TileType.thermostat ||
      tile.read['kind'] == 'energyflow' ||
      tile.read['kind'] == 'weather' ||
      tile.read['field'] == 'chart' ||
      const {
        'image',
        'iframe',
        'map',
        'calendar',
        'task_list',
      }.contains(card) ||
      const {'gauge', 'trend', 'gauge_trend', 'ring', 'bignum'}.contains(tile.display);
}

/// Half-units → "0,5", "1", "1,5" … (decimal point in English).
String halfLabel(int half, String lang) {
  if (half == fullWidthW2) return tr(lang, 'Koko leveys', 'Full width');
  final whole = half ~/ 2;
  if (half.isEven) return '$whole';
  final sep = const {'en'}.contains(lang) ? '.' : ',';
  return '$whole${sep}5';
}

/// Returns a copy sized for a clean, content-led dashboard without changing its data or order.
TileConfig recommendedTileLayout(TileConfig tile) {
  final card = tile.read['card'];
  final updated = tile.copy();

  if (card == 'heading') {
    updated.w2 = fullWidthW2;
    updated.h2 = 2;
  } else if (card == 'markdown') {
    updated.w2 = fullWidthW2;
    updated.h2 = 4;
  } else if (isLayoutGroupCard(tile)) {
    updated.w2 = 4;
  } else if (_isLargeContentTile(tile)) {
    updated.w2 = 4;
    updated.h2 = 4;
  } else if (tile.type == TileType.slider) {
    updated.w2 = 4;
    updated.h2 = 2;
  } else {
    updated.w2 = 2;
    updated.h2 = 2;
  }

  return updated;
}

TileConfig compactTileLayout(TileConfig tile) {
  final card = tile.read['card'];
  final updated = tile.copy();

  if (card == 'heading' || card == 'markdown') {
    updated.w2 = fullWidthW2;
    updated.h2 = 2;
  } else if (isLayoutGroupCard(tile)) {
    updated.w2 = 4;
    updated.h2 = 2;
  } else if (_isLargeContentTile(tile)) {
    updated.w2 = 4;
    updated.h2 = 3;
  } else if (tile.type == TileType.slider) {
    updated.w2 = 4;
    updated.h2 = 2;
  } else {
    updated.w2 = 2;
    updated.h2 = 2;
  }

  return updated;
}

TileConfig showcaseTileLayout(TileConfig tile) {
  final card = tile.read['card'];
  final updated = tile.copy();

  if (card == 'heading') {
    updated.w2 = fullWidthW2;
    updated.h2 = 2;
  } else if (card == 'markdown') {
    updated.w2 = fullWidthW2;
    updated.h2 = 4;
  } else if (_isLargeContentTile(tile)) {
    updated.w2 = fullWidthW2;
    updated.h2 = 6;
  } else if (isLayoutGroupCard(tile)) {
    updated.w2 = 4;
    updated.h2 = 4;
  } else {
    updated.w2 = 4;
    updated.h2 = 3;
  }

  return updated;
}
