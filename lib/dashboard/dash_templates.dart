/// R745/R746 (t358u): ready-made dashboard templates ("pohjat") that fill themselves from the
/// user's own devices. A template is only a list of *slots* (a clock, a weather card, three power
/// rings, a row of temperatures …) plus a look. Nothing is tied to a brand or a device: a slot
/// asks for a capability (temperature, light, camera …) and takes whatever the user has.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../ui/tile_visuals.dart' show isLightTile;
import '../ui/weather_tile.dart' show weatherTileConfig;
import 'dash_style.dart';

/// What a device card is, for filling slots.
const dashCaps = [
  'weather', 'energyflow', 'heating', 'price', 'camera', 'climate', 'light', 'switch', 'scene',
  'slider', 'temp', 'humidity', 'air', 'power', 'energy', 'battery', 'sensor',
];

/// "Lämpötila-anturi" – the name of a missing capability, as a hint.
String dashCapName(String lang, String cap) => switch (cap) {
  'weather' => tr(lang, 'Sää (aseta kodin sijainti)', 'Weather (set your home location)'),
  'energyflow' => tr(lang, 'Energiavirta', 'Energy flow'),
  'heating' => tr(lang, 'Älykäs lämmitys', 'Smart heating'),
  'price' => tr(lang, 'Sähkön hinta', 'Electricity price'),
  'camera' => tr(lang, 'Kamera', 'Camera'),
  'climate' => tr(lang, 'Termostaatti', 'Thermostat'),
  'light' => tr(lang, 'Valo', 'Light'),
  'switch' => tr(lang, 'Kytkin', 'Switch'),
  'scene' => tr(lang, 'Painike tai tilanne', 'Button or scene'),
  'slider' => tr(lang, 'Säädin', 'Slider'),
  'temp' => tr(lang, 'Lämpötila-anturi', 'Temperature sensor'),
  'humidity' => tr(lang, 'Kosteusanturi', 'Humidity sensor'),
  'air' => tr(lang, 'Ilmanlaatu (CO₂)', 'Air quality (CO₂)'),
  'power' => tr(lang, 'Tehomittari', 'Power meter'),
  'energy' => tr(lang, 'Energiamittari (kWh)', 'Energy meter (kWh)'),
  'battery' => tr(lang, 'Akku', 'Battery'),
  'sensor' => tr(lang, 'Hälytysanturi', 'Alarm sensor'),
  _ => cap,
};

/// The capability of a card, or null for content cards, groups and logs.
String? dashCapOf(TileConfig t, {String? connectionType}) {
  if (t.read['card'] != null) return null;
  final kind = t.read['kind'];
  if (kind == 'weather') return 'weather';
  if (kind == 'energyflow') return 'energyflow';
  if (kind == 'heating') return 'heating';
  if (kind == 'climate' || t.type == TileType.thermostat) return 'climate';
  if (kind == 'log' || t.read['security'] == true) return null;
  if (t.type == TileType.camera) return 'camera';
  if (connectionType == 'price' || t.read['field'] == 'chart') return 'price';
  if (t.sensor != null) return 'sensor';
  switch (t.type) {
    case TileType.toggle:
      return isLightTile(t) ? 'light' : 'switch';
    case TileType.button:
      return 'scene';
    case TileType.slider:
      return 'slider';
    case TileType.value:
      final unit = t.unit.trim();
      final name = '${t.title} ${t.icon}'.toLowerCase();
      if (unit == '°C' || unit == '°F') return 'temp';
      if (unit == 'ppm' || unit.contains('µg') || unit.contains('μg')) return 'air';
      if (unit == 'W' || unit == 'kW') return 'power';
      if (unit == 'kWh' || unit == 'Wh') return 'energy';
      if (unit == '%') {
        if (RegExp('kosteu|humid|water').hasMatch(name)) return 'humidity';
        if (RegExp('akku|batter|soc|charge').hasMatch(name)) return 'battery';
        return 'humidity';
      }
      return null;
    case TileType.camera:
    case TileType.thermostat:
      return null;
  }
}

