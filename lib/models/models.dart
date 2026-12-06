import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../automation/model.dart';
import '../core/template.dart' show isTruthy;
import '../log/log_def.dart' show LogDef;
import '../rules/price_rules.dart';

export '../rules/price_rules.dart' show PriceRule;
import '../energy/contract.dart';
import '../energy/meters.dart';
import '../energy/smart_heating.dart';
import '../energy/thermostat.dart';
import '../energy/weather.dart';

/// Energy settings of a home: price area, contract, location (weather), meter roles, thermostats.
/// Price area for energy costs and heating plans: set in energy settings, else from the
/// electricity price device, else Finland.
String energyZoneOf(AppConfig c) =>
    c.energy.zone ??
    '${c.connections.where((x) => x.type == 'price').firstOrNull?.settings['zone'] ?? 'FI'}';

/// t168u: "Näytä tuntikeskiarvona" (hourly-billed contracts) – set on the price connection(s).
/// Off (default) = the data's own resolution, 15 min wherever the area publishes it.
bool priceHourlyOf(AppConfig c) =>
    c.connections.any((x) => x.type == 'price' && x.settings['hourly'] == true);

class EnergySettings {
  EnergySettings({
    this.zone,
    this.contract,
    this.home,
    Map<String, MeterInfo>? meters,
    List<ThermostatConfig>? thermostats,
    this.smartHeating,
  }) : meters = meters ?? {},
       thermostats = thermostats ?? [];

  /// Bidding zone ("FI", "SE3"…); null = from the electricity price tile, else FI.
  String? zone;
  ElectricityContract? contract;
  HomeLocation? home;

  /// Power/energy tile id -> role.
  Map<String, MeterInfo> meters;
  List<ThermostatConfig> thermostats;

  /// R194: 'Älykäs lämmitys' (null = not set up).
  SmartHeatingConfig? smartHeating;

  bool get isEmpty =>
      zone == null &&
      contract == null &&
      home == null &&
      meters.isEmpty &&
      thermostats.isEmpty &&
      smartHeating == null;

  Map<String, dynamic> toJson() => {
    'zone': ?zone,
    if (contract != null) 'contract': contract!.toJson(),
    if (home != null) 'home': home!.toJson(),
    if (meters.isNotEmpty)
      'meters': {for (final e in meters.entries) e.key: e.value.toJson()},
    if (thermostats.isNotEmpty)
      'thermostats': [for (final t in thermostats) t.toJson()],
    if (smartHeating != null) 'smartHeating': smartHeating!.toJson(),
  };

  factory EnergySettings.fromJson(Object? j) {
    if (j is! Map) return EnergySettings();
    return EnergySettings(
      zone: j['zone'] as String?,
      contract: j['contract'] is Map
          ? ElectricityContract.fromJson(
              Map<String, dynamic>.from(j['contract'] as Map),
            )
          : null,
      home: HomeLocation.fromJson(j['home']),
      meters: {
        for (final e in (j['meters'] as Map? ?? const {}).entries)
          if (e.value is Map)
            '${e.key}': MeterInfo.fromJson(
              Map<String, dynamic>.from(e.value as Map),
            ),
      },
      thermostats: [
        for (final t in (j['thermostats'] as List? ?? const []))
          if (t is Map) ThermostatConfig.fromJson(Map<String, dynamic>.from(t)),
      ],
      smartHeating: j['smartHeating'] is Map
          ? SmartHeatingConfig.fromJson(j['smartHeating'])
          : null,
    );
  }
}

const _uuid = Uuid();
String newId() => _uuid.v4().substring(0, 8);

Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// A user-defined device/service connection (HTTP API, MQTT broker, ...).
class ConnectionConfig {
  String id;
  String name;
  String type;
  Map<String, dynamic> settings;

  /// Secret values (passwords/tokens). Kept in secure storage, never in prefs.
  Map<String, String> secrets;

  ConnectionConfig({
    String? id,
    required this.name,
    required this.type,
    Map<String, dynamic>? settings,
    Map<String, String>? secrets,
  }) : id = id ?? newId(),
       settings = settings ?? {},
       secrets = secrets ?? {};

  /// Settings + secrets merged (what drivers read).
  Map<String, dynamic> get all => {...settings, ...secrets};

  Map<String, dynamic> toJson({bool includeSecrets = false}) => {
    'id': id,
    'name': name,
    'type': type,
    'settings': settings,
    if (includeSecrets && secrets.isNotEmpty) 'secrets': secrets,
  };

  factory ConnectionConfig.fromJson(Map<String, dynamic> j) => ConnectionConfig(
    id: j['id'] as String?,
    name: (j['name'] ?? '') as String,
    type: (j['type'] ?? 'http') as String,
    settings: _map(j['settings']),
    secrets: _map(j['secrets']).map((k, v) => MapEntry(k, v.toString())),
  );

  ConnectionConfig copy() => ConnectionConfig.fromJson(
    jsonDecode(jsonEncode(toJson(includeSecrets: true))),
  );
}

/// One command to execute: on a connection with a driver-specific spec.
class CommandStep {
  String connectionId;
  Map<String, dynamic> spec;
  int delayMs;

  CommandStep({
    required this.connectionId,
    Map<String, dynamic>? spec,
    this.delayMs = 0,
  }) : spec = spec ?? {};

  Map<String, dynamic> toJson() => {
    'connectionId': connectionId,
    'spec': spec,
    'delayMs': delayMs,
  };

  factory CommandStep.fromJson(Map<String, dynamic> j) => CommandStep(
    connectionId: (j['connectionId'] ?? '') as String,
    spec: _map(j['spec']),
    delayMs: (j['delayMs'] as num?)?.toInt() ?? 0,
  );
}

enum TileType { value, toggle, button, slider, camera, thermostat }

