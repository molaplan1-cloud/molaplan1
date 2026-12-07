// Molaplan ILP device – ESP32 glue around lib/ilpcore (host-tested rules) and mpcore (crypto, IR state).
#pragma once
#include <Arduino.h>
#include <ArduinoJson.h>

#include <string>

#include "ilp_board.h"
#include "ilp_core.h"
#include "mp_device.h"

namespace app {

// ------------------------------------------------------------------ main.cpp
extern ilp::Identity ident;      // empty until the factory tool has provisioned the device
extern ilp::Thermo thermo;
extern const mp::BoardProfile* board;
bool provisioned();
std::string load(const char* key);
void save(const char* key, const std::string& value);
void factoryReset();             // Wi-Fi + settings; the identity (and ownership) stay
const std::string& deviceName();  // customer-chosen name (NVS), empty if unset
bool setDeviceName(const std::string& n);
void mdnsRefresh();               // advertise _molaplan._tcp (hostname stays molaplan-xxxx)
void requestRestart(uint32_t afterMs = 800);
int64_t nowMs();
bool clockSet();
/// One command from the cloud (MQTT) or the local page. Fills [res] ({"ok":…}).
void handleCommand(JsonObjectConst cmd, JsonObject res, bool local);
/// Current status (thermostat + faults) as JSON.
void statusNow(JsonObject out);
void requestStatus();

// ------------------------------------------------------------------ hw.cpp (IR + sensors)
void hwBegin();
void hwLoop();
bool sensorPresent();
bool sensorOk();
double roomTemp();
bool irSend(std::string& err);   // sends thermo.st with thermo.brand
bool irOk();

// ------------------------------------------------------------------ wired.cpp (variant B: indoor unit connector)
void wiredBegin();  // (re)starts the driver for thermo.brand when thermo.variant == "wired"
void wiredStop();
void wiredLoop();
bool wiredActive();
bool wiredSnapshot(hpw::State& st, bool& link);
bool wiredLinkExpected();
bool wiredSet(const hpw::Cmd& c, std::string& err);
bool wiredPinsSet(JsonObjectConst pins, std::string& err);
void wiredDiag(JsonObject out);
void wiredBusCounts(uint32_t& ok, uint32_t& err);

// ------------------------------------------------------------------ net.cpp (Wi-Fi, SNTP, MQTT over WSS)
bool wifiConfigured();
void wifiSave(const std::string& ssid, const std::string& pass);
std::string wifiSsid();
void netBegin();
void netLoop();
bool wifiUp();
bool cloudUp();
uint32_t cloudDownMs();
void mqttPublishState(const std::string& json);
void mqttPublishResp(const std::string& json);
void mqttPublishDiag(const std::string& json);
std::string brokerUrl();

// ------------------------------------------------------------------ web.cpp (AP setup + local thermostat page)
void webBegin();
void webLoop();
void apStart(uint32_t forMs);
void apStop();
bool apActive();

// ------------------------------------------------------------------ diag.cpp
void diagBegin();
void diagLoop();
void diagNote(const char* kind, const char* detail);
void diagWifiDown(int reason);
void diagWifiUp();
void diagMqttDown(int err);
void diagMqttUp();
void diagFill(JsonObject o, bool withLog);
void diagPublish(bool withLog);

// ------------------------------------------------------------------ ota.cpp
void otaBootCheck();
void otaMarkHealthy();
bool otaBusy();
bool otaStart(JsonVariantConst manifest, std::string& err, JsonObject info);
bool otaLatest(std::string& err, JsonObject info);  // fetches the latest signed manifest
void otaLoop();

}  // namespace app
