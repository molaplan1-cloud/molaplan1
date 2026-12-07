/// MPL-41 (R805): the ILP device's status and commands (the same JSON as the firmware's
/// lib/ilpcore: statusJson / applySet).
library;

const ilpModes = ['heat', 'cool', 'dry', 'fan', 'auto'];
const ilpFans = ['auto', 'min', 'low', 'medium', 'high', 'max'];

/// Vertical louver choices (firmware `vane`): auto = swing, off = the unit's own position.
const ilpVanes = ['auto', 'highest', 'high', 'middle', 'low', 'lowest', 'off'];

/// Horizontal louver choices (firmware `hvane`).
const ilpHVanes = [
  'auto',
  'leftmax',
  'left',
  'middle',
  'right',
  'rightmax',
  'off',
];

(String, String) ilpVaneText(String v) => switch (v) {
  'auto' => ('Heilutus', 'Swing'),
  'highest' => ('Ylin', 'Top'),
  'high' => ('Ylä', 'Upper'),
  'middle' => ('Keski', 'Middle'),
  'low' => ('Ala', 'Lower'),
  'lowest' => ('Alin', 'Bottom'),
  'off' => ('Pysäytetty', 'Fixed'),
  _ => (v, v),
};

(String, String) ilpHVaneText(String v) => switch (v) {
  'auto' => ('Heilutus', 'Swing'),
  'leftmax' => ('Vasen ääri', 'Far left'),
  'left' => ('Vasen', 'Left'),
  'middle' => ('Keski', 'Middle'),
  'right' => ('Oikea', 'Right'),
  'rightmax' => ('Oikea ääri', 'Far right'),
  'off' => ('Pysäytetty', 'Fixed'),
  _ => (v, v),
};

/// Common IR protocols (IRremoteESP8266 names) for "Lämpöpumpun merkki" under Edistyneet.
const ilpBrands = <(String, String)>[
  ('MITSUBISHI_HEAVY_152', 'Mitsubishi Heavy (SRK/ZS, 152-bit)'),
  ('MITSUBISHI_HEAVY_88', 'Mitsubishi Heavy (88-bit)'),
  ('MITSUBISHI_AC', 'Mitsubishi Electric'),
  ('DAIKIN', 'Daikin'),
  ('PANASONIC_AC', 'Panasonic'),
  ('TOSHIBA_AC', 'Toshiba'),
  ('FUJITSU_AC', 'Fujitsu'),
  ('LG', 'LG'),
  ('SAMSUNG_AC', 'Samsung'),
  ('GREE', 'Gree'),
  ('HITACHI_AC', 'Hitachi'),
  ('MIDEA', 'Midea'),
  ('CARRIER_AC64', 'Carrier'),
  ('ELECTRA_AC', 'Electra'),
  ('HAIER_AC_YRW02', 'Haier'),
  ('SHARP_AC', 'Sharp'),
];

/// Hardware variants: A = IR + own room sensor, B = wired to the indoor unit's service / Wi-Fi connector.
const ilpVariants = <(String, String, String)>[
  ('ir', 'IR-ohjaus (oma lämpöanturi)', 'IR control (own temperature sensor)'),
  ('wired', 'Johdotettu sisäyksikköön', 'Wired to the indoor unit'),
];

/// Variant B protocol drivers (firmware lib/ilpcore/hp_wired.cpp kBrands ids).
const ilpWiredBrands = <(String, String)>[
  ('mitsubishi_cn105', 'Mitsubishi Electric (CN105)'),
  ('panasonic_cnt', 'Panasonic (CN-CNT)'),
  ('mhi_spi', 'Mitsubishi Heavy (CNS)'),
  ('midea', 'Midea ja rinnakkaismerkit (USB)'),
  ('daikin_s21', 'Daikin (S21)'),
  ('toshiba', 'Toshiba (CN22)'),
  ('gree', 'Gree / Sinclair'),
];

(String, String) ilpModeText(String m) => switch (m) {
  'heat' => ('Lämmitys', 'Heat'),
  'cool' => ('Jäähdytys', 'Cool'),
  'dry' => ('Kuivaus', 'Dry'),
  'fan' => ('Tuuletus', 'Fan'),
  'auto' => ('Automaatti', 'Auto'),
  _ => (m, m),
};

(String, String) ilpFanText(String f) => switch (f) {
  'auto' => ('Automaattinen', 'Automatic'),
  'min' => ('Hiljaisin', 'Quietest'),
  'low' => ('Pieni', 'Low'),
  'medium' => ('Keskitaso', 'Medium'),
  'high' => ('Suuri', 'High'),
  'max' => ('Suurin', 'Highest'),
  _ => (f, f),
};

