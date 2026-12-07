// Setup network ("Molaplan-XXXX", WPA2 with the 8-digit setup code on the label) with a captive page,
// and the local thermostat page on the home network. Every API call except /api/info and /api/login
// needs a session from the setup code (PinGuard: 5 tries, then a growing lock). The code is never logged.
//
//   GET  /             the page (ui_html.h)
//   GET  /api/info     public: {type, board, fw, id (full), short, name, claimed, ap, setup, wifi_up}
//                      no secrets, no setup code, no Wi-Fi password, no home SSID
//   POST /api/login    {pin} → {ok, token} | {ok:false, error:"bad_pin"|"locked", wait}
//   GET  /api/state    status + faults_text + network            (x-token)
//   POST /api/cmd      the same JSON commands as over MQTT       (x-token)
//   GET  /api/scan     {networks:[{ssid,rssi,secure}]}           (x-token)
//   POST /api/wifi     {ssid, pass[, code]}                      (x-token, or the code in the body: app setup)
//   GET  /diag        diagnostics HTML (same session as the page)
//   GET  /api/diag    diagnostics JSON + event log                (x-token)
#include <DNSServer.h>
#include <WebServer.h>
#include <WiFi.h>

#include "app.h"
#include "mp_crypto.h"
#include "ui_html.h"

