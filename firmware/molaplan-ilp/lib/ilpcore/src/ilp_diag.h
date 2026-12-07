// Device diagnostics: a small RAM ring of events and the JSON snapshot published on mp/<id>/diag.
// Portable (host-tested). No secrets, setup codes or passwords are stored or serialised.
#pragma once
#include <ArduinoJson.h>
#include <stdint.h>
#include <string.h>

#include <string>

namespace ilp {

static constexpr size_t kDiagLogCap = 64;
static constexpr size_t kDiagDetail = 48;

struct DiagEvent {
  uint32_t ms = 0;     // uptime milliseconds
  char kind[12] = {};  // wifi, mqtt, boot, bus, ota, err
  char detail[kDiagDetail] = {};
};

class DiagLog {
 public:
  void clear() { n_ = 0; head_ = 0; }
  void add(uint32_t ms, const char* kind, const char* detail);
  size_t size() const { return n_; }
  // Oldest first.
  const DiagEvent& at(size_t i) const { return ev_[(head_ + i) % kDiagLogCap]; }
  void toJson(JsonArray out) const;

 private:
  DiagEvent ev_[kDiagLogCap];
  size_t head_ = 0, n_ = 0;
};

/// One-line serial heartbeat (no secrets).
std::string diagHeartbeat(const char* fw, const char* board, uint32_t uptimeS, int rssi, int wifiDowns, int mqttDowns,
                          uint32_t heap, uint32_t busOk, uint32_t busErr, bool mqttUp);

}  // namespace ilp
