// Molaplan ILP device: identity, settings, button, LED, commands, status publishing.
//
// Factory: an unprovisioned device listens on the USB serial port for one line
//   MPPROV {"id":"<16 hex>","secret":"<43 base64url>","setup":"<8 digits>"}
// (tool/factory/provision.py), stores it in its own NVS namespace and answers "MPPROV OK <id>".
// "MPINFO" prints {"id","fw","provisioned"} – never the secret or the setup code.
#include <Preferences.h>
#include <WiFi.h>
#include <sys/time.h>

#include <deque>

#include "app.h"

namespace app {

ilp::Identity ident;
ilp::Thermo thermo;
// The board of this build (compile-time pin map, lib/ilpcore/src/ilp_board.cpp). The classic ESP32 build can
// still be switched to another mpcore board profile (config "board"); the C3 build has exactly one.
static const ilp::PinMap& pinsOfBuild = ilp::buildPins();
static const mp::BoardProfile kBuildBoard = {pinsOfBuild.id, pinsOfBuild.name, pinsOfBuild.irTx, -1, false, -1, -1, false,
                                             pinsOfBuild.button, pinsOfBuild.buttonActiveLow, pinsOfBuild.led,
                                             pinsOfBuild.ledActiveLow, pinsOfBuild.oneWire, pinsOfBuild.sda,
                                             pinsOfBuild.scl, false};
const mp::BoardProfile* board = &kBuildBoard;
static uint32_t restartAt = 0;
static mp::ButtonTracker button;
static ilp::Cooldown cooldown(3000);
static ilp::SeqGate seqGate;  // last change wins across clients (commands carry seq = sender ms)
static std::string lastSrc;   // who made the last change: app / lan / unit (remote or panel of the heat pump)
static ilp::ChangeTracker changes(5000);
static bool statusRequested = false;
static Preferences prefs;

bool provisioned() { return ident.valid(); }

// Preferences.begin(..., true) logs "nvs_open failed: NOT_FOUND" if the namespace does not exist
// yet. Create it once in read-write mode so later read-only opens stay quiet.
static bool mpilpReady = false;
static void ensureMpIlp() {
  if (mpilpReady) return;
  prefs.begin("mpilp", false);
  prefs.end();
  mpilpReady = true;
}
std::string load(const char* key) {
  ensureMpIlp();
  prefs.begin("mpilp", true);
  // isKey: a missing key (e.g. ota_prev before the first update) must not log nvs_get_str NOT_FOUND
  String v = prefs.isKey(key) ? prefs.getString(key, "") : "";
  prefs.end();
  return v.c_str();
}

static std::string dname;
const std::string& deviceName() { return dname; }
bool setDeviceName(const std::string& n) {
  if (n.size() > 60) return false;
  for (unsigned char c : n)
    if (c < 32) return false;
  dname = n;
  save("dname", n);
  mdnsRefresh();
  return true;
}
void save(const char* key, const std::string& value) {
  ensureMpIlp();
  prefs.begin("mpilp", false);
  prefs.putString(key, value.c_str());
  prefs.end();
}
void factoryReset() {
  prefs.begin("mpilp", false);
  prefs.clear();
  prefs.end();
}
static void loadIdentity() {
  prefs.begin("mpid", true);
  ident = ilp::identityFromJson(prefs.getString("id", "").c_str());
  prefs.end();
}
static bool saveIdentity(const ilp::Identity& i) {
  prefs.begin("mpid", false);
  bool ok = prefs.putString("id", ilp::identityJson(i).c_str()) > 0;
  prefs.end();
  return ok;
}

void requestRestart(uint32_t afterMs) { restartAt = millis() + afterMs; }
bool clockSet() {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return tv.tv_sec > 1700000000;
}
int64_t nowMs() {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return tv.tv_sec > 1700000000 ? (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000 : (int64_t)millis();
}
void requestStatus() { statusRequested = true; }

static void saveThermo() {
  JsonDocument d;
  thermo.st.toJson(d["st"].to<JsonObject>());
  d["variant"] = thermo.variant;
  d["brand"] = thermo.brand;
  d["model"] = thermo.model;
  std::string s;
  serializeJson(d, s);
  save("thermo", s);
}
static void loadThermo() {
  // Factory defaults (MPPROV variant / brand) – they also come back after a factory reset.
  thermo.variant = ident.variant.empty() ? "ir" : ident.variant;
  thermo.brand = ident.brand;
  JsonDocument d;
  if (deserializeJson(d, load("thermo"))) return;
  thermo.st.fromJson(d["st"].as<JsonObjectConst>());
  std::string v = d["variant"] | "";
  if (ilp::validVariant(v)) thermo.variant = v;
  if (!d["brand"].isNull()) thermo.brand = d["brand"] | "";
  thermo.model = d["model"] | "";
}

static hpw::State unit;
static bool unitLink = false;
static uint32_t wiredSetAt = 0;  // the unit's echo of an older state is ignored for a moment after a change

static ilp::Snapshot snapshot() {
  ilp::Inputs in;
  in.wifiConfigured = wifiConfigured();
  in.wifiUp = wifiUp();
  in.cloudUp = cloudUp();
  in.cloudDownMs = cloudDownMs();
  in.sensorPresent = sensorPresent();
  in.sensorOk = sensorOk();
  in.room = roomTemp();
  in.irConfigured = !thermo.brand.empty();
  in.irOk = irOk();
  in.clockSet = clockSet();
  in.wired = thermo.wired();
  if (in.wired) {
    in.irConfigured = in.irConfigured && wiredActive();
    if (wiredSnapshot(unit, unitLink)) {
      if (!wiredSetAt || millis() - wiredSetAt > 6000) {
        // The unit is the truth: a change made with its own remote / wired panel is adopted and published.
        const mp::IrState before = thermo.st;
        ilp::adoptUnit(unit, thermo);
        const mp::IrState& a = thermo.st;
        if (before.power != a.power || before.mode != a.mode || before.fan != a.fan || before.vane != a.vane ||
            before.hvane != a.hvane || fabs(before.temp - a.temp) > 0.01)
          lastSrc = "unit";
      }
    }
    else unit = hpw::State(), unitLink = false;
    in.hpLink = unitLink;
    in.hpLinkExpected = wiredLinkExpected();
    in.hpError = unit.error;
    if (!(in.sensorPresent && in.sensorOk) || isnan(in.room)) in.room = unitLink ? unit.room : NAN;  // the unit's sensor
  }
  ilp::Snapshot s;
  s.power = thermo.st.power;
  s.mode = thermo.st.mode;
  s.fan = thermo.st.fan;
  s.vane = thermo.st.vane;
  s.hvane = thermo.st.hvane;
  s.setpoint = thermo.st.temp;
  s.room = in.room;
  s.outdoor = unit.outdoor;
  s.compressorHz = unit.compressorHz;
  s.hpError = unit.error;
  s.faults = ilp::evalFaults(in);
  return s;
}

void statusNow(JsonObject out) {
  ilp::Snapshot s = snapshot();
  ilp::statusJson(out, thermo, s, MP_FW_VERSION, WiFi.status() == WL_CONNECTED ? WiFi.RSSI() : 0, nowMs(),
                  thermo.wired() ? &unit : nullptr, unitLink, seqGate.last(), lastSrc);
  out["board"] = ilp::buildPins().id;
  out["name"] = deviceName();  // always present: tells the app this firmware understands a name-only config
}

void handleCommand(JsonObjectConst cmd, JsonObject res, bool local) {
  std::string c = cmd["cmd"] | "";
  if (cmd["id"].is<const char*>() || cmd["id"].is<long>()) res["id"] = cmd["id"];
  if (c == "status") {
    requestStatus();
    res["ok"] = true;
    return;
  }
  if (c == "diag_log") {
    diagPublish(true);
    diagFill(res, true);
    res["ok"] = true;
    return;
  }
  if (c == "set" && !seqGate.accept(cmd["seq"].is<uint64_t>() ? cmd["seq"].as<uint64_t>() : 0)) {
    // An older command (another client was faster): refuse and re-publish what the device really has.
    res["ok"] = false;
    res["error"] = "stale";
    requestStatus();
    return;
  }
  uint32_t now = millis();
  if (!cooldown.take(now)) {
    res["ok"] = false;
    res["error"] = "cooldown";
    res["wait"] = cooldown.waitMs(now);
    return;
  }
  std::string err;
  if (c == "set") {
    bool changed = false;
    if (!ilp::applySet(cmd, thermo, err, changed)) {
      res["ok"] = false;
      res["error"] = err;
      return;
    }
    lastSrc = local ? "lan" : "app";
    saveThermo();
    if (thermo.wired()) wiredSetAt = millis() | 1;
    bool sent = thermo.wired() ? wiredSet(ilp::wiredCmd(cmd, thermo), err) : irSend(err);
    if (!sent) {
      res["ok"] = false;
      res["error"] = err;
    } else {
      res["ok"] = true;
    }
    requestStatus();
  } else if (c == "config") {
    if (!cmd["name"].isNull()) {
      if (!setDeviceName(cmd["name"] | "")) {
        res["ok"] = false;
        res["error"] = "name";
        return;
      }
    }
    const bool hw = !cmd["variant"].isNull() || !cmd["brand"].isNull() || !cmd["model"].isNull() ||
                    !cmd["pins"].isNull() || !cmd["board"].isNull();
    if (hw) {
      if (!ilp::applyConfig(cmd, thermo, err)) {
        res["ok"] = false;
        res["error"] = err;
        return;
      }
      if (!cmd["pins"].isNull() && !wiredPinsSet(cmd["pins"].as<JsonObjectConst>(), err)) {
        res["ok"] = false;
        res["error"] = err;
        return;
      }
      std::string b = cmd["board"] | "";
#if defined(MP_BOARD_XIAO_C3)
      b.clear();  // one board profile on this build
#endif
      if (!b.empty()) save("board", b);
      saveThermo();
      wiredBegin();  // starts / stops / switches the wired driver
    }
    res["ok"] = true;
    requestStatus();
  } else if (c == "ota") {
    bool ok = cmd["manifest"].isNull() ? otaLatest(err, res) : otaStart(cmd["manifest"], err, res);
    res["ok"] = ok;
    if (!ok) res["error"] = err;
  } else if (c == "restart") {
    res["ok"] = true;
    requestRestart(1000);
  } else {
    res["ok"] = false;
    res["error"] = "unknown command";
  }
  (void)local;
}

static void publishLoop() {
  if (!cloudUp()) return;
  ilp::Snapshot s = snapshot();
  uint32_t now = millis();
  if (!changes.shouldPublish(s, now, statusRequested)) return;
  statusRequested = false;
  JsonDocument d;
  ilp::statusJson(d.to<JsonObject>(), thermo, s, MP_FW_VERSION, WiFi.RSSI(), nowMs(), thermo.wired() ? &unit : nullptr,
                  unitLink, seqGate.last(), lastSrc);
  d["board"] = ilp::buildPins().id;
  std::string js;
  serializeJson(d, js);
  mqttPublishState(js);
  changes.published(s, now);
}

static void ledWrite(bool on) {
  if (board->led < 0) return;
  digitalWrite(board->led, (on != board->ledActiveLow) ? HIGH : LOW);
}
static void ledLoop() {
  uint32_t now = millis();
  uint32_t held = button.heldMs(now);
  if (held >= 10000) return ledWrite(true);
  if (held >= 3000) return ledWrite((now % 200) < 100);
  mp::LedState s = !provisioned() ? mp::LedState::error
                   : otaBusy()    ? mp::LedState::updating
                   : apActive()   ? mp::LedState::provisioning
                   : cloudUp()    ? mp::LedState::online
                   : wifiUp()     ? mp::LedState::offline
                                  : mp::LedState::connecting;
  ledWrite(mp::ledOn(s, now));
}

static void buttonLoop() {
  if (board->button < 0) return;
  static uint32_t lastRead = 0, rawSince = 0;
  static bool stable = false, raw = false;
  uint32_t now = millis();
  if (now - lastRead < 10) return;
  lastRead = now;
  bool level = digitalRead(board->button) == HIGH;
  bool pressed = board->buttonActiveLow ? !level : level;
  if (pressed != raw) {
    raw = pressed;
    rawSince = now;
  }
  if (now - rawSince >= 40) stable = raw;
  switch (button.update(stable, now)) {
    case mp::ButtonEvent::shortPress: requestStatus(); break;
    case mp::ButtonEvent::provisioning:
      Serial.println("[button] Wi-Fi setup mode");
      apStart(15 * 60000);
      break;
    case mp::ButtonEvent::factoryReset:
      Serial.println("[button] factory reset (Wi-Fi and settings; ownership stays)");
      factoryReset();
      requestRestart(300);
      break;
    default: break;
  }
}

static void serialLoop() {
  static std::string line;
  while (Serial.available()) {
    char ch = (char)Serial.read();
    if (ch == '\r') continue;
    if (ch != '\n') {
      if (line.size() < 512) line += ch;
      continue;
    }
    if (line == "MPINFO") {
      JsonDocument d;
      d["id"] = ident.id;
      d["fw"] = MP_FW_VERSION;
      d["board"] = ilp::buildPins().id;
      d["provisioned"] = provisioned();
      d["variant"] = thermo.variant;
      d["brand"] = thermo.brand;
      d["ap"] = provisioned() ? ilp::apSsid(ident.id) : "";
      std::string s;
      serializeJson(d, s);
      Serial.printf("MPINFO %s\n", s.c_str());
    } else if (line.rfind("MPPROV ", 0) == 0) {
      ilp::Identity i;
      std::string err;
      if (provisioned()) Serial.println("MPPROV ERR already provisioned");
      else if (!ilp::parseProvision(line, i, err)) Serial.printf("MPPROV ERR %s\n", err.c_str());
      else if (!saveIdentity(i)) Serial.println("MPPROV ERR nvs");
      else {
        ident = i;
        Serial.printf("MPPROV OK %s\n", i.id.c_str());
        requestRestart(500);
      }
    }
    line.clear();  // the line held a secret: never echo or keep it
  }
}

}  // namespace app

using namespace app;

void setup() {
  Serial.begin(115200);
#if defined(ARDUINO_USB_CDC_ON_BOOT) && ARDUINO_USB_CDC_ON_BOOT
  Serial.setTxTimeoutMs(0);  // USB-CDC console: never block when no computer is listening
#endif
  delay(50);
  Serial.printf("\nMolaplan ILP %s\n", MP_FW_VERSION);
  ensureMpIlp();
  dname = load("dname");
  diagBegin();
  otaBootCheck();
  loadIdentity();
#if !defined(MP_BOARD_XIAO_C3)
  std::string b = load("board");
  if (!b.empty()) board = &mp::boardById(b);
#endif
  if (board->led >= 0) pinMode(board->led, OUTPUT);
  if (board->button >= 0) pinMode(board->button, board->buttonActiveLow ? INPUT_PULLUP : INPUT);
  loadThermo();
  if (!provisioned()) {
    Serial.println("not provisioned – waiting for the factory tool (MPPROV …)");
    return;
  }
  Serial.printf("device %s, board %s\n", ident.id.c_str(), board->id);
  hwBegin();
  netBegin();
  webBegin();
  wiredBegin();
  if (!wifiConfigured()) apStart(0);  // first boot: setup network until Wi-Fi is given
}

void loop() {
  serialLoop();
  ledLoop();
  if (provisioned()) {
    buttonLoop();
    hwLoop();
    wiredLoop();
    netLoop();
    webLoop();
    publishLoop();
    diagLoop();
    otaLoop();
    if (cloudUp() && millis() > 60000) otaMarkHealthy();
  }
  if (restartAt && (int32_t)(millis() - restartAt) >= 0) {
    delay(100);
    ESP.restart();
  }
  delay(2);
}