class Threshold {
  double above;
  int color; // ARGB
  Threshold(this.above, this.color);
  Map<String, dynamic> toJson() => {'above': above, 'color': color};
  factory Threshold.fromJson(Map<String, dynamic> j) =>
      Threshold((j['above'] as num).toDouble(), (j['color'] as num).toInt());
}

/// t148u: the trend windows offered on the tile (1 h / 6 h / 24 h / 7 vrk).
const trendRanges = [1, 6, 24, 168];

/// t170u: the price trend windows (see [TileConfig.priceWindow]).
const priceWindows = ['auto', 'today', '24h', '48h', '12h'];

/// t169u: `w2` value for "Koko leveys" – the tile spans the whole row at any window width.
const fullWidthW2 = 99;

/// t169u: tallest tile in half-units (6 grid units).
const maxH2 = 12;

int _clampW2(int v) => v == fullWidthW2 ? v : v.clamp(1, 8);

class TileConfig {
  String id;
  TileType type;
  String title;
  String icon;

  /// t144u: size in HALF grid units (1..8 = 0,5..4), so tiles can be 0,5 / 1,5 / … wide/tall.
  int w2;
  int h2;

  /// t169u: spans the whole row (responsive to the window / screen).
  bool get fullWidth => w2 == fullWidthW2;

  /// Whole-unit view of the size (rounded up), for code that thinks in 1×1 / 2×1 / 2×2.
  int get colSpan => fullWidth ? 4 : (w2 + 1) ~/ 2;
  set colSpan(int v) => w2 = (v * 2).clamp(1, 8);
  int get rowSpan => (h2 + 1) ~/ 2;
  set rowSpan(int v) => h2 = (v * 2).clamp(1, maxH2);

  /// Where the state is read from (value/toggle/slider/camera).
  String? connectionId;
  Map<String, dynamic> read;
  int pollSeconds;

  // display
  String unit;
  int decimals;
  List<Threshold> thresholds;

  /// "0=Off;1=On" style text mapping of raw values.
  String valueMap;

  // toggle
  String onValue;
  CommandStep? onCommand;
  CommandStep? offCommand;

  // button (sequence = shortcut) + slider (single step using {{value}})
  List<CommandStep> commands;
  bool confirm;

  // slider
  double min;
  double max;
  double step;

  // Look (optional): accent colour (ARGB), background image (local file name, synced with the
  // account), scrim opacity (from the image's brightness, keeps text readable), dim when off.
  int? color;
  String? bgImage;
  double bgScrim;
  bool bgDimOff;

  /// Measurement tiles: "Näyttötapa" auto | value | gauge | trend | gauge_trend.
  String display;

  /// Trend length in hours (1, 6, 24, 168 = 7 vrk; t148u chips on the tile).
  int trendHours;

  /// t149u trend chart options: grid auto | none | h (horizontal lines) | full;
  /// y-axis / x-axis labels auto | on | off; dots = point markers. "auto" = shown on ≥2×2 tiles.
  String trendGrid;

  /// t151u / t170u price trend window: auto = "Tänään + huomenna" (tomorrow added as soon as it
  /// is published) | today | 24h (24 h ahead) | 48h (today + tomorrow, tomorrow empty until
  /// published) | 12h (older chip).
  String priceWindow;

  /// t170u "Näytä huomenna kun saatavilla" (default on): off = never past today's midnight.
  bool priceTomorrow;

  /// t303u: bar/trend extras. Defaults match the pre-0.20 look so existing tiles stay the same.
  /// Resolution: auto (connection / published 15 min) | 15min | hourly.
  String priceResolution;

  /// Color mode: auto (bars = relative terciles, trend = absolute thresholds) | relative |
  /// thresholds | fixed.
  String priceColorMode;

  /// Trend line / fixed-color ARGB; null = theme primary.
  int? priceLineColor;

  /// Bar width: auto (fill the window) | thin | medium | wide.
  String priceBarWidth;

  /// t318u (R523): space between bars: none (touching, default – every slot filled) | thin
  /// (1 px) | hour (a hairline between hours, the look before 0.20.5).
  String priceBarGap;

  bool priceShowMinMax;
  bool priceShowNowLine;
  bool priceShowStats;

  /// Y-axis maximum in c/kWh; null = automatic.
  double? priceYMax;

  /// When false, the tile shows prices without VAT or without the seller margin.
  bool priceIncludeVat;
  bool priceIncludeMargin;
  String trendYAxis;
  String trendXAxis;
  bool trendDots;

  /// t150u: [thresholds] blended smoothly between limits ("liukuva") instead of hard steps.
  bool colorSmooth;

  /// Size in grid units (t144u stores half-units internally; read sizes through these).
  /// A full-width tile counts as 4 wide for layout choices (wide / large looks).
  double get wUnits => fullWidth ? 4 : w2 / 2;
  double get hUnits => h2 / 2;

  /// Gauge range; null = automatic from the history.
  double? gaugeMin;
  double? gaugeMax;

  /// Colour lights (t134u): detected capabilities and the last colour for the tile glow:
  /// {'rgb': bool, 'ct': bool, 'bri': bool, 'ctMin': K, 'ctMax': K, 'glow': ARGB}.
  Map<String, dynamic> light;

  /// t143u: a sensor tile (value type): 'leak' | 'door' | 'motion' | 'smoke' | 'vibration'.
  /// The read value is the alarm state (truthy = alarm / open / motion).
  String? sensor;

  /// Optional battery read spec (same connection), %.
  Map<String, dynamic>? battery;

  /// When the sensor last alarmed (ms since epoch).
  int? lastAlarm;

  /// R512 (t315u): random read-only feed topic ("mf-…") on ntfy.molaplan.com where Molaplan
  /// publishes this tile's display state for an iPhone / Scriptable widget. null = off.
  /// Never a PIN or connection secret; "Uusi linkki" replaces it (revokes the old one).
  String? feed;