/// One place on a template.
class DashSlot {
  const DashSlot(
    this.kind, {
    this.w2 = 2,
    this.h2 = 2,
    this.count = 1,
    this.display,
    this.fi,
    this.en,
    this.opts = const {},
    this.caps = const [],
  });

  /// A content card ('bigclock', 'clock', 'date', 'heading'), a group ('status_row',
  /// 'quick_buttons') or a capability from [dashCaps].
  final String kind;

  /// Size in half grid units ([fullWidthW2] = the whole row).
  final int w2;
  final int h2;

  /// How many cards of this capability to take (max).
  final int count;

  /// Forced "Näyttötapa" of value cards: ring | bignum | gauge | trend | gauge_trend | value.
  final String? display;

  /// Heading text.
  final String? fi;
  final String? en;
  final Map<String, dynamic> opts;

  /// Groups: the capabilities the children are picked from.
  final List<String> caps;

  bool get isGroup => kind == 'status_row' || kind == 'quick_buttons';
  bool get isContent => const {'bigclock', 'clock', 'date', 'heading'}.contains(kind);
  bool get isDevice => !isGroup && !isContent;
}

class DashTemplate {
  const DashTemplate({
    required this.id,
    required this.fi,
    required this.en,
    required this.descFi,
    required this.descEn,
    required this.icon,
    required this.style,
    required this.slots,
    this.previewSize = const Size(1100, 700),
    this.kiosk = false,
  });
  final String id;
  final String fi;
  final String en;
  final String descFi;
  final String descEn;
  final IconData icon;

  /// The [DashStyle] JSON.
  final Map<String, dynamic> style;
  final List<DashSlot> slots;

  /// The screen the thumbnail is drawn for.
  final Size previewSize;

  /// Made for a wall display: suggests full-screen mode.
  final bool kiosk;

  String name(String lang) => tr(lang, fi, en);
  String desc(String lang) => tr(lang, descFi, descEn);
}

const _full = fullWidthW2;

