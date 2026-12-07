// Wired heat pump protocol drivers – see hp_wired.h for the sources and licences.
// Code from MIT / BSD-2 projects is ported with attribution in the driver comments; for the GPL-3
// projects only the documented frame layout was used and the code here is our own.
#include "hp_wired.h"

#include <stdio.h>
#include <string.h>

namespace hpw {

void Driver::set(const Cmd& c) {
  if (c.power >= 0) want_.power = c.power;
  if (!c.mode.empty()) want_.mode = c.mode;
  if (!c.fan.empty()) want_.fan = c.fan;
  if (!c.vane.empty()) want_.vane = c.vane;
  if (!c.hvane.empty()) want_.hvane = c.hvane;
  if (!isnan(c.setpoint)) want_.setpoint = c.setpoint;
}

static double clampT(double t, double lo, double hi) { return t < lo ? lo : t > hi ? hi : t; }
static std::string hex2(uint8_t a) {
  char b[8];
  snprintf(b, sizeof b, "%02X", a);
  return b;
}
template <size_t N>
static int idxOf(const char* const (&names)[N], const std::string& v) {
  for (size_t i = 0; i < N; i++)
    if (v == names[i]) return (int)i;
  return -1;
}

// =====================================================================================
// Mitsubishi Electric CN105 – 2400 8E1, 5 V TTL.
// Layout and tables after MitsubishiCN105ESPHome (BSD-2-Clause, (c) Eric Chavet and contributors):
//   FC <type> 01 30 <len=0x10> <16 data bytes> <cs = 0xFC - sum>
//   0x5A connect → 0x7A, 0x42 info request → 0x62 data, 0x41 set → 0x61 ack.
// =====================================================================================
uint8_t cn105Checksum(const uint8_t* p, size_t n) {
  uint8_t s = 0;
  for (size_t i = 0; i < n; i++) s += p[i];
  return (uint8_t)(0xFC - s);
}
std::vector<uint8_t> cn105Connect() { return {0xFC, 0x5A, 0x01, 0x30, 0x02, 0xCA, 0x01, 0xA8}; }
std::vector<uint8_t> cn105Info(uint8_t code) {
  std::vector<uint8_t> p(22, 0);
  const uint8_t h[] = {0xFC, 0x42, 0x01, 0x30, 0x10};
  memcpy(p.data(), h, 5);
  p[5] = code;
  p[21] = cn105Checksum(p.data(), 21);
  return p;
}

namespace {
const uint8_t kMeMode[] = {0x01, 0x02, 0x03, 0x07, 0x08};
const char* const kMeModeName[] = {"heat", "dry", "cool", "fan", "auto"};
const uint8_t kMeFan[] = {0x00, 0x01, 0x02, 0x03, 0x05, 0x06};
const char* const kMeFanName[] = {"auto", "min", "low", "medium", "high", "max"};
const uint8_t kMeVane[] = {0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x07};
const char* const kMeVaneName[] = {"off", "highest", "high", "middle", "low", "lowest", "auto"};

class Cn105 : public Driver {
 public:
  const char* id() const override { return "mitsubishi_cn105"; }
  UartCfg uart() const override { return {2400, 'E', 1}; }

  void rx(uint8_t b, uint32_t now) override {
    if (buf_.empty() && b != 0xFC) return;
    buf_.push_back(b);
    if (buf_.size() == 5 && buf_[4] > 32) {  // not a CN105 header
      bad();
      buf_.clear();
      return;
    }
    if (buf_.size() < 5 || buf_.size() < (size_t)buf_[4] + 6) return;
    size_t n = buf_[4] + 6;
    if (cn105Checksum(buf_.data(), n - 1) == buf_[n - 1]) {
      good(now);
      handle(buf_[1], buf_.data() + 5, buf_[4], now);
    } else {
      bad();
    }
    buf_.clear();
  }

  void tick(uint32_t now, std::vector<uint8_t>& out) override {
    if (connected_ && now - lastRx_ > 20000 && now - lastTx_ > 1000) connected_ = false;  // lost: shake hands again
    if (awaiting_ && now - lastTx_ < 1500) return;
    awaiting_ = false;
    if (!connected_) {
      if (now - lastTx_ >= 2000 || !lastTx_) send(cn105Connect(), now, out);
      return;
    }
    if (now - lastTx_ < 300) return;
    if (!want_.empty() && st_.known) {
      send(setPacket(), now, out);
      want_ = Cmd();
      return;
    }
    if (now - lastTx_ < 1000) return;
    static const uint8_t cycle[] = {0x02, 0x03, 0x06, 0x09, 0x04};
    send(cn105Info(cycle[next_++ % sizeof cycle]), now, out);
  }

  std::vector<uint8_t> setPacket() const {
    std::vector<uint8_t> p(22, 0);
    const uint8_t h[] = {0xFC, 0x41, 0x01, 0x30, 0x10, 0x01};
    memcpy(p.data(), h, 6);
    if (want_.power >= 0) {
      p[8] = want_.power ? 1 : 0;
      p[6] |= 0x01;
    }
    int m = idxOf(kMeModeName, want_.mode);
    if (m >= 0) {
      p[9] = kMeMode[m];
      p[6] |= 0x02;
    }
    if (!isnan(want_.setpoint)) {
      double t = clampT(want_.setpoint, 16, 31);
      if (encB_) p[19] = (uint8_t)(lround(t * 2) + 128);
      else p[10] = (uint8_t)(31 - lround(t));
      p[6] |= 0x04;
    }
    int f = idxOf(kMeFanName, want_.fan);
    if (f >= 0) {
      p[11] = kMeFan[f];
      p[6] |= 0x08;
    }
    int v = idxOf(kMeVaneName, want_.vane);
    if (v >= 0) {
      p[12] = kMeVane[v];
      p[6] |= 0x10;
    }
    // Wide vane (horizontal): packet[18], flag packet[7] bit 0 (SwiCago/HeatPump layout).
    static const char* const hnames[] = {"leftmax", "left", "middle", "right", "rightmax", "auto"};
    static const uint8_t hcodes[] = {0x01, 0x02, 0x03, 0x04, 0x05, 0x0C};
    int hv = idxOf(hnames, want_.hvane);
    if (hv >= 0) {
      p[18] = hcodes[hv];
      p[7] |= 0x01;
    }
    p[21] = cn105Checksum(p.data(), 21);
    return p;
  }

