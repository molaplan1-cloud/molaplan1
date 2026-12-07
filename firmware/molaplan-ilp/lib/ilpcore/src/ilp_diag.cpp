#include "ilp_diag.h"

#include <stdio.h>

namespace ilp {

static void clip(char* dst, size_t n, const char* s) {
  if (!s) {
    dst[0] = 0;
    return;
  }
  size_t i = 0;
  for (; s[i] && i + 1 < n; i++) dst[i] = s[i];
  dst[i] = 0;
}

void DiagLog::add(uint32_t ms, const char* kind, const char* detail) {
  DiagEvent& e = ev_[(head_ + n_) % kDiagLogCap];
  if (n_ == kDiagLogCap) {
    head_ = (head_ + 1) % kDiagLogCap;
  } else {
    n_++;
  }
  e.ms = ms;
  clip(e.kind, sizeof e.kind, kind);
  clip(e.detail, sizeof e.detail, detail);
}

void DiagLog::toJson(JsonArray out) const {
  for (size_t i = 0; i < n_; i++) {
    const DiagEvent& e = at(i);
    JsonObject o = out.add<JsonObject>();
    o["ms"] = e.ms;
    o["k"] = e.kind;
    o["d"] = e.detail;
  }
}

std::string diagHeartbeat(const char* fw, const char* board, uint32_t uptimeS, int rssi, int wifiDowns, int mqttDowns,
                          uint32_t heap, uint32_t busOk, uint32_t busErr, bool mqttUp) {
  char b[192];
  snprintf(b, sizeof b, "[hb] fw=%s board=%s up=%lus rssi=%d wifi_down=%d mqtt=%s mqtt_down=%d heap=%lu bus=%lu/%lu",
           fw ? fw : "?", board ? board : "?", (unsigned long)uptimeS, rssi, wifiDowns, mqttUp ? "up" : "down", mqttDowns,
           (unsigned long)heap, (unsigned long)busOk, (unsigned long)busErr);
  return b;
}

}  // namespace ilp