  /// R592 (t328u): how the consumption of a switchable device is known: 'auto' (from the
  /// device type), 'const' (vakioteho – a fixed power while on) or 'variable' (muuttuva teho –
  /// heat pumps, inverters, chargers: only a measurement counts, never an estimate).
  String powerMode;

  /// R592: nominal power in W of a constant-power device (heater, sauna, pump, lights). While the
  /// device is on, its consumption is estimated as this (shown with ≈, flagged as estimated).
  double? nominalW;

  TileConfig({
    String? id,
    required this.type,
    this.title = '',
    this.icon = 'auto',
    int colSpan = 1,
    int rowSpan = 1,
    int? w2,
    int? h2,
    this.connectionId,
    Map<String, dynamic>? read,
    this.pollSeconds = 10,
    this.unit = '',
    this.decimals = 1,
    List<Threshold>? thresholds,
    this.valueMap = '',
    this.onValue = '',
    this.onCommand,
    this.offCommand,
    List<CommandStep>? commands,
    this.confirm = false,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.color,
    this.bgImage,
    this.bgScrim = 0.45,
    this.bgDimOff = false,
    this.display = 'auto',
    this.trendHours = 1,
    this.trendGrid = 'auto',
    this.priceWindow = 'auto',
    this.priceTomorrow = true,
    this.priceResolution = 'auto',
    this.priceColorMode = 'auto',
    this.priceLineColor,
    this.priceBarWidth = 'auto',
    this.priceBarGap = 'none',
    this.priceShowMinMax = true,
    this.priceShowNowLine = true,
    this.priceShowStats = true,
    this.priceYMax,
    this.priceIncludeVat = true,
    this.priceIncludeMargin = true,
    this.trendYAxis = 'auto',
    this.trendXAxis = 'auto',
    this.trendDots = false,
    this.colorSmooth = false,
    this.gaugeMin,
    this.gaugeMax,
    Map<String, dynamic>? light,
    this.sensor,
    this.battery,
    this.lastAlarm,
    this.feed,
    this.powerMode = 'auto',
    this.nominalW,
  }) : id = id ?? newId(),
       w2 = _clampW2(w2 ?? colSpan * 2),
       h2 = (h2 ?? rowSpan * 2).clamp(1, maxH2),
       light = light ?? {},
       read = read ?? {},
       thresholds = thresholds ?? [],
       commands = commands ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'title': title,
    'icon': icon,
    'w2': w2,
    'h2': h2,
    // Whole units for older apps / bridges that do not know w2/h2.
    'colSpan': colSpan,
    'rowSpan': rowSpan,
    'connectionId': connectionId,
    'read': read,
    'pollSeconds': pollSeconds,
    'unit': unit,
    'decimals': decimals,
    'thresholds': thresholds.map((t) => t.toJson()).toList(),
    'valueMap': valueMap,
    'onValue': onValue,
    'onCommand': onCommand?.toJson(),
    'offCommand': offCommand?.toJson(),
    'commands': commands.map((c) => c.toJson()).toList(),
    'confirm': confirm,
    'min': min,
    'max': max,
    'step': step,
    'color': ?color,
    'bgImage': ?bgImage,
    if (bgImage != null) 'bgScrim': bgScrim,
    if (bgDimOff) 'bgDimOff': true,
    if (display != 'auto') 'display': display,
    if (trendHours != 1) 'trendHours': trendHours,
    if (trendGrid != 'auto') 'trendGrid': trendGrid,
    if (priceWindow != 'auto') 'priceWindow': priceWindow,
    if (!priceTomorrow) 'priceTomorrow': false,
    if (priceResolution != 'auto') 'priceResolution': priceResolution,
    if (priceColorMode != 'auto') 'priceColorMode': priceColorMode,
    'priceLineColor': ?priceLineColor,
    if (priceBarWidth != 'auto') 'priceBarWidth': priceBarWidth,
    if (priceBarGap != 'none') 'priceBarGap': priceBarGap,
    if (!priceShowMinMax) 'priceShowMinMax': false,
    if (!priceShowNowLine) 'priceShowNowLine': false,
    if (!priceShowStats) 'priceShowStats': false,
    'priceYMax': ?priceYMax,
    if (!priceIncludeVat) 'priceIncludeVat': false,
    if (!priceIncludeMargin) 'priceIncludeMargin': false,
    if (trendYAxis != 'auto') 'trendYAxis': trendYAxis,
    if (trendXAxis != 'auto') 'trendXAxis': trendXAxis,
    if (trendDots) 'trendDots': true,
    if (colorSmooth) 'colorSmooth': true,
    'gaugeMin': ?gaugeMin,
    'gaugeMax': ?gaugeMax,
    if (light.isNotEmpty) 'light': light,
    'sensor': ?sensor,
    'battery': ?battery,
    'lastAlarm': ?lastAlarm,
    'feed': ?feed,
    // t354u: always emit, including auto/null, so a sync can tell a clear from an omit.
    'powerMode': powerMode,
    'nominalW': nominalW,
  };

  factory TileConfig.fromJson(Map<String, dynamic> j) => TileConfig(
    id: j['id'] as String?,
    type: TileType.values.firstWhere(
      (t) => t.name == j['type'],
      orElse: () => TileType.value,
    ),
    title: (j['title'] ?? '') as String,
    icon: (j['icon'] ?? 'auto') as String,
    // t144u migration: old configs only have whole units → ×2.
    w2:
        (j['w2'] as num?)?.toInt() ??
        ((j['colSpan'] as num?)?.toInt() ?? 1) * 2,
    h2:
        (j['h2'] as num?)?.toInt() ??
        ((j['rowSpan'] as num?)?.toInt() ?? 1) * 2,
    connectionId: j['connectionId'] as String?,
    read: _map(j['read']),
    pollSeconds: (j['pollSeconds'] as num?)?.toInt() ?? 10,
    unit: (j['unit'] ?? '') as String,
    decimals: (j['decimals'] as num?)?.toInt() ?? 1,
    thresholds: ((j['thresholds'] as List?) ?? [])
        .map((e) => Threshold.fromJson(_map(e)))
        .toList(),
    valueMap: (j['valueMap'] ?? '') as String,
    onValue: (j['onValue'] ?? '') as String,
    onCommand: j['onCommand'] == null
        ? null
        : CommandStep.fromJson(_map(j['onCommand'])),
    offCommand: j['offCommand'] == null
        ? null
        : CommandStep.fromJson(_map(j['offCommand'])),
    commands: ((j['commands'] as List?) ?? [])
        .map((e) => CommandStep.fromJson(_map(e)))
        .toList(),
    confirm: (j['confirm'] ?? false) as bool,
    min: (j['min'] as num?)?.toDouble() ?? 0,
    max: (j['max'] as num?)?.toDouble() ?? 100,
    step: (j['step'] as num?)?.toDouble() ?? 1,
    color: (j['color'] as num?)?.toInt(),
    bgImage: j['bgImage'] as String?,
    bgScrim: (j['bgScrim'] as num?)?.toDouble() ?? 0.45,
    bgDimOff: j['bgDimOff'] == true,
    display:
        const ['value', 'gauge', 'trend', 'gauge_trend', 'ring', 'bignum'].contains(j['display'])
        ? j['display'] as String
        : 'auto',
    trendHours: trendRanges.contains(j['trendHours'])
        ? (j['trendHours'] as num).toInt()
        : 1,
    trendGrid: const ['none', 'h', 'full'].contains(j['trendGrid'])
        ? j['trendGrid'] as String
        : 'auto',
    priceWindow: priceWindows.contains(j['priceWindow'])
        ? j['priceWindow'] as String
        : 'auto',
    priceTomorrow: j['priceTomorrow'] != false,
    priceResolution: const ['15min', 'hourly'].contains(j['priceResolution'])
        ? j['priceResolution'] as String
        : 'auto',
    priceColorMode:
        const ['relative', 'thresholds', 'fixed'].contains(j['priceColorMode'])
        ? j['priceColorMode'] as String
        : 'auto',
    priceLineColor: (j['priceLineColor'] as num?)?.toInt(),
    priceBarWidth: const ['thin', 'medium', 'wide'].contains(j['priceBarWidth'])
        ? j['priceBarWidth'] as String
        : 'auto',
    priceBarGap: const ['thin', 'hour'].contains(j['priceBarGap'])
        ? j['priceBarGap'] as String
        : 'none',
    priceShowMinMax: j['priceShowMinMax'] != false,
    priceShowNowLine: j['priceShowNowLine'] != false,
    priceShowStats: j['priceShowStats'] != false,
    priceYMax: (j['priceYMax'] as num?)?.toDouble(),
    priceIncludeVat: j['priceIncludeVat'] != false,
    priceIncludeMargin: j['priceIncludeMargin'] != false,
    trendYAxis: const ['on', 'off'].contains(j['trendYAxis'])
        ? j['trendYAxis'] as String
        : 'auto',
    trendXAxis: const ['on', 'off'].contains(j['trendXAxis'])
        ? j['trendXAxis'] as String
        : 'auto',
    trendDots: j['trendDots'] == true,
    colorSmooth: j['colorSmooth'] == true,
    gaugeMin: (j['gaugeMin'] as num?)?.toDouble(),
    gaugeMax: (j['gaugeMax'] as num?)?.toDouble(),
    light: j['light'] is Map
        ? Map<String, dynamic>.from(j['light'] as Map)
        : null,
    sensor: j['sensor'] as String?,
    battery: j['battery'] is Map
        ? Map<String, dynamic>.from(j['battery'] as Map)
        : null,
    lastAlarm: (j['lastAlarm'] as num?)?.toInt(),
    feed: j['feed'] is String && (j['feed'] as String).isNotEmpty
        ? j['feed'] as String
        : null,
    powerMode: const ['const', 'variable'].contains(j['powerMode'])
        ? j['powerMode'] as String
        : 'auto',
    nominalW: switch (j['nominalW']) {
      final num v when v > 0 && v.isFinite => v.toDouble(),
      _ => null,
    },
  );

  TileConfig copy() => TileConfig.fromJson(jsonDecode(jsonEncode(toJson())));

  /// Maps a raw value through [valueMap] ("0=Off;1=On").
  String? mapValue(Object? v) {
    if (valueMap.trim().isEmpty || v == null) return null;
    final key = v is double && v == v.roundToDouble()
        ? v.toInt().toString()
        : v.toString();
    for (final part in valueMap.split(RegExp(r'[;\n]'))) {
      final i = part.indexOf('=');
      if (i <= 0) continue;
      if (part.substring(0, i).trim().toLowerCase() ==
          key.trim().toLowerCase()) {
        return part.substring(i + 1).trim();
      }
    }
    return null;
  }

  int? colorFor(Object? v) {
    final d = v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');
    if (d == null || thresholds.isEmpty) return null;
    return thresholdColor(thresholds, d, smooth: colorSmooth);
  }
}