const dashTemplates = <DashTemplate>[
  DashTemplate(
    id: 'home',
    fi: 'Koti – yleisnäkymä',
    en: 'Home – overview',
    descFi: 'Kello, sää, tärkeimmät lukemat, valot ja kamera yhdellä silmäyksellä.',
    descEn: 'Clock, weather, key readings, lights and a camera at a glance.',
    icon: Icons.home_outlined,
    style: {'palette': 'night', 'radius': 24, 'align': 'center'},
    slots: [
      DashSlot('bigclock', w2: 4, h2: 4, opts: {'greeting': true, 'showDate': true}),
      DashSlot('weather', w2: 4, h2: 4),
      DashSlot('status_row', w2: _full, h2: 3, count: 4, caps: ['temp', 'humidity', 'power', 'air']),
      DashSlot('quick_buttons', w2: _full, h2: 2, count: 6, caps: ['light', 'switch', 'scene']),
      DashSlot('climate', w2: 4, h2: 4, count: 2),
      DashSlot('camera', w2: 4, h2: 4),
      DashSlot('price', w2: 4, h2: 4),
      DashSlot('light', w2: 2, h2: 2, count: 4),
    ],
  ),
  DashTemplate(
    id: 'energy',
    fi: 'Energia',
    en: 'Energy',
    descFi: 'Energiavirta, tehomittarit renkaina, sähkön hinta ja kulutus.',
    descEn: 'Energy flow, power as rings, electricity price and usage.',
    icon: Icons.bolt,
    style: {'palette': 'forest', 'card': 'accent', 'radius': 20},
    slots: [
      DashSlot('heading', w2: _full, h2: 2, fi: 'Energia', en: 'Energy'),
      DashSlot('energyflow', w2: _full, h2: 6),
      DashSlot('power', w2: 2, h2: 4, count: 3, display: 'ring'),
      DashSlot('battery', w2: 2, h2: 4, display: 'ring'),
      DashSlot('price', w2: 4, h2: 4),
      DashSlot('energy', w2: 4, h2: 4, count: 2, display: 'trend'),
    ],
  ),
  DashTemplate(
    id: 'wallpanel',
    fi: 'Wallpanel – seinänäyttö',
    en: 'Wall panel',
    descFi: 'Iso kello ja selkeät kortit tabletille seinällä. Sopii koko näytön tilaan.',
    descEn: 'A big clock and clear cards for a wall-mounted screen. Made for full-screen mode.',
    icon: Icons.tablet_android,
    style: {'palette': 'oled', 'card': 'glass', 'radius': 28, 'align': 'center', 'maxWidth': 1280, 'gap': 14},
    kiosk: true,
    slots: [
      DashSlot('bigclock', w2: _full, h2: 6, opts: {'greeting': true, 'showDate': true, 'bare': true}),
      DashSlot('weather', w2: 4, h2: 4),
      DashSlot('climate', w2: 4, h2: 4),
      DashSlot('status_row', w2: _full, h2: 3, count: 4, caps: ['temp', 'humidity', 'air', 'power']),
      DashSlot('quick_buttons', w2: _full, h2: 2, count: 6, caps: ['light', 'switch', 'scene']),
    ],
  ),
  DashTemplate(
    id: 'cameras',
    fi: 'Kamerat',
    en: 'Cameras',
    descFi: 'Kamerakuvat isoina ruutuina ja pikapainikkeet alla.',
    descEn: 'Camera pictures as large tiles with quick buttons below.',
    icon: Icons.videocam_outlined,
    style: {'palette': 'oled', 'radius': 12, 'gap': 8},
    slots: [
      DashSlot('heading', w2: _full, h2: 2, fi: 'Kamerat', en: 'Cameras'),
      DashSlot('camera', w2: 4, h2: 4, count: 4),
      DashSlot('status_row', w2: _full, h2: 3, count: 4, caps: ['sensor', 'switch', 'light']),
      DashSlot('quick_buttons', w2: _full, h2: 2, count: 6, caps: ['scene', 'light', 'switch']),
    ],
  ),
  DashTemplate(
    id: 'climate',
    fi: 'Lämmitys ja ilmanlaatu',
    en: 'Heating and air quality',
    descFi: 'Lämmitys, termostaatit, lämpötilat ja ilmanlaatu renkaina.',
    descEn: 'Heating, thermostats, temperatures and air quality as rings.',
    icon: Icons.thermostat_outlined,
    style: {'palette': 'sunset', 'card': 'glass', 'radius': 22},
    slots: [
      DashSlot('heading', w2: _full, h2: 2, fi: 'Lämmitys ja ilma', en: 'Heating and air'),
      DashSlot('heating', w2: 4, h2: 4),
      DashSlot('climate', w2: 4, h2: 4, count: 2),
      DashSlot('temp', w2: 2, h2: 4, count: 3, display: 'ring'),
      DashSlot('humidity', w2: 2, h2: 4, count: 2, display: 'ring'),
      DashSlot('air', w2: 2, h2: 4, count: 2, display: 'ring'),
      DashSlot('price', w2: 4, h2: 4),
    ],
  ),
  DashTemplate(
    id: 'minimal',
    fi: 'Minimalistinen',
    en: 'Minimal',
    descFi: 'Rauhallinen: kello, sää ja muutama tärkeä lukema reunaviivakorteissa.',
    descEn: 'Calm: a clock, the weather and a few key readings in outlined cards.',
    icon: Icons.crop_square,
    style: {'card': 'outline', 'radius': 28, 'bg': 'none', 'align': 'center', 'maxWidth': 960},
    slots: [
      DashSlot('bigclock', w2: _full, h2: 4, opts: {'showDate': true, 'bare': true}),
      DashSlot('status_row', w2: _full, h2: 3, count: 3, caps: ['temp', 'humidity', 'power']),
      DashSlot('quick_buttons', w2: _full, h2: 2, count: 5, caps: ['light', 'switch', 'scene']),
      DashSlot('weather', w2: 4, h2: 4),
      DashSlot('climate', w2: 4, h2: 4),
    ],
  ),
  DashTemplate(
    id: 'night',
    fi: 'Tumma yö',
    en: 'Dark night',
    descFi: 'Violetti lasikorttinäkymä: valot, kello, sää ja kamera.',
    descEn: 'A violet glass-card view: lights, clock, weather and a camera.',
    icon: Icons.nightlight_outlined,
    style: {'palette': 'violet', 'card': 'glass', 'radius': 26},
    slots: [
      DashSlot('bigclock', w2: 4, h2: 4, opts: {'greeting': true, 'showDate': true}),
      DashSlot('weather', w2: 4, h2: 4),
      DashSlot('light', w2: 2, h2: 2, count: 6),
      DashSlot('switch', w2: 2, h2: 2, count: 2),
      DashSlot('temp', w2: 2, h2: 2, count: 2, display: 'bignum'),
      DashSlot('power', w2: 4, h2: 4, display: 'gauge_trend'),
      DashSlot('camera', w2: 4, h2: 4),
    ],
  ),
  DashTemplate(
    id: 'light',
    fi: 'Vaalea',
    en: 'Light',
    descFi: 'Raikas vaalea näkymä: lämmitys, valot, mittarit ja sähkön hinta.',
    descEn: 'A fresh light view: heating, lights, gauges and the electricity price.',
    icon: Icons.light_mode_outlined,
    style: {'palette': 'light', 'radius': 20},
    slots: [
      DashSlot('bigclock', w2: 4, h2: 4, opts: {'greeting': true, 'showDate': true}),
      DashSlot('weather', w2: 4, h2: 4),
      DashSlot('climate', w2: 4, h2: 4, count: 2),
      DashSlot('light', w2: 2, h2: 2, count: 4),
      DashSlot('temp', w2: 2, h2: 2, count: 2, display: 'bignum'),
      DashSlot('humidity', w2: 2, h2: 4, display: 'ring'),
      DashSlot('price', w2: 4, h2: 4),
      DashSlot('camera', w2: 4, h2: 4),
    ],
  ),
];

