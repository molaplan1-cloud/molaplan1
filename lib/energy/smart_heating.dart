/// 'Älykäs lämmitys' (R194, t187u/t188u): a site survey, recommended settings per heating type,
/// templates (cheapest hours, skip expensive hours, weather-based pre-heating, holiday mode), a
/// fireplace mode and safety limits. Runs on the home bridge ([SmartHeatingRunner]) next to the
/// price rules and thermostats, so it works with every app closed. Prices come from the shared
/// [PriceService] cache (fetched once, used by everything), the forecast from [WeatherService].
library;

import 'dart:async';
import 'dart:math' as math;

import '../models/models.dart';
import '../prices/prices.dart';
import 'contract.dart';
import 'heat_runner.dart';
import 'heating_explain.dart';
import 'heating_plan.dart';
import 'thermostat.dart';
import 'weather.dart';

// ------------------------------------------------------------------ heating types

class HeatingTypeInfo {
  const HeatingTypeInfo(
    this.id, {
    required this.fi,
    required this.en,
    required this.space,
    required this.template,
    required this.fullHours,
    required this.minHours,
    required this.maxOff,
    required this.skipHours,
    required this.planPreset,
    required this.whyFi,
    required this.whyEn,
  });
  final String id;
  final String fi;
  final String en;

  /// Heats the rooms (false: domestic hot water only).
  final bool space;

  /// Recommended template.
  final String template;

  /// Full-power hours a day at the design temperature (−25 °C), average insulation.
  final double fullHours;
  final int minHours;

  /// How long it may stay off in one go (h), average insulation, 1.5 °C allowed swing.
  final double maxOff;

  /// Most expensive hours skipped a day ('skip_expensive').
  final int skipHours;

  /// Heating plan preset for thermostat-controlled loads ('weather').
  final String planPreset;
  final String whyFi;
  final String whyEn;
}

const heatingTypes = [
  HeatingTypeInfo(
    'concrete_floor',
    fi: 'Varaava lattialämmitys (betoni)',
    en: 'Storage floor heating (concrete)',
    space: true,
    template: 'weather',
    fullHours: 12,
    minHours: 2,
    maxOff: 12,
    skipHours: 8,
    planPreset: 'eco',
    whyFi: 'Betonilaatta varaa lämpöä pitkään: lämmitys keskitetään päivän halvimpiin tunteihin, ja tuntimäärä seuraa sääennustetta.',
    whyEn: 'A concrete slab stores heat for a long time: heating is moved to the cheapest hours, and the number of hours follows the forecast.',
  ),
  HeatingTypeInfo(
    'light_floor',
    fi: 'Kevyt lattialämmitys',
    en: 'Light floor heating',
    space: true,
    template: 'skip_expensive',
    fullHours: 20,
    minHours: 4,
    maxOff: 2,
    skipHours: 4,
    planPreset: 'balanced',
    whyFi: 'Kevyt lattia varaa vähän: ohitetaan päivän kalleimmat tunnit, mutta katko on lyhyt.',
    whyEn: 'A light floor stores little heat: the most expensive hours are skipped, with short breaks only.',
  ),
  HeatingTypeInfo(
    'radiator',
    fi: 'Suorat sähköpatterit',
    en: 'Direct electric radiators',
    space: true,
    template: 'skip_expensive',
    fullHours: 20,
    minHours: 4,
    maxOff: 1,
    skipHours: 3,
    planPreset: 'balanced',
    whyFi: 'Patterit eivät varaa lämpöä: vain kalleimmat tunnit ohitetaan, yksi tunti kerrallaan.',
    whyEn: 'Radiators do not store heat: only the most expensive hours are skipped, one hour at a time.',
  ),
  HeatingTypeInfo(
    'ilp',
    fi: 'Ilmalämpöpumppu',
    en: 'Air-source heat pump',
    space: true,
    template: 'weather',
    fullHours: 20,
    minHours: 4,
    maxOff: 2,
    skipHours: 3,
    planPreset: 'comfort',
    whyFi: 'Ilmalämpöpumppu toimii parhaiten tasaisella lämmöllä: tavoitelämpö nousee hieman ennen kallista tai kylmää jaksoa ja laskee kalliina tunteina.',
    whyEn: 'A heat pump works best at an even temperature: the target rises a little before expensive or cold spells and drops in expensive hours.',
  ),
  HeatingTypeInfo(
    'gshp',
    fi: 'Maalämpöpumppu',
    en: 'Ground-source heat pump',
    space: true,
    template: 'skip_expensive',
    fullHours: 18,
    minHours: 4,
    maxOff: 3,
    skipHours: 5,
    planPreset: 'eco',
    whyFi: 'Maalämpö ja vesikiertoinen lämmitys varaavat jonkin verran: kalleimmat tunnit ohitetaan enintään muutaman tunnin katkoina.',
    whyEn: 'Ground-source heat with water circulation stores some heat: the most expensive hours are skipped in breaks of a few hours at most.',
  ),
  HeatingTypeInfo(
    'water_heater',
    fi: 'Käyttövesi',
    en: 'Domestic hot water',
    space: false,
    template: 'cheapest',
    fullHours: 4,
    minHours: 2,
    maxOff: 22,
    skipHours: 8,
    planPreset: 'eco',
    whyFi: 'Käyttövesi lämmitetään päivän halvimpina tunteina, halutessa tietyllä aikavälillä tai valmiiksi kelloon mennessä. Anturi on valinnainen: ilman sitä ohjaus on pelkkä kellonaika.',
    whyEn: 'Domestic hot water is heated in the cheapest hours of the day, optionally in a time window or ready by a clock time. A sensor is optional: without one the control is time-based only.',
  ),
];

HeatingTypeInfo heatingType(String? id) => heatingTypes.firstWhere((t) => t.id == id, orElse: () => heatingTypes[2]);

/// 'price_weather' (MPL-40, "Hinta ja sää"): the most expensive hours are skipped like
/// 'skip_expensive', but fewer and in shorter breaks when the forecast is cold, and the slots before
/// a skipped block or a cold spell pre-heat. Old bridges do not know it and use the recommendation.
const heatingTemplates = ['cheapest', 'skip_expensive', 'weather', 'price_weather'];

// ------------------------------------------------------------------ survey + config

class SiteSurvey {
  SiteSurvey({
    List<String>? types,
    this.insulation = 'average',
    this.area = 120,
    this.swing = 1.5,
    this.fireplace = false,
  }) : types = types ?? [];

  /// Heating types in the home (ids of [heatingTypes]).
  List<String> types;

  /// 'poor' | 'average' | 'good'
  String insulation;

  /// Heated floor area m².
  double area;

  /// Allowed temperature swing (°C) around the comfort temperature.
  double swing;

  /// A fireplace / storing stove (supplementary heat, not controlled).
  bool fireplace;

  double get insulationFactor => switch (insulation) {
    'poor' => 1.25,
    'good' => 0.75,
    _ => 1.0,
  };

  /// Good insulation keeps the heat longer.
  double get holdFactor => switch (insulation) {
    'poor' => 0.75,
    'good' => 1.5,
    _ => 1.0,
  };

  /// Heat loss W/m² at the design temperature (rough, for the energy estimate).
  double get lossWm2 => switch (insulation) {
    'poor' => 60,
    'good' => 25,
    _ => 40,
  };

  Map<String, dynamic> toJson() => {
    'types': types,
    'insulation': insulation,
    'area': area,
    'swing': swing,
    'fireplace': fireplace,
  };

  factory SiteSurvey.fromJson(Object? j) {
    if (j is! Map) return SiteSurvey();
    return SiteSurvey(
      types: [for (final t in (j['types'] as List? ?? const [])) '$t'],
      insulation: const ['poor', 'average', 'good'].contains(j['insulation']) ? '${j['insulation']}' : 'average',
      area: (j['area'] as num?)?.toDouble() ?? 120,
      swing: ((j['swing'] as num?)?.toDouble() ?? 1.5).clamp(0.5, 4.0),
      fireplace: j['fireplace'] == true,
    );
  }
}

/// One heating device controlled by smart heating.
class HeatLoad {
  HeatLoad({
    String? id,
    this.name = '',
    required this.type,
    this.control = 'switch',
    this.tileId,
    this.thermostatId,
    this.sensorTileId,
    this.template,
    this.hours,
    this.skipHours,
    this.maxOffHours,
    this.comfort = 21,
    this.fireplace,
    this.enabled = true,
    this.tempControl = false,
    this.hysteresis = 0.5,
    this.expensiveDrop = 0,
    this.cheapBoost = 0,
    this.fallback = 'price',
    this.minOnMinutes = 0,
    this.minOffMinutes = 0,
    this.priceLimit,
    this.home,
    this.placeId,
    this.waterTarget,
    this.waterMin,
    this.windowStart,
    this.windowEnd,
    this.readyByHour,
    this.legionellaWeekday,
    this.legionellaHour = 3,
    this.legionellaTemp = 65,
    this.maxPriceCap,
    this.minHeatMinutes = 0,
    this.powerKw,
    this.dhwHigh,
    this.dhwLow,
  }) : id = id ?? newId();
  String id;
  String name;
  String type;

  /// 'switch' (relay / plug), 'thermostat' (a Molaplan thermostat) or 'setpoint' (a heat pump or
  /// water-heater entity whose target is set high or low by the price).
  String control;
  String? tileId;
  String? thermostatId;

  /// Room temperature for the safety limits and the comfort cap (switch loads).
  String? sensorTileId;

  /// null = the recommendation for the site.
  String? template;
  int? hours;
  int? skipHours;
  double? maxOffHours;

  /// Comfort temperature (switch loads with a sensor; thermostats use their own setpoint).
  double comfort;

  /// Lowered in fireplace mode (null = space heating yes, water heater no).
  bool? fireplace;
  bool enabled;

  /// R610: temperature control (switch loads with a room sensor): [comfort] is the setpoint and the
  /// relay follows the measured temperature with a deadband of [hysteresis] °C. The price rules only
  /// shift the setpoint: lowered by [expensiveDrop] in the expensive hours, raised by [cheapBoost]
  /// in the cheap ones (0 = not used).
  bool tempControl;
  double hysteresis;
  double expensiveDrop;
  double cheapBoost;

  /// What a temperature-controlled load does while its sensor is silent: 'price' (follow the price
  /// schedule), 'on' or 'off'.
  String fallback;

  /// R611: shortest time a relay stays on / off after a change (0 = no limit). Safety limits and a
  /// manual override ignore them.
  int minOnMinutes;
  int minOffMinutes;

  /// R634: 'Hintaraja' mode: on while the total price of the hour is at or under this limit (c/kWh).
  /// null = not used. Exclusive with [tempControl] (the wizard and the mode picker clear the other).
  double? priceLimit;

  /// R635: the home bridge (home id) that runs this program. null = the bridge this device is
  /// paired to (or is), as before; the app stamps it when the account has two or more bridges.
  String? home;

  /// Physical location using this program. Independent from [home], which chooses its runner.
  String? placeId;

  /// R720: domestic hot water (type `water_heater`). All of these are optional: an existing
  /// program without them keeps the previous time-based behaviour.

  /// Target water temperature (°C). With a sensor, heating stops once this is reached.
  double? waterTarget;

  /// Safety floor (°C). With a sensor, heating is forced on below this, regardless of price.
  double? waterMin;

  /// Time window for cheap-hour heating (start hour 0–23, end hour 0–23, end may be the next
  /// morning). Both null = the whole day.
  int? windowStart;
  int? windowEnd;

  /// Water should be ready by this clock hour (0–23). The cheapest hours are taken from the
  /// 24 h that end then. null = the calendar day, as before.
  int? readyByHour;

  /// R721: weekly legionella cycle. ISO weekday 1=Mon … 7=Sun; null = off.
  int? legionellaWeekday;
  int legionellaHour;
  double legionellaTemp;

