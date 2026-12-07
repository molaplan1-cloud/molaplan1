// IR transmitter (IRremoteESP8266 IRac: every change sends the full state) and the room sensor
// (SHT3x on I²C or a DS18B20 on 1-Wire, whichever the board has).
#include <DallasTemperature.h>
#include <IRac.h>
#include <IRutils.h>
#include <OneWire.h>
#include <Wire.h>

#include <memory>

#include "app.h"

namespace app {

static std::unique_ptr<IRac> irac;
static std::unique_ptr<OneWire> ow;
static std::unique_ptr<DallasTemperature> dallas;
static bool shtFound = false, dsFound = false, dsPending = false;
static double room = NAN;
static bool ok = false;
static bool lastIrOk = true;
static uint32_t lastRead = 0;

static bool shtRead(double& t) {
  Wire.beginTransmission(0x44);
  Wire.write(0x24);
  Wire.write(0x00);
  if (Wire.endTransmission() != 0) return false;
  delay(16);
  if (Wire.requestFrom(0x44, 6) != 6) return false;
  uint8_t b[6];
  for (auto& x : b) x = Wire.read();
  t = -45 + 175.0 * ((b[0] << 8) | b[1]) / 65535.0;
  return true;
}

void hwBegin() {
  if (board->irTx >= 0) irac.reset(new IRac(board->irTx));
  if (board->sda >= 0 && board->scl >= 0) {
    Wire.begin(board->sda, board->scl);
    Wire.beginTransmission(0x44);
    shtFound = Wire.endTransmission() == 0;
    if (!shtFound) Wire.end();  // give the pads back (a DS18B20 may use the SDA pad)
  }
  if (!shtFound && board->oneWire >= 0) {  // the DS18B20 may share the SDA pad (XIAO C3): I²C is tried first
    ow.reset(new OneWire(board->oneWire));
    dallas.reset(new DallasTemperature(ow.get()));
    dallas->begin();
    dallas->setWaitForConversion(false);
    dsFound = dallas->getDeviceCount() > 0;
  }
}

void hwLoop() {
  uint32_t now = millis();
  if (dsPending && now - lastRead > 800) {
    dsPending = false;
    float t = dallas->getTempCByIndex(0);
    ok = t > -126 && t != 85.0f;
    room = ok ? t : NAN;
  }
  if (lastRead && now - lastRead < 15000) return;
  lastRead = now;
  if (shtFound) {
    double t;
    ok = shtRead(t);
    room = ok ? t : NAN;
  } else if (dsFound) {
    dallas->requestTemperatures();
    dsPending = true;
  }
}

bool sensorPresent() { return shtFound || dsFound; }
bool sensorOk() { return ok; }
double roomTemp() { return room; }
bool irOk() { return lastIrOk; }

bool irSend(std::string& err) {
  if (!irac) {
    err = "no IR transmitter on this board";
    lastIrOk = false;
    return false;
  }
  if (thermo.brand.empty()) {
    err = "heat pump brand not chosen";
    return false;
  }
  stdAc::state_t s;
  s.protocol = strToDecodeType(thermo.brand.c_str());
  if (s.protocol == decode_type_t::UNKNOWN || !IRac::isProtocolSupported(s.protocol)) {
    err = "unsupported IR protocol";
    lastIrOk = false;
    return false;
  }
  const mp::IrState& st = thermo.st;
  s.model = thermo.model.empty() ? -1 : IRac::strToModel(thermo.model.c_str());
  s.power = st.power;
  s.mode = st.power ? IRac::strToOpmode(st.mode.c_str()) : stdAc::opmode_t::kOff;
  s.celsius = true;
  s.degrees = st.temp;
  s.fanspeed = IRac::strToFanspeed(st.fan.c_str());
  s.swingv = IRac::strToSwingV(st.vane.c_str());
  s.swingh = IRac::strToSwingH(st.hvane.c_str());
  s.quiet = s.turbo = s.econo = s.filter = s.clean = s.beep = false;
  s.light = true;
  s.sleep = -1;
  s.clock = -1;
  lastIrOk = irac->sendAc(s, nullptr);
  if (!lastIrOk) err = "IR send failed";
  return lastIrOk;
}

}  // namespace app
