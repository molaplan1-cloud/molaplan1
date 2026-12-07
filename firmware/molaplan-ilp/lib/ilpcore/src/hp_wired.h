// Molaplan ILP, hardware variant B ("wired"): the controller sits on the indoor unit's
// service / Wi-Fi-module connector instead of sending IR. One driver per protocol; all of them
// are portable (byte / frame level) and host-tested with sample frames in test/test_wired.
// The ESP32 glue (UART with the right framing, MHI SPI bit-banging) is in src/wired.cpp.
//
// Protocol sources (see docs/johdotettu/README.md for the full list and licences):
//   mitsubishi_cn105  MitsubishiCN105ESPHome (BSD-2-Clause), SwiCago/HeatPump (GPL-3, reference only)
//   panasonic_cnt     DomiStyle/esphome-panasonic-ac (MIT)
//   mhi_spi           absalom-muc/MHI-AC-Ctrl (MIT)
//   midea             dudanov/MideaUART (MIT)
//   gree              piotrva/esphome_gree_ac (GPL-3, frame layout only – own code)
//   daikin_s21        joshbenner/esphome-daikin-s21 (GPL-3), revk/ESP32-Faikin (protocol notes only – own code)
//   toshiba           esphome_toshiba_suzumi PROTOCOL.md (GPL-3 project, ECHONET Lite spec – own code)
#pragma once
#include <math.h>
#include <stddef.h>
#include <stdint.h>

#include <memory>
#include <string>
#include <vector>

namespace hpw {

/// What the indoor unit reports. NAN / -1 / "" = the unit does not tell.
struct State {
  bool known = false;      // at least one full status frame decoded
  bool power = false;
  std::string mode;        // heat cool dry fan auto
  double setpoint = NAN;   // °C
  std::string fan;         // auto min low medium high max
  std::string vane;        // auto(=swing) off highest high middle low lowest, "" = unknown
  std::string hvane;       // horizontal: auto off leftmax left middle right rightmax, "" = unknown / not supported
  double room = NAN;       // °C, the unit's own return-air sensor
  double outdoor = NAN;    // °C
  double compressorHz = NAN;
  int running = -1;        // compressor / operation active: 1 yes, 0 idle, -1 unknown
  bool defrost = false;
  std::string error;       // the unit's own fault code, "" = none
};

/// A change request; empty / NAN / -1 fields stay as they are.
struct Cmd {
  int power = -1;
  std::string mode, fan, vane, hvane;
  double setpoint = NAN;
  bool empty() const {
    return power < 0 && mode.empty() && fan.empty() && vane.empty() && hvane.empty() && isnan(setpoint);
  }
};

enum class Bus { uart, mhi_spi };
struct UartCfg {
  uint32_t baud;
  char parity;     // 'N' 'E'
  uint8_t stopBits;
};

class Driver {
 public:
  virtual ~Driver() = default;
  virtual const char* id() const = 0;
  virtual Bus bus() const { return Bus::uart; }
  virtual UartCfg uart() const = 0;
  /// UART: one received byte.
  virtual void rx(uint8_t b, uint32_t nowMs) { (void)b, (void)nowMs; }
  /// UART: called often; appends bytes to send now (at most one frame).
  virtual void tick(uint32_t nowMs, std::vector<uint8_t>& out) { (void)nowMs, (void)out; }
  /// MHI SPI: one complete frame from the unit (MOSI); fills the reply for the NEXT frame (MISO).
  /// Returns false for a broken frame (signature / checksum).
  virtual bool spiFrame(const uint8_t* mosi, size_t n, uint8_t* miso, uint32_t nowMs) {
    (void)mosi, (void)n, (void)miso, (void)nowMs;
    return false;
  }
  virtual size_t spiFrameLen() const { return 0; }
  /// Queue a change; merged with any change not yet sent.
  void set(const Cmd& c);
  const State& state() const { return st_; }
  /// A valid frame from the unit within the last 30 s.
  bool linkUp(uint32_t nowMs) const { return gotFrame_ && nowMs - lastRx_ < 30000; }
  uint32_t framesOk() const { return okFrames_; }
  uint32_t framesBad() const { return badFrames_; }
  bool pending() const { return !want_.empty(); }

 protected:
  void good(uint32_t now) {
    gotFrame_ = true;
    lastRx_ = now;
    okFrames_++;
  }
  void bad() { badFrames_++; }
  State st_;
  Cmd want_;
  uint32_t lastRx_ = 0;
  bool gotFrame_ = false;
  uint32_t okFrames_ = 0, badFrames_ = 0;
};

struct BrandInfo {
  const char* id;
  const char* name;        // shown in the app / docs
  const char* connector;   // on the indoor unit
  bool unitGives5V;        // the connector itself has a usable +5 V (no step-down needed)
  const char* confidence;  // high / medium / low (see docs)
  /// Louver capabilities shown in the app: vane 0 none, 1 swing on/off only, 2 fixed positions + swing; hvane = horizontal.
  int vane;
  bool hvane;
};
extern const BrandInfo kBrands[];
extern const size_t kBrandCount;
const BrandInfo* brandInfo(const std::string& id);
bool validBrand(const std::string& id);
std::unique_ptr<Driver> make(const std::string& id);

// ------------------------------------------------------------------ helpers (exposed for tests)
uint8_t cn105Checksum(const uint8_t* p, size_t n);  // 0xFC - sum
std::vector<uint8_t> cn105Info(uint8_t code);         // FC 42 01 30 10 code 00.. cs
std::vector<uint8_t> cn105Connect();
std::vector<uint8_t> panaFrame(uint8_t header, const std::vector<uint8_t>& payload);
std::vector<uint8_t> mideaFrame(uint8_t type, std::vector<uint8_t> body, uint8_t protocol = 0);  // body gets its CRC8
uint8_t mideaCrc8(const uint8_t* p, size_t n);
std::vector<uint8_t> greeFrame(uint8_t cmd, const std::vector<uint8_t>& payload);
std::vector<uint8_t> s21Frame(const std::string& cmdAndPayload);
std::vector<uint8_t> toshibaFrame(uint16_t ft, uint8_t cn, uint8_t fn, const std::vector<uint8_t>& fd);
std::vector<uint8_t> toshibaSet(uint8_t epc, uint8_t value, uint8_t fn);
std::vector<uint8_t> toshibaGet(uint8_t epc, uint8_t fn);
uint16_t mhiChecksum(const uint8_t* f);  // sum of bytes 0..17

}  // namespace hpw
