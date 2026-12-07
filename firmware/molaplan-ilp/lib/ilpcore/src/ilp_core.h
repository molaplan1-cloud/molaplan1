// Molaplan ILP device (sold, pre-provisioned air-source heat pump controller) – portable rules,
// host-tested in test/test_ilp. Everything that needs the ESP32 lives in src/.
#pragma once
#include <ArduinoJson.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

#include <string>
#include <vector>

#include "hp_wired.h"
#include "mp_irhvac.h"

namespace ilp {

// ------------------------------------------------------------------ identity (written once at the factory)
struct Identity {
  std::string id;         // 16 lowercase hex
  std::string secret;     // 43 base64url chars (32 random bytes) – broker password, never shown
  std::string setupCode;  // 8 digits printed on the label: Wi-Fi password of the setup network and local PIN
  std::string setupHash;  // sha256 hex of setupCode – PIN checks compare hashes in constant time
  std::string variant;    // factory default hardware variant ("ir" / "wired"), survives a factory reset
  std::string brand;      // factory default brand / driver (may be empty)
  bool valid() const;
};
bool validId(const std::string& s);
bool validSecret(const std::string& s);
bool validSetupCode(const std::string& s);  // exactly 8 digits
/// Factory line "MPPROV {"id":…,"secret":…,"setup":"12345678"[,"variant":"wired","brand":"midea"]}" → identity.
bool parseProvision(const std::string& line, Identity& out, std::string& err);
Identity identityFromJson(const std::string& json);
std::string identityJson(const Identity& id);
/// "Molaplan-AB12" – the last 4 characters of the id, upper case.
std::string apSsid(const std::string& id);

// ------------------------------------------------------------------ local PIN (= setup code on the label)
bool checkCode(const std::string& setupHash, const std::string& code);  // constant time
/// Wrong PINs: 5 tries, then locked 60 s, doubling up to 15 min; a right PIN resets it.
class PinGuard {
 public:
  bool allowed(uint32_t nowMs) const;
  uint32_t lockedForMs(uint32_t nowMs) const;
  void failed(uint32_t nowMs);
  void succeeded();

 private:
  int fails_ = 0;
  int locks_ = 0;
  uint32_t until_ = 0;
  bool locked_ = false;
};
/// "••••••78" – never log or show a PIN in clear.
std::string maskPin(const std::string& pin);

// ------------------------------------------------------------------ command cooldown
class Cooldown {
 public:
  explicit Cooldown(uint32_t ms = 3000) : ms_(ms) {}
  bool take(uint32_t nowMs);
  uint32_t waitMs(uint32_t nowMs) const;

 private:
  uint32_t ms_;
  uint32_t last_ = 0;
  bool used_ = false;
};

// ------------------------------------------------------------------ faults
struct Inputs {
  bool wifiConfigured = false;
  bool wifiUp = false;
  bool cloudUp = false;
  uint32_t cloudDownMs = 0;   // how long the broker connection has been down
  bool sensorPresent = false;
  bool sensorOk = false;
  double room = NAN;
  bool irConfigured = false;  // heat pump brand chosen (IR protocol / wired driver)
  bool irOk = true;           // last IR send succeeded
  bool wired = false;         // variant B: on the indoor unit's connector
  bool hpLinkExpected = false;  // wired: past the start-up grace time
  bool hpLink = true;         // wired: the unit answered within 30 s
  std::string hpError;        // wired: the unit's own fault code
  bool clockSet = true;
  double frostBelow = 5;      // °C
  double overheatAbove = 35;  // °C
};
/// Active fault codes: no_wifi, no_cloud, sensor, ir, hp_comm, hp_link, hp_error, frost, overheat, clock.
std::vector<std::string> evalFaults(const Inputs& in);
const char* faultTextFi(const std::string& code);

// ------------------------------------------------------------------ thermostat
extern const char* const kUserModes[5];  // heat cool dry fan auto
struct Thermo {
  mp::IrState st;
  std::string variant = "ir";  // "ir" (A: IR + own sensor) or "wired" (B: indoor unit connector)
  std::string brand;  // ir: IRremoteESP8266 protocol name, e.g. "MITSUBISHI_HEAVY_152"; wired: hpw driver id
  std::string model;
  bool wired() const { return variant == "wired"; }
};
bool validVariant(const std::string& v);
/// The wired driver change for a validated "set" command (only the fields it names).
hpw::Cmd wiredCmd(JsonObjectConst cmd, const Thermo& t);
/// Copy what the unit reports into the thermostat state (wired: the unit is the truth).
void adoptUnit(const hpw::State& u, Thermo& t);
/// {"cmd":"set","power":true,"mode":"heat","temp":21.5,"fan":"auto","swing":false} → state.
/// Unknown fields are ignored; any bad value rejects the whole command (nothing changes).
bool applySet(JsonObjectConst cmd, Thermo& t, std::string& err, bool& changed);
/// {"cmd":"config","variant":"ir|wired","brand":"…","model":"…"} – fields left out stay.
bool applyConfig(JsonObjectConst cmd, Thermo& t, std::string& err);

struct Snapshot {
  bool power = false;
  std::string mode, fan, vane, hvane;
  double outdoor = NAN, compressorHz = NAN;
  std::string hpError;
  double setpoint = NAN, room = NAN;
  std::vector<std::string> faults;
};
/// Publish only on a real change (power/mode/fan/setpoint/faults, room ±0.5 °C) or on request,
/// never more often than every [minMs].
class ChangeTracker {
 public:
  explicit ChangeTracker(uint32_t minMs = 5000) : min_(minMs) {}
  bool shouldPublish(const Snapshot& s, uint32_t nowMs, bool requested = false);
  void published(const Snapshot& s, uint32_t nowMs);

 private:
  uint32_t min_;
  bool have_ = false;
  Snapshot last_;
  uint32_t at_ = 0;
};

/// Last-change-wins across clients (t409u): commands carry `seq` (the sender's wall-clock ms). A command older than
/// the last applied one is refused ("stale") and the device re-publishes its authoritative state instead.
class SeqGate {
 public:
  bool accept(uint64_t seq);
  uint64_t last() const { return last_; }

 private:
  uint64_t last_ = 0;
};

/// Status JSON published retained on mp/<id>/state and shown by the local page.
/// [unit] = what a wired unit reports (null for IR / not yet known).
void statusJson(JsonObject o, const Thermo& t, const Snapshot& s, const std::string& fw, int rssi, int64_t ts,
                const hpw::State* unit = nullptr, bool hpLink = false, uint64_t seq = 0,
                const std::string& src = "");

// ------------------------------------------------------------------ signed OTA (separate product key text)
std::string otaMessageIlp(const std::string& version, uint32_t code, uint32_t size, const std::string& sha256);

}  // namespace ilp