  /// R721: skip hours over this cap (c/kWh) unless the day's forced minimum heating time is unmet.
  double? maxPriceCap;
  int minHeatMinutes;

  /// R721: heater power (kW) for the day's cost estimate. null = not shown.
  double? powerKw;

  /// R721: heat-pump / water-heater setpoints (°C) when [control] is `setpoint`: high in cheap
  /// hours, low in expensive ones. null = use [waterTarget] / [waterMin] (or 55 / 45).
  double? dhwHigh;
  double? dhwLow;

  /// The control mode shown first: 'temp' (temperature control), 'price' (price limit) or
  /// 'hours' (the cheapest hours, also the price templates).
  String get mode => tempControl ? 'temp' : (priceLimit != null ? 'price' : 'hours');

  /// What the device is, for telling two programs on the same device apart.
  String? get deviceKey => control == 'thermostat'
      ? (thermostatId == null ? null : 'th:$thermostatId')
      : (tileId == null ? null : 'tile:$tileId');

  HeatingTypeInfo get info => heatingType(type);
  bool get followsFireplace => fireplace ?? info.space;

  /// Domestic hot water (käyttövesi / varaaja / boileri).
  bool get isDhw => type == 'water_heater';

  /// Default target / floor used when a new DHW program is created, or when a setpoint is written
  /// and the user has not set their own values.
  double get dhwTargetOr => waterTarget ?? 55;
  double get dhwMinOr => waterMin ?? 45;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'control': control,
    'tileId': ?tileId,
    'thermostatId': ?thermostatId,
    'sensorTileId': ?sensorTileId,
    'template': ?template,
    'hours': ?hours,
    'skipHours': ?skipHours,
    'maxOffHours': ?maxOffHours,
    'comfort': comfort,
    'fireplace': ?fireplace,
    'enabled': enabled,
    if (tempControl) 'tempControl': true,
    if (hysteresis != 0.5) 'hysteresis': hysteresis,
    if (expensiveDrop != 0) 'expensiveDrop': expensiveDrop,
    if (cheapBoost != 0) 'cheapBoost': cheapBoost,
    if (fallback != 'price') 'fallback': fallback,
    if (minOnMinutes != 0) 'minOnMinutes': minOnMinutes,
    if (minOffMinutes != 0) 'minOffMinutes': minOffMinutes,
    'priceLimit': ?priceLimit,
    'home': ?home,
    'placeId': ?placeId,
    'waterTarget': ?waterTarget,
    'waterMin': ?waterMin,
    'windowStart': ?windowStart,
    'windowEnd': ?windowEnd,
    'readyByHour': ?readyByHour,
    'legionellaWeekday': ?legionellaWeekday,
    if (legionellaHour != 3) 'legionellaHour': legionellaHour,
    if (legionellaTemp != 65) 'legionellaTemp': legionellaTemp,
    'maxPriceCap': ?maxPriceCap,
    if (minHeatMinutes != 0) 'minHeatMinutes': minHeatMinutes,
    'powerKw': ?powerKw,
    'dhwHigh': ?dhwHigh,
    'dhwLow': ?dhwLow,
  };

  factory HeatLoad.fromJson(Map<String, dynamic> j) => HeatLoad(
    id: j['id'] as String?,
    name: '${j['name'] ?? ''}',
    type: '${j['type'] ?? 'radiator'}',
    control: const ['thermostat', 'setpoint'].contains(j['control']) ? '${j['control']}' : 'switch',
    tileId: j['tileId'] as String?,
    thermostatId: j['thermostatId'] as String?,
    sensorTileId: j['sensorTileId'] as String?,
    template: heatingTemplates.contains(j['template']) ? '${j['template']}' : null,
    hours: (j['hours'] as num?)?.toInt(),
    skipHours: (j['skipHours'] as num?)?.toInt(),
    maxOffHours: (j['maxOffHours'] as num?)?.toDouble(),
    comfort: (j['comfort'] as num?)?.toDouble() ?? 21,
    fireplace: j['fireplace'] as bool?,
    enabled: j['enabled'] != false,
    tempControl: j['tempControl'] == true,
    hysteresis: ((j['hysteresis'] as num?)?.toDouble() ?? 0.5).clamp(0.1, 5.0),
    expensiveDrop: ((j['expensiveDrop'] as num?)?.toDouble() ?? 0).clamp(0.0, 10.0),
    cheapBoost: ((j['cheapBoost'] as num?)?.toDouble() ?? 0).clamp(0.0, 10.0),
    fallback: const ['price', 'on', 'off'].contains(j['fallback']) ? '${j['fallback']}' : 'price',
    minOnMinutes: ((j['minOnMinutes'] as num?)?.toInt() ?? 0).clamp(0, 240),
    minOffMinutes: ((j['minOffMinutes'] as num?)?.toInt() ?? 0).clamp(0, 240),
    priceLimit: (j['priceLimit'] as num?)?.toDouble(),
    home: (j['home'] is String && (j['home'] as String).isNotEmpty) ? j['home'] as String : null,
    placeId: (j['placeId'] is String && (j['placeId'] as String).isNotEmpty) ? j['placeId'] as String : null,
    waterTarget: (j['waterTarget'] as num?)?.toDouble(),
    waterMin: (j['waterMin'] as num?)?.toDouble(),
    windowStart: ((j['windowStart'] as num?)?.toInt())?.clamp(0, 23),
    windowEnd: ((j['windowEnd'] as num?)?.toInt())?.clamp(0, 23),
    readyByHour: ((j['readyByHour'] as num?)?.toInt())?.clamp(0, 23),
    legionellaWeekday: ((j['legionellaWeekday'] as num?)?.toInt())?.clamp(1, 7),
    legionellaHour: ((j['legionellaHour'] as num?)?.toInt() ?? 3).clamp(0, 23),
    legionellaTemp: ((j['legionellaTemp'] as num?)?.toDouble() ?? 65).clamp(60, 80),
    maxPriceCap: (j['maxPriceCap'] as num?)?.toDouble(),
    minHeatMinutes: ((j['minHeatMinutes'] as num?)?.toInt() ?? 0).clamp(0, 24 * 60),
    powerKw: (j['powerKw'] as num?)?.toDouble(),
    dhwHigh: (j['dhwHigh'] as num?)?.toDouble(),
    dhwLow: (j['dhwLow'] as num?)?.toDouble(),
  );

  HeatLoad copy() => HeatLoad.fromJson(toJson());
}

class HeatingSafety {
  HeatingSafety({this.minTemp = 15, this.frost = true, this.frostTemp = 5, this.maxOffHours});

  /// Rooms never below this (needs a temperature sensor).
  double minTemp;
  bool frost;
  double frostTemp;

  /// Upper limit for any off period of space heating (null = per heating type).
  double? maxOffHours;

  Map<String, dynamic> toJson() => {
    'minTemp': minTemp,
    'frost': frost,
    'frostTemp': frostTemp,
    'maxOffHours': ?maxOffHours,
  };

  factory HeatingSafety.fromJson(Object? j) {
    if (j is! Map) return HeatingSafety();
    return HeatingSafety(
      minTemp: (j['minTemp'] as num?)?.toDouble() ?? 15,
      frost: j['frost'] != false,
      frostTemp: (j['frostTemp'] as num?)?.toDouble() ?? 5,
      maxOffHours: (j['maxOffHours'] as num?)?.toDouble(),
    );
  }
}

class HolidayMode {
  HolidayMode({this.on = false, this.from, this.to, this.temp = 17});
  bool on;
  DateTime? from;
  DateTime? to;

  /// Room temperature kept while away.
  double temp;

  bool activeAt(DateTime t) => on && (from == null || !t.isBefore(from!)) && (to == null || t.isBefore(to!));

  Map<String, dynamic> toJson() => {
    'on': on,
    if (from != null) 'from': from!.millisecondsSinceEpoch,
    if (to != null) 'to': to!.millisecondsSinceEpoch,
    'temp': temp,
  };

  factory HolidayMode.fromJson(Object? j) {
    if (j is! Map) return HolidayMode();
    DateTime? t(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    return HolidayMode(
      on: j['on'] == true,
      from: t(j['from']),
      to: t(j['to']),
      temp: (j['temp'] as num?)?.toDouble() ?? 17,
    );
  }
}

class SmartHeatingConfig {
  SmartHeatingConfig({
    this.enabled = true,
    SiteSurvey? site,
    Map<String, SiteSurvey>? siteProfiles,
    Map<String, HeatingSafety>? safetyProfiles,
    Map<String, HolidayMode>? holidayProfiles,
    Map<String, bool>? enabledProfiles,
    List<HeatLoad>? loads,
    HeatingSafety? safety,
    HolidayMode? holiday,
    this.fireplaceHours = 18,
    this.fireplaceUntilCool = true,
    this.fireplaceDrop = 2,
    this.fireplaceSensorTileId,
    this.notify = true,
    this.homeTileDone = false,
  }) : site = site ?? SiteSurvey(),
       siteProfiles = siteProfiles ?? {},
       safetyProfiles = safetyProfiles ?? {},
       holidayProfiles = holidayProfiles ?? {},
       enabledProfiles = enabledProfiles ?? {},
       loads = loads ?? [],
       safety = safety ?? HeatingSafety(),
       holiday = holiday ?? HolidayMode();
  bool enabled;
  SiteSurvey site;
  /// Separate settings per physical place ID. [site] remains the legacy/default profile.
  Map<String, SiteSurvey> siteProfiles;
  Map<String, HeatingSafety> safetyProfiles;
  Map<String, HolidayMode> holidayProfiles;
  Map<String, bool> enabledProfiles;
  SiteSurvey siteFor(String? placeId) =>
      placeId == null ? site : (siteProfiles[placeId] ?? site);
  HeatingSafety safetyFor(String? placeId) =>
      placeId == null ? safety : (safetyProfiles[placeId] ?? safety);
  HolidayMode holidayFor(String? placeId) =>
      placeId == null ? holiday : (holidayProfiles[placeId] ?? holiday);
  bool enabledFor(String? placeId) =>
      placeId == null ? enabled : (enabledProfiles[placeId] ?? enabled);
  void setSiteFor(String? placeId, SiteSurvey value) {
    if (placeId == null) {
      site = value;
    } else {
      siteProfiles[placeId] = value;
    }
  }
  void setSafetyFor(String? placeId, HeatingSafety value) {
    if (placeId == null) { safety = value; } else { safetyProfiles[placeId] = value; }
  }
  void setHolidayFor(String? placeId, HolidayMode value) {
    if (placeId == null) { holiday = value; } else { holidayProfiles[placeId] = value; }
  }
  void setEnabledFor(String? placeId, bool value) {
    if (placeId == null) { enabled = value; } else { enabledProfiles[placeId] = value; }
  }
  List<HeatLoad> loads;
  HeatingSafety safety;
  HolidayMode holiday;

  /// Default fireplace-mode length, 12–24 h.
  int fireplaceHours;

  /// End fireplace mode early when the linked sensor shows the room cooling.
  bool fireplaceUntilCool;

  /// Thermostat targets are lowered this much in fireplace mode (°C).
  double fireplaceDrop;
  String? fireplaceSensorTileId;

  /// Smart heating notifications via ntfy (the same topic and quiet hours as automations).
  bool notify;

  /// R613: the home-screen tile was offered once (added when none existed).
  bool homeTileDone;

  /// R635: homes (bridges) that were sent programs before. A home that no longer has any program
  /// is still told once (an empty set), so a program moved to another bridge stops running on the
  /// old one as soon as that bridge answers.
  Set<String> pushedHomes = {};

  /// MPL-40 "Tyhjennä ilmoitukset": notices at or before this moment are not shown (synced, so every
  /// device hides the same ones; also works with bridges that cannot clear their own list).
  DateTime? noticesClearedAt;