 private:
  void send(const std::vector<uint8_t>& f, uint32_t now, std::vector<uint8_t>& out) {
    out.insert(out.end(), f.begin(), f.end());
    lastTx_ = now ? now : 1;
    awaiting_ = true;
  }
  void handle(uint8_t type, const uint8_t* d, size_t len, uint32_t now) {
    (void)now;
    awaiting_ = false;
    if (type == 0x7A || type == 0x7B) {
      connected_ = true;
      return;
    }
    if (type == 0x61) {  // set acknowledged: read the settings back at once
      next_ = 0;
      return;
    }
    if (type != 0x62 || len < 16) return;
    switch (d[0]) {
      case 0x02: {
        st_.power = d[3] != 0;
        uint8_t mb = d[4] > 0x08 ? d[4] - 0x08 : d[4];  // i-See adds 0x08
        for (size_t i = 0; i < sizeof kMeMode; i++)
          if (kMeMode[i] == mb) st_.mode = kMeModeName[i];
        if (d[11] != 0 && d[11] != 0x80) {
          encB_ = true;
          st_.setpoint = (d[11] - 128) / 2.0;
        } else if (d[5] <= 0x0F) {
          st_.setpoint = 31 - d[5];
        }
        for (size_t i = 0; i < sizeof kMeFan; i++)
          if (kMeFan[i] == d[6]) st_.fan = kMeFanName[i];
        for (size_t i = 0; i < sizeof kMeVane; i++)
          if (kMeVane[i] == d[7]) st_.vane = kMeVaneName[i];
        {
          static const char* const hnames[] = {"leftmax", "left", "middle", "right", "rightmax", "auto"};
          static const uint8_t hcodes[] = {0x01, 0x02, 0x03, 0x04, 0x05, 0x0C};
          for (size_t i = 0; i < sizeof hcodes; i++)
            if (hcodes[i] == (d[10] & 0x0F)) st_.hvane = hnames[i];
        }
        st_.known = true;
        break;
      }
      case 0x03:
        if (d[6] != 0) st_.room = (d[6] - 128) / 2.0;
        else if (d[3] <= 0x1F) st_.room = d[3] + 10;
        st_.outdoor = d[5] > 1 ? (d[5] - 128) / 2.0 : NAN;
        break;
      case 0x06:
        st_.running = d[4] > 0 ? 1 : 0;
        st_.compressorHz = d[4] > 0 ? d[3] : 0;
        break;
      case 0x09:
        st_.defrost = d[3] == 0x02;
        break;
      case 0x04: {
        uint8_t code = d[4] & 0x7F, sub = d[5];  // bit 7 only announces error reporting
        st_.error = (code || sub) ? hex2(code) + hex2(sub) : "";
        break;
      }
      default: break;
    }
  }
  std::vector<uint8_t> buf_;
  bool connected_ = false, awaiting_ = false, encB_ = false;
  uint32_t lastTx_ = 0;
  unsigned next_ = 0;
};

// =====================================================================================
// Panasonic CN-CNT (the CZ-TACG1 port) – 9600 8E1, 5 V TTL.
// After DomiStyle/esphome-panasonic-ac esppac_cnt.cpp (MIT, (c) 2020 Dominik):
//   <0x70 poll | 0xF0 control> <len> <payload> <cs: all bytes sum to 0>
// =====================================================================================
}  // namespace

std::vector<uint8_t> panaFrame(uint8_t header, const std::vector<uint8_t>& payload) {
  std::vector<uint8_t> f;
  f.push_back(header);
  f.push_back((uint8_t)payload.size());
  f.insert(f.end(), payload.begin(), payload.end());
  uint8_t cs = 0;
  for (uint8_t b : f) cs -= b;
  f.push_back(cs);
  return f;
}

namespace {
class Panasonic : public Driver {
 public:
  const char* id() const override { return "panasonic_cnt"; }
  UartCfg uart() const override { return {9600, 'E', 1}; }

  void rx(uint8_t b, uint32_t now) override {
    if (buf_.empty() && b != 0x70 && b != 0xF0) return;
    buf_.push_back(b);
    if (buf_.size() < 2 || buf_.size() < (size_t)buf_[1] + 3) return;
    uint8_t s = 0;
    for (uint8_t x : buf_) s += x;
    if (s == 0 && buf_.size() >= 12) {
      good(now);
      if (buf_[0] == 0x70) decode();
    } else {
      bad();
    }
    buf_.clear();
  }

  void tick(uint32_t now, std::vector<uint8_t>& out) override {
    if (!want_.empty() && st_.known && now - lastTx_ > 250) {
      auto f = panaFrame(0xF0, command());
      out.insert(out.end(), f.begin(), f.end());
      want_ = Cmd();
      lastTx_ = now;
      lastPoll_ = now - 4000;  // read the result back in about a second
      return;
    }
    if (!lastPoll_ || now - lastPoll_ >= 5000) {
      auto f = panaFrame(0x70, std::vector<uint8_t>(10, 0));
      out.insert(out.end(), f.begin(), f.end());
      lastPoll_ = lastTx_ = now ? now : 1;
    }
  }

  std::vector<uint8_t> command() const {
    std::vector<uint8_t> c = data_;
    static const char* const modes[] = {"auto", "cool", "heat", "dry", "fan"};
    static const uint8_t nib[] = {0x0, 0x3, 0x4, 0x2, 0x6};
    int m = idxOf(modes, want_.mode);
    if (m >= 0) c[0] = (uint8_t)(nib[m] << 4) | (c[0] & 0x0F);
    bool on = want_.power >= 0 ? want_.power == 1 : (c[0] & 0x0F) != 0;
    if (!want_.mode.empty()) on = want_.power != 0;  // choosing a mode switches on (as the remote)
    c[0] = on ? (c[0] & 0xF0) | 0x04 : c[0] & 0xF0;
    if (!isnan(want_.setpoint)) c[1] = (uint8_t)lround(clampT(want_.setpoint, 16, 30) * 2);
    static const char* const fans[] = {"auto", "min", "low", "medium", "high", "max"};
    static const uint8_t fb[] = {0xA0, 0x30, 0x40, 0x50, 0x60, 0x70};
    int f = idxOf(fans, want_.fan);
    if (f >= 0) c[3] = fb[f];
    static const char* const vanes[] = {"auto", "off", "highest", "high", "middle", "low", "lowest"};
    static const uint8_t vb[] = {0xF, 0x3, 0x1, 0x2, 0x3, 0x4, 0x5};
    int v = idxOf(vanes, want_.vane);
    if (v >= 0) c[4] = (uint8_t)(vb[v] << 4) | (c[4] & 0x0F);
    return c;
  }