/// t150u: the colour for [d]: hard steps ("value ≥ limit → colour", below the first limit no
/// colour) or, [smooth], blended between neighbouring limits (clamped at both ends).
int? thresholdColor(List<Threshold> list, double d, {bool smooth = false}) {
  if (list.isEmpty || !d.isFinite) return null;
  final s = [...list]..sort((a, b) => a.above.compareTo(b.above));
  if (!smooth) {
    int? c;
    for (final t in s) {
      if (d >= t.above) c = t.color;
    }
    return c;
  }
  // t318u: an "alle X" colour (sentinel limit) is blended from one range-width below X, not from
  // -1e9 (which made everything below X look like X's colour).
  if (s.length >= 2 && (s.first.above <= -1e6 || s.first.above == -1000)) {
    final x = s[1].above;
    final span = s.length >= 3
        ? s[2].above - x
        : (x.abs() * 0.5).clamp(1.0, 1e9);
    s[0] = Threshold(x - (span > 0 ? span : 1), s[0].color);
  }
  if (d <= s.first.above) return s.first.color;
  if (d >= s.last.above) return s.last.color;
  for (var i = 1; i < s.length; i++) {
    final a = s[i - 1], b = s[i];
    if (d <= b.above) {
      final span = b.above - a.above;
      final f = span <= 0 ? 1.0 : (d - a.above) / span;
      return _lerpArgb(a.color, b.color, f);
    }
  }
  return s.last.color;
}

