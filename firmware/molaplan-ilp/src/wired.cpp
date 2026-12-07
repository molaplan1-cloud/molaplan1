// Variant B (wired): the ESP32 side of lib/ilpcore/hp_wired – UART with the protocol's framing,
// or the Mitsubishi Heavy SPI bus bit-banged in its own task (the unit is the clock master).
//
// Default pins (ESP32 DevKit / D1 mini ESP32 / WROOM boards), changeable with
// {"cmd":"config","pins":{"rx":16,"tx":17,"sck":18,"mosi":19,"miso":23}}:
//   UART  RX GPIO16 ← unit TX (via level shifter), TX GPIO17 → unit RX
//   SPI   SCK GPIO18, MOSI GPIO19 (inputs), MISO GPIO23 (output) – never GPIO12 (boot strap pin).
#include <HardwareSerial.h>

#include <memory>

#include "app.h"

namespace app {

static std::unique_ptr<hpw::Driver> drv;
static SemaphoreHandle_t lock = nullptr;
static TaskHandle_t spiTask = nullptr;
static volatile bool spiStop = false;
static uint32_t startedAt = 0;
struct Pins {
  int rx = 16, tx = 17, sck = 18, mosi = 19, miso = 23;
};
static Pins pins;

static bool pinOk(int p, bool output) {
  if (p < 0 || p > 39 || (p >= 6 && p <= 11) || p == 12) return false;  // flash pins, strap pin 12
  if (output && p >= 34) return false;                                    // input-only pins
  return true;
}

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
    if (millis() - t0 > 2000) return -3;  // SCK stuck low: not connected?
  }
  for (size_t byte = 0; byte < n; byte++) {
    uint8_t in = 0;
    for (uint8_t bit = 0; bit < 8; bit++) {
      uint32_t t = micros(), limit = byte == 0 && bit == 0 ? 80000 : 2000;  // the first edge starts the frame
      while (digitalRead(pins.sck))  // falling edge: put our bit out
        if (micros() - t > limit) return -4;
      digitalWrite(pins.miso, (miso[byte] >> bit) & 1);
      t = micros();
      while (!digitalRead(pins.sck))  // rising edge: sample the unit's bit
        if (micros() - t > 2000) return -3;
      if (digitalRead(pins.mosi)) in |= 1 << bit;
    }
    mosi[byte] = in;
  }
  return 0;
}

static void spiLoop(void*) {
  uint8_t mosi[33], miso[33] = {0};
  size_t n = drv->spiFrameLen();
  xSemaphoreTake(lock, portMAX_DELAY);
  drv->spiFrame(mosi, 0, miso, millis());  // builds the first reply
  xSemaphoreGive(lock);
  while (!spiStop) {
    int r = spiReadFrame(mosi, miso, n);
    if (r == 0) {
      xSemaphoreTake(lock, portMAX_DELAY);
      drv->spiFrame(mosi, n, miso, millis());
      xSemaphoreGive(lock);
      vTaskDelay(pdMS_TO_TICKS(25));  // frames come every ~40 ms: leave the CPU to the rest meanwhile
    } else {
      vTaskDelay(pdMS_TO_TICKS(r == -3 ? 200 : 5));
    }
  }
  spiTask = nullptr;
  vTaskDelete(nullptr);
}

// ------------------------------------------------------------------ public
void wiredStop() {
  if (spiTask) {
    spiStop = true;
    for (int i = 0; i < 50 && spiTask; i++) delay(10);
  }
  Serial2.end();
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
    Serial2.begin(c.baud, cfg, pins.rx, pins.tx);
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
    xTaskCreatePinnedToCore(spiLoop, "mhi_spi", 4096, nullptr, 2, &spiTask, 1);
  }
  Serial.printf("[wired] %s on rx %d tx %d\n", thermo.brand.c_str(), pins.rx, pins.tx);
}

void wiredLoop() {
  if (!drv || drv->bus() != hpw::Bus::uart) return;
  uint32_t now = millis();
  std::vector<uint8_t> out;
  xSemaphoreTake(lock, portMAX_DELAY);
  while (Serial2.available()) drv->rx((uint8_t)Serial2.read(), now);
  drv->tick(now, out);
  xSemaphoreGive(lock);
  if (!out.empty()) Serial2.write(out.data(), out.size());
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