 private:
  void decode() {
    data_.assign(buf_.begin() + 2, buf_.begin() + 12);
    uint8_t nib1 = data_[0] >> 4, nib2 = data_[0] & 0x0F;
    st_.power = nib2 != 0;
    switch (nib1) {
      case 0x0: st_.mode = "auto"; break;
      case 0x3: st_.mode = "cool"; break;
      case 0x4: st_.mode = "heat"; break;
      case 0x2: st_.mode = "dry"; break;
      case 0x6: st_.mode = "fan"; break;
      default: break;
    }
    st_.setpoint = (int8_t)data_[1] * 0.5;
    switch (data_[3]) {
      case 0xA0: st_.fan = "auto"; break;
      case 0x30: st_.fan = "min"; break;
      case 0x40: st_.fan = "low"; break;
      case 0x50: st_.fan = "medium"; break;
      case 0x60: st_.fan = "high"; break;
      case 0x70: st_.fan = "max"; break;
      default: break;
    }
    switch (data_[4] >> 4) {
      case 0xE:
      case 0xF: st_.vane = "auto"; break;
      case 0x1: st_.vane = "highest"; break;
      case 0x2: st_.vane = "high"; break;
      case 0x3: st_.vane = "middle"; break;
      case 0x4: st_.vane = "low"; break;
      case 0x5: st_.vane = "lowest"; break;
      default: break;
    }
    auto temp = [&](size_t a, size_t b) -> double {
      if (buf_.size() > a + 1 && buf_[a] != 0x80) return (int8_t)buf_[a];
      if (buf_.size() > b + 1 && buf_[b] != 0x80) return (int8_t)buf_[b];
      return NAN;
    };
    st_.room = temp(18, 21);
    st_.outdoor = temp(19, 22);
    st_.defrost = buf_.size() > 15 && buf_[14] == 0x02;
    st_.known = true;
  }
  std::vector<uint8_t> buf_, data_ = std::vector<uint8_t>(10, 0);
  uint32_t lastTx_ = 0, lastPoll_ = 0;
};

// =====================================================================================
// Mitsubishi Heavy CNS – SPI, the unit is the master (≈31 kHz clock, a frame ~every 40 ms), 5 V.
// Frame layout, signatures, checksums and the operating-data requests ported from
// absalom-muc/MHI-AC-Ctrl MHI-AC-Ctrl-core.cpp (MIT, (c) 2019 absalom-muc). 20-byte frames only.
// =====================================================================================
}  // namespace

uint16_t mhiChecksum(const uint8_t* f) {
  uint16_t s = 0;
  for (int i = 0; i < 18; i++) s += f[i];
  return s;
}

namespace {
enum { SB0 = 0, SB1, SB2, DB0, DB1, DB2, DB3, DB4, DB5, DB6, DB7, DB8, DB9, DB10, DB11, DB12, DB13, DB14, CBH, CBL };

class Mhi : public Driver {
 public:
  const char* id() const override { return "mhi_spi"; }
  Bus bus() const override { return Bus::mhi_spi; }
  UartCfg uart() const override { return {0, 'N', 1}; }
  size_t spiFrameLen() const override { return 20; }

  bool spiFrame(const uint8_t* m, size_t n, uint8_t* miso, uint32_t now) override {
    bool ok = n >= 20 && (m[SB0] & 0xFE) == 0x6C && m[SB1] == 0x80 && m[SB2] == 0x04 &&
              ((m[CBH] << 8) | m[CBL]) == mhiChecksum(m);
    if (ok) {
      good(now);
      decode(m);
    } else {
      bad();
    }
    build(miso);
    return ok;
  }

 private:
  void decode(const uint8_t* m) {
    st_.power = m[DB0] & 0x01;
    switch (m[DB0] & 0x1C) {
      case 0x00: st_.mode = "auto"; break;
      case 0x04: st_.mode = "dry"; break;
      case 0x08: st_.mode = "cool"; break;
      case 0x0C: st_.mode = "fan"; break;
      case 0x10: st_.mode = "heat"; break;
      default: break;
    }
    switch (m[DB1] & 0x07) {
      case 0: st_.fan = "low"; break;
      case 1: st_.fan = "medium"; break;
      case 2: st_.fan = "high"; break;
      case 6: st_.fan = "max"; break;
      case 7: st_.fan = "auto"; break;
      default: break;
    }
    uint8_t vanes = (m[DB0] & 0xC0) + ((m[DB1] & 0xB0) >> 4);
    if ((vanes & 0x88) == 0) st_.vane = "";  // last changed with the IR remote: unknown
    else if (vanes & 0x40) st_.vane = "auto";
    else {
      static const char* const pos[] = {"highest", "high", "low", "lowest"};
      st_.vane = pos[vanes & 0x03];
    }
    st_.setpoint = (m[DB2] & 0x7F) / 2.0;
    st_.room = (m[DB3] - 61) / 4.0;
    st_.error = m[DB4] ? "E" + std::to_string(m[DB4]) : "";
    bool opdata = (m[DB10] & 0x30) == 0x10;
    if (opdata && (m[DB6] & 0x80) == 0) {
      if (m[DB9] == 0x80) st_.outdoor = (m[DB11] - 94) * 0.25;
      if (m[DB9] == 0x11) {
        uint16_t v = ((m[DB10] << 8) | m[DB11]) & 0x0FFF;
        st_.compressorHz = round(((v >> 8) * 25.6 + 0.1 * (v & 0xFF)) * 10) / 10;
        st_.running = st_.compressorHz > 0 ? 1 : 0;
      }
      if (m[DB9] == 0x0C) st_.defrost = m[DB10] & 0x01;
    }
    st_.known = true;
  }