int _lerpArgb(int a, int b, double f) {
  int ch(int sh) {
    final x = (a >> sh) & 0xFF, y = (b >> sh) & 0xFF;
    return ((x + (y - x) * f).round().clamp(0, 255)) << sh;
  }

  return ch(24) | ch(16) | ch(8) | ch(0);
}

/// A named physical site. [bridgeHome] links it to a home bridge when one is available;
/// sites controlled through a cloud API or a reachable address do not need a bridge.
class PlaceConfig {
  PlaceConfig({
    String? id,
    required this.name,
    this.bridgeHome,
    List<String>? lanNets,
    this.lanGateway,
    this.lanSsid,
  }) : id = id ?? newId(),
       lanNets = lanNets ?? [];
  String id;
  String name;
  String? bridgeHome;

  /// MPL-34 "Missä olen": the place's network fingerprint – private /24 prefixes
  /// ("192.168.8"), the default gateway and the Wi-Fi name when the platform tells them.
  /// Learned when this place's devices answer on this device's own LAN, or set by hand.
  List<String> lanNets;
  String? lanGateway;
  String? lanSsid;

  bool get hasLanFingerprint => lanNets.isNotEmpty || lanGateway != null || lanSsid != null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (bridgeHome != null) 'bridgeHome': bridgeHome,
    if (hasLanFingerprint)
      'lan': {
        if (lanNets.isNotEmpty) 'nets': lanNets,
        'gateway': ?lanGateway,
        'ssid': ?lanSsid,
      },
  };

  factory PlaceConfig.fromJson(Map<String, dynamic> j) {
    final lan = j['lan'] is Map ? j['lan'] as Map : const {};
    return PlaceConfig(
      id: j['id'] as String?,
      name: (j['name'] ?? '') as String,
      bridgeHome: j['bridgeHome'] as String?,
      lanNets: [
        for (final n in (lan['nets'] is List ? lan['nets'] as List : const []))
          if (n is String && n.isNotEmpty) n,
      ],
      lanGateway: lan['gateway'] is String ? lan['gateway'] as String : null,
      lanSsid: lan['ssid'] is String ? lan['ssid'] as String : null,
    );
  }
}

class Dashboard {
  String id;
  String name;
  /// Place containing this room/view. Null keeps older unassigned views working.
  String? placeId;
  List<TileConfig> tiles;

  /// Arrangement of the room's cards: responsive grid, horizontal stack, or vertical stack.
  String layout;

  /// Room photo shown as the view's header (v0.7.2, R132): image name in the tile image store
  /// (synced like tile backgrounds) and the scrim that keeps the white title readable.
  String? headerImage;
  double headerScrim;

  /// t172u: 'header' (Otsikkokuva, above the tiles) | 'background' (Koko näkymän tausta, behind
  /// the tiles) with an adjustable dimming overlay [bgDim] (0–0.9, in the theme's surface
  /// colour) and blur [bgBlur] (0–20 px).
  String photoMode;
  double bgDim;
  double bgBlur;
  bool get photoBackground => headerImage != null && photoMode == 'background';

  /// R744 (t358u): the dashboard's look and placement (palette, card style, radius, text size,
  /// background, columns, gap …) – see `DashStyle` in lib/dashboard. Empty = the app's look.
  Map<String, dynamic> style;

  Dashboard({
    String? id,
    required this.name,
    this.placeId,
    List<TileConfig>? tiles,
    this.layout = 'grid',
    this.headerImage,
    this.headerScrim = 0.45,
    this.photoMode = 'header',
    this.bgDim = 0.55,
    this.bgBlur = 6,
    Map<String, dynamic>? style,
  }) : id = id ?? newId(),
       style = style ?? {},
       tiles = tiles ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (placeId != null) 'placeId': placeId,
    if (layout != 'grid') 'layout': layout,
    'headerImage': ?headerImage,
    if (headerImage != null) 'headerScrim': headerScrim,
    if (photoMode != 'header') 'photoMode': photoMode,
    if (photoMode != 'header') 'bgDim': bgDim,
    if (photoMode != 'header') 'bgBlur': bgBlur,
    if (style.isNotEmpty) 'style': style,
    'tiles': tiles.map((t) => t.toJson()).toList(),
  };

  factory Dashboard.fromJson(Map<String, dynamic> j) => Dashboard(
    id: j['id'] as String?,
    name: (j['name'] ?? '') as String,
    placeId: j['placeId'] as String?,
    layout: const {'grid', 'horizontal', 'vertical'}.contains(j['layout'])
        ? j['layout'] as String
        : 'grid',
    headerImage: j['headerImage'] as String?,
    headerScrim: (j['headerScrim'] as num?)?.toDouble() ?? 0.45,
    photoMode: j['photoMode'] == 'background' ? 'background' : 'header',
    bgDim: ((j['bgDim'] as num?)?.toDouble() ?? 0.55).clamp(0, 0.9),
    bgBlur: ((j['bgBlur'] as num?)?.toDouble() ?? 6).clamp(0, 20),
    style: _map(j['style']),
    tiles: ((j['tiles'] as List?) ?? [])
        .map((e) => TileConfig.fromJson(_map(e)))
        .toList(),
  );
}

/// Container cards group existing room cards without duplicating their configuration.
bool isLayoutGroupCard(TileConfig tile) =>
    const {'horizontal_stack', 'vertical_stack', 'grid', 'entities', 'entity_filter', 'conditional', 'status_row', 'quick_buttons'}.contains(tile.read['card']);

