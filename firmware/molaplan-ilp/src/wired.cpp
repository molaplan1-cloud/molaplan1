// Variant B (wired): the ESP32 side of lib/ilpcore/hp_wired – UART with the protocol's framing,
// or the Mitsubishi Heavy SPI bus bit-banged in its own task (the unit is the clock master).
//
// Default pins come from the board's compile-time pin map (lib/ilpcore/src/ilp_board.cpp), changeable with
// {"cmd":"config","pins":{"rx":..,"tx":..,"sck":..,"mosi":..,"miso":..}} (only GPIOs the board marks usable):
//   classic ESP32: UART2 RX GPIO16 ← unit TX (via level shifter), TX GPIO17; SPI SCK 18, MOSI 19, MISO 23
//   XIAO ESP32-C3: UART1 RX GPIO20 (D7), TX GPIO21 (D6); SPI SCK GPIO3 (D1), MOSI GPIO4 (D2), MISO GPIO5 (D3)
// The MHI CNS bus has no chip-select line, so the ESP32 SPI slave peripheral cannot frame it (not on the
// classic chip either): it is read by polling SCK in a task – on the single-core C3 together with Wi-Fi.
#include <HardwareSerial.h>

#include <memory>

#include "app.h"
#include "ilp_board.h"

namespace app {

static std::unique_ptr<hpw::Driver> drv;
static SemaphoreHandle_t lock = nullptr;
static TaskHandle_t spiTask = nullptr;
static volatile bool spiStop = false;
static uint32_t startedAt = 0;
static volatile uint32_t spiNoStart = 0, spiTimeouts = 0, spiMaxUs = 0, spiBusyUs = 0, spiWindowStart = 0;
static volatile int spiLast = 0;  // last spiReadFrame result (0 ok, -3/-4 timeout)
static const ilp::PinMap& B = ilp::buildPins();
struct Pins {
  int rx = B.hpRx, tx = B.hpTx, sck = B.mhiSck, mosi = B.mhiMosi, miso = B.mhiMiso;
};
static Pins pins;
#if defined(MP_BOARD_XIAO_C3)
static HardwareSerial& hpSerial = Serial1;  // UART1 (UART0 stays free: the console is USB-CDC)
#else
static HardwareSerial& hpSerial = Serial2;
#endif

static bool pinOk(int p, bool output) { return ilp::pinUsable(B, p, output); }

bool wiredPinsSet(JsonObjectConst p, std::string& err) {
  Pins n = pins;
  auto take = [&](const char* k, int& dst, bool out) {
    if (p[k].isNull()) return true;
    int v = p[k] | -1;
    if (!pinOk(v, out)) {
      err = std::string("pin ") + k;
      return false;
    }
    dst = v;
    return true;
  };
  if (!take("rx", n.rx, false) || !take("tx", n.tx, true) || !take("sck", n.sck, false) || !take("mosi", n.mosi, false) ||
      !take("miso", n.miso, true))
    return false;
  pins = n;
  JsonDocument d;
  d["rx"] = n.rx, d["tx"] = n.tx, d["sck"] = n.sck, d["mosi"] = n.mosi, d["miso"] = n.miso;
  std::string s;
  serializeJson(d, s);
  save("wpins", s);
  return true;
}

static void loadPins() {
  JsonDocument d;
  if (deserializeJson(d, load("wpins"))) return;
  pins.rx = d["rx"] | pins.rx, pins.tx = d["tx"] | pins.tx, pins.sck = d["sck"] | pins.sck;
  pins.mosi = d["mosi"] | pins.mosi, pins.miso = d["miso"] | pins.miso;
}

// ------------------------------------------------------------------ MHI SPI (port of MHI-AC-Ctrl's loop, MIT)
static int spiReadFrame(uint8_t* mosi, const uint8_t* miso, size_t n) {
  // Wait for the bus to be idle (SCK high ≥ 5 ms) – sampled with sleeps so the loop keeps running.
  int high = 0;
  uint32_t t0 = millis();
  while (high < 6) {
    high = digitalRead(pins.sck) ? high + 1 : 0;
    vTaskDelay(1);
    if (millis() - t0 > 2000) return -6;  // SCK stuck low: not connected?
  }
  for (size_t byte = 0; byte < n; byte++) {
    uint8_t in = 0;
    for (uint8_t bit = 0; bit < 8; bit++) {
      uint32_t t = micros(), limit = byte == 0 && bit == 0 ? 80000 : 2000;  // the first edge starts the frame
      while (digitalRead(pins.sck))  // falling edge: put our bit out
        if (micros() - t > limit) return byte == 0 && bit == 0 ? -5 : -4;  // -5: no frame started (idle bus)
      digitalWrite(pins.miso, (miso[byte] >> bit) & 1);
      t = micros();
      while (!digitalRead(pins.sck))  // rising edge: sample the unit's bit
        if (micros() - t > 2000) return -3;
      if (digitalRead(pins.mosi)) in |= 1 << bit;
    }
    mosi[byte] = in;
    // Do not taskYIELD() here. The unit is the clock master; the next falling edge can come
    // within a few hundred microseconds. A yield (and certainly Wi-Fi at a higher priority)
    // missed those edges on 1.2.1 and the app reported "Ei vastausta" / hp_link (t403u).
    // Leave the CPU only between frames (vTaskDelay below).
  }
  return 0;
}

static void spiLoop(void*) {
  uint8_t mosi[33], miso[33] = {0};
  size_t n = drv->spiFrameLen();
  xSemaphoreTake(lock, portMAX_DELAY);
  drv->spiFrame(mosi, 0, miso, millis());  // builds the first reply
  xSemaphoreGive(lock);
  if (!spiWindowStart) spiWindowStart = millis();
  while (!spiStop) {
    uint32_t t0 = micros();
    int r = spiReadFrame(mosi, miso, n);
    spiLast = r;
    uint32_t dt = micros() - t0;
    if (dt > spiMaxUs) spiMaxUs = dt;
    spiBusyUs += dt;
    if (r == 0) {
      xSemaphoreTake(lock, portMAX_DELAY);
      drv->spiFrame(mosi, n, miso, millis());
      xSemaphoreGive(lock);
      vTaskDelay(pdMS_TO_TICKS(25));  // frames come every ~40 ms: leave the CPU to the rest meanwhile
    } else {
      // -5: no frame started within 80 ms (idle bus, normal between the unit's bursts) is counted apart from
      // real misses in the middle of a frame (-3 / -4: an edge was not seen in time) – t413u.
      if (r == -5) spiNoStart++;
      else spiTimeouts++;
      vTaskDelay(pdMS_TO_TICKS(r == -6 ? 200 : r == -3 ? 10 : 5));
    }
  }
  spiTask = nullptr;
  vTaskDelete(nullptr);
}

void wiredBusCounts(uint32_t& ok, uint32_t& err) {
  ok = 0;
  err = spiTimeouts;
  if (lock && drv) {
    xSemaphoreTake(lock, portMAX_DELAY);
    ok = drv->framesOk();
    err += drv->framesBad();
    xSemaphoreGive(lock);
  }
}

void wiredDiag(JsonObject o) {
  uint32_t ok = 0, bad = 0;
  bool spi = false;
  if (lock && drv) {
    xSemaphoreTake(lock, portMAX_DELAY);
    ok = drv->framesOk();
    bad = drv->framesBad();
    spi = drv->bus() == hpw::Bus::mhi_spi;
    xSemaphoreGive(lock);
  }
  o["bus_ok"] = ok;
  o["bus_bad"] = bad;
  o["bus_to"] = spiTimeouts;  // misses inside a frame only
  o["bus_idle"] = spiNoStart;  // no frame started within 80 ms
  o["spi_last"] = (int)spiLast;
  if (spi) {
    o["spi_max_us"] = spiMaxUs;
    uint32_t win = spiWindowStart ? millis() - spiWindowStart : 0;
    if (win > 0) o["spi_cpu_pct"] = (int)((spiBusyUs / 1000) * 100 / win);
    o["spi_win_s"] = win / 1000;
  }
}

// ------------------------------------------------------------------ public
void wiredStop() {
  if (spiTask) {
    spiStop = true;
    for (int i = 0; i < 50 && spiTask; i++) delay(10);
  }
  hpSerial.end();
  if (lock) xSemaphoreTake(lock, portMAX_DELAY);
  drv.reset();
  if (lock) xSemaphoreGive(lock);
}

void wiredBegin() {
  if (!lock) lock = xSemaphoreCreateMutex();
  wiredStop();
  if (!thermo.wired() || thermo.brand.empty()) return;
  loadPins();
  auto d = hpw::make(thermo.brand);
  if (!d) return;
  startedAt = millis();
  if (d->bus() == hpw::Bus::uart) {
    hpw::UartCfg c = d->uart();
    uint32_t cfg = c.parity == 'E' ? (c.stopBits == 2 ? SERIAL_8E2 : SERIAL_8E1) : (c.stopBits == 2 ? SERIAL_8N2 : SERIAL_8N1);
    hpSerial.begin(c.baud, cfg, pins.rx, pins.tx);
    xSemaphoreTake(lock, portMAX_DELAY);
    drv = std::move(d);
    xSemaphoreGive(lock);
  } else {
    pinMode(pins.sck, INPUT);
    pinMode(pins.mosi, INPUT);
    pinMode(pins.miso, OUTPUT);
    xSemaphoreTake(lock, portMAX_DELAY);
    drv = std::move(d);
    xSemaphoreGive(lock);
    spiStop = false;
    xTaskCreatePinnedToCore(spiLoop, "mhi_spi", 4096, nullptr, B.mhiPrio, &spiTask, B.mhiCore);
  }
  Serial.printf("[wired] %s on rx %d tx %d\n", thermo.brand.c_str(), pins.rx, pins.tx);
}

void wiredLoop() {
  if (!drv || drv->bus() != hpw::Bus::uart) return;
  uint32_t now = millis();
  std::vector<uint8_t> out;
  xSemaphoreTake(lock, portMAX_DELAY);
  while (hpSerial.available()) drv->rx((uint8_t)hpSerial.read(), now);
  drv->tick(now, out);
  xSemaphoreGive(lock);
  if (!out.empty()) hpSerial.write(out.data(), out.size());
}

bool wiredActive() { return (bool)drv; }

bool wiredSnapshot(hpw::State& st, bool& link) {
  if (!drv) return false;
  xSemaphoreTake(lock, portMAX_DELAY);
  st = drv->state();
  link = drv->linkUp(millis());
  xSemaphoreGive(lock);
  return true;
}

bool wiredLinkExpected() { return drv && millis() - startedAt > 30000; }

bool wiredSet(const hpw::Cmd& c, std::string& err) {
  if (!drv) {
    err = thermo.brand.empty() ? "heat pump brand not chosen" : "wired driver not running";
    return false;
  }
  xSemaphoreTake(lock, portMAX_DELAY);
  bool link = drv->linkUp(millis());
  drv->set(c);
  xSemaphoreGive(lock);
  if (!link) {
    err = "no answer from the indoor unit";  // queued anyway: it goes out once the unit answers
    return false;
  }
  return true;
}

}  // namespace app