  void build(uint8_t* f) {
    static const uint8_t base[20] = {0xA9, 0x00, 0x07, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00,
                                     0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F, 0x00, 0x00, 0x00};
    static const uint8_t opdata[][2] = {{0x40, 0x80}, {0x40, 0x11}, {0x40, 0x0C}};  // OUTDOOR, COMP, DEFROST
    const unsigned nOp = sizeof opdata / sizeof opdata[0];
    memcpy(f, base, 20);
    double_ = !double_;
    f[DB14] = double_ << 2;
    if (frame_ > 400 / nOp && double_) frame_ = 1;
    if (frame_++ <= 2) {
      if (double_) {
        opDb6_ = opdata[opNo_][0];
        opDb9_ = opdata[opNo_][1];
        opNo_ = (opNo_ + 1) % nOp;
      }
      f[DB6] = opDb6_;
      f[DB9] = opDb9_;
    } else {
      f[DB6] = 0x80;
      f[DB9] = 0xFF;
    }
    if (double_ && !want_.empty()) {
      if (want_.power >= 0) f[DB0] |= 0x02 | (want_.power ? 1 : 0);
      static const char* const modes[] = {"auto", "dry", "cool", "fan", "heat"};
      int mi = idxOf(modes, want_.mode);
      if (mi >= 0) {
        f[DB0] |= 0x20 | (uint8_t)(mi << 2);
        if (want_.power < 0) f[DB0] |= 0x03;  // choosing a mode switches on
      }
      if (!isnan(want_.setpoint)) f[DB2] = 0x80 | (uint8_t)lround(clampT(want_.setpoint, 18, 30) * 2);
      static const char* const fans[] = {"min", "low", "medium", "high", "max", "auto"};
      static const uint8_t fb[] = {0, 0, 1, 2, 6, 7};
      int fi = idxOf(fans, want_.fan);
      if (fi >= 0) f[DB1] |= 0x08 | fb[fi];
      static const char* const vanes[] = {"highest", "high", "middle", "low", "lowest"};
      static const uint8_t vb[] = {1, 2, 2, 3, 4};
      if (want_.vane == "auto") f[DB0] |= 0xC0;
      else {
        int vi = idxOf(vanes, want_.vane == "off" ? std::string("middle") : want_.vane);
        if (vi >= 0) {
          f[DB0] |= 0x80;
          f[DB1] |= 0x80 | (uint8_t)((vb[vi] - 1) << 4);
        }
      }
      want_ = Cmd();
    }
    uint16_t cs = mhiChecksum(f);
    f[CBH] = cs >> 8;
    f[CBL] = cs & 0xFF;
  }
  bool double_ = false;
  unsigned frame_ = 1, opNo_ = 0;
  uint8_t opDb6_ = 0x80, opDb9_ = 0xFF;
};

// =====================================================================================
// Midea (and rebrands: Comfee, Electrolux/AEG some models, Toshiba-Midea, Carrier-Midea, Pro
// Klima, Inventor, Qlima …) – the "USB" Wi-Fi dongle port is 9600 8N1, 5 V TTL.
// Frame and body layout ported from dudanov/MideaUART (MIT):
//   AA <len> AC <len^AC> 00 00 00 00 <proto> <type> <body … crc8> <cs>
// =====================================================================================
const uint8_t kCrc8_854[256] = {
    0x00, 0x5E, 0xBC, 0xE2, 0x61, 0x3F, 0xDD, 0x83, 0xC2, 0x9C, 0x7E, 0x20, 0xA3, 0xFD, 0x1F, 0x41, 0x9D, 0xC3, 0x21,
    0x7F, 0xFC, 0xA2, 0x40, 0x1E, 0x5F, 0x01, 0xE3, 0xBD, 0x3E, 0x60, 0x82, 0xDC, 0x23, 0x7D, 0x9F, 0xC1, 0x42, 0x1C,
    0xFE, 0xA0, 0xE1, 0xBF, 0x5D, 0x03, 0x80, 0xDE, 0x3C, 0x62, 0xBE, 0xE0, 0x02, 0x5C, 0xDF, 0x81, 0x63, 0x3D, 0x7C,
    0x22, 0xC0, 0x9E, 0x1D, 0x43, 0xA1, 0xFF, 0x46, 0x18, 0xFA, 0xA4, 0x27, 0x79, 0x9B, 0xC5, 0x84, 0xDA, 0x38, 0x66,
    0xE5, 0xBB, 0x59, 0x07, 0xDB, 0x85, 0x67, 0x39, 0xBA, 0xE4, 0x06, 0x58, 0x19, 0x47, 0xA5, 0xFB, 0x78, 0x26, 0xC4,
    0x9A, 0x65, 0x3B, 0xD9, 0x87, 0x04, 0x5A, 0xB8, 0xE6, 0xA7, 0xF9, 0x1B, 0x45, 0xC6, 0x98, 0x7A, 0x24, 0xF8, 0xA6,
    0x44, 0x1A, 0x99, 0xC7, 0x25, 0x7B, 0x3A, 0x64, 0x86, 0xD8, 0x5B, 0x05, 0xE7, 0xB9, 0x8C, 0xD2, 0x30, 0x6E, 0xED,
    0xB3, 0x51, 0x0F, 0x4E, 0x10, 0xF2, 0xAC, 0x2F, 0x71, 0x93, 0xCD, 0x11, 0x4F, 0xAD, 0xF3, 0x70, 0x2E, 0xCC, 0x92,
    0xD3, 0x8D, 0x6F, 0x31, 0xB2, 0xEC, 0x0E, 0x50, 0xAF, 0xF1, 0x13, 0x4D, 0xCE, 0x90, 0x72, 0x2C, 0x6D, 0x33, 0xD1,
    0x8F, 0x0C, 0x52, 0xB0, 0xEE, 0x32, 0x6C, 0x8E, 0xD0, 0x53, 0x0D, 0xEF, 0xB1, 0xF0, 0xAE, 0x4C, 0x12, 0x91, 0xCF,
    0x2D, 0x73, 0xCA, 0x94, 0x76, 0x28, 0xAB, 0xF5, 0x17, 0x49, 0x08, 0x56, 0xB4, 0xEA, 0x69, 0x37, 0xD5, 0x8B, 0x57,
    0x09, 0xEB, 0xB5, 0x36, 0x68, 0x8A, 0xD4, 0x95, 0xCB, 0x29, 0x77, 0xF4, 0xAA, 0x48, 0x16, 0xE9, 0xB7, 0x55, 0x0B,
    0x88, 0xD6, 0x34, 0x6A, 0x2B, 0x75, 0x97, 0xC9, 0x4A, 0x14, 0xF6, 0xA8, 0x74, 0x2A, 0xC8, 0x96, 0x15, 0x4B, 0xA9,
    0xF7, 0xB6, 0xE8, 0x0A, 0x54, 0xD7, 0x89, 0x6B, 0x35};
}  // namespace

uint8_t mideaCrc8(const uint8_t* p, size_t n) {
  uint8_t c = 0;
  for (size_t i = 0; i < n; i++) c = kCrc8_854[c ^ p[i]];
  return c;
}

std::vector<uint8_t> mideaFrame(uint8_t type, std::vector<uint8_t> body, uint8_t protocol) {
  body.push_back(mideaCrc8(body.data(), body.size()));
  std::vector<uint8_t> f = {0xAA, 0x00, 0xAC, 0x00, 0x00, 0x00, 0x00, 0x00, protocol, type};
  f.insert(f.end(), body.begin(), body.end());
  f[1] = (uint8_t)f.size();
  f[3] = f[1] ^ 0xAC;
  uint8_t cs = 0;
  for (size_t i = 1; i < f.size(); i++) cs -= f[i];
  f.push_back(cs);
  return f;
}

namespace {
double mideaTemp(int integer, int decimal) {  // MideaUART StatusData getTemp(), °C only
  integer -= 50;
  if (decimal > 0) return (double)(integer / 2) + decimal * (integer >= 0 ? 0.1 : -0.1);
  return integer * 0.5;
}

class Midea : public Driver {
 public:
  const char* id() const override { return "midea"; }
  UartCfg uart() const override { return {9600, 'N', 1}; }

  void rx(uint8_t b, uint32_t now) override {
    if (buf_.empty() && b != 0xAA) return;
    if (buf_.size() == 1 && b <= 10) {
      buf_.clear();
      return;
    }
    buf_.push_back(b);
    if (buf_.size() < 2 || buf_.size() < (size_t)buf_[1] + 1) return;
    uint8_t cs = 0;
    for (size_t i = 1; i < buf_.size(); i++) cs += buf_[i];
    if (cs == 0) {
      good(now);
      proto_ = buf_[8];
      uint8_t type = buf_[9];
      std::vector<uint8_t> body(buf_.begin() + 10, buf_.end() - 1);
      if (type == 0x63) notifyDue_ = true;  // the unit asks for our network state
      if (!body.empty() && body[0] == 0xC0 && body.size() >= 17) decode(body);
      awaiting_ = false;
    } else {
      bad();
    }
    buf_.clear();
  }