bool isConditionalCard(TileConfig tile) => tile.read['card'] == 'conditional';

/// Whether a tile publishes a live state that another dashboard card can observe.
bool tileHasRuntimeState(TileConfig tile) =>
    tile.read['card'] == null &&
    (tile.type != TileType.button || tile.read['activeWhen'] != null) &&
    tile.type != TileType.camera &&
    tile.read.isNotEmpty &&
    !const {'climate', 'weather', 'heating', 'energyflow', 'log'}.contains(tile.read['kind']);

/// Whether a conditional dashboard card should currently be visible for [value].
bool conditionalCardMatches(TileConfig tile, Object? value, {String? onValue}) {
  if (!isConditionalCard(tile) || value == null) return false;
  return switch (tile.read['conditionOp']) {
    'off' => !isTruthy(value, onValue: onValue),
    'equals' => '${tile.read['conditionValue'] ?? ''}'.trim().toLowerCase() == '$value'.trim().toLowerCase(),
    _ => isTruthy(value, onValue: onValue),
  };
}

/// Whether a child should appear in an Entity Filter card for its current state.
bool entityFilterCardMatches(TileConfig tile, Object? value, {String? onValue}) {
  if (tile.read['card'] != 'entity_filter') return false;
  final state = '$value'.trim().toLowerCase();
  if (value == null || state.isEmpty || const {'unknown', 'unavailable', 'none', 'null'}.contains(state)) {
    return tile.read['stateFilter'] != 'on' && tile.read['stateFilter'] != 'off';
  }
  return switch (tile.read['stateFilter']) {
    'on' => isTruthy(value, onValue: onValue),
    'off' => !isTruthy(value, onValue: onValue),
    _ => true,
  };
}

List<String> layoutGroupChildren(TileConfig tile) => [
  if (tile.read['children'] is List)
    for (final id in tile.read['children'] as List)
      if (id is String) id,
];

class AppConfig {
  static const formatVersion = 1;
  List<ConnectionConfig> connections;
  List<Dashboard> dashboards;
  List<PlaceConfig> places;

  /// 'auto' (device language) or one of fi, en, sv, et, es.
  String language;
  bool onboardingDone;

  /// This device acts as the home bridge for remote access.
  bool bridgeMode;

  /// t211u: an unattended Android bridge installs new releases by itself (opt-in).
  bool bridgeAutoUpdate;

  /// R769 (t364u): this device has been signed in to the account (device-local, not synced). When
  /// the sign-in is gone without a deliberate sign-out (browser/home-screen app data cleared, the
  /// session expired) Settings says so instead of silently not syncing.
  bool accountSignedBefore;

  /// Custom relay (null = Molaplan's own relay).
  String? relayUrl;

  /// Camera refresh over the remote link (seconds, throttled).
  int remoteCameraSeconds;

  /// Last automatic update check (ms since epoch) and a version the user chose to skip.
  int? updateCheckedAt;
  String? updateSkip;

  /// R703: check for new versions by itself (on) and, on Windows, also install them without asking (off).
  bool updateAuto;
  bool updateAutoInstall;

  /// Price-based automations (run on the home bridge).
  List<PriceRule> rules;
  EnergySettings energy;

  /// "Edistyneet": shows technical settings (raw connection types, payloads, JSON paths…). Off for beginners.
  bool advanced;

  /// "Lukitse näkymä": the control view hides edit/settings/add (device-local, e.g. a customer's tablet).
  bool viewLocked;

  /// "Laattakoko": small / normal / large dashboard tiles.
  String tileDensity;

  /// R749 (t358u): the room this device opens first ("Oletusnäkymä"); null = all places.
  /// Device-local (a wall tablet and a phone start in different views).
  String? startView;

  /// R751 (t360u): the account's look (`DashStyle` JSON): the default for every room that has no
  /// look of its own, on every device (web, Windows, Android). Synced with the account.
  Map<String, dynamic> accountStyle;

  /// R752 (t360u): this device follows the account's look (default). Off = it uses [deviceStyle].
  /// Both are device-local.
  bool followAccountStyle;

  /// R757 (t361u): the one-time "Valitse ulkoasu" prompt has been answered on this device.
  bool lookPromptDone;
  Map<String, dynamic> deviceStyle;

  /// t162u: "Teema" of THIS device: light / dark / system / sun ('' = not chosen here,
  /// use [defaultTheme]). Device-local, never overwritten by account sync.
  String theme;

  /// The last theme chosen on any device; synced to the account so a new device starts
  /// with it.
  String defaultTheme;

  /// t131u: hide LAN-only tiles while away from home (off by default – they're greyed instead).
  bool hideAwayTiles;

  /// R625 (t334u): device-local. In the browser, hide tiles that cannot be used there
  /// (no path, or offline longer than the grace period). Default on. Native apps ignore this.
  bool autoHideBrowserTiles;

  /// R624 (t334u): device-local per-tile browser visibility: tile id → 'always' | 'auto'.
  Map<String, String> tileBrowserVisibility;

  /// t134u: saved light colours: '#RRGGBB' or 'K2700' (white temperature).
  List<String> favoriteColors;

  /// Own names for devices the network scan found (key: MAC or IP).
  Map<String, String> scanNames;

  /// User-facing names for registered home bridges, keyed by their stable home id.
  Map<String, String> bridgeNames;

  /// v0.7.0: scenes, automations, scripts and push settings (synced with the account).
  AutomationSettings automation;

  /// Device-local (v0.7.0): run automations on this device when there is no home bridge; show
  /// push notifications in this app; Windows: closing the window keeps Molaplan in the tray.
  bool autoLocal;
  bool notifyInApp;
  bool trayOnClose;

  /// R585 (t327u): device-local. Off = successful data fetches go only to the
  /// log; the tablet notifies only when a fetch keeps failing.
  bool notifyFetchSuccess;