  /// Program ids whose device already has an earlier program on another bridge: they are not sent
  /// to any bridge, so two bridges never switch the same device. (Two programs on one bridge are
  /// left as they were.)
  Set<String> get conflictIds {
    final first = <String, String?>{};
    final out = <String>{};
    for (final l in loads) {
      final k = l.deviceKey;
      if (k == null) continue;
      if (!first.containsKey(k)) {
        first[k] = l.home;
      } else if (first[k] != l.home) {
        out.add(l.id);
      }
    }
    return out;
  }

  /// The programs a bridge runs: bound to [home], or unbound (null) and [home] is the default
  /// bridge [defaultHome] of this device. Programs without a free device are left out.
  /// MPL-40: [homeOf] resolves the runner of every program (the device place's bridge); when given it
  /// replaces the plain "unbound = [defaultHome]" rule. A program resolved to nobody is not run.
  List<HeatLoad> loadsFor(String home, {String? defaultHome, String? Function(HeatLoad l)? homeOf}) {
    final bad = conflictIds;
    return [
      for (final l in loads)
        if (!bad.contains(l.id) &&
            (homeOf != null ? homeOf(l) == home : (l.home == home || (l.home == null && home == defaultHome))))
          l,
    ];
  }

  /// Every home that has a program (null stands for the default bridge).
  Set<String?> get homes => {for (final l in loads) l.home};

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    if (pushedHomes.isNotEmpty) 'pushedHomes': pushedHomes.toList()..sort(),
    'site': site.toJson(),
    if (siteProfiles.isNotEmpty)
      'siteProfiles': {for (final e in siteProfiles.entries) e.key: e.value.toJson()},
    if (safetyProfiles.isNotEmpty)
      'safetyProfiles': {for (final e in safetyProfiles.entries) e.key: e.value.toJson()},
    if (holidayProfiles.isNotEmpty)
      'holidayProfiles': {for (final e in holidayProfiles.entries) e.key: e.value.toJson()},
    if (enabledProfiles.isNotEmpty) 'enabledProfiles': enabledProfiles,
    'loads': [for (final l in loads) l.toJson()],
    'safety': safety.toJson(),
    'holiday': holiday.toJson(),
    'fireplaceHours': fireplaceHours,
    'fireplaceUntilCool': fireplaceUntilCool,
    'fireplaceDrop': fireplaceDrop,
    'fireplaceSensorTileId': ?fireplaceSensorTileId,
    'notify': notify,
    if (homeTileDone) 'homeTileDone': true,
    if (noticesClearedAt != null) 'noticesClearedAt': noticesClearedAt!.millisecondsSinceEpoch,
  };

  factory SmartHeatingConfig.fromJson(Object? j) {
    if (j is! Map) return SmartHeatingConfig();
    return SmartHeatingConfig(
        enabled: j['enabled'] != false,
        site: SiteSurvey.fromJson(j['site']),
        siteProfiles: {
          for (final e in (j['siteProfiles'] as Map? ?? const {}).entries)
            if (e.value is Map) '${e.key}': SiteSurvey.fromJson(e.value),
        },
        safetyProfiles: {
          for (final e in (j['safetyProfiles'] as Map? ?? const {}).entries)
            if (e.value is Map) '${e.key}': HeatingSafety.fromJson(e.value),
        },
        holidayProfiles: {
          for (final e in (j['holidayProfiles'] as Map? ?? const {}).entries)
            if (e.value is Map) '${e.key}': HolidayMode.fromJson(e.value),
        },
        enabledProfiles: {
          for (final e in (j['enabledProfiles'] as Map? ?? const {}).entries)
            if (e.value is bool) '${e.key}': e.value as bool,
        },
        loads: [
          for (final l in (j['loads'] as List? ?? const []))
            if (l is Map) HeatLoad.fromJson(Map<String, dynamic>.from(l)),
        ],
        safety: HeatingSafety.fromJson(j['safety']),
        holiday: HolidayMode.fromJson(j['holiday']),
        fireplaceHours: ((j['fireplaceHours'] as num?)?.toInt() ?? 18).clamp(12, 24),
        fireplaceUntilCool: j['fireplaceUntilCool'] != false,
        fireplaceDrop: (j['fireplaceDrop'] as num?)?.toDouble() ?? 2,
        fireplaceSensorTileId: j['fireplaceSensorTileId'] as String?,
        notify: j['notify'] != false,
        homeTileDone: j['homeTileDone'] == true,
      )
      ..pushedHomes = {for (final h in (j['pushedHomes'] as List? ?? const [])) '$h'}
      ..noticesClearedAt = j['noticesClearedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch((j['noticesClearedAt'] as num).toInt())
          : null;
  }
}

// ------------------------------------------------------------------ recommendations

/// Share of the design heat demand at [outdoor] °C (21 °C inside, −25 °C design).
double heatDemand(double outdoor) => ((21 - outdoor) / 46).clamp(0.1, 1.0);

class Recommendation {
  Recommendation({
    required this.template,
    required this.hours,
    required this.skipHours,
    required this.maxOff,
    required this.kWhPerDay,
    required this.whyFi,
    required this.whyEn,
  });
  final String template;

  /// Heating hours a day ('cheapest'; 'weather' uses this at 0 °C and adjusts by the forecast).
  final int hours;
  final int skipHours;
  final double maxOff;

  /// Rough daily energy at 0 °C (null for the water heater).
  final double? kWhPerDay;
  final String whyFi;
  final String whyEn;
}

/// Hours a day a switch load of [t] needs at [outdoor] °C on this site.
int hoursFor(HeatingTypeInfo t, SiteSurvey s, double outdoor) {
  if (!t.space) return t.fullHours.round();
  return (t.fullHours * s.insulationFactor * heatDemand(outdoor)).round().clamp(t.minHours, 24);
}

/// Recommended settings for one heating type on this site.
/// MPL-40: the price rule offered as "(suositus)" – 'price_weather' for a switched direct space
/// heater (where skipping the expensive hours is recommended), else [Recommendation.template]: heavy
/// floors keep the forecast-based pre-heating and water heaters the cheapest hours. Existing programs
/// without a template keep [recommend]'s choice.
String suggestedHeatTemplate(HeatLoad l, Recommendation rec) =>
    l.control == 'switch' && l.info.space && rec.template == 'skip_expensive' ? 'price_weather' : rec.template;

Recommendation recommend(String type, SiteSurvey s, {String control = 'switch'}) {
  final t = heatingType(type);
  final swingK = (s.swing / 1.5).clamp(0.5, 2.0);
  var template = t.template;
  // A switch-only heat pump cannot follow a target temperature: skip the expensive hours instead.
  if (template == 'weather' && control == 'switch' && t.id == 'ilp') template = 'skip_expensive';
  final maxOff = t.space ? (t.maxOff * s.holdFactor * swingK).clamp(1.0, 24.0) : t.maxOff;
  final skip = t.space ? (t.skipHours * swingK * s.holdFactor).round().clamp(1, 12) : t.skipHours;
  return Recommendation(
    template: template,
    hours: hoursFor(t, s, 0),
    skipHours: skip,
    maxOff: (maxOff * 2).round() / 2,
    kWhPerDay: t.space ? s.area * s.lossWm2 * heatDemand(0) * 24 / 1000 : null,
    whyFi: t.whyFi,
    whyEn: t.whyEn,
  );
}

// ------------------------------------------------------------------ decisions (pure)

/// Starts of the local day containing [t] with their cost (null = prices incomplete).
/// [slotMinutes] is 15 or 60: quarter-hour prices produce 96 slots, hourly prices 24.
List<(DateTime, double)>? dayCosts(DateTime t, double? Function(DateTime hour) cost, {int slotMinutes = 60}) {
  final step = slotMinutes.clamp(1, 60);
  final start = DateTime(t.year, t.month, t.day);
  final out = <(DateTime, double)>[];
  final seen = <int>{};
  final n = 24 * 60 ~/ step;
  for (var i = 0; i < n; i++) {
    final s = start.add(Duration(minutes: i * step));
    if (s.day != t.day || !seen.add(s.millisecondsSinceEpoch)) continue;
    final c = cost(s) ?? (step < 60 ? cost(DateTime(s.year, s.month, s.day, s.hour)) : null);
    if (c == null) return null;
    out.add((s, c));
  }
  return out;
}

DateTime hourOf(DateTime t) => DateTime(t.year, t.month, t.day, t.hour);

/// Start of the slot containing [t] (15 or 60 minutes).
DateTime slotOf(DateTime t, [int slotMinutes = 60]) {
  final step = slotMinutes.clamp(1, 60);
  final m = (t.minute ~/ step) * step;
  return DateTime(t.year, t.month, t.day, t.hour, m);
}

/// How many slots [hours] of heating maps to.
int slotsFromHours(int hours, int slotMinutes) {
  final step = slotMinutes.clamp(1, 60);
  final max = 24 * 60 ~/ step;
  return math.max(1, (hours * 60 / step).round()).clamp(1, max);
}

/// Slot length of a price series: 15 min when the points are quarter-hours, otherwise 60.
int slotMinutesOf(PriceSeries? s) {
  if (s == null) return 60;
  final r = s.resolution;
  return r > 0 && r <= 900 ? 15 : 60;
}

/// The [n] cheapest hours; then long gaps (> [maxOff] h) get their cheapest hour added.
Set<DateTime> cheapestHours(List<(DateTime, double)> day, int n, {double? maxOff}) {
  final sorted = [...day]..sort((a, b) => a.$2.compareTo(b.$2));
  final chosen = {for (final x in sorted.take(n.clamp(0, day.length))) x.$1};
  if (maxOff == null || chosen.isEmpty) return chosen;
  final limit = maxOff.floor();
  for (var guard = 0; guard < 24; guard++) {
    // Longest run of unchosen hours.
    var bestStart = -1, bestLen = 0, runStart = -1;
    for (var i = 0; i <= day.length; i++) {
      final off = i < day.length && !chosen.contains(day[i].$1);
      if (off && runStart < 0) runStart = i;
      if (!off && runStart >= 0) {
        if (i - runStart > bestLen) {
          bestLen = i - runStart;
          bestStart = runStart;
        }
        runStart = -1;
      }
    }
    if (bestLen <= limit) break;
    final gap = day.sublist(bestStart, bestStart + bestLen)..sort((a, b) => a.$2.compareTo(b.$2));
    chosen.add(gap.first.$1);
  }
  return chosen;
}

/// The [k] most expensive hours, never more than [maxRun] of them in a row.
Set<DateTime> expensiveHours(List<(DateTime, double)> day, int k, {double maxRun = 24}) {
  final sorted = [...day]..sort((a, b) => b.$2.compareTo(a.$2));
  final idx = {for (var i = 0; i < day.length; i++) day[i].$1: i};
  final picked = <int>{};
  final limit = math.max(1, maxRun.floor());
  for (final x in sorted) {
    if (picked.length >= k) break;
    final i = idx[x.$1]!;
    var left = 0, right = 0;
    while (picked.contains(i - left - 1)) {
      left++;
    }
    while (picked.contains(i + right + 1)) {
      right++;
    }
    if (left + right + 1 > limit) continue;
    picked.add(i);
  }
  return {for (final i in picked) day[i].$1};
}

/// Inputs of one decision.
class HeatInputs {
  HeatInputs({
    required this.now,
    required this.cost,
    required this.outdoor,
    this.temp,
    this.holiday = false,
    this.holidayEnd,
    this.fireplace = false,
    this.manualOn,
    this.manualUntil,
    this.lastOn,
    this.slotMinutes = 60,
  });
  final DateTime now;
  final double? Function(DateTime hour) cost;
  final double? Function(DateTime hour) outdoor;

  /// R725: 15 when the price series has quarter-hour slots, otherwise 60. Decisions, the plan and
  /// the chart use this step; hourly prices keep the previous hour-by-hour behaviour.
  final int slotMinutes;

  /// Room temperature (null = no sensor or no reading).
  final double? temp;
  final bool holiday;
  final DateTime? holidayEnd;
  final bool fireplace;