  void tick(uint32_t now, std::vector<uint8_t>& out) override {
    if (awaiting_ && now - lastTx_ < 1000) return;
    awaiting_ = false;
    if (now - lastTx_ < 300 && lastTx_) return;
    if (notifyDue_ || !lastNotify_ || now - lastNotify_ > 120000) {
      std::vector<uint8_t> n = {0x01, 0x01, 0x04, 0, 0, 0, 0, 0xFF, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
      send(mideaFrame(notifyDue_ ? 0x63 : 0x0D, n, proto_), now, out, false);
      notifyDue_ = false;
      lastNotify_ = now ? now : 1;
      return;
    }
    if (!want_.empty() && st_.known) {
      send(mideaFrame(0x02, setBody(), proto_), now, out, true);
      want_ = Cmd();
      lastQuery_ = now;
      return;
    }
    if (!lastQuery_ || now - lastQuery_ >= 5000) {
      std::vector<uint8_t> q = {0x41, 0x81, 0x00, 0xFF, 0x03, 0xFF, 0x00, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x03, msgId_++};
      send(mideaFrame(0x03, q, proto_), now, out, true);
      lastQuery_ = now ? now : 1;
    }
  }

  std::vector<uint8_t> setBody() const {
    std::vector<uint8_t> s = {0x40, 0x00, 0x00, 0x00, 0x7F, 0x7F, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    memcpy(s.data() + 1, status_.data() + 1, 10);  // keep everything we do not change
    auto setv = [&](int idx, int value, int mask, int shift = 0) {
      s[idx] = (uint8_t)((s[idx] & ~(mask << shift)) | ((value & mask) << shift));
    };
    static const char* const modes[] = {"", "auto", "cool", "dry", "heat", "fan"};
    int m = idxOf(modes, want_.mode);
    bool on = want_.power >= 0 ? want_.power == 1 : (s[1] & 1);
    if (m > 0 && want_.power != 0) {
      on = true;
      setv(2, m, 7, 5);
    }
    setv(1, on ? 1 : 0, 1);
    if (!isnan(want_.setpoint)) {
      uint8_t tmp = (uint8_t)(clampT(want_.setpoint, 17, 30) * 4.0) + 1;
      uint8_t integer = tmp / 4;
      setv(18, integer - 12, 31);
      int i2 = integer - 16;
      if (i2 < 1 || i2 > 14) i2 = 1;
      setv(2, ((tmp & 2) << 3) | i2, 31);
    }
    static const char* const fans[] = {"auto", "min", "low", "medium", "high", "max"};
    static const uint8_t fb[] = {102, 20, 40, 60, 80, 100};
    int f = idxOf(fans, want_.fan);
    if (m == 1) f = 0;  // auto mode runs with auto fan (as MideaUART)
    if (f >= 0) s[3] = fb[f];
    if (want_.vane == "auto") s[7] = 0x30 | 0x0C;
    else if (!want_.vane.empty()) s[7] = 0x30;
    setv(1, 1, 1, 1);  // beeper control bit, beeper off (MideaUART setBeeper(false))
    setv(1, 0, 1, 6);
    return s;
  }

 private:
  void send(const std::vector<uint8_t>& f, uint32_t now, std::vector<uint8_t>& out, bool wait) {
    out.insert(out.end(), f.begin(), f.end());
    lastTx_ = now ? now : 1;
    awaiting_ = wait;
  }
  void decode(const std::vector<uint8_t>& d) {
    status_.assign(d.begin(), d.end());
    if (status_.size() < 24) status_.resize(24, 0);
    auto v = [&](size_t i, int mask = 255, int shift = 0) { return (d.size() > i ? d[i] >> shift : 0) & mask; };
    st_.power = v(1, 1);
    static const char* const modes[] = {"", "auto", "cool", "dry", "heat", "fan"};
    int m = v(2, 7, 5);
    if (m >= 1 && m <= 5) st_.mode = modes[m];
    int t = v(2, 15) + 16;
    if (v(13, 31)) t = v(13, 31) + 12;
    st_.setpoint = t + (v(2, 16) ? 0.5 : 0);
    int fan = v(3);
    st_.fan = fan >= 101 ? "auto" : fan <= 20 ? "min" : fan <= 40 ? "low" : fan <= 60 ? "medium" : fan <= 80 ? "high" : "max";
    st_.vane = v(7, 15) ? "auto" : "off";
    st_.room = v(11) == 0xFF || v(11) == 0 ? NAN : mideaTemp(v(11), v(15, 15));
    st_.outdoor = v(12) == 0xFF || v(12) == 0 ? NAN : mideaTemp(v(12), v(15, 15, 4));
    st_.known = true;
  }
  std::vector<uint8_t> buf_, status_ = std::vector<uint8_t>(24, 0);
  uint8_t proto_ = 0, msgId_ = 0;
  bool awaiting_ = false, notifyDue_ = false;
  uint32_t lastTx_ = 0, lastQuery_ = 0, lastNotify_ = 0;
};

// =====================================================================================
// Gree (and Sinclair, some Daitsu / Tosot / Kaisai / Lennox) Wi-Fi module port – 4800 8E1, 5 V.
// Frame layout from piotrva/esphome_gree_ac (GPL-3; layout only, own code):
//   7E 7E <len = cmd+payload+cs> <cmd> <payload> <cs = sum(len..payload)>
//   0x01 → unit: 45-byte settings (sent every 300 ms, a "no change" flag unless we change),
//   0x31 ← unit: report with the same byte positions.
// =====================================================================================
}  // namespace

std::vector<uint8_t> greeFrame(uint8_t cmd, const std::vector<uint8_t>& payload) {
  std::vector<uint8_t> f = {0x7E, 0x7E, (uint8_t)(payload.size() + 2), cmd};
  f.insert(f.end(), payload.begin(), payload.end());
  uint8_t cs = 0;
  for (size_t i = 2; i < f.size(); i++) cs += f[i];
  f.push_back(cs);
  return f;
}

namespace {
class Gree : public Driver {
 public:
  const char* id() const override { return "gree"; }
  UartCfg uart() const override { return {4800, 'E', 1}; }

  void rx(uint8_t b, uint32_t now) override {
    buf_.push_back(b);
    if (buf_.size() == 1 && b != 0x7E) buf_.clear();
    else if (buf_.size() == 2 && b != 0x7E) buf_.clear();
    else if (buf_.size() == 3 && b == 0x7E) buf_.pop_back();  // repeated sync byte
    if (buf_.size() < 4 || buf_.size() < (size_t)buf_[2] + 3) return;
    uint8_t cs = 0;
    for (size_t i = 2; i + 1 < buf_.size(); i++) cs += buf_[i];
    if (cs == buf_.back()) {
      good(now);
      if (buf_[3] == 0x31 && buf_.size() >= 4 + 43 + 1) decode(std::vector<uint8_t>(buf_.begin() + 4, buf_.end() - 1));
      awaiting_ = false;
    } else {
      bad();
    }
    buf_.clear();
  }

  void tick(uint32_t now, std::vector<uint8_t>& out) override {
    if (awaiting_ && now - lastTx_ < 1000) return;
    if (lastTx_ && now - lastTx_ < 300) return;
    if (!want_.empty() && st_.known && phase_ == 0) {
      merge();
      phase_ = 1;
    }
    auto f = greeFrame(0x01, packet());
    out.insert(out.end(), f.begin(), f.end());
    if (phase_) phase_ = phase_ == 1 ? 2 : 0;
    lastTx_ = now ? now : 1;
    awaiting_ = true;
  }