  /// Device-local (v0.7.2, R132): subtle animations (off = calmer / lighter on slow tablets) and
  /// the clock + weather strip at the top of the home screen.
  bool animations;
  bool homeStrip;

  /// R480 (t312u): user-built logs and trends ("Lokit ja trendit"). The definitions sync with
  /// the account; the collected data stays on each device (lib/log/).
  List<LogDef> logs;

  /// R780 (t371): deletion marks of the synced setup ('c:'/'t:'/'d:'/'p:' + id → ms since epoch), see
  /// lib/account/tombstones.dart. A deleted item stays deleted on every device and after a restart.
  Map<String, int> deleted;

  /// MPL-34: where a moved card belongs ("t:`<tileId>`" → "`<roomId>`@`<ms>`"). Synced, so a merge or an
  /// older device that still holds the card in its previous room cannot bring it back there.
  Map<String, String> moved;

  AppConfig({
    List<ConnectionConfig>? connections,
    List<Dashboard>? dashboards,
    List<PlaceConfig>? places,
    this.language = 'auto',
    this.onboardingDone = false,
    this.bridgeMode = false,
    this.bridgeAutoUpdate = false,
    this.accountSignedBefore = false,
    this.relayUrl,
    this.remoteCameraSeconds = 2,
    this.updateCheckedAt,
    this.updateSkip,
    this.updateAuto = true,
    this.updateAutoInstall = false,
    List<PriceRule>? rules,
    EnergySettings? energy,
    this.advanced = false,
    this.viewLocked = false,
    this.tileDensity = 'normal',
    this.startView,
    Map<String, dynamic>? accountStyle,
    this.followAccountStyle = true,
    this.lookPromptDone = false,
    Map<String, dynamic>? deviceStyle,
    this.theme = '',
    this.defaultTheme = 'dark',
    this.hideAwayTiles = false,
    this.autoHideBrowserTiles = true,
    Map<String, String>? tileBrowserVisibility,
    List<String>? favoriteColors,
    Map<String, String>? scanNames,
    Map<String, String>? bridgeNames,
    AutomationSettings? automation,
    this.autoLocal = true,
    this.notifyInApp = true,
    this.trayOnClose = true,
    this.notifyFetchSuccess = false,
    this.animations = true,
    this.homeStrip = true,
    List<LogDef>? logs,
    Map<String, int>? deleted,
    Map<String, String>? moved,
  }) : logs = logs ?? [],
       deleted = deleted ?? {},
       moved = moved ?? {},
       accountStyle = accountStyle ?? {},
       deviceStyle = deviceStyle ?? {},
       automation = automation ?? AutomationSettings(),
       favoriteColors =
           favoriteColors ??
           ['#FF8A3D', '#FFD166', '#4D96FF', '#C77DFF', 'K2700', 'K5000'],
       scanNames = scanNames ?? {},
       bridgeNames = bridgeNames ?? {},
       tileBrowserVisibility = tileBrowserVisibility ?? {},
       rules = rules ?? [],
       energy = energy ?? EnergySettings(),
       connections = connections ?? [],
       dashboards = dashboards ?? [],
       places = places ?? [];

  Map<String, dynamic> toJson({bool includeSecrets = false}) => {
    'app': 'molaplan',
    'formatVersion': formatVersion,
    'language': language,
    'onboardingDone': onboardingDone,
    if (bridgeMode) 'bridgeMode': true,
    if (bridgeAutoUpdate) 'bridgeAutoUpdate': true,
    if (accountSignedBefore) 'accountSignedBefore': true,
    if (advanced) 'advanced': true,
    if (viewLocked) 'viewLocked': true,
    if (tileDensity != 'normal') 'tileDensity': tileDensity,
    'startView': ?startView,
    if (accountStyle.isNotEmpty) 'accountStyle': accountStyle,
    if (!followAccountStyle) 'followAccountStyle': false,
    if (lookPromptDone) 'lookPromptDone': true,
    if (deviceStyle.isNotEmpty) 'deviceStyle': deviceStyle,
    if (theme.isNotEmpty) 'theme': theme,
    if (defaultTheme != 'dark') 'defaultTheme': defaultTheme,
    if (hideAwayTiles) 'hideAwayTiles': true,
    if (!autoHideBrowserTiles) 'autoHideBrowserTiles': false,
    if (tileBrowserVisibility.isNotEmpty)
      'tileBrowserVisibility': tileBrowserVisibility,
    'favoriteColors': favoriteColors,
    if (scanNames.isNotEmpty) 'scanNames': scanNames,
    if (bridgeNames.isNotEmpty) 'bridgeNames': bridgeNames,
    'automation': automation.toJson(),
    if (!autoLocal) 'autoLocal': false,
    if (!notifyInApp) 'notifyInApp': false,
    if (!trayOnClose) 'trayOnClose': false,
    if (notifyFetchSuccess) 'notifyFetchSuccess': true,
    if (!animations) 'animations': false,
    if (!homeStrip) 'homeStrip': false,
    'relayUrl': ?relayUrl,
    if (remoteCameraSeconds != 2) 'remoteCameraSeconds': remoteCameraSeconds,
    'updateCheckedAt': ?updateCheckedAt,
    'updateSkip': ?updateSkip,
    if (!updateAuto) 'updateAuto': false,
    if (updateAutoInstall) 'updateAutoInstall': true,
    'connections': connections
        .map((c) => c.toJson(includeSecrets: includeSecrets))
        .toList(),
    if (places.isNotEmpty) 'places': [for (final p in places) p.toJson()],
    'dashboards': dashboards.map((d) => d.toJson()).toList(),
    if (rules.isNotEmpty) 'rules': rules.map((r) => r.toJson()).toList(),
    if (!energy.isEmpty) 'energy': energy.toJson(),
    if (logs.isNotEmpty) 'logs': [for (final l in logs) l.toJson()],
    if (deleted.isNotEmpty) 'deleted': deleted,
    if (moved.isNotEmpty) 'moved': moved,
  };

