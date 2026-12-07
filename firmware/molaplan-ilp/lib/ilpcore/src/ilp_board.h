// Board pin maps of the Molaplan ILP device – ONE compile-time table, selected by the PlatformIO env
// (-DMP_BOARD_XIAO_C3 → Seeed Studio XIAO ESP32-C3, otherwise the classic ESP32 DevKit / WROOM boards).
// Plain C++ (no Arduino headers) so the maps are unit-tested on the host (test/test_board).
//
// Everything that is board specific lives here or in the env of platformio.ini:
//   pins (IR, sensors, button, LED, heat pump UART, Mitsubishi Heavy SPI), UART number, usable GPIOs,
//   CPU core for the SPI task, the artifact / OTA board id ("esp32", "xiao-c3").
#pragma once
#include <stdint.h>

#include <string>

namespace ilp {

struct PinMap {
  const char* id;        // OTA / artifact board id: molaplan-ilp-<id>.bin, signed into the OTA manifest
  const char* name;      // human readable
  int chipId;            // image header chip id (esp_chip_id_t): 0 = ESP32, 5 = ESP32-C3
  // Variant A (IR + own room sensor)
  int irTx;
  int oneWire;           // DS18B20 data
  int sda, scl;          // SHT3x I²C (oneWire may share the SDA pad: I²C is tried first)
  // User interface
  int button;            // -1 = none
  bool buttonActiveLow;
  int led;               // -1 = none
  bool ledActiveLow;
  // Variant B (wired): heat pump link
  int hpUart;            // HardwareSerial number used for the UART protocols
  int hpRx, hpTx;        // UART pins (RX ← unit TX via level shifter)
  int mhiSck, mhiMosi, mhiMiso;  // Mitsubishi Heavy CNS: SCK / MOSI are inputs, MISO is an output
  int mhiCore;           // CPU core of the SPI task (single-core chips: 0)
  int mhiPrio;           // FreeRTOS priority of the SPI task (the Arduino loop runs at 1)
  // GPIOs that may be used for the (configurable) heat pump pins
  uint64_t usable;       // bit n = GPIO n exists, is exposed and is no flash / USB / strapping pin
  uint64_t inputOnly;    // bit n = GPIO n cannot drive an output
};

extern const PinMap kEsp32Pins;    // classic ESP32 (DevKit / WROOM-32)
extern const PinMap kXiaoC3Pins;   // Seeed Studio XIAO ESP32-C3
const PinMap* pinMapById(const std::string& id);  // nullptr when unknown

/// Can GPIO [p] be used for a heat pump pin (as an output when [output])?
bool pinUsable(const PinMap& m, int p, bool output);

#if defined(MP_BOARD_XIAO_C3)
inline const PinMap& buildPins() { return kXiaoC3Pins; }
#else
inline const PinMap& buildPins() { return kEsp32Pins; }
#endif

// ------------------------------------------------------------------ signed OTA bound to the board
/// Text signed by the release workflow (sign_ota.py --product ilp --board <id>):
///   molaplan-ilp-ota|v2|<board>|<version>|<code>|<size>|<sha256>
/// A classic image can therefore never be accepted by a C3 and vice versa.
std::string otaMessageIlpBoard(const std::string& board, const std::string& version, uint32_t code, uint32_t size,
                               const std::string& sha256);
/// ESP image header check (first 16 bytes of the downloaded image): magic 0xE9 and the chip id of [m].
bool imageHeaderOk(const uint8_t* hdr16, const PinMap& m, std::string& err);

}  // namespace ilp