(String, String) ilpFaultText(String code) => switch (code) {
  'no_wifi' => ('Ei Wi-Fi-yhteyttä', 'No Wi-Fi connection'),
  'no_cloud' => (
    'Ei yhteyttä Molaplan-palveluun',
    'No connection to the Molaplan service',
  ),
  'sensor' => (
    'Lämpötila-anturi ei vastaa',
    'The temperature sensor does not answer',
  ),
  'ir' => (
    'Lämpöpumpun merkkiä ei ole valittu (Edistyneet)',
    'Heat pump brand not chosen (Advanced)',
  ),
  'hp_comm' => (
    'Lämpöpumpun ohjauskäsky ei mennyt perille',
    'The command did not reach the heat pump',
  ),
  'hp_link' => (
    'Ei yhteyttä sisäyksikköön (tarkista johdotus ja merkki)',
    'No connection to the indoor unit (check the wiring and brand)',
  ),
  'hp_error' => (
    'Sisäyksikkö ilmoittaa vikakoodin',
    'The indoor unit reports a fault code',
  ),
  'frost' => (
    'Huonelämpö alle jäätymisrajan',
    'Room temperature below freezing limit',
  ),
  'overheat' => (
    'Huonelämpö poikkeuksellisen korkea',
    'Room temperature unusually high',
  ),
  'clock' => ('Laitteen kello ei ole ajassa', 'The device clock is not set'),
  _ => ('Vika: $code', 'Fault: $code'),
};

class IlpStatus {
  IlpStatus({
    this.power = false,
    this.mode = 'heat',
    this.setpoint = 21,
    this.fan = 'auto',
    this.swing = false,
    this.room,
    this.faults = const [],
    this.rssi,
    this.fw = '',
    this.brand = '',
    this.name = '',
    this.nameKnown = false,
    this.variant = 'ir',
    this.vane = '',
    this.hvane = '',
    this.vaneCap = 'pos',
    this.hvaneCap = false,
    this.seq = 0,
    this.src = '',
    this.hpLink,
    this.outdoor,
    this.compressorHz,
    this.running,
    this.defrost = false,
    this.hpError = '',
    this.ts,
  });
  final bool power;
  final String mode;
  final double setpoint;
  final String fan;
  final bool swing;
  final double? room;
  final List<String> faults;
  final int? rssi;
  final String fw;
  final String brand;

  /// Name stored on the device (set from the app).
  final String name;

  /// True when the firmware reports a `name` field at all (older firmware would misread a name-only config).
  final bool nameKnown;
  final String variant;
  final String vane;

  /// Horizontal louver position ('' = unknown / not supported).
  final String hvane;

  /// What the louver controls can do on this unit: `none`, `swing` (on/off only) or `pos` (positions).
  final String vaneCap;
  final bool hvaneCap;

  /// Last change ordering the device applied (ms, sender's clock) and who made it (app / lan / unit).
  final int seq;
  final String src;

  /// Wired variant only: the link to the indoor unit and what the unit itself reports.
  final bool? hpLink;
  final double? outdoor;
  final double? compressorHz;
  final bool? running;
  final bool defrost;
  final String hpError;
  final DateTime? ts;

  bool get wired => variant == 'wired';