namespace app {

static WebServer server(80);
static DNSServer dns;
static bool ap = false;
static uint32_t apUntil = 0;  // 0 = until Wi-Fi works
static ilp::PinGuard guard;
struct Sess {
  std::string token;
  uint32_t at = 0;
};
static Sess sessions[4];

bool apActive() { return ap; }

void apStart(uint32_t forMs) {
  if (!provisioned()) return;
  std::string ssid = ilp::apSsid(ident.id);
  WiFi.mode(WIFI_AP_STA);
  WiFi.softAP(ssid.c_str(), ident.setupCode.c_str());
  dns.start(53, "*", WiFi.softAPIP());
  ap = true;
  apUntil = forMs ? millis() + forMs : 0;
  Serial.printf("[ap] setup network %s open\n", ssid.c_str());
}

void apStop() {
  if (!ap) return;
  dns.stop();
  WiFi.softAPdisconnect(true);
  WiFi.mode(WIFI_STA);
  ap = false;
  Serial.println("[ap] setup network closed");
}

static void sendJson(int code, JsonDocument& d) {
  std::string s;
  serializeJson(d, s);
  server.sendHeader("Cache-Control", "no-store");
  server.send(code, "application/json", s.c_str());
}

static bool authed() {
  std::string t = server.header("x-token").c_str();
  if (t.size() != 32) return false;
  uint32_t now = millis();
  for (auto& s : sessions)
    if (!s.token.empty() && now - s.at < 12UL * 3600 * 1000 && mp::sameMac(s.token, t)) return true;
  return false;
}

static bool need() {
  if (authed()) return true;
  JsonDocument d;
  d["ok"] = false;
  d["error"] = "login";
  sendJson(401, d);
  return false;
}

static bool body(JsonDocument& d) { return !deserializeJson(d, server.arg("plain").c_str()) && d.is<JsonObject>(); }

static void onInfo() {
  JsonDocument d;
  const std::string& id = ident.id;
  d["type"] = "ilp";
  d["board"] = ilp::buildPins().id;
  d["fw"] = MP_FW_VERSION;
  d["id"] = id;  // 16 hex; needed to match an owned device. Not a secret (on the label).
  d["short"] = id.size() >= 4 ? id.substr(id.size() - 4) : id;
  d["name"] = deviceName();
  d["claimed"] = provisioned();  // factory-provisioned; cloud owner is checked by the app
  d["ap"] = ilp::apSsid(id);     // local page title; same as Molaplan-XXXX
  d["setup"] = ap;
  d["wifi_up"] = wifiUp();
  sendJson(200, d);
}

static void onLogin() {
  JsonDocument in, out;
  uint32_t now = millis();
  if (!guard.allowed(now)) {
    out["ok"] = false;
    out["error"] = "locked";
    out["wait"] = guard.lockedForMs(now);
    return sendJson(429, out);
  }
  std::string pin = body(in) ? std::string(in["pin"] | "") : "";
  if (!ilp::checkCode(ident.setupHash, pin)) {
    guard.failed(now);
    Serial.println("[web] wrong setup code");
    out["ok"] = false;
    out["error"] = "bad_pin";
    return sendJson(403, out);
  }
  guard.succeeded();
  Sess* slot = &sessions[0];
  for (auto& s : sessions)
    if (s.token.empty() || s.at < slot->at) slot = &s;
  slot->token = mp::randomHex(16);
  slot->at = now;
  out["ok"] = true;
  out["token"] = slot->token;
  sendJson(200, out);
}

static void onState() {
  if (!need()) return;
  JsonDocument d;
  JsonObject o = d.to<JsonObject>();
  statusNow(o);
  JsonArray t = o["faults_text"].to<JsonArray>();
  for (JsonVariantConst f : o["faults"].as<JsonArrayConst>()) {
    std::string c = f.as<std::string>(), txt = ilp::faultTextFi(c);
    if (c == "hp_error") txt += " " + (o["hp"]["error"] | std::string(""));
    t.add(txt);
  }
  o["wifi"] = wifiUp() ? wifiSsid() : "";
  o["cloud"] = cloudUp();
  o["ip"] = wifiUp() ? WiFi.localIP().toString().c_str() : "";
  sendJson(200, d);
}

static void onCmd() {
  if (!need()) return;
  JsonDocument in, out;
  if (!body(in)) {
    out["ok"] = false;
    out["error"] = "bad json";
    return sendJson(400, out);
  }
  handleCommand(in.as<JsonObjectConst>(), out.to<JsonObject>(), true);
  sendJson(200, out);
}

static void onScan() {
  if (!need()) return;
  JsonDocument d;
  JsonArray a = d["networks"].to<JsonArray>();
  int n = WiFi.scanNetworks();
  for (int i = 0; i < n && i < 20; i++) {
    JsonObject o = a.add<JsonObject>();
    o["ssid"] = WiFi.SSID(i).c_str();
    o["rssi"] = WiFi.RSSI(i);
    o["secure"] = WiFi.encryptionType(i) != WIFI_AUTH_OPEN;
  }
  WiFi.scanDelete();
  sendJson(200, d);
}

static void onWifi() {
  JsonDocument in, out;
  if (!body(in)) {
    out["ok"] = false;
    out["error"] = "bad json";
    return sendJson(400, out);
  }
  if (!authed()) {
    uint32_t now = millis();
    std::string code = in["code"] | "";
    if (!guard.allowed(now) || !ilp::checkCode(ident.setupHash, code)) {
      if (guard.allowed(now)) guard.failed(now);
      out["ok"] = false;
      out["error"] = "login";
      return sendJson(401, out);
    }
    guard.succeeded();
  }
  std::string ssid = in["ssid"] | "", pass = in["pass"] | "";
  if (ssid.empty() || ssid.size() > 32 || pass.size() > 64) {
    out["ok"] = false;
    out["error"] = "ssid";
    return sendJson(400, out);
  }
  wifiSave(ssid, pass);
  WiFi.begin(ssid.c_str(), pass.c_str());
  if (ap) apUntil = millis() + 120000;  // keep the setup network a moment so the phone sees the result
  out["ok"] = true;
  sendJson(200, out);
}

void webBegin() {
  static const char* hdrs[] = {"x-token"};
  server.collectHeaders(hdrs, 1);
  server.on("/", HTTP_GET, [] {
    server.sendHeader("Cache-Control", "no-store");
    server.send_P(200, "text/html; charset=utf-8", kPage);
  });
  server.on("/api/info", HTTP_GET, onInfo);
  server.on("/api/login", HTTP_POST, onLogin);
  server.on("/api/state", HTTP_GET, onState);
  server.on("/api/cmd", HTTP_POST, onCmd);
  server.on("/api/scan", HTTP_GET, onScan);
  server.on("/api/wifi", HTTP_POST, onWifi);
  server.on("/api/diag", HTTP_GET, [] {
    if (!need()) return;
    JsonDocument d;
    diagFill(d.to<JsonObject>(), true);
    sendJson(200, d);
  });
  server.on("/diag", HTTP_GET, [] {
    if (!need()) return;
    JsonDocument d;
    diagFill(d.to<JsonObject>(), true);
    std::string body;
    serializeJsonPretty(d, body);
    std::string html = "<!doctype html><meta charset=utf-8><title>Molaplan diagnostiikka</title>"
                       "<pre style='font:14px/1.4 monospace;padding:12px'>";
    html += body;
    html += "</pre>";
    server.sendHeader("Cache-Control", "no-store");
    server.send(200, "text/html; charset=utf-8", html.c_str());
  });
  server.onNotFound([] {
    if (ap) {  // captive portal: unknown URLs (phone connectivity checks) land on the page
      server.sendHeader("Location", "http://192.168.4.1/");
      server.send(302, "text/plain", "");
    } else {
      server.send(404, "text/plain", "not found");
    }
  });
  server.begin();
}

void webLoop() {
  if (ap) {
    dns.processNextRequest();
    if (!apUntil && wifiUp() && cloudUp()) apUntil = millis() + 120000;  // first setup done: close in 2 min
    if (apUntil && (int32_t)(millis() - apUntil) >= 0) {
      if (wifiConfigured() && !wifiUp() && !cloudUp()) apUntil = millis() + 600000;  // still not online: keep it
      else apStop();
    }
  }
  server.handleClient();
}

}  // namespace app