DashTemplate? dashTemplateById(String id) {
  for (final t in dashTemplates) {
    if (t.id == id) return t;
  }
  return null;
}

/// The user's own cards, sorted by capability, ready to fill slots (copies – the originals
/// stay where they are).
class DashPool {
  DashPool(this._byCap, {required this.hasHome, required this.lang});
  final Map<String, List<TileConfig>> _byCap;
  final bool hasHome;
  final String lang;
  final Map<String, int> _used = {};

  /// Capabilities the user has (and how many cards of each).
  Map<String, int> get available => {
    for (final e in _byCap.entries)
      if (e.value.isNotEmpty) e.key: e.value.length,
    if (hasHome && (_byCap['weather'] ?? const []).isEmpty) 'weather': 1,
  };

  /// Up to [n] unused cards of [cap] as fresh copies.
  List<TileConfig> take(String cap, int n) {
    final list = _byCap[cap] ?? const <TileConfig>[];
    final start = _used[cap] ?? 0;
    final out = <TileConfig>[];
    for (var i = start; i < list.length && out.length < n; i++) {
      out.add(_fresh(list[i]));
      _used[cap] = i + 1;
    }
    if (cap == 'weather' && out.isEmpty && hasHome && start == 0) {
      out.add(weatherTileConfig(lang));
      _used[cap] = 1;
    }
    return out;
  }

  static TileConfig _fresh(TileConfig t) {
    final c = t.copy();
    c.id = newId();
    c.feed = null;
    c.lastAlarm = null;
    return c;
  }
}