  factory IlpStatus.fromJson(Map<String, dynamic> j) {
    final ts = j['ts'];
    final caps = j['caps'] is Map
        ? (j['caps'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final hp = j['hp'] is Map
        ? (j['hp'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    return IlpStatus(
      power: j['power'] == true,
      mode: ilpModes.contains(j['mode']) ? j['mode'] as String : 'heat',
      setpoint: (j['setpoint'] as num?)?.toDouble() ?? 21,
      fan: ilpFans.contains(j['fan']) ? j['fan'] as String : 'auto',
      swing: j['swing'] == true,
      room: (j['room'] as num?)?.toDouble(),
      faults: [for (final f in (j['faults'] as List? ?? const [])) '$f'],
      rssi: (j['rssi'] as num?)?.toInt(),
      fw: '${j['fw'] ?? ''}',
      brand: '${j['brand'] ?? ''}',
      name: '${j['name'] ?? ''}',
      nameKnown: j.containsKey('name'),
      variant: j['variant'] == 'wired' ? 'wired' : 'ir',
      vane: '${j['vane'] ?? ''}',
      hvane: '${j['hvane'] ?? ''}',
      vaneCap:
          caps['vane'] is String &&
              const ['none', 'swing', 'pos'].contains(caps['vane'])
          ? caps['vane'] as String
          : 'pos',
      hvaneCap: caps['hvane'] == true,
      seq: (j['seq'] as num?)?.toInt() ?? 0,
      src: '${j['src'] ?? ''}',
      hpLink: hp['link'] is bool ? hp['link'] as bool : null,
      outdoor: (hp['outdoor'] as num?)?.toDouble(),
      compressorHz: (hp['compHz'] as num?)?.toDouble(),
      running: hp['running'] is bool ? hp['running'] as bool : null,
      defrost: hp['defrost'] == true,
      hpError: '${hp['error'] ?? ''}',
      // Only a real wall-clock time (the device sends uptime until its clock is set).
      ts: ts is num && ts > 1700000000000
          ? DateTime.fromMillisecondsSinceEpoch(ts.toInt())
          : null,
    );
  }

  IlpStatus copyWith({
    bool? power,
    String? mode,
    double? setpoint,
    String? fan,
    bool? swing,
    String? vane,
    String? hvane,
  }) => IlpStatus(
    power: power ?? this.power,
    mode: mode ?? this.mode,
    setpoint: setpoint ?? this.setpoint,
    fan: fan ?? this.fan,
    swing: swing ?? this.swing,
    room: room,
    faults: faults,
    rssi: rssi,
    fw: fw,
    brand: brand,
    name: name,
    nameKnown: nameKnown,
    variant: variant,
    vane: vane ?? this.vane,
    hvane: hvane ?? this.hvane,
    vaneCap: vaneCap,
    hvaneCap: hvaneCap,
    seq: seq,
    src: src,
    hpLink: hpLink,
    outdoor: outdoor,
    compressorHz: compressorHz,
    running: running,
    defrost: defrost,
    hpError: hpError,
    ts: ts,
  );
}

/// Topics of one device (see mqtt-broker/src/acl.ts).
class IlpTopics {
  IlpTopics(this.id);
  final String id;
  String get cmd => 'mp/$id/cmd';
  String get state => 'mp/$id/state';
  String get online => 'mp/$id/online';
  String get resp => 'mp/$id/resp';
  String get diag => 'mp/$id/diag';
  String get all => 'mp/$id/#';
}

final _idRe = RegExp(r'^[0-9a-f]{16}$');
bool validDeviceId(String id) => _idRe.hasMatch(id);

/// A diagnostics snapshot from `mp/<id>/diag` or a `diag_log` command reply (R819).
class IlpDiag {
  IlpDiag(this.raw);
  final Map<String, dynamic> raw;

  static IlpDiag? tryParse(Object? j) {
    if (j is! Map) return null;
    final m = Map<String, dynamic>.from(j);
    if (m['fw'] == null && m['rssi'] == null && m['log'] == null) return null;
    return IlpDiag(m);
  }

  int _i(String k) => (raw[k] as num?)?.toInt() ?? 0;
  bool _b(String k) => raw[k] == true;
  String _s(String k) => '${raw[k] ?? ''}';

  String get fw => _s('fw');
  String get board => _s('board');
  String get reset => _s('reset');
  int get upS => _i('up_s');
  int get heap => _i('heap');
  int get heapMin => _i('heap_min');
  int get rssi => _i('rssi');
  int get ch => _i('ch');
  int get bssid8 => _i('bssid8');
  int get wifiDown => _i('wifi_down');
  int get wifiReason => _i('wifi_reason');
  int get mqttDown => _i('mqtt_down');
  int get mqttErr => _i('mqtt_err');
  int get loopMaxMs => _i('loop_max_ms');
  int get busOk => _i('bus_ok');
  int get busBad => _i('bus_bad');
  int get busTo => _i('bus_to');
  int get busIdle => _i('bus_idle');
  int? get spiMaxUs => raw['spi_max_us'] == null ? null : _i('spi_max_us');
  int? get spiCpuPct => raw['spi_cpu_pct'] == null ? null : _i('spi_cpu_pct');
  bool get wifi => _b('wifi');
  bool get mqtt => _b('mqtt');
  List<Map<String, dynamic>> get log {
    final v = raw['log'];
    if (v is! List) return const [];
    return [
      for (final e in v)
        if (e is Map) Map<String, dynamic>.from(e),
    ];
  }

  /// Plain-Finnish verdict for the Wi-Fi signal.
  (String, String) get rssiVerdict {
    if (!wifi) return ('ei yhteyttä', 'no connection');
    if (rssi >= -65) return ('hyvä', 'good');
    if (rssi >= -75) return ('heikko', 'weak');
    return ('erittäin heikko – lisää antenni', 'very weak – fit an antenna');
  }

  String asText() {
    final r = rssiVerdict;
    final b = StringBuffer()
      ..writeln('fw=$fw board=$board up=${upS}s reset=$reset')
      ..writeln('heap=$heap min=$heapMin loop_max_ms=$loopMaxMs')
      ..writeln(
        'wifi=$wifi rssi=$rssi (${r.$1}) ch=$ch bssid8=$bssid8 downs=$wifiDown reason=$wifiReason',
      )
      ..writeln('mqtt=$mqtt downs=$mqttDown err=$mqttErr')
      ..writeln(
        'bus ok=$busOk bad=$busBad timeouts=$busTo idle=$busIdle'
        '${spiMaxUs != null ? ' spi_max_us=$spiMaxUs cpu=$spiCpuPct%' : ''}',
      );
    for (final e in log) {
      b.writeln('  +${e['ms']} ${e['k']} ${e['d']}');
    }
    return b.toString();
  }
}
