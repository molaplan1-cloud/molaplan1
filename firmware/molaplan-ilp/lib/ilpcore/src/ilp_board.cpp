#include "ilp_board.h"

namespace ilp {

namespace {
constexpr uint64_t bit(int n) { return 1ULL << n; }
constexpr uint64_t range(int a, int b) {
  uint64_t m = 0;
  for (int i = a; i <= b; i++) m |= bit(i);
  return m;
}
}  // namespace

// Classic ESP32: exposed GPIOs 0–5, 13–19, 21–23, 25–27, 32–39. Flash pins 6–11 and the boot strap pin 12 are
// excluded (a pulled-up GPIO12 selects 1.8 V flash and stops the boot); 34–39 are input only.
const PinMap kEsp32Pins = {
    "esp32", "ESP32 DevKit / WROOM-32", 0,
    /*irTx*/ 4, /*oneWire*/ 13, /*sda*/ 21, /*scl*/ 22,
    /*button*/ 0, true, /*led*/ 2, false,
    /*hpUart*/ 2, /*rx*/ 16, /*tx*/ 17, /*sck*/ 18, /*mosi*/ 19, /*miso*/ 23, /*mhiCore*/ 1, /*mhiPrio*/ 2,
    range(0, 5) | range(13, 19) | range(21, 23) | range(25, 27) | range(32, 39),
    range(34, 39),
};

// Seeed Studio XIAO ESP32-C3 (silkscreen → GPIO):
//   D0 GPIO2 (strap) · D1 GPIO3 · D2 GPIO4 · D3 GPIO5 · D4 GPIO6 · D5 GPIO7 · D6 GPIO21 (TX) · D7 GPIO20 (RX)
//   D8 GPIO8 (strap, SCK) · D9 GPIO9 (strap, BOOT button, MISO) · D10 GPIO10 (MOSI)
// Wired variant, as in the wiring diagrams (docs/kytkenta_*_xiao.png):
//   UART brands: D6 (GPIO21) TX via shifter L1/H1, D7 (GPIO20) RX via L2/H2
//   Mitsubishi Heavy CNS: D1 (GPIO3) SCK via L1/H1, D2 (GPIO4) MOSI via L2/H2, D3 (GPIO5) MISO via L3/H3
// IR variant: IR LED on D10 (GPIO10), sensor on D4 / D5 – never used together with the wired pins.
// Not used: GPIO2 / 8 / 9 (strapping pins), 12–17 (flash), 18 / 19 (USB). The board has no user LED.
const PinMap kXiaoC3Pins = {
    "xiao-c3", "Seeed Studio XIAO ESP32-C3", 5,
    /*irTx*/ 10,                          // D10
    /*oneWire*/ 6, /*sda*/ 6, /*scl*/ 7,  // D4 / D4 / D5
    /*button*/ 9, true, /*led*/ -1, false,  // BOOT button
    /*hpUart*/ 1, /*rx*/ 20, /*tx*/ 21,   // UART1 on D7 / D6
    /*sck*/ 3, /*mosi*/ 4, /*miso*/ 5,    // D1 / D2 / D3
    /*mhiCore*/ 0, /*mhiPrio*/ 3,         // single core: above the loop, below Wi-Fi (1.2.1 prio 1 starved the SCK poll)
    bit(3) | bit(4) | bit(5) | bit(6) | bit(7) | bit(10) | bit(20) | bit(21),
    0,
};

const PinMap* pinMapById(const std::string& id) {
  if (id == kEsp32Pins.id) return &kEsp32Pins;
  if (id == kXiaoC3Pins.id) return &kXiaoC3Pins;
  return nullptr;
}

bool pinUsable(const PinMap& m, int p, bool output) {
  if (p < 0 || p > 63 || !(m.usable & bit(p))) return false;
  if (output && (m.inputOnly & bit(p))) return false;
  return true;
}

std::string otaMessageIlpBoard(const std::string& board, const std::string& version, uint32_t code, uint32_t size,
                               const std::string& sha256) {
  return "molaplan-ilp-ota|v2|" + board + "|" + version + "|" + std::to_string(code) + "|" + std::to_string(size) + "|" +
         sha256;
}

bool imageHeaderOk(const uint8_t* h, const PinMap& m, std::string& err) {
  if (h[0] != 0xE9) {
    err = "not an ESP32 firmware image";
    return false;
  }
  int chip = h[12] | (h[13] << 8);  // esp_image_header_t.chip_id
  if (chip != m.chipId) {
    err = "firmware image is for another chip";
    return false;
  }
  return true;
}

}  // namespace ilp