  /// R612: a manual override in force (on / off, or boost / saving for a thermostat) and when it ends.
  final bool? manualOn;
  final DateTime? manualUntil;

  /// The relay state now (for the deadband of temperature control).
  final bool? lastOn;
}

class HeatDecision {
  HeatDecision({
    this.on,
    this.target,
    required this.reason,
    this.safety = false,
    this.setpoint,
    this.shift = 0,
    this.fallback = false,
    this.until,
  });

  /// Temperature control: the setpoint in force now (comfort + price shift).
  final double? setpoint;

  /// Price shift of the setpoint (°C, negative in expensive hours, positive in cheap ones).
  final double shift;

  /// The sensor was silent: the fallback rule decided.
  final bool fallback;

  /// A manual override ends then.
  final DateTime? until;

  /// Switch loads.
  final bool? on;

  /// Thermostat loads.
  final double? target;

  /// cheap | not_cheap | expensive | normal | noprice | holiday | holiday_return | fireplace | warm |
  /// min_temp | frost | preheat | coast | manual_on | manual_off | temp_heat | temp_reached | temp_hold_on |
  /// temp_hold_off | fallback_on | fallback_off | max_off | min_on | min_off
  final String reason;

  /// Forced by a safety limit.
  final bool safety;
}

/// Hours a day for a switch load now ('weather': from the day's average forecast).
int loadHours(HeatLoad l, SiteSurvey s, String template, HeatInputs x) {
  final rec = recommend(l.type, s, control: l.control);
  if ((template == 'weather' || template == 'price_weather') && l.info.space) {
    final temps = [for (var h = 0; h < 24; h++) x.outdoor(DateTime(x.now.year, x.now.month, x.now.day, h))]
        .whereType<double>()
        .toList();
    if (temps.isNotEmpty) {
      final avg = temps.reduce((a, b) => a + b) / temps.length;
      final base = hoursFor(l.info, s, avg);
      // A user-set hour count scales with the weather the same way.
      return l.hours == null ? base : (l.hours! * base / math.max(1, rec.hours)).round().clamp(1, 24);
    }
  }
  return l.hours ?? rec.hours;
}

/// MPL-40 "Hinta ja sää": how much the cold shortens the price breaks. 1 at 0 °C or warmer, ⅔ at
/// −15 °C, never under ⅓ (−30 °C and colder).
double coldFactor(double? avgOutdoor) =>
    avgOutdoor == null || avgOutdoor >= 0 ? 1.0 : (1 + avgOutdoor / 45).clamp(1 / 3, 1.0);

/// MPL-40: the skipped hours of a 'price_weather' program today. [set] = the hours set (or the
/// recommendation), [eff] = after the weather, [avg] = the day's average forecast (null = none),
/// [maxRun] = the longest break in hours after the weather.
class WeatherSkip {
  const WeatherSkip({required this.set, required this.eff, required this.avg, required this.maxRun});
  final int set;
  final int eff;
  final double? avg;
  final double maxRun;
  bool get reduced => eff < set;
}

double? dayAvgOutdoor(HeatInputs x) {
  final temps = [for (var h = 0; h < 24; h++) x.outdoor(DateTime(x.now.year, x.now.month, x.now.day, h))]
      .whereType<double>()
      .toList();
  return temps.isEmpty ? null : temps.reduce((a, b) => a + b) / temps.length;
}

WeatherSkip weatherSkip(HeatInputs x, {required int setHours, required double maxOff}) {
  final avg = dayAvgOutdoor(x);
  final f = coldFactor(avg);
  final eff = (setHours * f).round().clamp(0, setHours);
  final maxRun = f < 1 ? math.max(1.0, (maxOff * f * 2).round() / 2) : maxOff;
  return WeatherSkip(set: setHours, eff: eff, avg: avg, maxRun: maxRun);
}

/// A cold spell is coming: within the next 6 h the forecast is at least 4 °C colder than now.
bool coldSpellAhead(HeatInputs x, DateTime h) {
  final now = x.outdoor(h);
  if (now == null) return false;
  final ahead = [for (var i = 1; i <= 6; i++) x.outdoor(h.add(Duration(hours: i)))].whereType<double>();
  return ahead.isNotEmpty && now - ahead.reduce(math.min) >= 4;
}

/// The slots a 'price_weather' program skips today (empty when the cold leaves nothing to skip).
Set<DateTime> priceWeatherSkips(List<(DateTime, double)> day, WeatherSkip ws, int slotMinutes) => ws.eff <= 0
    ? <DateTime>{}
    : expensiveHours(day, slotsFromHours(ws.eff, slotMinutes), maxRun: ws.maxRun * (60 / slotMinutes));

/// R720: domestic hot water helpers.

/// Whether [hour] (0–23) is inside the window [start]–[end]. A window that ends earlier than it
/// starts crosses midnight (e.g. 22–7). Both null, or equal, means the whole day.
bool dhwInWindow(int hour, int? start, int? end) {
  if (start == null || end == null || start == end) return true;
  return start < end ? hour >= start && hour < end : hour >= start || hour < end;
}

/// End of the current DHW cycle: today at [readyByHour] if that is still ahead, otherwise tomorrow
/// at that hour. With no ready-by time, midnight tonight (the end of the calendar day).
DateTime dhwCycleEnd(DateTime now, int? readyByHour) {
  if (readyByHour == null) {
    return DateTime(now.year, now.month, now.day + 1);
  }
  final today = DateTime(now.year, now.month, now.day, readyByHour);
  return now.isBefore(today) ? today : today.add(const Duration(days: 1));
}

/// Hours of the current cycle, with their cost, limited to the program's window. null when a price
/// is missing (same contract as [dayCosts]).
List<(DateTime, double)>? dhwCycleCosts(HeatLoad l, HeatInputs x) {
  final end = dhwCycleEnd(x.now, l.readyByHour);
  final start = end.subtract(const Duration(hours: 24));
  final step = x.slotMinutes.clamp(1, 60);
  final out = <(DateTime, double)>[];
  final n = 24 * 60 ~/ step;
  for (var i = 0; i < n; i++) {
    final h = start.add(Duration(minutes: i * step));
    if (!h.isBefore(end)) break;
    if (!dhwInWindow(h.hour, l.windowStart, l.windowEnd)) continue;
    final c = x.cost(h) ?? (step < 60 ? x.cost(hourOf(h)) : null);
    if (c == null) return null;
    out.add((h, c));
  }
  return out;
}

/// The hours a DHW program heats in this cycle (cheapest [n], then the cap and the minimum time).
Set<DateTime> dhwSchedule(SmartHeatingConfig c, HeatLoad l, HeatInputs x) {
  final site = c.siteFor(l.placeId);
  final rec = recommend(l.type, site, control: l.control);
  final n = slotsFromHours(loadHours(l, site, l.template ?? rec.template, x), x.slotMinutes);
  final day = dhwCycleCosts(l, x);
  if (day == null || day.isEmpty) return {};
  var chosen = cheapestHours(day, n);
  if (l.maxPriceCap != null) {
    chosen = {
      for (final e in day)
        if (chosen.contains(e.$1) && e.$2 <= l.maxPriceCap!) e.$1,
    };
  }
  final need = l.minHeatMinutes;
  if (need > 0 && chosen.length * x.slotMinutes < need) {
    final rest = [...day]..sort((a, b) => a.$2.compareTo(b.$2));
    for (final e in rest) {
      if (chosen.length * x.slotMinutes >= need) break;
      chosen.add(e.$1);
    }
  }
  return chosen;
}

/// Estimated cost (euros) and heated hours of the current cycle, from the schedule and [powerKw].
(double hours, double? euros) dhwCostEstimate(SmartHeatingConfig c, HeatLoad l, HeatInputs x) {
  final on = dhwSchedule(c, l, x);
  final hours = on.length * x.slotMinutes / 60.0;
  final kw = l.powerKw;
  if (kw == null || kw <= 0) return (hours, null);
  var euros = 0.0;
  for (final h in on) {
    final p = x.cost(h);
    if (p != null) euros += kw * (x.slotMinutes / 60.0) * p / 100; // p is c/kWh
  }
  return (hours, euros);
}

/// True when the weekly legionella cycle is in force at [x.now].
bool dhwLegionellaNow(HeatLoad l, HeatInputs x) {
  final day = l.legionellaWeekday;
  if (day == null) return false;
  if (x.now.weekday != day) return false;
  final start = DateTime(x.now.year, x.now.month, x.now.day, l.legionellaHour);
  if (x.now.isBefore(start)) return false;
  final t = x.temp;
  if (t != null) return t < l.legionellaTemp;
  // No sensor: two hours from the start.
  return x.now.isBefore(start.add(const Duration(hours: 2)));
}

/// Setpoint written to a heat pump / water-heater entity (high in cheap / forced hours, low otherwise).
double dhwSetpointFor(HeatLoad l, HeatDecision d) {
  if (d.reason == 'legionella') return l.legionellaTemp;
  if (d.on == true) return l.dhwHigh ?? l.dhwTargetOr;
  return l.dhwLow ?? l.dhwMinOr;
}

/// R720: what a domestic-hot-water program should do now. Works without a sensor (time-based).
/// An existing program with none of the new fields follows the same cheapest-hours rule as before.
HeatDecision decideDhw(SmartHeatingConfig c, HeatLoad l, HeatInputs x) {
  final t = x.temp;
  // Safety floor (only with a reading): force heat, regardless of price.
  if (t != null && l.waterMin != null && t < l.waterMin!) {
    return HeatDecision(on: true, reason: 'min_temp', safety: true, setpoint: l.dhwHigh ?? l.dhwTargetOr);
  }
  if (x.manualOn != null) {
    return HeatDecision(on: x.manualOn, reason: x.manualOn! ? 'manual_on' : 'manual_off', until: x.manualUntil);
  }
  if (dhwLegionellaNow(l, x)) {
    return HeatDecision(on: true, reason: 'legionella', safety: true, setpoint: l.legionellaTemp);
  }
  // Target reached: stop, even in a cheap hour (the next cheap hour can top up if it cools).
  if (t != null && l.waterTarget != null && t >= l.waterTarget!) {
    return HeatDecision(on: false, reason: 'temp_reached', setpoint: l.dhwLow ?? l.dhwMinOr);
  }
  if (x.holiday) {
    final end = x.holidayEnd;
    if (end == null || end.difference(x.now) > const Duration(hours: 24)) {
      return HeatDecision(on: false, reason: 'holiday');
    }
  }
  final day = dhwCycleCosts(l, x);
  if (day == null) {
    // Same as before: no prices → heat (so the tank is not left cold).
    return HeatDecision(on: true, reason: 'noprice');
  }
  // Price-limit mode (R634) still applies when the user chose it.
  if (l.priceLimit != null) {
    final price = x.cost(slotOf(x.now, x.slotMinutes));
    final on = price == null || price <= l.priceLimit!;
    return HeatDecision(
      on: on,
      reason: on ? 'cheap' : 'not_cheap',
      setpoint: on ? (l.dhwHigh ?? l.dhwTargetOr) : (l.dhwLow ?? l.dhwMinOr),
    );
  }
  final chosen = dhwSchedule(c, l, x);
  final on = chosen.contains(slotOf(x.now, x.slotMinutes));
  final reason = x.holiday ? 'holiday_return' : (on ? 'cheap' : 'not_cheap');
  return HeatDecision(on: on, reason: reason, setpoint: on ? (l.dhwHigh ?? l.dhwTargetOr) : (l.dhwLow ?? l.dhwMinOr));
}

/// Upcoming ON periods of [l] from [from] (default: today's midnight) to [to] (default: +2 days).
List<(DateTime, DateTime)> heatPlan(SmartHeatingConfig c, HeatLoad l, HeatInputs base, {DateTime? from, DateTime? to}) {
  final step = base.slotMinutes.clamp(1, 60);
  final start = from ?? DateTime(base.now.year, base.now.month, base.now.day);
  final end = to ?? start.add(const Duration(days: 2));
  final out = <(DateTime, DateTime)>[];
  DateTime? onFrom;
  var last = start;
  for (var t = start; t.isBefore(end); t = t.add(Duration(minutes: step))) {
    final xi = HeatInputs(
      now: t,
      cost: base.cost,
      outdoor: base.outdoor,
      holiday: c.holidayFor(l.placeId).activeAt(t),
      holidayEnd: c.holidayFor(l.placeId).to ?? base.holidayEnd,
      fireplace: base.fireplace,
      slotMinutes: step,
    );
    final d = decideSwitch(c, l.tempControl ? (l.copy()..tempControl = false) : l, xi);
    if (d.reason == 'noprice' && t.isAfter(base.now)) break;
    last = t.add(Duration(minutes: step));
    if (d.on == true && onFrom == null) onFrom = t;
    if (d.on != true && onFrom != null) {
      out.add((onFrom, t));
      onFrom = null;
    }
  }
  if (onFrom != null) out.add((onFrom, last));
  return out;
}

/// What a switch load should do now (before the runtime max-off guard).
HeatDecision decideSwitch(SmartHeatingConfig c, HeatLoad l, HeatInputs x) {
  final d = _decideSwitch(c, l, x);
  if (!l.tempControl || !l.info.space || x.temp != null || x.holiday || d.fallback || d.safety) return d;
  if (x.manualOn != null || (x.fireplace && l.followsFireplace)) return d;
  // Temperature control without a reading: the price schedule decided.
  return HeatDecision(on: d.on, target: d.target, reason: d.reason, fallback: true);
}

/// Price shift of the setpoint at [x.now]: −[HeatLoad.expensiveDrop] in the expensive hours,
/// +[HeatLoad.cheapBoost] in the cheap ones (an hour that is both counts as cheap).
double priceShift(SmartHeatingConfig c, HeatLoad l, HeatInputs x) {
  if (l.expensiveDrop == 0 && l.cheapBoost == 0) return 0;
  final day = dayCosts(x.now, x.cost, slotMinutes: x.slotMinutes);
  if (day == null) return 0;
  final site = c.siteFor(l.placeId);
  final safety = c.safetyFor(l.placeId);
  final rec = recommend(l.type, site, control: l.control);
  final h = slotOf(x.now, x.slotMinutes);
  final maxOff = l.maxOffHours ?? safety.maxOffHours ?? rec.maxOff;
  if (l.cheapBoost > 0 &&
      cheapestHours(day, slotsFromHours(loadHours(l, site, 'cheapest', x), x.slotMinutes)).contains(h)) {
    return l.cheapBoost;
  }
  if (l.expensiveDrop > 0 &&
      expensiveHours(
        day,
        slotsFromHours(l.skipHours ?? rec.skipHours, x.slotMinutes),
        maxRun: maxOff * (60 / x.slotMinutes),
      ).contains(h)) {
    return -l.expensiveDrop;
  }
  return 0;
}

/// R610: thermostat behaviour for a switch load: on below setpoint − ½ deadband, off above
/// setpoint + ½ deadband, inside the band it keeps its state.
HeatDecision _decideByTemperature(SmartHeatingConfig c, HeatLoad l, HeatInputs x, double t) {
  final shift = priceShift(c, l, x);
  final sp = l.comfort + shift;
  final half = l.hysteresis / 2;
  if (t < sp - half) return HeatDecision(on: true, reason: 'temp_heat', setpoint: sp, shift: shift);
  if (t > sp + half) return HeatDecision(on: false, reason: 'temp_reached', setpoint: sp, shift: shift);
  final on = x.lastOn ?? (t < sp);
  return HeatDecision(on: on, reason: on ? 'temp_hold_on' : 'temp_hold_off', setpoint: sp, shift: shift);
}

HeatDecision _decideSwitch(SmartHeatingConfig c, HeatLoad l, HeatInputs x) {
  if (l.isDhw) return decideDhw(c, l, x);
  final s = c.siteFor(l.placeId);
  final safety = c.safetyFor(l.placeId);
  final holiday = c.holidayFor(l.placeId);
  final rec = recommend(l.type, s, control: l.control);
  final space = l.info.space;
  var template = l.template ?? rec.template;
  // MPL-40: a hot-water program has no weather demand – "Hinta ja sää" skips like 'skip_expensive'.
  if (template == 'price_weather' && !space) template = 'skip_expensive';
  final t = x.temp;
  // Safety first (space heating with a sensor).
  if (space && t != null) {
    if (safety.frost && t < safety.frostTemp) return HeatDecision(on: true, reason: 'frost', safety: true);
    if (t < safety.minTemp) return HeatDecision(on: true, reason: 'min_temp', safety: true);
  }
  // R612: a manual override beats everything but the safety limits above.
  if (x.manualOn != null) {
    return HeatDecision(on: x.manualOn, reason: x.manualOn! ? 'manual_on' : 'manual_off', until: x.manualUntil);
  }
  if (x.fireplace && l.followsFireplace) return HeatDecision(on: false, reason: 'fireplace');
  final maxOff = l.maxOffHours ?? safety.maxOffHours ?? rec.maxOff;
  if (l.tempControl && space && !x.holiday) {
    if (t != null) return _decideByTemperature(c, l, x, t);
    // The sensor is silent: the fallback rule decides.
    if (l.fallback == 'on') return HeatDecision(on: true, reason: 'fallback_on', fallback: true);
    if (l.fallback == 'off') return HeatDecision(on: false, reason: 'fallback_off', fallback: true);
  }
  if (x.holiday) {
    if (!space) {
      // Water heater: off while away, back on in time for the return.
      final end = x.holidayEnd;
      if (end == null || end.difference(x.now) > const Duration(hours: 24)) {
        return HeatDecision(on: false, reason: 'holiday');
      }
    } else if (t != null) {
      final keep = math.max(holiday.temp, safety.minTemp);
      return HeatDecision(on: t < keep, reason: 'holiday');
    }
  }
  // Comfort cap: warm enough already.
  if (space && t != null && t >= l.comfort + s.swing) return HeatDecision(on: false, reason: 'warm');
  final day = dayCosts(x.now, x.cost, slotMinutes: x.slotMinutes);
  if (day == null) return HeatDecision(on: true, reason: 'noprice');
  final h = slotOf(x.now, x.slotMinutes);
  // R634: price limit – on while the hour costs no more than the limit.
  if (l.priceLimit != null) {
    final price = x.cost(h);
    final on = price == null || price <= l.priceLimit!;
    return HeatDecision(on: on, reason: on ? 'cheap' : 'not_cheap');
  }
  if (template == 'price_weather') {
    // MPL-40 "Hinta ja sää": the price picks the hours, the weather how many and how long.
    final k = l.skipHours ?? rec.skipHours;
    final ws = weatherSkip(x, setHours: x.holiday ? k * 2 : k, maxOff: maxOff);
    final skip = priceWeatherSkips(day, ws, x.slotMinutes);
    if (skip.contains(h)) {
      if (coldSpellAhead(x, h)) return HeatDecision(on: true, reason: 'preheat');
      return HeatDecision(on: false, reason: 'expensive');
    }
    if (skip.contains(h.add(Duration(minutes: x.slotMinutes)))) return HeatDecision(on: true, reason: 'preheat');
    return HeatDecision(on: true, reason: x.holiday ? 'holiday' : 'normal');
  }
  if (template == 'skip_expensive') {
    final k = l.skipHours ?? rec.skipHours;
    final skip = expensiveHours(
      day,
      slotsFromHours(x.holiday ? k * 2 : k, x.slotMinutes),
      maxRun: maxOff * (60 / x.slotMinutes),
    );
    final off = skip.contains(h);
    return HeatDecision(on: !off, reason: off ? 'expensive' : (x.holiday ? 'holiday' : 'normal'));
  }
  var n = loadHours(l, s, template, x);
  if (x.holiday && space) n = (n / 2).ceil();
  final on = cheapestHours(day, slotsFromHours(n, x.slotMinutes), maxOff: maxOff * (60 / x.slotMinutes)).contains(h);
  final reason = x.holiday && space ? 'holiday' : (x.holiday ? 'holiday_return' : (on ? 'cheap' : 'not_cheap'));
  return HeatDecision(on: on, reason: reason);
}

/// Target for a thermostat load. [comfort] is the thermostat's own setpoint; [plan] the cached
/// weather plan ('weather' template).
HeatDecision decideThermostat(
  SmartHeatingConfig c,
  HeatLoad l,
  HeatInputs x,
  double comfort, {
  List<PlanHour> plan = const [],
}) {
  if (l.isDhw) {
    final d = decideDhw(c, l, x);
    final target = d.target ?? d.setpoint ?? (d.on == true ? (l.dhwHigh ?? comfort) : (l.dhwLow ?? l.dhwMinOr));
    return HeatDecision(
      on: d.on,
      target: target,
      reason: d.reason,
      safety: d.safety,
      setpoint: d.setpoint,
      until: d.until,
    );
  }
  final s = c.siteFor(l.placeId);
  final safety = c.safetyFor(l.placeId);
  final holiday = c.holidayFor(l.placeId);
  final rec = recommend(l.type, s, control: l.control);
  final rawTemplate = l.template ?? rec.template;
  // MPL-40: a thermostat's weather plan already weighs price and weather together.
  final template = rawTemplate == 'price_weather' ? 'weather' : rawTemplate;
  final floor = math.max(safety.minTemp, safety.frost ? safety.frostTemp : -50);
  HeatDecision done(double v, String r) {
    final safe = v < floor;
    return HeatDecision(target: (math.max(v, floor) * 2).round() / 2, reason: safe ? 'min_temp' : r, safety: safe);
  }

  // R612: manual override – boost (on) or saving (off) around the thermostat's own setpoint.
  if (x.manualOn != null) {
    return done(x.manualOn! ? comfort + s.swing : comfort - s.swing, x.manualOn! ? 'manual_on' : 'manual_off');
  }
  if (x.holiday) return done(math.max(holiday.temp, safety.minTemp), 'holiday');
  var target = comfort;
  var reason = 'normal';
  final day = dayCosts(x.now, x.cost, slotMinutes: x.slotMinutes);
  final h = slotOf(x.now, x.slotMinutes);
  if (l.priceLimit != null) {
    // R634: price limit – a little warmer under the limit, a little cooler over it.
    if (day == null) {
      reason = 'noprice';
    } else {
      final under = (x.cost(h) ?? 0) <= l.priceLimit!;
      target = under ? comfort + s.swing / 2 : comfort - s.swing / 2;
      reason = under ? 'cheap' : 'not_cheap';
    }
  } else if (template == 'weather') {
    final p = plan
        .where((p) => !x.now.isBefore(p.start) && x.now.isBefore(p.start.add(const Duration(hours: 1))))
        .firstOrNull;
    if (p != null) {
      target = p.target;
      reason = p.reason == 'noprice' ? 'noprice' : (p.reason == 'normal' ? 'normal' : p.reason);
    } else if (day == null) {
      reason = 'noprice';
    }
  } else if (day == null) {
    reason = 'noprice';
  } else if (template == 'skip_expensive') {
    final maxOff = l.maxOffHours ?? c.safetyFor(l.placeId).maxOffHours ?? rec.maxOff;
    if (expensiveHours(
      day,
      slotsFromHours(l.skipHours ?? rec.skipHours, x.slotMinutes),
      maxRun: maxOff * (60 / x.slotMinutes),
    ).contains(h)) {
      target = comfort - s.swing;
      reason = 'expensive';
    }
  } else {
    final on = cheapestHours(day, slotsFromHours(loadHours(l, s, template, x), x.slotMinutes)).contains(h);
    target = on ? comfort + s.swing / 2 : comfort - s.swing / 2;
    reason = on ? 'cheap' : 'not_cheap';
  }
  if (x.fireplace && l.followsFireplace) {
    target -= c.fireplaceDrop;
    reason = 'fireplace';
  }
  return done(target, reason);
}

/// Plan settings for a thermostat load's 'weather' template.
HeatingPlanSettings weatherPlanSettings(SmartHeatingConfig c, HeatLoad l) =>
    HeatingPlanSettings(enabled: true, preset: l.info.planPreset, upper: c.siteFor(l.placeId).swing / 2, lower: c.siteFor(l.placeId).swing / 2);

// ------------------------------------------------------------------ notices

/// One smart-heating notice (also shown later in the general 'Ilmoitukset ja muistutukset').
class HeatingNotice {
  HeatingNotice({
    required this.at,
    required this.kind,
    this.loadId,
    required this.fi,
    required this.en,
    this.priority = 3,
  });
  final DateTime at;