  /// phase 0: "no change" keep-alive; 1: change (0xAF marker); 2: change again without the marker.
  std::vector<uint8_t> packet() const {
    std::vector<uint8_t> p(45, 0);
    p[39] = 0x02;
    p[7] |= 0x02;
    if (phase_ == 0) p[11] |= 0x08;
    if (phase_ == 1) p[3] = 0xAF;
    if (report_.size() >= 43) {  // keep the unit's own extras (display, plasma, sleep, x-fan, save)
      p[0] |= report_[0] & 0x04;
      p[4] |= report_[4] & 0x08;
      p[6] |= report_[6] & (0x02 | 0x04 | 0x08);
      p[7] |= report_[7] & 0x80;
      p[9] |= report_[9] & 0x30;
      p[11] |= report_[11] & 0x40;
    }
    const State& d = desired_;
    static const char* const modes[] = {"auto", "cool", "dry", "fan", "heat"};
    int m = idxOf(modes, d.mode);
    p[4] |= (uint8_t)((m < 0 ? 0 : m) << 4);
    if (d.power) p[4] |= 0x80;
    int t = isnan(d.setpoint) ? 22 : (int)lround(clampT(d.setpoint, 16, 30));
    p[5] |= (uint8_t)(((t - 16) << 4) & 0xF0);
    uint8_t s1 = 0, s2 = 0;
    if (d.fan == "min") s1 = s2 = 1, p[16] |= 0x08;
    else if (d.fan == "low") s1 = s2 = 1;
    else if (d.fan == "medium") s1 = 3, s2 = 2;
    else if (d.fan == "high") s1 = 5, s2 = 3;
    else if (d.fan == "max") s1 = 5, s2 = 3, p[6] |= 0x01;
    p[18] |= s1 & 0x0F;
    p[4] |= s2 & 0x03;
    static const char* const vanes[] = {"off", "auto", "highest", "high", "middle", "low", "lowest"};
    int v = idxOf(vanes, d.vane);
    p[8] |= (uint8_t)((v < 0 ? 0 : v) << 4);
    if (report_.size() >= 43) p[8] |= report_[8] & 0x07;  // horizontal louvre as it is
    return p;
  }

 private:
  void merge() {
    if (want_.power >= 0) desired_.power = want_.power;
    if (!want_.mode.empty()) {
      desired_.mode = want_.mode;
      if (want_.power < 0) desired_.power = true;
    }
    if (!isnan(want_.setpoint)) desired_.setpoint = want_.setpoint;
    if (!want_.fan.empty()) desired_.fan = want_.fan;
    if (!want_.vane.empty()) desired_.vane = want_.vane;
    want_ = Cmd();
  }
  void decode(const std::vector<uint8_t>& r) {
    report_ = r;
    st_.power = r[4] & 0x80;
    static const char* const modes[] = {"auto", "cool", "dry", "fan", "heat"};
    int m = (r[4] & 0x70) >> 4;
    if (m <= 4) st_.mode = modes[m];
    st_.setpoint = ((r[5] & 0xF0) >> 4) + 16;
    uint8_t s1 = r[18] & 0x0F;
    bool quiet = r[16] & 0x08, turbo = r[6] & 0x01;
    st_.fan = turbo ? "max" : quiet ? "min" : s1 == 0 ? "auto" : s1 == 1 ? "low" : s1 <= 3 ? "medium" : "high";
    uint8_t vs = r[8] >> 4;
    static const char* const vanes[] = {"off", "auto", "highest", "high", "middle", "low", "lowest"};
    st_.vane = vs <= 6 ? vanes[vs] : "auto";
    st_.room = (r[42] - 16) / 2.0;  // as in esphome_gree_ac (REPORT_TEMP_ACT_*)
    st_.known = true;
    if (phase_ == 0) desired_ = st_;  // follow the remote control when we are not changing anything
  }
  std::vector<uint8_t> buf_, report_;
  State desired_;
  int phase_ = 0;
  bool awaiting_ = false;
  uint32_t lastTx_ = 0;
};

// =====================================================================================
// Daikin S21 – 2400 8E2, 5 V TTL. Own code after the protocol notes of joshbenner/esphome-daikin-s21
// (GPL-3) and revk/ESP32-Faikin: STX <2-char command> <payload> <cs = sum> ETX; every frame is
// answered with ACK (06) / NAK (15); a query (F1, RH …) gets a reply frame (G1, SH …) we ACK.
// =====================================================================================
}  // namespace

std::vector<uint8_t> s21Frame(const std::string& c) {
  std::vector<uint8_t> f = {0x02};
  uint8_t cs = 0;
  for (char ch : c) {
    f.push_back((uint8_t)ch);
    cs += (uint8_t)ch;
  }
  f.push_back(cs);
  f.push_back(0x03);
  return f;
}

namespace {
double s21Num(const std::vector<uint8_t>& p, bool tenths) {  // "<ones><tens><hundreds>[sign]"
  if (p.size() < 3) return NAN;
  for (int i = 0; i < 3; i++)
    if (p[i] < '0' || p[i] > '9') return NAN;
  int v = (p[0] - '0') + (p[1] - '0') * 10 + (p[2] - '0') * 100;
  if (p.size() > 3 && p[3] == '-') v = -v;
  return tenths ? v / 10.0 : v;
}

class DaikinS21 : public Driver {
 public:
  const char* id() const override { return "daikin_s21"; }
  UartCfg uart() const override { return {2400, 'E', 2}; }

  void rx(uint8_t b, uint32_t now) override {
    if (!inFrame_) {
      if (b == 0x06 && waitAck_) {
        waitAck_ = false;
        if (!query_) busy_ = false;  // a D-command is done with its ACK
        return;
      }
      if (b == 0x15 && waitAck_) {
        waitAck_ = busy_ = false;
        bad();
        return;
      }
      if (b == 0x02) {
        inFrame_ = true;
        buf_.clear();
      }
      return;
    }
    if (b != 0x03) {
      if (buf_.size() < 32) buf_.push_back(b);
      return;
    }
    inFrame_ = false;
    if (buf_.size() < 3) return bad();
    uint8_t cs = 0;
    for (size_t i = 0; i + 1 < buf_.size(); i++) cs += buf_[i];
    if (cs != buf_.back()) return bad();
    good(now);
    ackDue_ = true;
    busy_ = false;
    std::vector<uint8_t> payload(buf_.begin() + 2, buf_.end() - 1);
    decode(buf_[0], buf_[1], payload);
  }

  void tick(uint32_t now, std::vector<uint8_t>& out) override {
    if (ackDue_) {
      out.push_back(0x06);
      ackDue_ = false;
      lastTx_ = now;
      return;
    }
    if (busy_ && now - lastTx_ < 500) return;
    busy_ = false;
    if (lastTx_ && now - lastTx_ < 150) return;
    std::string c;
    if (!want_.empty() && st_.known) {
      c = nextCommand();
      query_ = false;
    } else if (!lastTx_ || now - lastQuery_ >= 1000) {
      static const char* const q[] = {"F1", "F5", "RH", "Ra", "Rd"};
      c = q[next_++ % 5];
      query_ = true;
      lastQuery_ = now;
    }
    if (c.empty()) return;
    auto f = s21Frame(c);
    out.insert(out.end(), f.begin(), f.end());
    lastTx_ = now ? now : 1;
    busy_ = waitAck_ = true;
  }