  factory AppConfig.fromJson(Map<String, dynamic> j) {
    if (j['app'] != null && j['app'] != 'molaplan') {
      throw const FormatException('Not a Molaplan configuration file');
    }
    return AppConfig(
      language: (j['language'] ?? 'auto') as String,
      onboardingDone: (j['onboardingDone'] ?? false) as bool,
      bridgeMode: (j['bridgeMode'] ?? false) as bool,
      bridgeAutoUpdate: j['bridgeAutoUpdate'] == true,
      accountSignedBefore: j['accountSignedBefore'] == true,
      advanced: j['advanced'] == true,
      viewLocked: j['viewLocked'] == true,
      tileDensity: const ['small', 'large'].contains(j['tileDensity'])
          ? j['tileDensity'] as String
          : 'normal',
      startView: j['startView'] as String?,
      accountStyle: (j['accountStyle'] as Map?)?.cast<String, dynamic>(),
      followAccountStyle: j['followAccountStyle'] != false,
      lookPromptDone: j['lookPromptDone'] == true,
      deviceStyle: (j['deviceStyle'] as Map?)?.cast<String, dynamic>(),
      theme: themeChoices.contains(j['theme']) ? j['theme'] as String : '',
      defaultTheme: themeChoices.contains(j['defaultTheme'])
          ? j['defaultTheme'] as String
          : 'dark',
      hideAwayTiles: j['hideAwayTiles'] == true,
      autoHideBrowserTiles: j['autoHideBrowserTiles'] != false,
      tileBrowserVisibility: {
        for (final e in _map(j['tileBrowserVisibility'] ?? const {}).entries)
          e.key: '${e.value}',
      },
      favoriteColors: j['favoriteColors'] is List
          ? [for (final c in j['favoriteColors'] as List) '$c']
          : null,
      scanNames: {
        for (final e in _map(j['scanNames'] ?? const {}).entries)
          e.key: '${e.value}',
      },
      bridgeNames: {
        for (final e in _map(j['bridgeNames'] ?? const {}).entries)
          e.key: '${e.value}',
      },
      automation: AutomationSettings.fromJson(j['automation']),
      autoLocal: j['autoLocal'] != false,
      notifyInApp: j['notifyInApp'] != false,
      trayOnClose: j['trayOnClose'] != false,
      notifyFetchSuccess: j['notifyFetchSuccess'] == true,
      animations: j['animations'] != false,
      homeStrip: j['homeStrip'] != false,
      relayUrl: j['relayUrl'] as String?,
      remoteCameraSeconds: (j['remoteCameraSeconds'] as num?)?.toInt() ?? 2,
      updateCheckedAt: (j['updateCheckedAt'] as num?)?.toInt(),
      updateSkip: j['updateSkip'] as String?,
      updateAuto: j['updateAuto'] != false,
      updateAutoInstall: j['updateAutoInstall'] == true,
      connections: ((j['connections'] as List?) ?? [])
          .map((e) => clearPlaceholderHost(ConnectionConfig.fromJson(_map(e))))
          .toList(),
      dashboards: ((j['dashboards'] as List?) ?? [])
          .map((e) => Dashboard.fromJson(_map(e)))
          .toList(),
      places: ((j['places'] as List?) ?? [])
          .map((e) => PlaceConfig.fromJson(_map(e)))
          .toList(),
      rules: ((j['rules'] as List?) ?? [])
          .map((e) => PriceRule.fromJson(_map(e)))
          .toList(),
      energy: EnergySettings.fromJson(j['energy']),
      logs: [
        for (final l in (j['logs'] is List ? j['logs'] as List : const []))
          ?LogDef.fromJson(l),
      ],
      deleted: {
        if (j['deleted'] is Map)
          for (final e in (j['deleted'] as Map).entries)
            if (e.value is num) '${e.key}': (e.value as num).toInt(),
      },
      moved: {
        if (j['moved'] is Map)
          for (final e in (j['moved'] as Map).entries)
            if (e.value is String) '${e.key}': e.value as String,
      },
    );
  }
}

/// t156u: addresses that only ever came from our own example seed / form hints. A device that
/// still carries one never was set up by the user, so the address is cleared and the user is
/// asked for the real one (settings['needsHost']). Runs once per connection.
const placeholderHosts = {'192.168.1.60', '192.168.1.70'};
const exampleConnectionNames = {
  'IV-kone (Modbus)',
  'Ventilation unit (Modbus)',
  'ESP32-kamera',
  'ESP32 camera',
  'Home Assistant',
};

bool isPlaceholderHost(Object? v) {
  if (v is! String || v.isEmpty) return false;
  final h = Uri.tryParse(v.contains('://') ? v : 'http://$v')?.host ?? v;
  return placeholderHosts.contains(h);
}

ConnectionConfig clearPlaceholderHost(ConnectionConfig c) {
  if (c.settings['placeholderChecked'] == true || c.settings['demo'] == true) {
    return c;
  }
  final example = exampleConnectionNames.contains(c.name);
  var cleared = false;
  for (final k in const ['host', 'baseUrl', 'address']) {
    final v = c.settings[k];
    if (!isPlaceholderHost(v)) continue;
    // Our seed put 192.168.1.60 on a Modbus device and 192.168.1.70 on the example camera; a
    // user's own device with one of these is only touched when it is still the example one.
    final fromSeed =
        example ||
        (c.type == 'modbus' && (v as String).contains('192.168.1.60'));
    if (!fromSeed) continue;
    c.settings.remove(k);
    cleared = true;
  }
  if (cleared) {
    c.settings['needsHost'] = true;
    c.settings['placeholderChecked'] = true;
  }
  return c;
}

/// t162u: the theme options (Vaalea / Tumma / Automaattinen: järjestelmä tai aurinko).
const themeChoices = ['light', 'dark', 'system', 'sun'];
