// Signed firmware updates (A/B slots, ../molaplan-bridge/partitions_ab.csv). The manifest is signed with
// the release key; the signed text starts "molaplan-ilp-ota|v1|" so a home-bridge image can never be
// installed here. Image size + SHA-256 are checked before switching; a new image that keeps failing
// before it reaches the cloud rolls back after 3 boots.
#include <HTTPClient.h>
#include <Update.h>
#include <WiFiClientSecure.h>
#include <esp_ota_ops.h>
#include <mbedtls/sha256.h>

#include "app.h"
#include "mp_crypto.h"

extern "C" bool verifyRollbackLater() { return true; }

namespace app {

static const char* kLatest =
    "https://github.com/molaplan1-cloud/molaplan1/releases/latest/download/molaplan-ilp-esp32.manifest.json";
static bool busy = false, healthy = false, havePending = false;
static mp::OtaManifest pending;

bool otaBusy() { return busy; }

void otaBootCheck() {
  std::string prev = load("ota_prev");
  if (prev.empty()) return;
  int boots = atoi(load("ota_boots").c_str()) + 1;
  save("ota_boots", std::to_string(boots));
  if (boots > 3) {
    const esp_partition_t* p = esp_partition_find_first(ESP_PARTITION_TYPE_APP, ESP_PARTITION_SUBTYPE_ANY, prev.c_str());
    save("ota_prev", "");
    save("ota_boots", "0");
    if (p && esp_ota_set_boot_partition(p) == ESP_OK) esp_restart();
  }
}

void otaMarkHealthy() {
  if (healthy) return;
  healthy = true;
  esp_ota_mark_app_valid_cancel_rollback();
  if (!load("ota_prev").empty()) {
    save("ota_prev", "");
    save("ota_boots", "0");
  }
}

static bool verify(const mp::OtaManifest& m, std::string& err) {
  mp::Bytes pub, sig;
  mp::unb64url(mp::kOtaPublicKeyB64, pub);
  if (!mp::unb64url(m.sig, sig)) {
    err = "bad signature";
    return false;
  }
  std::string msg = ilp::otaMessageIlp(m.version, m.code, m.size, m.sha256);
  if (!mp::ed25519Verify(pub, sig, (const uint8_t*)msg.data(), msg.size())) {
    err = "signature does not match – not a Molaplan ILP release";
    return false;
  }
  if (m.code <= mp::versionCode(MP_FW_VERSION)) {
    err = "already up to date";
    return false;
  }
  const esp_partition_t* next = esp_ota_get_next_update_partition(nullptr);
  if (!next || m.size > next->size) {
    err = "image does not fit";
    return false;
  }
  if (m.url.rfind("https://", 0) != 0) {
    err = "update URL must be https";
    return false;
  }
  return true;
}

bool otaStart(JsonVariantConst manifest, std::string& err, JsonObject info) {
  if (busy || havePending) {
    err = "update already running";
    return false;
  }
  std::string json;
  if (manifest.is<const char*>()) json = manifest.as<std::string>();
  else serializeJson(manifest, json);
  mp::OtaManifest m;
  if (!mp::parseOtaManifest(json, m, err) || !verify(m, err)) return false;
  pending = m;
  havePending = true;
  info["version"] = m.version;
  info["started"] = true;
  return true;
}

bool otaLatest(std::string& err, JsonObject info) {
  WiFiClientSecure tls;
  tls.setInsecure();  // the manifest is checked by its signature
  HTTPClient http;
  http.setFollowRedirects(HTTPC_STRICT_FOLLOW_REDIRECTS);
  http.setTimeout(15000);
  if (!http.begin(tls, kLatest)) {
    err = "no connection";
    return false;
  }
  int code = http.GET();
  std::string body = code == 200 ? http.getString().c_str() : "";
  http.end();
  if (code != 200) {
    err = "manifest not available (HTTP " + std::to_string(code) + ")";
    return false;
  }
  JsonDocument d;
  if (deserializeJson(d, body)) {
    err = "bad manifest";
    return false;
  }
  return otaStart(d.as<JsonVariantConst>(), err, info);
}

static void download() {
  busy = true;
  const esp_partition_t* run = esp_ota_get_running_partition();
  WiFiClientSecure tls;
  tls.setInsecure();  // the image is checked against the signed SHA-256
  HTTPClient http;
  http.setFollowRedirects(HTTPC_STRICT_FOLLOW_REDIRECTS);
  http.setTimeout(20000);
  if (!http.begin(tls, pending.url.c_str()) || http.GET() != 200) {
    http.end();
    busy = false;
    return;
  }
  if (!Update.begin(pending.size, U_FLASH)) {
    http.end();
    busy = false;
    return;
  }
  mbedtls_sha256_context sha;
  mbedtls_sha256_init(&sha);
  mbedtls_sha256_starts(&sha, 0);
  WiFiClient* s = http.getStreamPtr();
  uint8_t buf[2048];
  uint32_t got = 0, idle = millis();
  while (got < pending.size && millis() - idle < 20000) {
    size_t n = s->available();
    if (!n) {
      delay(2);
      continue;
    }
    n = s->readBytes(buf, std::min(n, sizeof buf));
    mbedtls_sha256_update(&sha, buf, n);
    if (Update.write(buf, n) != n) break;
    got += n;
    idle = millis();
  }
  http.end();
  uint8_t digest[32];
  mbedtls_sha256_finish(&sha, digest);
  mbedtls_sha256_free(&sha);
  if (got != pending.size || mp::hex(digest, 32) != pending.sha256 || !Update.end(false)) {
    Update.abort();
    busy = false;
    return;
  }
  save("ota_prev", run->label);
  save("ota_boots", "0");
  requestRestart(1000);
  busy = false;
}

void otaLoop() {
  if (havePending && !busy) {
    havePending = false;
    download();
  }
}

}  // namespace app