  /// D1 (power, mode, setpoint, fan) first, then D5 (swing) if that changed too.
  std::string nextCommand() {
    if (want_.power >= 0 || !want_.mode.empty() || !isnan(want_.setpoint) || !want_.fan.empty()) {
      bool on = want_.power >= 0 ? want_.power == 1 : (!want_.mode.empty() ? true : st_.power);
      std::string mode = want_.mode.empty() ? st_.mode : want_.mode;
      static const char* const modes[] = {"auto", "dry", "cool", "heat", "fan"};
      static const char mc[] = {'1', '2', '3', '4', '6'};
      int m = idxOf(modes, mode);
      double t = isnan(want_.setpoint) ? (isnan(st_.setpoint) ? 22 : st_.setpoint) : want_.setpoint;
      int c10 = (int)lround(round(clampT(t, 10, 32) * 2) / 2 * 10);
      std::string fan = want_.fan.empty() ? st_.fan : want_.fan;
      static const char* const fans[] = {"auto", "min", "low", "medium", "high", "max"};
      static const char fc[] = {'A', 'B', '3', '5', '6', '7'};
      int f = idxOf(fans, fan);
      std::string c = "D1";
      c += on ? '1' : '0';
      c += m >= 0 ? mc[m] : '1';
      c += (char)((c10 + 3) / 5 + 28);
      c += f >= 0 ? fc[f] : 'A';
      want_.power = -1;
      want_.mode.clear();
      want_.fan.clear();
      want_.setpoint = NAN;
      return c;
    }
    bool sw = want_.vane == "auto";
    want_.vane.clear();
    std::string c = "D5";
    c += sw ? '1' : '0';
    c += sw ? '?' : '0';
    c += "00";
    return c;
  }

 private:
  void decode(uint8_t c0, uint8_t c1, const std::vector<uint8_t>& p) {
    if (c0 == 'G' && c1 == '1' && p.size() >= 4) {
      st_.power = p[0] == '1';
      switch (p[1]) {
        case '1':
        case '0':
        case '7': st_.mode = "auto"; break;
        case '2': st_.mode = "dry"; break;
        case '3': st_.mode = "cool"; break;
        case '4': st_.mode = "heat"; break;
        case '6': st_.mode = "fan"; break;
        default: break;
      }
      st_.setpoint = (p[2] - 28) * 0.5;
      switch (p[3]) {
        case 'A': st_.fan = "auto"; break;
        case 'B': st_.fan = "min"; break;
        case '3':
        case '4': st_.fan = "low"; break;
        case '5': st_.fan = "medium"; break;
        case '6': st_.fan = "high"; break;
        case '7': st_.fan = "max"; break;
        default: break;
      }
      st_.known = true;
    } else if (c0 == 'G' && c1 == '5' && !p.empty()) {
      st_.vane = (p[0] & 1) ? "auto" : "off";
    } else if (c0 == 'S' && c1 == 'H') {
      st_.room = s21Num(p, true);
    } else if (c0 == 'S' && c1 == 'a') {
      st_.outdoor = s21Num(p, true);
    } else if (c0 == 'S' && c1 == 'd') {
      st_.compressorHz = s21Num(p, false);
      st_.running = isnan(st_.compressorHz) ? -1 : st_.compressorHz > 0;
    }
  }
  std::vector<uint8_t> buf_;
  bool inFrame_ = false, ackDue_ = false, waitAck_ = false, busy_ = false, query_ = true;
  uint32_t lastTx_ = 0, lastQuery_ = 0;
  unsigned next_ = 0;
};

// =====================================================================================
// Toshiba (CN22 Wi-Fi adapter port of RB-N105S-G / RB-N106S-G units) – 9600 8E1, 5 V TTL.
// Own code from the frame and property description in esphome_toshiba_suzumi PROTOCOL.md and the
// public ECHONET Lite "home air conditioner" class (0x0130):
//   02 <FT u16> <CN> <FN> <DL u16> <FD…> <FCC = -(sum of all bytes after STX)>
// =====================================================================================
}  // namespace

std::vector<uint8_t> toshibaFrame(uint16_t ft, uint8_t cn, uint8_t fn, const std::vector<uint8_t>& fd) {
  std::vector<uint8_t> f = {0x02, (uint8_t)(ft >> 8), (uint8_t)ft, cn, fn, (uint8_t)(fd.size() >> 8), (uint8_t)fd.size()};
  f.insert(f.end(), fd.begin(), fd.end());
  uint8_t s = 0;
  for (size_t i = 1; i < f.size(); i++) s += f[i];
  f.push_back((uint8_t)(0x100 - s));
  return f;
}
std::vector<uint8_t> toshibaSet(uint8_t epc, uint8_t value, uint8_t fn) {
  return toshibaFrame(0x0003, 0x10, fn, {0x01, 0x30, 0x01, 0x00, 0x02, epc, value});
}
std::vector<uint8_t> toshibaGet(uint8_t epc, uint8_t fn) { return toshibaFrame(0x0003, 0x10, fn, {0x01, 0x30, 0x01, 0x00, 0x01, epc}); }

namespace {
class Toshiba : public Driver {
 public:
  const char* id() const override { return "toshiba"; }
  UartCfg uart() const override { return {9600, 'E', 1}; }

  void rx(uint8_t b, uint32_t now) override {
    if (buf_.empty() && b != 0x02) return;
    buf_.push_back(b);
    if (buf_.size() < 7) return;
    size_t dl = (buf_[5] << 8) | buf_[6];
    if (dl > 300) {
      buf_.clear();
      return bad();
    }
    if (buf_.size() < dl + 8) return;
    uint8_t s = 0;
    for (size_t i = 1; i < buf_.size(); i++) s += buf_[i];
    if (s == 0) {
      good(now);
      handle();
    } else {
      bad();
    }
    buf_.clear();
  }

  void tick(uint32_t now, std::vector<uint8_t>& out) override {
    if (lastTx_ && now - lastTx_ < 250) return;
    if (!outQ_.empty()) {
      out.insert(out.end(), outQ_.front().begin(), outQ_.front().end());
      outQ_.erase(outQ_.begin());
      lastTx_ = now ? now : 1;
      return;
    }
    if (session_ && now - lastRx_ > 30000) session_ = false;
    if (!session_) {
      if (lastHello_ && now - lastHello_ < 10000) return;
      lastHello_ = now ? now : 1;
      outQ_.push_back(toshibaFrame(0xFFFF, 0x00, 0, {}));
      outQ_.push_back(toshibaFrame(0xFFFF, 0x01, 0, {0x02}));
      outQ_.push_back(toshibaFrame(0x0000, 0x00, 0, {0x02, 0x02}));
      outQ_.push_back(toshibaFrame(0x0001, 0x02, 0, {0x00, 0x00}));
      outQ_.push_back(toshibaFrame(0x0002, 0x00, 0, {}));
      outQ_.push_back(toshibaFrame(0x0002, 0x01, 0, {0x00, 0x00}));
      outQ_.push_back(toshibaFrame(0x0002, 0x02, 0, {0x00, 0x00}));
      session_ = true;  // assumed; dropped again when nothing comes back
      return;
    }
    if (!want_.empty()) {
      queueSets();
      return;
    }
    if (now - lastPoll_ < 600) return;
    static const uint8_t epcs[] = {0x80, 0xB0, 0xB3, 0xA0, 0xA3, 0xBB, 0xBE, 0x88, 0x86};
    auto f = toshibaGet(epcs[next_++ % sizeof epcs], fn_++);
    out.insert(out.end(), f.begin(), f.end());
    lastPoll_ = lastTx_ = now ? now : 1;
  }

