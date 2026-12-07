// Wi-Fi (station), SNTP and the Molaplan MQTT service over TLS WebSocket (esp-mqtt):
//   wss://mqtt.molaplan.com/mqtt/<id>, username "device:<fw>", password = the device secret.
// Retained mp/<id>/online "1" after connecting, LWT "0"; commands on mp/<id>/cmd; status on
// mp/<id>/state (retained); command results on mp/<id>/resp.
#include <WiFi.h>
#include <ESPmDNS.h>
#include <esp_wifi.h>
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#include <mqtt_client.h>
#include <esp_random.h>

#include <deque>

#include "../../molaplan-bridge/src/ca_roots.h"
#include "app.h"

namespace app {

static esp_mqtt_client_handle_t mqtt = nullptr;
static volatile bool connected = false;
static uint32_t downSince = 0;
static SemaphoreHandle_t lock;
static std::deque<std::string> inbox;  // commands from the MQTT task, handled in loop()
static std::string topicCmd, topicState, topicResp, topicOnline, topicDiag, url, user;
static uint32_t lastWifiTry = 0, nextMqttTry = 0, mqttBackoffMs = 2000;
static bool sntpStarted = false, mqttWanted = false;

std::string brokerUrl() {
  std::string u = load("broker");
  return u.empty() ? "wss://mqtt.molaplan.com:443/mqtt/" : u;
}

bool wifiConfigured() { return !load("ssid").empty(); }
std::string wifiSsid() { return load("ssid"); }
void wifiSave(const std::string& ssid, const std::string& pass) {
  save("ssid", ssid);
  save("pass", pass);
}
bool wifiUp() { return WiFi.status() == WL_CONNECTED; }
bool cloudUp() { return connected; }
uint32_t cloudDownMs() { return connected ? 0 : millis() - downSince; }

static void onEvent(void*, esp_event_base_t, int32_t id, void* data) {
  auto* e = (esp_mqtt_event_handle_t)data;
  switch ((esp_mqtt_event_id_t)id) {
    case MQTT_EVENT_CONNECTED:
      connected = true;
      mqttBackoffMs = 2000;
      esp_mqtt_client_subscribe(mqtt, topicCmd.c_str(), 1);
      esp_mqtt_client_publish(mqtt, topicOnline.c_str(), "1", 1, 1, 1);
      requestStatus();
      diagMqttUp();
      Serial.println("[mqtt] connected");
      break;
    case MQTT_EVENT_DISCONNECTED:
      if (connected) downSince = millis();
      connected = false;
      diagMqttDown(0);
      // Manual reconnect with exponential backoff + jitter (auto-reconnect is off).
      nextMqttTry = millis() + mqttBackoffMs + (esp_random() % 1000);
      if (mqttBackoffMs < 60000) mqttBackoffMs = mqttBackoffMs * 2 > 60000 ? 60000 : mqttBackoffMs * 2;
      Serial.println("[mqtt] disconnected");
      break;
    case MQTT_EVENT_DATA:
      // Whole, small commands only (the broker limits them to 2 KB).
      if (e->current_data_offset == 0 && e->data_len == e->total_data_len && e->data_len <= 2048 &&
          std::string(e->topic, e->topic_len) == topicCmd) {
        xSemaphoreTake(lock, portMAX_DELAY);
        if (inbox.size() < 8) inbox.emplace_back(e->data, e->data_len);
        xSemaphoreGive(lock);
      }
      break;
    case MQTT_EVENT_ERROR:
      if (e->error_handle) {
        int code = e->error_handle->error_type == MQTT_ERROR_TYPE_CONNECTION_REFUSED
                       ? e->error_handle->connect_return_code
                       : (int)e->error_handle->error_type;
        diagMqttDown(code);
        if (e->error_handle->error_type == MQTT_ERROR_TYPE_CONNECTION_REFUSED)
          Serial.printf("[mqtt] refused (%d)\n", e->error_handle->connect_return_code);
      }
      break;
    default:
      break;
  }
}

static void mqttStart() {
  if (mqtt) return;
  topicCmd = "mp/" + ident.id + "/cmd";
  topicState = "mp/" + ident.id + "/state";
  topicResp = "mp/" + ident.id + "/resp";
  topicOnline = "mp/" + ident.id + "/online";
  topicDiag = "mp/" + ident.id + "/diag";
  url = brokerUrl() + ident.id;
  user = std::string("device:") + MP_FW_VERSION;
  esp_mqtt_client_config_t c = {};
  c.uri = url.c_str();
  c.client_id = ident.id.c_str();
  c.username = user.c_str();
  c.password = ident.secret.c_str();
  c.lwt_topic = topicOnline.c_str();
  c.lwt_msg = "0";
  c.lwt_msg_len = 1;
  c.lwt_qos = 1;
  c.lwt_retain = 1;
  c.keepalive = 120;  // broker allows 1.5× (180 s) and now sweeps every 30 s
  c.cert_pem = kCaRoots;
  c.buffer_size = 8192;  // room for a diag snapshot + event log
  c.disable_auto_reconnect = true;  // netLoop applies backoff + jitter
  c.network_timeout_ms = 15000;
  c.protocol_ver = MQTT_PROTOCOL_V_3_1_1;
  mqtt = esp_mqtt_client_init(&c);
  esp_mqtt_client_register_event(mqtt, (esp_mqtt_event_id_t)ESP_EVENT_ANY_ID, onEvent, nullptr);
  nextMqttTry = millis() + 30000;  // first session is started below; retries only after a drop
  mqttWanted = true;
  esp_mqtt_client_start(mqtt);
}

void mqttPublishState(const std::string& json) {
  if (mqtt && connected) esp_mqtt_client_publish(mqtt, topicState.c_str(), json.c_str(), json.size(), 0, 1);
}
void mqttPublishResp(const std::string& json) {
  if (mqtt && connected) esp_mqtt_client_publish(mqtt, topicResp.c_str(), json.c_str(), json.size(), 0, 0);
}
void mqttPublishDiag(const std::string& json) {
  if (mqtt && connected) esp_mqtt_client_publish(mqtt, topicDiag.c_str(), json.c_str(), json.size(), 0, 1);
}

static void onWifiEvent(arduino_event_id_t ev, arduino_event_info_t info) {
  if (ev == ARDUINO_EVENT_WIFI_STA_GOT_IP) {
    // Power save makes MQTT over WSS miss pings inside a metal indoor unit.
    esp_wifi_set_ps(WIFI_PS_NONE);
    diagWifiUp();
  } else if (ev == ARDUINO_EVENT_WIFI_STA_DISCONNECTED) {
    diagWifiDown(info.wifi_sta_disconnected.reason);
  }
}

static bool mdnsUp = false;

static const char* mdnsHost() {
  // Stable mDNS / DHCP hostname: molaplan-<last 4 of id>. The friendly name is a TXT field only.
  static char host[24];
  const std::string& id = ident.id;
  const std::string tail = id.size() >= 4 ? id.substr(id.size() - 4) : id;
  snprintf(host, sizeof host, "molaplan-%s", tail.c_str());
  return host;
}

void mdnsRefresh() {
  if (!wifiUp() || !provisioned()) return;
  if (mdnsUp) {
    MDNS.end();
    mdnsUp = false;
  }
  if (!MDNS.begin(mdnsHost())) return;
  MDNS.addService("molaplan", "tcp", 80);
  MDNS.addServiceTxt("molaplan", "tcp", "type", "ilp");
  MDNS.addServiceTxt("molaplan", "tcp", "fw", MP_FW_VERSION);
  MDNS.addServiceTxt("molaplan", "tcp", "board", ilp::buildPins().id);
  MDNS.addServiceTxt("molaplan", "tcp", "id", ident.id.c_str());
  if (!deviceName().empty()) MDNS.addServiceTxt("molaplan", "tcp", "name", deviceName().c_str());
  mdnsUp = true;
}

void netBegin() {
  lock = xSemaphoreCreateMutex();
  downSince = millis();
  WiFi.persistent(false);
  WiFi.setHostname(("molaplan-" + ident.id.substr(12)).c_str());
  WiFi.mode(WIFI_STA);
  WiFi.onEvent(onWifiEvent);
  if (wifiConfigured()) {
    WiFi.begin(load("ssid").c_str(), load("pass").c_str());
    esp_wifi_set_ps(WIFI_PS_NONE);
  }
  lastWifiTry = millis();
}

void netLoop() {
  uint32_t now = millis();
  if (wifiUp()) {
    if (!sntpStarted) {
      configTime(0, 0, "pool.ntp.org", "time.cloudflare.com");
      sntpStarted = true;
    }
    if (!mdnsUp) mdnsRefresh();
    mqttStart();
    if (mqttWanted && mqtt && !connected && now >= nextMqttTry) {
      nextMqttTry = now + mqttBackoffMs;
      esp_mqtt_client_reconnect(mqtt);
    }
  } else {
    if (mdnsUp) {
      MDNS.end();
      mdnsUp = false;
    }
    if (wifiConfigured() && now - lastWifiTry > 30000 && !apActive()) {
      lastWifiTry = now;
      WiFi.begin(load("ssid").c_str(), load("pass").c_str());
      esp_wifi_set_ps(WIFI_PS_NONE);
    }
  }
  std::string cmd;
  xSemaphoreTake(lock, portMAX_DELAY);
  if (!inbox.empty()) {
    cmd = inbox.front();
    inbox.pop_front();
  }
  xSemaphoreGive(lock);
  if (cmd.empty()) return;
  JsonDocument in, out;
  if (deserializeJson(in, cmd) || !in.is<JsonObject>()) {
    out["ok"] = false;
    out["error"] = "bad json";
  } else {
    handleCommand(in.as<JsonObjectConst>(), out.to<JsonObject>(), false);
  }
  std::string r;
  serializeJson(out, r);
  mqttPublishResp(r);
}

}  // namespace app
