/// MPL-41 (R805): the ILP device's status and commands (the same JSON as the firmware's
/// lib/ilpcore: statusJson / applySet).
library;

const ilpModes = ['heat', 'cool', 'dry', 'fan', 'auto'];
const ilpFans = ['auto', 'min', 'low', 'medium', 'high', 'max'];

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
  'no_cloud' => ('Ei yhteyttä Molaplan-palveluun', 'No connection to the Molaplan service'),
  'sensor' => ('Lämpötila-anturi ei vastaa', 'The temperature sensor does not answer'),
  'ir' => ('Lämpöpumpun merkkiä ei ole valittu (Edistyneet)', 'Heat pump brand not chosen (Advanced)'),
  'hp_comm' => ('Lämpöpumpun ohjauskäsky ei mennyt perille', 'The command did not reach the heat pump'),
  'frost' => ('Huonelämpö alle jäätymisrajan', 'Room temperature below freezing limit'),
  'overheat' => ('Huonelämpö poikkeuksellisen korkea', 'Room temperature unusually high'),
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
  final DateTime? ts;

  factory IlpStatus.fromJson(Map<String, dynamic> j) {
    final ts = j['ts'];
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
      // Only a real wall-clock time (the device sends uptime until its clock is set).
      ts: ts is num && ts > 1700000000000 ? DateTime.fromMillisecondsSinceEpoch(ts.toInt()) : null,
    );
  }

  IlpStatus copyWith({bool? power, String? mode, double? setpoint, String? fan, bool? swing}) => IlpStatus(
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
  String get all => 'mp/$id/#';
}

final _idRe = RegExp(r'^[0-9a-f]{16}$');
bool validDeviceId(String id) => _idRe.hasMatch(id);