  /// fireplace_on | fireplace_off | holiday_on | holiday_off | min_temp | frost | max_off |
  /// sensor_lost | noprice | error
  final String kind;
  final String? loadId;
  final String fi;
  final String en;
  final int priority;
  String get source => 'heating';

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'kind': kind,
    'source': source,
    'loadId': ?loadId,
    'fi': fi,
    'en': en,
    'priority': priority,
  };

  factory HeatingNotice.fromJson(Map<String, dynamic> j) => HeatingNotice(
    at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
    kind: '${j['kind']}',
    loadId: j['loadId'] as String?,
    fi: '${j['fi'] ?? ''}',
    en: '${j['en'] ?? ''}',
    priority: (j['priority'] as num?)?.toInt() ?? 3,
  );
}

// ------------------------------------------------------------------ bridge job

/// What the bridge needs: the config plus resolved commands (connections with secrets – the
/// package is end-to-end encrypted to the bridge and stored only there).
class SmartHeatingJob {
  SmartHeatingJob(
    this.config, {
    this.on = const {},
    this.off = const {},
    this.set = const {},
    this.sensors = const {},
    this.fireSensor,
    this.names = const {},
    this.zone,
    this.contract,
    this.home,
    this.lang = 'fi',
  });
  final SmartHeatingConfig config;
  final Map<String, ThermoCommand> on;
  final Map<String, ThermoCommand> off;