/// Collects the user's cards of every room, the rooms of [preferPlaceId] first, one card per
/// physical device.
DashPool dashPoolFor(AppState st, {String? preferPlaceId}) {
  final dashboards = [
    ...st.config.dashboards.where((d) => d.placeId == preferPlaceId),
    ...st.config.dashboards.where((d) => d.placeId != preferPlaceId),
  ];
  final byCap = <String, List<TileConfig>>{};
  final seen = <String>{};
  for (final d in dashboards) {
    for (final t in d.tiles) {
      final cap = dashCapOf(t, connectionType: st.connection(t.connectionId)?.type);
      if (cap == null) continue;
      final key = jsonEncode([t.type.name, t.connectionId, t.read, t.unit, t.sensor]);
      if (!seen.add(key)) continue;
      byCap.putIfAbsent(cap, () => []).add(t);
    }
  }
  return DashPool(byCap, hasHome: st.config.energy.home != null, lang: st.lang);
}

/// A template filled with the user's devices.
class DashFill {
  DashFill(this.tiles, this.missing, this.found);
  final List<TileConfig> tiles;

  /// Capabilities some slot asked for and the user does not have (each listed once).
  final List<String> missing;

  /// Device cards that went into the template.
  final int found;
}

TileConfig _content(String card, {String title = '', required int w2, required int h2, Map<String, dynamic>? read}) =>
    TileConfig(type: TileType.value, title: title, w2: w2, h2: h2, read: {'card': card, ...?read});

/// Fills [t] from [pool]: content cards are always made, device slots take what exists and
/// the rest is reported in [DashFill.missing] (and left out, so the layout stays tidy).
DashFill fillTemplate(DashTemplate t, DashPool pool, String lang) {
  final tiles = <TileConfig>[];
  final missing = <String>[];
  var found = 0;
  void miss(String cap) {
    if (!missing.contains(cap)) missing.add(cap);
  }

  void style(TileConfig c, DashSlot s) {
    c.w2 = s.w2;
    c.h2 = s.h2;
    final d = s.display;
    if (d != null && c.type == TileType.value && c.unit.trim().isNotEmpty && c.read['card'] == null) c.display = d;
  }

  for (final s in t.slots) {
    if (s.isContent) {
      tiles.add(_content(
        s.kind,
        title: s.kind == 'heading' ? tr(lang, s.fi ?? '', s.en ?? '') : '',
        w2: s.w2,
        h2: s.h2,
        read: s.opts,
      ));
    } else if (s.isGroup) {
      final kids = <TileConfig>[];
      var round = 0;
      while (kids.length < s.count && round < s.count) {
        var gotAny = false;
        for (final cap in s.caps) {
          if (kids.length >= s.count) break;
          final c = pool.take(cap, 1);
          if (c.isEmpty) continue;
          gotAny = true;
          final k = c.first;
          if (s.kind == 'status_row') {
            k.w2 = 2;
            k.h2 = 2;
            if (k.type == TileType.value && k.read['card'] == null) k.display = 'value';
          } else {
            k.w2 = 1;
            k.h2 = 1;
          }
          kids.add(k);
        }
        if (!gotAny) break;
        round++;
      }
      if (kids.isEmpty) {
        miss(s.caps.first);
        continue;
      }
      found += kids.length;
      final group = _content(s.kind, title: s.kind == 'status_row' ? tr(lang, 'Tilarivi', 'Status row') : tr(lang, 'Pikapainikkeet', 'Quick buttons'), w2: s.w2, h2: s.h2, read: {
        'children': [for (final k in kids) k.id],
      });
      tiles
        ..add(group)
        ..addAll(kids);
    } else {
      final got = pool.take(s.kind, s.count);
      if (got.isEmpty) {
        miss(s.kind);
        continue;
      }
      for (final c in got) {
        style(c, s);
        tiles.add(c);
      }
      found += got.length;
    }
  }
  return DashFill(tiles, missing, found);
}

/// Cards for a dashboard when the user starts from nothing: just a clock and a heading.
Map<String, dynamic> dashStyleOfTemplate(DashTemplate t) => DashStyle.fromJson(t.style).toJson();
