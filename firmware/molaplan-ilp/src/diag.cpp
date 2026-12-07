// Remote and local diagnostics: a RAM event log, a 30 s MQTT snapshot on mp/<id>/diag, a 10 s
// serial heartbeat, and GET /diag on the LAN (web.cpp). No secrets are recorded.
#include <WiFi.h>
#include <esp_system.h>
#include <esp_wifi.h>

#include "app.h"
#include "ilp_diag.h"

namespace app {

static ilp::DiagLog evlog;
static uint32_t lastHb = 0, lastPub = 0, lastLoopAt = 0, loopMaxMs = 0;
static uint32_t wifiDowns = 0, mqttDowns = 0, mqttConnAt = 0, mqttLastDurMs = 0, mqttStartTries = 0;
static int lastWifiReason = 0, lastMqttErr = 0;
static bool mqttWasUp = false;
static bool wantLogPub = false;
static const char* resetName(esp_reset_reason_t r) {
  switch (r) {
    case ESP_RST_POWERON: return "power";
    case ESP_RST_EXT: return "ext";
    case ESP_RST_SW: return "sw";
    case ESP_RST_PANIC: return "panic";
    case ESP_RST_INT_WDT: return "int_wdt";
    case ESP_RST_TASK_WDT: return "task_wdt";
    case ESP_RST_WDT: return "wdt";
    case ESP_RST_DEEPSLEEP: return "sleep";
    case ESP_RST_BROWNOUT: return "brownout";
    case ESP_RST_SDIO: return "sdio";
    default: return "other";
  }
}

void diagNote(const char* kind, const char* detail) { evlog.add(millis(), kind, detail); }

void diagWifiDown(int reason) {
  wifiDowns++;
  lastWifiReason = reason;
  char b[24];
  snprintf(b, sizeof b, "down %d", reason);
  diagNote("wifi", b);
}
void diagWifiUp() { diagNote("wifi", "up"); }

void diagMqttDown(int err) {
  if (mqttWasUp) {
    mqttDowns++;
    if (mqttConnAt) mqttLastDurMs = millis() - mqttConnAt;
    char b[24];
    snprintf(b, sizeof b, "down %d", err);
    diagNote("mqtt", b);
  }
  mqttWasUp = false;
  if (err) lastMqttErr = err;
}
void diagMqttUp() {
  mqttWasUp = true;
  mqttConnAt = millis();
  diagNote("mqtt", "up");
  wantLogPub = true;  // flush the ring right after a reconnect (drops are visible)
}

uint32_t diagWifiDowns() { return wifiDowns; }
uint32_t diagMqttDowns() { return mqttDowns; }

void diagFill(JsonObject o, bool withLog) {
  const ilp::PinMap& b = ilp::buildPins();
  o["fw"] = MP_FW_VERSION;
  o["board"] = b.id;
  o["up_s"] = millis() / 1000;
  o["reset"] = resetName(esp_reset_reason());
  o["heap"] = ESP.getFreeHeap();
  o["heap_min"] = ESP.getMinFreeHeap();
  o["loop_max_ms"] = loopMaxMs;
  bool wifi = wifiUp();
  o["wifi"] = wifi;
  o["rssi"] = wifi ? WiFi.RSSI() : 0;
  o["ch"] = wifi ? WiFi.channel() : 0;
  uint8_t* mac = wifi ? WiFi.BSSID() : nullptr;
  o["bssid8"] = mac ? (int)mac[5] : 0;  // last byte only
  o["wifi_down"] = wifiDowns;
  o["wifi_reason"] = lastWifiReason;
  o["mqtt"] = cloudUp();
  o["mqtt_down"] = mqttDowns;
  o["mqtt_err"] = lastMqttErr;
  o["mqtt_last_s"] = mqttLastDurMs / 1000;
  o["mqtt_ka"] = 120;
  if (cloudUp() && mqttConnAt) o["mqtt_up_s"] = (millis() - mqttConnAt) / 1000;
  wiredDiag(o);
  if (withLog) evlog.toJson(o["log"].to<JsonArray>());
}

void diagPublish(bool withLog) {
  if (!cloudUp()) {
    if (withLog) wantLogPub = true;
    return;
  }
  JsonDocument d;
  diagFill(d.to<JsonObject>(), withLog);
  std::string s;
  serializeJson(d, s);
  mqttPublishDiag(s);
  lastPub = millis();
  wantLogPub = false;
}

void diagBegin() {
  char b[24];
  snprintf(b, sizeof b, "reset %s", resetName(esp_reset_reason()));
  diagNote("boot", b);
}

void diagLoop() {
  uint32_t now = millis();
  if (lastLoopAt) {
    uint32_t dt = now - lastLoopAt;
    if (dt > loopMaxMs) loopMaxMs = dt;
  }
  lastLoopAt = now;
  if (now - lastHb >= 10000) {
    lastHb = now;
    int rssi = wifiUp() ? WiFi.RSSI() : 0;
    uint32_t ok = 0, err = 0;
    wiredBusCounts(ok, err);
    Serial.println(ilp::diagHeartbeat(MP_FW_VERSION, ilp::buildPins().id, now / 1000, rssi, (int)wifiDowns, (int)mqttDowns,
                                      ESP.getFreeHeap(), ok, err, cloudUp())
                       .c_str());
  }
  if (wantLogPub && cloudUp()) diagPublish(true);
  else if (cloudUp() && lastPub && now - lastPub >= 30000) {
    diagPublish(false);
    loopMaxMs = 0;  // a fresh window for the next snapshot
  } else if (cloudUp() && !lastPub && now > 2000) {
    diagPublish(true);
  }
}

}  // namespace app