  /// R721: loadId -> write the DHW / heat-pump setpoint (high or low by the price).
  final Map<String, ThermoCommand> set;

  /// loadId -> room temperature read.
  final Map<String, ThermoCommand> sensors;
  final ThermoCommand? fireSensor;

  /// loadId -> display name (tile title when the load has none).
  final Map<String, String> names;
  final String? zone;
  final ElectricityContract? contract;
  final HomeLocation? home;
  final String lang;

  Map<String, dynamic> toJson() => {
    'config': config.toJson()
      ..remove('pushedHomes')
      ..remove('noticesClearedAt'),
    'on': {for (final e in on.entries) e.key: e.value.toJson()},
    'off': {for (final e in off.entries) e.key: e.value.toJson()},
    if (set.isNotEmpty) 'set': {for (final e in set.entries) e.key: e.value.toJson()},
    'sensors': {for (final e in sensors.entries) e.key: e.value.toJson()},
    if (fireSensor != null) 'fireSensor': fireSensor!.toJson(),
    'names': names,
    'zone': ?zone,
    if (contract != null) 'contract': contract!.toJson(),
    if (home != null) 'home': home!.toJson(),
    'lang': lang,
  };

  factory SmartHeatingJob.fromJson(Map<String, dynamic> j) {
    Map<String, ThermoCommand> cmds(Object? m) => {
      for (final e in (m as Map? ?? const {}).entries)
        if (ThermoCommand.fromJson(e.value) != null) '${e.key}': ThermoCommand.fromJson(e.value)!,
    };
    return SmartHeatingJob(
      SmartHeatingConfig.fromJson(j['config']),
      on: cmds(j['on']),
      off: cmds(j['off']),
      set: cmds(j['set']),
      sensors: cmds(j['sensors']),
      fireSensor: ThermoCommand.fromJson(j['fireSensor']),
      names: {for (final e in (j['names'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
      zone: j['zone'] as String?,
      contract: j['contract'] is Map
          ? ElectricityContract.fromJson(Map<String, dynamic>.from(j['contract'] as Map))
          : null,
      home: HomeLocation.fromJson(j['home']),
      lang: '${j['lang'] ?? 'fi'}',
    );
  }

  /// From the app configuration (null when smart heating is not set up).
  ///
  /// R635: with [home] only the programs bound to that bridge (and the unbound ones when [home] is
  /// [defaultHome]) are included; without it, all of them (a single bridge, as before) except those
  /// whose device is already used by an earlier program on another bridge.
  static SmartHeatingJob? fromConfig(
    AppConfig c, {
    String? home,
    String? defaultHome,
    String? Function(HeatLoad l)? homeOf,
  }) {
    var sh = c.energy.smartHeating;
    if (sh == null) return null;
    final bad = sh.conflictIds;
    if (home != null || bad.isNotEmpty) {
      sh = SmartHeatingConfig.fromJson(sh.toJson());
      sh.loads = home != null
          ? c.energy.smartHeating!
                .loadsFor(home, defaultHome: defaultHome, homeOf: homeOf)
                .map((l) => l.copy())
                .toList()
          : sh.loads.where((l) => !bad.contains(l.id)).toList();
    }
    final tiles = {
      for (final d in c.dashboards)
        for (final t in d.tiles) t.id: t,
    };
    final conns = {for (final x in c.connections) x.id: x};
    ThermoCommand? cmd(CommandStep? s) {
      final conn = s == null ? null : conns[s.connectionId];
      return conn == null ? null : ThermoCommand(conn.toJson(includeSecrets: true), s!.spec);
    }

    ThermoCommand? read(String? tileId) {
      final t = tiles[tileId];
      final conn = t == null ? null : conns[t.connectionId];
      // MPL-40: a heat pump's climate tile is read as its own indoor temperature.
      return conn == null ? null : ThermoCommand(conn.toJson(includeSecrets: true), heatSensorReadSpec(t!));
    }

    final names = <String, String>{};
    for (final l in sh.loads) {
      names[l.id] = l.name.isNotEmpty
          ? l.name
          : (l.control == 'thermostat'
                ? (c.energy.thermostats.where((t) => t.id == l.thermostatId).firstOrNull?.name ?? '')
                : (tiles[l.tileId]?.title ?? ''));
    }
    final fs = sh.fireplaceSensorTileId ?? sh.loads.map((l) => l.sensorTileId).whereType<String>().firstOrNull;
    return SmartHeatingJob(
      sh,
      on: {
        for (final l in sh.loads)
          if (l.control == 'switch' && cmd(tiles[l.tileId]?.onCommand) != null) l.id: cmd(tiles[l.tileId]?.onCommand)!,
      },
      off: {
        for (final l in sh.loads)
          if (l.control == 'switch' && cmd(tiles[l.tileId]?.offCommand) != null)
            l.id: cmd(tiles[l.tileId]?.offCommand)!,
      },
      set: {
        for (final l in sh.loads)
          if (l.control == 'setpoint' &&
              tiles[l.tileId] != null &&
              tiles[l.tileId]!.commands.isNotEmpty &&
              cmd(tiles[l.tileId]!.commands.first) != null)
            l.id: cmd(tiles[l.tileId]!.commands.first)!,
      },
      sensors: {
        for (final l in sh.loads)
          if (read(l.sensorTileId) != null) l.id: read(l.sensorTileId)!,
      },
      fireSensor: read(fs),
      names: names,
      zone: energyZoneOf(c),
      contract: c.energy.contract,
      home: c.energy.home,
      lang: c.language,
    );
  }
}

// ------------------------------------------------------------------ fireplace state (bridge)

class FireplaceState {
  FireplaceState({this.since, this.until, this.untilCool = true, this.peak});
  DateTime? since;
  DateTime? until;
  bool untilCool;
  double? peak;

  bool activeAt(DateTime t) => since != null && until != null && t.isBefore(until!);

  Map<String, dynamic> toJson() => {
    if (since != null) 'since': since!.millisecondsSinceEpoch,
    if (until != null) 'until': until!.millisecondsSinceEpoch,
    'untilCool': untilCool,
    'peak': ?peak,
  };

  factory FireplaceState.fromJson(Object? j) {
    if (j is! Map) return FireplaceState();
    DateTime? t(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    return FireplaceState(
      since: t(j['since']),
      until: t(j['until']),
      untilCool: j['untilCool'] != false,
      peak: (j['peak'] as num?)?.toDouble(),
    );
  }
}

// ------------------------------------------------------------------ runner (bridge)

class LoadStatus {
  LoadStatus();

  bool? on;

  /// What the rules decided this minute (t335u): known even when the device did not answer.
  bool? want;
  double? target;
  String reason = '';
  bool safety = false;
  double? temp;
  String? error;
  DateTime? at;
  DateTime? offSince;
  DateTime? forcedUntil;

  /// When the relay last changed (R611: shortest on / off times).
  DateTime? changedAt;

  /// Temperature control: the setpoint in force and its price shift (R610).
  double? setpoint;
  double shift = 0;

  /// The sensor was silent and the fallback rule decided (R610).
  bool fallback = false;

  /// 'none' (no sensor chosen) | 'ok' | 'offline' (chosen, no fresh reading).
  String sensor = 'none';

  /// The raw reason of the last failed sensor read (shown only under technical details).
  String? sensorError;
  DateTime? errorAt;

  /// Upcoming ON periods (switch loads), for the app.
  List<(DateTime, DateTime)> plan = [];

  Map<String, dynamic> toJson() => {
    'on': ?on,
    'want': ?want,
    'target': ?target,
    'reason': reason,
    if (safety) 'safety': true,
    'temp': ?temp,
    'error': ?error,
    if (at != null) 'at': at!.millisecondsSinceEpoch,
    if (setpoint != null) 'setpoint': setpoint,
    if (shift != 0) 'shift': shift,
    if (fallback) 'fallback': true,
    'sensor': sensor,
    'sensorError': ?sensorError,
    if (errorAt != null) 'errorAt': errorAt!.millisecondsSinceEpoch,
    if (changedAt != null) 'changedAt': changedAt!.millisecondsSinceEpoch,
    'plan': [
      for (final p in plan) [p.$1.millisecondsSinceEpoch, p.$2.millisecondsSinceEpoch],
    ],
  };

  factory LoadStatus.fromJson(Object? j) {
    final s = LoadStatus();
    if (j is! Map) return s;
    DateTime? t(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    s
      ..on = j['on'] as bool?
      ..want = j['want'] as bool?
      ..target = (j['target'] as num?)?.toDouble()
      ..reason = '${j['reason'] ?? ''}'
      ..safety = j['safety'] == true
      ..temp = (j['temp'] as num?)?.toDouble()
      ..error = j['error'] == null ? null : '${j['error']}'
      ..at = t(j['at'])
      ..setpoint = (j['setpoint'] as num?)?.toDouble()
      ..shift = (j['shift'] as num?)?.toDouble() ?? 0
      ..fallback = j['fallback'] == true
      ..sensor = '${j['sensor'] ?? 'none'}'
      ..sensorError = j['sensorError'] == null ? null : '${j['sensorError']}'
      ..errorAt = t(j['errorAt'])
      ..changedAt = t(j['changedAt'])
      ..plan = [
        for (final p in (j['plan'] as List? ?? const []))
          if (p is List && p.length >= 2)
            (
              DateTime.fromMillisecondsSinceEpoch((p[0] as num).toInt()),
              DateTime.fromMillisecondsSinceEpoch((p[1] as num).toInt()),
            ),
      ];
    return s;
  }
}

/// R612: a manual override of one load: on / off (switch) or boost / saving (thermostat) until [until].
class ManualOverride {
  ManualOverride({required this.on, required this.since, required this.until});
  final bool on;
  final DateTime since;
  final DateTime until;

  bool activeAt(DateTime t) => t.isBefore(until);

  Map<String, dynamic> toJson() => {
    'on': on,
    'since': since.millisecondsSinceEpoch,
    'until': until.millisecondsSinceEpoch,
  };

  static ManualOverride? fromJson(Object? j) {
    if (j is! Map || j['until'] is! num) return null;
    return ManualOverride(
      on: j['on'] == true,
      since: DateTime.fromMillisecondsSinceEpoch(((j['since'] ?? j['until']) as num).toInt()),
      until: DateTime.fromMillisecondsSinceEpoch((j['until'] as num).toInt()),
    );
  }
}

typedef HeatRead = Future<Object?> Function(Map<String, dynamic> conn, Map<String, dynamic> spec);
typedef HeatSend = Future<void> Function(Map<String, dynamic> conn, Map<String, dynamic> spec, Object? value);
typedef HeatNotify = Future<void> Function(String title, String body, int priority);

class SmartHeatingRunner {
  SmartHeatingRunner({
    required this.read,
    required this.send,
    this.notify,
    PriceService? prices,
    WeatherService? weather,
    this.every = const Duration(minutes: 1),
    DateTime Function()? clock,
    this.log,
    this.saveState,
    this.thermoTemp,
  }) : prices = prices ?? PriceService.shared,
       weather = weather ?? WeatherService.shared,
       clock = clock ?? DateTime.now;
  final HeatRead read;
  final HeatSend send;
  final HeatNotify? notify;
  final PriceService prices;
  final WeatherService weather;
  final Duration every;
  final DateTime Function() clock;
  final void Function(String)? log;

  /// Persists the fireplace state and the notices (bridge store).
  final void Function(Map<String, dynamic> state)? saveState;

  /// Current temperature of a Molaplan thermostat (from the thermostat runner).
  final double? Function(String thermostatId)? thermoTemp;

  SmartHeatingJob? job;
  FireplaceState fireplace = FireplaceState();
  final notices = <HeatingNotice>[];
  final loads = <String, LoadStatus>{};
  final _plans = <String, List<PlanHour>>{};
  final _planAt = <String, DateTime>{};
  final _planSp = <String, double>{};
  final _lastNotice = <String, DateTime>{};
  bool? _holidayWas;
  PriceSeries? _series;
  Forecast? _forecast;
  Timer? _timer;
  bool _running = false;
  static const sensorTimeout = Duration(minutes: 10);
  final _lastTemp = <String, (double, DateTime)>{};
  final _sensorErr = <String, String>{};

  /// R612: manual overrides by load id.
  final manual = <String, ManualOverride>{};

  /// Cooling seen by the fireplace sensor that ends fireplace mode (°C below the peak).
  static const coolDrop = 1.0;
  static const minFireplace = Duration(hours: 2);

  void loadState(Map<String, dynamic>? s) {
    if (s == null) return;
    fireplace = FireplaceState.fromJson(s['fireplace']);
    notices
      ..clear()
      ..addAll([
        for (final n in (s['notices'] as List? ?? const []))
          if (n is Map) HeatingNotice.fromJson(Map<String, dynamic>.from(n)),
      ]);
    manual.clear();
    final m = s['manual'];
    if (m is Map) {
      for (final e in m.entries) {
        final o = ManualOverride.fromJson(e.value);
        if (o != null) manual['${e.key}'] = o;
      }
    }
  }

  /// MPL-40 "Tyhjennä ilmoitukset".
  void clearNotices() {
    notices.clear();
    _lastNotice.clear();
    saveState?.call(stateJson());
  }

  Map<String, dynamic> stateJson() => {
    'fireplace': fireplace.toJson(),
    'notices': [for (final n in notices.take(100)) n.toJson()],
    'manual': {for (final e in manual.entries) e.key: e.value.toJson()},
  };

  /// R612: manual override for [loadId] (null = every enabled load): on / off for [hours] (1–12).
  /// Safety limits still win. Ends by itself.
  void setManual({String? loadId, required bool on, int hours = 2}) {
    final now = clock();
    final until = now.add(Duration(hours: hours.clamp(1, 12)));
    final ids = loadId != null
        ? [loadId]
        : [
            for (final l in job?.config.loads ?? const <HeatLoad>[])
              if (l.enabled) l.id,
          ];
    for (final id in ids) {
      manual[id] = ManualOverride(on: on, since: now, until: until);
      log?.call('smart heating "${_name(id)}": manual override ${on ? 'ON' : 'OFF'} until $until');
    }
    saveState?.call(stateJson());
    unawaited(tick());
  }

  /// R612: ends the manual override of [loadId] (null = all).
  void clearManual({String? loadId}) {
    if (loadId == null) {
      manual.clear();
    } else {
      manual.remove(loadId);
    }
    saveState?.call(stateJson());
    unawaited(tick());
  }

  ManualOverride? manualFor(String loadId, DateTime now) {
    final m = manual[loadId];
    return m != null && m.activeAt(now) ? m : null;
  }

  void update(SmartHeatingJob? j) {
    job = j;
    loads.removeWhere((id, _) => j == null || !j.config.loads.any((l) => l.id == id));
    _planAt.clear();
    unawaited(tick());
  }

  void start() {
    _timer ??= Timer.periodic(every, (_) => tick());
    unawaited(tick());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  bool get _active => job != null && job!.config.loads.any(
    (l) => job!.config.enabledFor(l.placeId) && l.enabled,
  );

  int get slotMinutes => slotMinutesOf(_series);

  double? cost(DateTime h) {
    final p = _series?.at(h) ?? _series?.hourly().at(h);
    if (p == null) return null;
    return job?.contract?.unitAt(h, spotEurMwh: p.eurMwh)?.inc ?? p.eurMwh / 10;
  }

  double? outdoor(DateTime h) => _forecast?.at(h);

  String _t(String fi, String en) => job?.lang == 'fi' || job == null ? fi : en;

  void _notice(
    String kind,
    String fi,
    String en, {
    String? loadId,
    int priority = 3,
    Duration every = const Duration(hours: 6),
  }) {
    final key = '$kind:${loadId ?? ''}';
    final now = clock();
    final last = _lastNotice[key];
    if (last != null && now.difference(last) < every) return;
    _lastNotice[key] = now;
    final n = HeatingNotice(at: now, kind: kind, loadId: loadId, fi: fi, en: en, priority: priority);
    // MPL-40: one notice per kind + device + text (the newest), none older than a week.
    notices.removeWhere((o) => o.kind == kind && o.loadId == loadId && o.fi == fi);
    notices.removeWhere((o) => now.difference(o.at) > heatNoticeMaxAge);
    notices.insert(0, n);
    if (notices.length > 100) notices.removeRange(100, notices.length);
    log?.call('smart heating: $kind ${loadId ?? ''}');
    if (job?.config.notify == true && notify != null) {
      unawaited(notify!(_t('Älykäs lämmitys', 'Smart heating'), _t(fi, en), priority).catchError((Object _) {}));
    }
    saveState?.call(stateJson());
  }

  String _name(String loadId) => job?.names[loadId]?.isNotEmpty == true ? job!.names[loadId]! : loadId;

  // ---- fireplace
  void startFireplace({int? hours, bool? untilCool}) {
    final now = clock();
    final h = (hours ?? job?.config.fireplaceHours ?? 18).clamp(12, 24);
    fireplace = FireplaceState(
      since: now,
      until: now.add(Duration(hours: h)),
      untilCool: untilCool ?? job?.config.fireplaceUntilCool ?? true,
    );
    _notice(
      'fireplace_on',
      'Takka-tila päällä $h h: sähkölämmitystä vähennetään.',
      'Fireplace mode on for $h h: electric heating is reduced.',
      every: Duration.zero,
    );
    unawaited(tick());
  }

  void stopFireplace({String why = 'stopped'}) {
    if (fireplace.since == null) return;
    fireplace = FireplaceState();
    final (fi, en) = switch (why) {
      'cooled' => (
        'Takka-tila päättyi: huone on alkanut jäähtyä. Lämmitys palaa normaaliksi.',
        'Fireplace mode ended: the room is cooling. Heating is back to normal.',
      ),
      'time' => (
        'Takka-tila päättyi (aika täynnä). Lämmitys palaa normaaliksi.',
        'Fireplace mode ended (time is up). Heating is back to normal.',
      ),
      _ => (
        'Takka-tila lopetettiin. Lämmitys palaa normaaliksi.',
        'Fireplace mode stopped. Heating is back to normal.',
      ),
    };
    _notice('fireplace_off', fi, en, every: Duration.zero);
    unawaited(tick());
  }

  Future<double?> _readTemp(String key, ThermoCommand? c, DateTime now) async {
    if (c != null) {
      try {
        final v = _num(await read(c.conn, c.spec));
        if (v != null) {
          _lastTemp[key] = (v, now);
          _sensorErr.remove(key);
        } else {
          _sensorErr[key] = 'No temperature value in the reply';
        }
      } catch (e) {
        _sensorErr[key] = '$e';
      }
    }
    final l = _lastTemp[key];
    return l != null && now.difference(l.$2) < sensorTimeout ? l.$1 : null;
  }

  static double? _num(Object? v) {
    if (v is num) return v.toDouble();
    if (v is Map && v['value'] is num) return (v['value'] as num).toDouble();
    return double.tryParse('${v ?? ''}'.replaceAll(',', '.').replaceAll(RegExp(r'[^0-9.\-]'), ''));
  }

  /// Thermostat hook: the target smart heating wants for [c] now (null = leave it alone).
  double? thermostatTarget(ThermostatConfig c, DateTime now, double base, double? temp) {
    if (!_active || c.mode == 'off' || c.mode == 'cool' || !c.enabled) return null;
    final l = job!.config.loads
        .where((x) => x.enabled && job!.config.enabledFor(x.placeId) && x.control == 'thermostat' && x.thermostatId == c.id)
        .firstOrNull;
    if (l == null) return null;
    // Weather plan from the thermostat's own setpoint (rebuilt every 15 min or when it changes).
    final pa = _planAt[l.id];
    if (pa == null || now.difference(pa) >= const Duration(minutes: 15) || _planSp[l.id] != c.setpoint) {
      _plans[l.id] = planHeating(
        now: now,
        comfort: c.setpoint,
        settings: weatherPlanSettings(job!.config, l),
        price: cost,
        outdoor: outdoor,
      );
      _planAt[l.id] = now;
      _planSp[l.id] = c.setpoint;
    }
    final d = decideThermostat(
      job!.config,
      l,
      _inputs(now, temp, loadId: l.id),
      c.setpoint,
      plan: _plans[l.id] ?? const [],
    );
    final st = loads.putIfAbsent(l.id, LoadStatus.new)
      ..target = d.target
      ..reason = d.reason
      ..safety = d.safety
      ..temp = temp
      ..sensor = temp == null ? 'offline' : 'ok'
      ..at = now;
    if (d.safety) {
      _notice(
        'min_temp',
        '${_name(l.id)}: lämpötila alle turvarajan – tavoite nostettu ${d.target!.toStringAsFixed(1)} °C:een.',
        '${_name(l.id)}: temperature below the safety limit – target raised to ${d.target!.toStringAsFixed(1)} °C.',
        loadId: l.id,
        priority: 4,
      );
    }
    st.safety = d.safety;
    return d.target;
  }

  HeatInputs _inputs(DateTime now, double? temp, {String? loadId, bool? lastOn}) {
    final c = job!.config;
    final m = loadId == null ? null : manualFor(loadId, now);
    final load = loadId == null ? null : c.loads.where((l) => l.id == loadId).firstOrNull;
    final holiday = c.holidayFor(load?.placeId);
    return HeatInputs(
      now: now,
      cost: cost,
      outdoor: outdoor,
      temp: temp,
      holiday: holiday.activeAt(now),
      holidayEnd: holiday.to,
      fireplace: fireplace.activeAt(now),
      manualOn: m?.on,
      manualUntil: m?.until,
      lastOn: lastOn,
      slotMinutes: slotMinutes,
    );
  }

  /// One evaluation. A call while one runs waits for it and then evaluates again (so the caller
  /// sees a run that started after its own changes).
  Future<void> tick() async {
    while (_current != null) {
      await _current;
    }
    final f = _current = _tick();
    try {
      await f;
    } finally {
      if (identical(_current, f)) _current = null;
    }
  }

  Future<void>? _current;

  Future<void> _tick() async {
    if (_running) return;
    _running = true;
    try {
      if (!_active) return;
      final j = job!;
      final c = j.config;
      final now = clock();
      final before = manual.length;
      manual.removeWhere((_, m) => !m.activeAt(now));
      if (manual.length != before) saveState?.call(stateJson());
      try {
        if (j.zone != null) _series = await prices.get(j.zone!);
      } catch (_) {}
      try {
        if (j.home != null) _forecast = await weather.forecast(j.home!);
      } catch (_) {}
      if (_series == null || dayCosts(now, cost, slotMinutes: slotMinutes) == null) {
        _notice(
          'noprice',
          'Sähkön hintoja ei saatu: lämmitys toimii tavallisesti, kunnes hinnat tulevat.',
          'No electricity prices: heating runs normally until prices are available.',
          every: const Duration(hours: 12),
        );
      }
      // Fireplace mode: time or cooling ends it.
      if (fireplace.since != null) {
        if (!fireplace.activeAt(now)) {
          stopFireplace(why: 'time');
        } else if (fireplace.untilCool) {
          final t = await _readTemp('_fire', j.fireSensor, now);
          if (t != null) {
            fireplace.peak = math.max(fireplace.peak ?? t, t);
            if (now.difference(fireplace.since!) >= minFireplace && t <= fireplace.peak! - coolDrop) {
              stopFireplace(why: 'cooled');
            }
          }
        }
      }
      // Holiday transitions.
      final hol = c.loads.any((l) => c.holidayFor(l.placeId).activeAt(now));
      if (_holidayWas != null && hol != _holidayWas) {
        hol
            ? _notice(
                'holiday_on',
                'Lomatila alkoi yhdellä tai useammalla paikalla.',
                'Holiday mode started at one or more places.',
                every: Duration.zero,
              )
            : _notice(
                'holiday_off',
                'Lomatila päättyi: lämmitys palaa normaaliksi.',
                'Holiday mode ended: heating is back to normal.',
                every: Duration.zero,
              );
      }
      _holidayWas = hol;
      for (final l in c.loads) {
        if (!l.enabled || !c.enabledFor(l.placeId) || (l.control != 'switch' && l.control != 'setpoint')) continue;
        final st = loads.putIfAbsent(l.id, LoadStatus.new);
        final hasSensor = j.sensors.containsKey(l.id);
        final temp = await _readTemp(l.id, j.sensors[l.id], now);
        st
          ..sensor = !hasSensor ? 'none' : (temp == null ? 'offline' : 'ok')
          ..sensorError = temp == null ? _sensorErr[l.id] : null;
        if (hasSensor && temp == null && l.info.space) {
          final sensorFi = l.tempControl
              ? 'lämpötilaohjaus ja turvarajat eivät ole käytössä, ${switch (l.fallback) {
                  'on' => 'lämmitys pidetään päällä',
                  'off' => 'lämmitys pidetään pois',
                  _ => 'lämmitys noudattaa hintaohjausta',
                }}'
              : 'turvarajat eivät ole käytössä, lämmitys noudattaa hintaohjausta';
          final sensorEn = l.tempControl
              ? 'temperature control and safety limits are off, ${switch (l.fallback) {
                  'on' => 'heating is kept on',
                  'off' => 'heating is kept off',
                  _ => 'heating follows the price schedule',
                }}'
              : 'safety limits are off, heating follows the price schedule';
          _notice(
            'sensor_lost',
            '${_name(l.id)}: lämpöanturi ei vastaa – $sensorFi. Tarkista anturin paristo ja verkkoyhteys tai valitse toinen anturi lämmityslaitteen asetuksista.',
            '${_name(l.id)}: the temperature sensor is not answering – $sensorEn. Check the sensor battery and network, or pick another sensor in the heating device settings.',
            loadId: l.id,
            priority: 4,
            every: const Duration(hours: 12),
          );
        }
        final x = _inputs(now, temp, loadId: l.id, lastOn: st.on);
        var d = decideSwitch(c, l, x);
        // Max-off guard: never off longer than allowed (not in fireplace mode – the fire heats).
        final safety = c.safetyFor(l.placeId);
        final maxOff = l.maxOffHours ?? safety.maxOffHours ?? recommend(l.type, c.siteFor(l.placeId), control: l.control).maxOff;
        final tempOff = d.reason == 'warm' || d.reason.startsWith('temp_') || d.reason == 'manual_off';
        if (st.forcedUntil != null && now.isBefore(st.forcedUntil!) && d.on == false && !tempOff) {
          d = HeatDecision(on: true, reason: 'max_off', safety: true);
        } else if (d.on == false &&
            !x.fireplace &&
            !tempOff &&
            !(x.holiday && !l.info.space) &&
            st.offSince != null &&
            now.difference(st.offSince!) >= Duration(minutes: (maxOff * 60).round())) {
          st.forcedUntil = now.add(const Duration(hours: 1));
          d = HeatDecision(on: true, reason: 'max_off', safety: true);
          _notice(
            'max_off',
            '${_name(l.id)}: ollut pois ${maxOff.toStringAsFixed(maxOff % 1 == 0 ? 0 : 1)} h – lämmitetään tunti.',
            '${_name(l.id)}: off for ${maxOff.toStringAsFixed(maxOff % 1 == 0 ? 0 : 1)} h – heating for an hour.',
            loadId: l.id,
            priority: 2,
            every: const Duration(hours: 12),
          );
        }
        // R611: shortest on / off times (not for safety limits or a manual override).
        if (!d.safety && d.until == null && st.on != null && st.changedAt != null && d.on != st.on) {
          final since = now.difference(st.changedAt!);
          if (st.on == true && l.minOnMinutes > 0 && since < Duration(minutes: l.minOnMinutes)) {
            d = HeatDecision(on: true, reason: 'min_on', setpoint: d.setpoint, shift: d.shift);
          } else if (st.on == false && l.minOffMinutes > 0 && since < Duration(minutes: l.minOffMinutes)) {
            d = HeatDecision(on: false, reason: 'min_off', setpoint: d.setpoint, shift: d.shift);
          }
        }
        if (d.reason == 'frost' || d.reason == 'min_temp') {
          _notice(
            d.reason,
            d.reason == 'frost'
                ? '${_name(l.id)}: jäätymisvaara (${temp!.toStringAsFixed(1)} °C) – lämmitys päällä.'
                : '${_name(l.id)}: lämpötila ${temp!.toStringAsFixed(1)} °C on alle turvarajan – lämmitys päällä.',
            d.reason == 'frost'
                ? '${_name(l.id)}: frost risk (${temp.toStringAsFixed(1)} °C) – heating on.'
                : '${_name(l.id)}: ${temp.toStringAsFixed(1)} °C is below the safety limit – heating on.',
            loadId: l.id,
            priority: d.reason == 'frost' ? 5 : 4,
          );
        }
        st
          ..temp = temp
          ..reason = d.reason
          ..want = d.on
          ..safety = d.safety
          ..setpoint = d.setpoint
          ..shift = d.shift
          ..fallback = d.fallback
          ..at = now
          ..plan = _planFor(c, l, now);
        if (l.control == 'setpoint') {
          final sp = dhwSetpointFor(l, d);
          st
            ..target = sp
            ..setpoint = sp
            ..want = d.on
            ..plan = _planFor(c, l, now);
          final cmd = j.set[l.id];
          if (cmd == null) {
            st.error = 'no command';
            st.errorAt = now;
            continue;
          }
          if (st.on != d.on || (st.target != null && (st.target! - sp).abs() > 0.05) || st.error != null) {
            try {
              await send(cmd.conn, cmd.spec, sp);
              st
                ..on = d.on
                ..changedAt = now
                ..error = null
                ..errorAt = null;
              log?.call('smart heating "${_name(l.id)}": setpoint ${sp.toStringAsFixed(1)} °C (${d.reason})');
            } catch (e) {
              st.error = '$e';
              st.errorAt = now;
              continue;
            }
          }
          if (d.on == true) {
            st.offSince = null;
          } else {
            st.offSince ??= now;
          }
          continue;
        }
        final want = d.on!;
        if (want != st.on) {
          final cmd = want ? j.on[l.id] : j.off[l.id];
          if (cmd == null) {
            st.error = 'no command';
            st.errorAt = now;
            continue;
          }
          try {
            await send(cmd.conn, cmd.spec, want ? 1 : 0);
            st
              ..on = want
              ..changedAt = now
              ..error = null
              ..errorAt = null;
            log?.call('smart heating "${_name(l.id)}": ${want ? 'ON' : 'OFF'} (${d.reason})');
          } catch (e) {
            st.error = '$e';
            st.errorAt = now;
            continue;
          }
        }
        if (want) {
          st.offSince = null;
        } else {
          st.offSince ??= now;
        }
      }
    } finally {
      _running = false;
    }
  }

  /// Upcoming ON periods of a switch load from today's midnight through tomorrow (no sensor, no
  /// runtime guards). Steps are 15 min when prices are quarter-hourly, otherwise one hour.
  List<(DateTime, DateTime)> _planFor(SmartHeatingConfig c, HeatLoad l, DateTime now) {
    final step = slotMinutes;
    final out = <(DateTime, DateTime)>[];
    DateTime? start;
    final midnight = DateTime(now.year, now.month, now.day);
    final end = midnight.add(const Duration(days: 2));
    var last = midnight;
    for (var t = midnight; t.isBefore(end); t = t.add(Duration(minutes: step))) {
      final x = HeatInputs(
        now: t,
        cost: cost,
        outdoor: outdoor,
        holiday: c.holidayFor(l.placeId).activeAt(t),
        holidayEnd: c.holidayFor(l.placeId).to,
        fireplace: fireplace.activeAt(t),
        slotMinutes: step,
      );
      final d = decideSwitch(c, l.tempControl ? (l.copy()..tempControl = false) : l, x);
      if (d.reason == 'noprice' && t.isAfter(now)) break;
      last = t.add(Duration(minutes: step));
      final on = d.on == true;
      if (on && start == null) start = t;
      if (!on && start != null) {
        out.add((start, t));
        start = null;
      }
    }
    if (start != null) out.add((start, last));
    return out;
  }

  Map<String, dynamic> statusJson() {
    final now = clock();
    final c = job?.config;
    return {
      'enabled': _active,
      'mode': !_active
          ? 'off'
          : fireplace.activeAt(now)
          ? 'fireplace'
          : (c!.holiday.activeAt(now) ? 'holiday' : 'normal'),
      'fireplace': fireplace.toJson(),
      'loads': {
        for (final e in loads.entries)
          e.key: {...e.value.toJson(), if (explainOf(e.key) != null) 'explain': explainOf(e.key)!.toJson()},
      },
      'manual': {
        for (final e in manual.entries)
          if (e.value.activeAt(now)) e.key: e.value.toJson(),
      },
      'notices': [for (final n in notices.take(30)) n.toJson()],
      'v': 2,
    };
  }

  /// The shared explanation of one load: the same state the app shows (R617).
  HeatExplanation? explainOf(String loadId) {
    final j = job;
    final st = loads[loadId];
    if (j == null || st == null) return null;
    final l = j.config.loads.where((x) => x.id == loadId).firstOrNull;
    if (l == null) return null;
    final now = clock();
    return explainLoad(
      j.config,
      l,
      _inputs(now, st.temp, loadId: loadId, lastOn: st.on),
      st: st,
      manual: manual[loadId],
      sensorChosen: j.sensors.containsKey(loadId),
    );
  }
}