 private:
  void queueSets() {
    if (!want_.mode.empty()) {
      static const char* const modes[] = {"auto", "cool", "heat", "dry", "fan"};
      int m = idxOf(modes, want_.mode);
      if (m >= 0) outQ_.push_back(toshibaSet(0xB0, (uint8_t)(0x41 + m), fn_++));
      if (want_.power < 0) want_.power = 1;
    }
    if (want_.power >= 0) outQ_.push_back(toshibaSet(0x80, want_.power ? 0x30 : 0x31, fn_++));
    if (!isnan(want_.setpoint)) outQ_.push_back(toshibaSet(0xB3, (uint8_t)lround(clampT(want_.setpoint, 17, 30)), fn_++));
    static const char* const fans[] = {"auto", "min", "low", "medium", "high", "max"};
    static const uint8_t fb[] = {0x41, 0x31, 0x32, 0x34, 0x35, 0x36};
    int f = idxOf(fans, want_.fan);
    if (f >= 0) outQ_.push_back(toshibaSet(0xA0, fb[f], fn_++));
    static const char* const vanes[] = {"auto", "off", "highest", "high", "middle", "low", "lowest"};
    static const uint8_t vb[] = {0x41, 0x31, 0x50, 0x51, 0x52, 0x53, 0x54};
    int v = idxOf(vanes, want_.vane);
    if (v >= 0) outQ_.push_back(toshibaSet(0xA3, vb[v], fn_++));
    want_ = Cmd();
    next_ = 0;  // read everything back
  }
  void handle() {
    uint16_t ft = (buf_[1] << 8) | buf_[2];
    uint8_t cn = buf_[3], fn = buf_[4];
    const uint8_t* fd = buf_.data() + 7;
    size_t dl = (buf_[5] << 8) | buf_[6];
    if (ft == 0x0001 && cn == 0x01) outQ_.insert(outQ_.begin(), toshibaFrame(0x0001, 0x81, fn, {0x00, 0x00}));  // ask-back
    if (ft != 0x0003) return;
    session_ = true;
    size_t at;
    if (cn == 0x90 && dl >= 8) at = 7;  // 01 30 01 STATUS(2) LEN(2) EPC …
    else if (cn == 0x11 && dl >= 6) {
      at = 5;  // 01 30 01 LEN(2) EPC …
      outQ_.insert(outQ_.begin(), toshibaFrame(0x0003, 0x91, fn, {0x00, 0x00, 0x01, 0x30, 0x01}));
    } else
      return;
    size_t len = (fd[at - 2] << 8) | fd[at - 1];
    if (len < 1 || at + len > dl) return;
    prop(fd[at], fd + at + 1, len - 1);
  }
  void prop(uint8_t epc, const uint8_t* d, size_t n) {
    if (n < 1) return;
    switch (epc) {
      case 0x80: st_.power = d[0] == 0x30; st_.known = true; break;
      case 0xB0: {
        static const char* const modes[] = {"auto", "cool", "heat", "dry", "fan"};
        if (d[0] >= 0x41 && d[0] <= 0x45) st_.mode = modes[d[0] - 0x41];
        break;
      }
      case 0xB3: st_.setpoint = d[0]; break;
      case 0xA0:
        st_.fan = d[0] == 0x41 ? "auto" : d[0] == 0x31 ? "min" : d[0] <= 0x33 ? "low" : d[0] == 0x34 ? "medium" : d[0] == 0x35 ? "high" : "max";
        break;
      case 0xA3:
        if (d[0] == 0x31) st_.vane = "off";
        else if (d[0] >= 0x41 && d[0] <= 0x43) st_.vane = "auto";
        else if (d[0] >= 0x50 && d[0] <= 0x54) {
          static const char* const pos[] = {"highest", "high", "middle", "low", "lowest"};
          st_.vane = pos[d[0] - 0x50];
        }
        break;
      case 0xBB: st_.room = d[0] == 0x7F ? NAN : (int8_t)d[0]; break;
      case 0xBE: st_.outdoor = d[0] == 0x7F ? NAN : (int8_t)d[0]; break;
      case 0x88: faultFlag_ = d[0] == 0x41; if (!faultFlag_) st_.error = ""; break;
      case 0x86: st_.error = (n >= 1 && d[n - 1]) ? hex2(d[n - 1]) : ""; break;
      default: break;
    }
  }
  std::vector<uint8_t> buf_;
  std::vector<std::vector<uint8_t>> outQ_;
  bool session_ = false, faultFlag_ = false;
  uint8_t fn_ = 1;
  unsigned next_ = 0;
  uint32_t lastTx_ = 0, lastPoll_ = 0, lastHello_ = 0;
};
}  // namespace

// ------------------------------------------------------------------ registry
const BrandInfo kBrands[] = {
    {"mitsubishi_cn105", "Mitsubishi Electric (CN105)", "CN105, JST PAP-05V-S", false, "high", 2, true},
    {"panasonic_cnt", "Panasonic (CN-CNT)", "CN-CNT, JST PAP-05V-S", true, "medium", 2, false},
    {"mhi_spi", "Mitsubishi Heavy (CNS)", "CNS, JST XHP-5", false, "medium", 2, false},
    {"midea", "Midea ja rinnakkaismerkit (USB-portti)", "USB-A (5 V UART)", true, "medium", 2, false},
    {"daikin_s21", "Daikin (S21)", "S21, JST EHR-5", false, "medium", 1, false},
    {"toshiba", "Toshiba (CN22)", "CN22, JST PAP-05V-S", true, "low", 2, false},
    {"gree", "Gree / Sinclair (Wi-Fi-moduulin liitin)", "4-napainen moduuliliitin", true, "low", 2, false},
};
const size_t kBrandCount = sizeof(kBrands) / sizeof(kBrands[0]);

const BrandInfo* brandInfo(const std::string& id) {
  for (size_t i = 0; i < kBrandCount; i++)
    if (id == kBrands[i].id) return &kBrands[i];
  return nullptr;
}
bool validBrand(const std::string& id) { return brandInfo(id) != nullptr; }

std::unique_ptr<Driver> make(const std::string& id) {
  if (id == "mitsubishi_cn105") return std::unique_ptr<Driver>(new Cn105());
  if (id == "panasonic_cnt") return std::unique_ptr<Driver>(new Panasonic());
  if (id == "mhi_spi") return std::unique_ptr<Driver>(new Mhi());
  if (id == "midea") return std::unique_ptr<Driver>(new Midea());
  if (id == "gree") return std::unique_ptr<Driver>(new Gree());
  if (id == "daikin_s21") return std::unique_ptr<Driver>(new DaikinS21());
  if (id == "toshiba") return std::unique_ptr<Driver>(new Toshiba());
  return nullptr;
}

}  // namespace hpw
