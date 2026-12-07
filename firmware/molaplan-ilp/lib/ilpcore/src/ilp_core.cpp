#include "ilp_core.h"

#include <math.h>

#include "mp_crypto.h"

namespace ilp {

static bool allIn(const std::string& s, const char* set) {
  for (char c : s)
    if (!strchr(set, c)) return false;
  return true;
}

bool validId(const std::string& s) { return s.size() == 16 && allIn(s, "0123456789abcdef"); }
bool validSecret(const std::string& s) {
  return s.size() == 43 && allIn(s, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_");
}
bool validSetupCode(const std::string& s) { return s.size() == 8 && allIn(s, "0123456789"); }
bool Identity::valid() const { return validId(id) && validSecret(secret) && validSetupCode(setupCode) && setupHash.size() == 64; }

bool parseProvision(const std::string& line, Identity& out, std::string& err) {
  const std::string pre = "MPPROV ";
  if (line.rfind(pre, 0) != 0) {
    err = "not a provisioning line";
    return false;
  }
  JsonDocument d;
  if (deserializeJson(d, line.substr(pre.size()))) {
    err = "bad json";
    return false;
  }
  std::string id = d["id"] | "", secret = d["secret"] | "", setup = d["setup"] | "";
  if (!validId(id)) err = "bad id";
  else if (!validSecret(secret)) err = "bad secret";
  else if (!validSetupCode(setup)) err = "bad setup code";
  if (!err.empty()) return false;
  out.id = id;
  out.secret = secret;
  out.setupCode = setup;
  out.setupHash = mp::sha256Hex(setup);
  return true;
}

Identity identityFromJson(const std::string& json) {
  Identity i;
  JsonDocument d;
  if (deserializeJson(d, json)) return i;
  i.id = d["id"] | "";
  i.secret = d["secret"] | "";
  i.setupCode = d["code"] | "";
  if (validSetupCode(i.setupCode)) i.setupHash = mp::sha256Hex(i.setupCode);
  return i;
}

std::string identityJson(const Identity& i) {
  JsonDocument d;
  d["id"] = i.id;
  d["secret"] = i.secret;
  d["code"] = i.setupCode;
  std::string s;
  serializeJson(d, s);
  return s;
}

std::string apSsid(const std::string& id) {
  std::string t = id.size() >= 4 ? id.substr(id.size() - 4) : id;
  for (auto& c : t) c = (char)toupper((unsigned char)c);
  return "Molaplan-" + t;
}

bool checkCode(const std::string& setupHash, const std::string& code) {
  if (!validSetupCode(code) || setupHash.size() != 64) return false;
  return mp::sameMac(mp::sha256Hex(code), setupHash);
}

bool PinGuard::allowed(uint32_t now) const { return !locked_ || (int32_t)(now - until_) >= 0; }
uint32_t PinGuard::lockedForMs(uint32_t now) const { return allowed(now) ? 0 : until_ - now; }
void PinGuard::failed(uint32_t now) {
  if (locked_ && allowed(now)) locked_ = false;
  if (++fails_ >= 5) {
    uint32_t ms = 60000u << (locks_ < 4 ? locks_ : 4);
    if (ms > 900000u) ms = 900000u;
    locks_++;
    fails_ = 0;
    locked_ = true;
    until_ = now + ms;
  }
}
void PinGuard::succeeded() {
  fails_ = 0;
  locks_ = 0;
  locked_ = false;
}

std::string maskPin(const std::string& pin) {
  if (pin.size() <= 2) return std::string(pin.size(), '*');
  return std::string(pin.size() - 2, '*') + pin.substr(pin.size() - 2);
}

bool Cooldown::take(uint32_t now) {
  if (used_ && now - last_ < ms_) return false;
  used_ = true;
  last_ = now;
  return true;
}
uint32_t Cooldown::waitMs(uint32_t now) const { return used_ && now - last_ < ms_ ? ms_ - (now - last_) : 0; }

std::vector<std::string> evalFaults(const Inputs& in) {
  std::vector<std::string> f;
  if (in.wifiConfigured && !in.wifiUp) f.push_back("no_wifi");
  if (in.wifiUp && !in.cloudUp && in.cloudDownMs >= 120000) f.push_back("no_cloud");
  bool roomOk = in.sensorPresent && in.sensorOk && !isnan(in.room) && in.room > -40 && in.room < 85;
  if (!roomOk) f.push_back("sensor");
  if (!in.irConfigured) f.push_back("ir");
  else if (!in.irOk) f.push_back("hp_comm");
  if (roomOk && in.room < in.frostBelow) f.push_back("frost");
  if (roomOk && in.room > in.overheatAbove) f.push_back("overheat");
  if (!in.clockSet && in.wifiUp) f.push_back("clock");
  return f;
}

const char* faultTextFi(const std::string& c) {
  if (c == "no_wifi") return "Ei Wi-Fi-yhteyttä";
  if (c == "no_cloud") return "Ei yhteyttä Molaplan-palveluun";
  if (c == "sensor") return "Lämpötila-anturi ei vastaa";
  if (c == "ir") return "Lämpöpumpun merkkiä ei ole valittu";
  if (c == "hp_comm") return "Lämpöpumpun ohjauskäsky ei mennyt perille";
  if (c == "frost") return "Huonelämpö alle jäätymisrajan";
  if (c == "overheat") return "Huonelämpö poikkeuksellisen korkea";
  if (c == "clock") return "Kello ei ole ajassa";
  return "Tuntematon vika";
}

const char* const kUserModes[5] = {"heat", "cool", "dry", "fan", "auto"};

bool applySet(JsonObjectConst cmd, Thermo& t, std::string& err, bool& changed) {
  mp::IrState n = t.st;
  static const char* const fields[] = {"mode", "power", "temp", "fan", "swing"};  // mode first: it switches on
  for (const char* f : fields) {
    JsonVariantConst v = cmd[f];
    if (v.isNull()) continue;
    if (!strcmp(f, "mode")) {
      std::string m = v | "";
      bool ok = false;
      for (auto* u : kUserModes) ok |= m == u;
      if (!ok && m != "off") {
        err = "mode: " + m;
        return false;
      }
    }
    if (!n.apply(f, v, err)) return false;
  }
  changed = n.power != t.st.power || n.mode != t.st.mode || fabs(n.temp - t.st.temp) > 0.01 || n.fan != t.st.fan ||
            n.vane != t.st.vane;
  t.st = n;
  return true;
}

bool applyConfig(JsonObjectConst cmd, Thermo& t, std::string& err) {
  std::string b = cmd["brand"] | "";
  if (b.size() > 40) {
    err = "brand";
    return false;
  }
  for (char c : b)
    if (!(isalnum((unsigned char)c) || c == '_')) {
      err = "brand";
      return false;
    }
  t.brand = b;
  t.model = cmd["model"] | "";
  if (t.model.size() > 24) t.model.resize(24);
  return true;
}

bool ChangeTracker::shouldPublish(const Snapshot& s, uint32_t now, bool requested) {
  if (have_ && now - at_ < min_) return false;
  if (requested || !have_) return true;
  if (s.power != last_.power || s.mode != last_.mode || s.fan != last_.fan || s.faults != last_.faults) return true;
  if (isnan(s.setpoint) != isnan(last_.setpoint) || (!isnan(s.setpoint) && fabs(s.setpoint - last_.setpoint) > 0.01))
    return true;
  if (isnan(s.room) != isnan(last_.room)) return true;
  if (!isnan(s.room) && fabs(s.room - last_.room) >= 0.5) return true;
  return false;
}
void ChangeTracker::published(const Snapshot& s, uint32_t now) {
  last_ = s;
  have_ = true;
  at_ = now;
}

void statusJson(JsonObject o, const Thermo& t, const Snapshot& s, const std::string& fw, int rssi, int64_t ts) {
  o["v"] = 1;
  o["fw"] = fw;
  o["power"] = t.st.power;
  o["mode"] = t.st.mode;
  o["setpoint"] = t.st.temp;
  o["fan"] = t.st.fan;
  o["swing"] = t.st.vane == "auto";
  if (!isnan(s.room)) o["room"] = round(s.room * 10) / 10.0;
  else o["room"] = nullptr;
  o["brand"] = t.brand;
  JsonArray f = o["faults"].to<JsonArray>();
  for (auto& c : s.faults) f.add(c);
  o["rssi"] = rssi;
  o["ts"] = ts;
}

std::string otaMessageIlp(const std::string& version, uint32_t code, uint32_t size, const std::string& sha256) {
  return "molaplan-ilp-ota|v1|" + version + "|" + std::to_string(code) + "|" + std::to_string(size) + "|" + sha256;
}

}  // namespace ilp
