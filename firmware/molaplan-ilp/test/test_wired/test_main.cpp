// Host tests of the wired (variant B) heat pump drivers with recorded / sample frames:
//   pio test -e native -f test_wired
// "recorded" = a capture published by the reference project (source in the comment),
// "sample" = built from the documented frame layout (no capture available to us).
#include <ArduinoJson.h>
#include <unity.h>

#include "hp_wired.h"
#include "ilp_core.h"

using namespace hpw;

#define EQS(a, b) TEST_ASSERT_EQUAL_STRING((b), (a).c_str())

static std::vector<uint8_t> hex(const char* s) {
  std::vector<uint8_t> v;
  unsigned x;
  int n;
  while (sscanf(s, " %x%n", &x, &n) == 1) {
    v.push_back((uint8_t)x);
    s += n;
  }
  return v;
}
static void feed(Driver& d, const std::vector<uint8_t>& f, uint32_t now) {
  for (uint8_t b : f) d.rx(b, now);
}
static std::vector<uint8_t> tickOut(Driver& d, uint32_t now) {
  std::vector<uint8_t> out;
  d.tick(now, out);
  return out;
}
static uint8_t sum(const std::vector<uint8_t>& v, size_t from = 0, size_t to = 0) {
  uint8_t s = 0;
  for (size_t i = from; i < (to ? to : v.size()); i++) s += v[i];
  return s;
}

// ---------------------------------------------------------------- registry
void test_registry() {
  TEST_ASSERT_EQUAL(7, (int)kBrandCount);
  for (size_t i = 0; i < kBrandCount; i++) {
    auto d = make(kBrands[i].id);
    TEST_ASSERT_NOT_NULL(d.get());
    EQS(std::string(d->id()), kBrands[i].id);
  }
  TEST_ASSERT_NULL(make("nope").get());
  TEST_ASSERT_TRUE(brandInfo("midea")->unitGives5V);
  TEST_ASSERT_FALSE(brandInfo("mitsubishi_cn105")->unitGives5V);
}

// ---------------------------------------------------------------- Mitsubishi Electric CN105
void test_cn105() {
  auto d = make("mitsubishi_cn105");
  TEST_ASSERT_EQUAL('E', d->uart().parity);
  TEST_ASSERT_EQUAL(2400, (int)d->uart().baud);
  auto out = tickOut(*d, 1);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(cn105Connect().data(), out.data(), 8);  // handshake first
  std::vector<uint8_t> ok = hex("FC 7A 01 30 00 00");  // connect OK (sample)
  ok[5] = cn105Checksum(ok.data(), 5);
  feed(*d, ok, 100);
  TEST_ASSERT_TRUE(d->linkUp(200));
  out = tickOut(*d, 1200);
  TEST_ASSERT_EQUAL(22, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(0x42, out[1]);
  TEST_ASSERT_EQUAL_HEX8(0x02, out[5]);  // settings request
  TEST_ASSERT_EQUAL_HEX8(cn105Checksum(out.data(), 21), out[21]);
  // recorded (MitsubishiCN105ESPHome tests): off, heat, setpoint in encoding B 0xA7 = 19.5 °C
  feed(*d, hex("FC 62 01 30 10 02 00 00 00 01 1C 00 00 00 00 03 A7 00 00 00 00 94"), 1300);
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.known);
  TEST_ASSERT_FALSE(s.power);
  EQS(s.mode, "heat");
  TEST_ASSERT_EQUAL_FLOAT(19.5, s.setpoint);
  EQS(s.fan, "auto");
  // recorded: status, compressor 26 Hz, operating
  feed(*d, hex("FC 62 01 30 10 06 00 00 1A 01 00 00 00 00 00 00 00 00 00 00 00 3C"), 1400);
  TEST_ASSERT_EQUAL_FLOAT(26, s.compressorHz);
  TEST_ASSERT_EQUAL(1, s.running);
  // sample: room 21.5 (enc. B 0xAB), outdoor -3 (0x7A)
  std::vector<uint8_t> room = hex("FC 62 01 30 10 03 00 00 0B 00 7A AB 00 00 00 00 00 00 00 00 00 00");
  room[21] = cn105Checksum(room.data(), 21);
  feed(*d, room, 1500);
  TEST_ASSERT_EQUAL_FLOAT(21.5, s.room);
  TEST_ASSERT_EQUAL_FLOAT(-3, s.outdoor);
  // sample: error 0x04 → code E6-ish 0x8E? bit 7 is only "supported"
  std::vector<uint8_t> err = hex("FC 62 01 30 10 04 00 00 00 80 00 00 00 00 00 00 00 00 00 00 00 00");
  err[21] = cn105Checksum(err.data(), 21);
  feed(*d, err, 1600);
  EQS(s.error, "");
  err[9] = 0x86, err[10] = 0x01, err[21] = cn105Checksum(err.data(), 21);
  feed(*d, err, 1700);
  EQS(s.error, "0601");
  // a broken checksum is dropped
  uint32_t badBefore = d->framesBad();
  feed(*d, hex("FC 62 01 30 10 06 00 00 30 01 00 00 00 00 00 00 00 00 00 00 00 00"), 1800);
  TEST_ASSERT_EQUAL(badBefore + 1, d->framesBad());
  TEST_ASSERT_EQUAL_FLOAT(26, s.compressorHz);
  // set: power on, cool, 22 °C (unit uses encoding B), fan high, swing
  Cmd c;
  c.power = 1, c.mode = "cool", c.setpoint = 22, c.fan = "high", c.vane = "auto";
  d->set(c);
  out = tickOut(*d, 5000);
  TEST_ASSERT_EQUAL(22, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(0x41, out[1]);
  TEST_ASSERT_EQUAL_HEX8(0x1F, out[6]);   // power|mode|temp|fan|vane
  TEST_ASSERT_EQUAL_HEX8(0x01, out[8]);
  TEST_ASSERT_EQUAL_HEX8(0x03, out[9]);   // COOL
  TEST_ASSERT_EQUAL_HEX8(0xAC, out[19]);  // 22*2+128
  TEST_ASSERT_EQUAL_HEX8(0x05, out[11]);  // fan "3"
  TEST_ASSERT_EQUAL_HEX8(0x07, out[12]);  // SWING
  TEST_ASSERT_EQUAL_HEX8(cn105Checksum(out.data(), 21), out[21]);
  TEST_ASSERT_FALSE(d->pending());
  // horizontal louver (wide vane): packet[18] code + flag bit 0 of packet[7]
  Cmd h;
  h.hvane = "left";
  d->set(h);
  out = tickOut(*d, 9000);
  TEST_ASSERT_EQUAL(22, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(0x02, out[18]);
  TEST_ASSERT_EQUAL_HEX8(0x01, out[7] & 0x01);
  TEST_ASSERT_EQUAL_HEX8(cn105Checksum(out.data(), 21), out[21]);
  // and the unit reports it back (info 0x02: widevane in data[10])
  std::vector<uint8_t> info(22, 0);
  const uint8_t hd[] = {0xFC, 0x62, 0x01, 0x30, 0x10, 0x02};
  memcpy(info.data(), hd, 6);
  info[10] = 0x04;  // heat? (mode byte irrelevant here)
  info[15] = 0x04;  // widevane ">"
  info[21] = cn105Checksum(info.data(), 21);
  feed(*d, info, 9500);
  EQS(d->state().hvane, "right");
}

// ---------------------------------------------------------------- Panasonic CN-CNT
static std::vector<uint8_t> panaPoll(uint8_t mode, uint8_t temp2, uint8_t fan, uint8_t swing, int8_t room, int8_t out) {
  std::vector<uint8_t> p(32, 0x00);
  p[0] = mode, p[1] = temp2, p[3] = fan, p[4] = swing;
  for (size_t i = 10; i < p.size(); i++) p[i] = 0x80;
  // rx_buffer indexes 18/19 = payload 16/17
  p[16] = (uint8_t)room, p[17] = (uint8_t)out, p[12] = 0x00;
  return panaFrame(0x70, p);
}
void test_panasonic() {
  auto d = make("panasonic_cnt");
  TEST_ASSERT_EQUAL(9600, (int)d->uart().baud);
  auto out = tickOut(*d, 1);
  TEST_ASSERT_EQUAL(13, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(0x70, out[0]);
  TEST_ASSERT_EQUAL_HEX8(0x0A, out[1]);
  TEST_ASSERT_EQUAL_HEX8(0x00, sum(out));  // all bytes sum to 0
  feed(*d, panaPoll(0x44, 43, 0x50, 0xF6, 21, -5), 100);  // sample: heat on 21.5 °C, fan 3, vertical auto
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.known);
  TEST_ASSERT_TRUE(s.power);
  EQS(s.mode, "heat");
  TEST_ASSERT_EQUAL_FLOAT(21.5, s.setpoint);
  EQS(s.fan, "medium");
  EQS(s.vane, "auto");
  TEST_ASSERT_EQUAL_FLOAT(21, s.room);
  TEST_ASSERT_EQUAL_FLOAT(-5, s.outdoor);
  Cmd c;
  c.power = 0;
  d->set(c);
  out = tickOut(*d, 1000);
  TEST_ASSERT_EQUAL_HEX8(0xF0, out[0]);
  TEST_ASSERT_EQUAL_HEX8(0x40, out[2]);  // heat kept, power nibble cleared
  TEST_ASSERT_EQUAL(43, out[3]);
  TEST_ASSERT_EQUAL_HEX8(0x00, sum(out));
  c = Cmd();
  c.mode = "cool", c.setpoint = 24, c.fan = "max";
  d->set(c);
  out = tickOut(*d, 2000);
  TEST_ASSERT_EQUAL_HEX8(0x34, out[2]);  // cool + on
  TEST_ASSERT_EQUAL(48, out[3]);
  TEST_ASSERT_EQUAL_HEX8(0x70, out[5]);
}

// ---------------------------------------------------------------- Mitsubishi Heavy SPI
static std::vector<uint8_t> mhiMosi(uint8_t db0, uint8_t db1, uint8_t db2, uint8_t db3, uint8_t db4) {
  std::vector<uint8_t> f(20, 0);
  f[0] = 0x6C, f[1] = 0x80, f[2] = 0x04, f[3] = db0, f[4] = db1, f[5] = db2, f[6] = db3, f[7] = db4;
  uint16_t cs = mhiChecksum(f.data());
  f[18] = cs >> 8, f[19] = cs & 0xFF;
  return f;
}
void test_mhi() {
  auto d = make("mhi_spi");
  TEST_ASSERT_TRUE(d->bus() == Bus::mhi_spi);
  TEST_ASSERT_EQUAL(20, (int)d->spiFrameLen());
  uint8_t miso[20];
  // sample: on, heat (0x10), fan "3" (2), setpoint 22 (0x2C|0x80?), Troom 21 °C → 61 + 84 = 145
  auto f = mhiMosi(0x11, 0x02, 0x2C, 145, 0);
  TEST_ASSERT_TRUE(d->spiFrame(f.data(), 20, miso, 10));
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.power);
  EQS(s.mode, "heat");
  EQS(s.fan, "high");
  TEST_ASSERT_EQUAL_FLOAT(22, s.setpoint);
  TEST_ASSERT_EQUAL_FLOAT(21, s.room);
  EQS(s.error, "");
  TEST_ASSERT_EQUAL_HEX8(0xA9, miso[0]);
  TEST_ASSERT_EQUAL_HEX16(mhiChecksum(miso), (miso[18] << 8) | miso[19]);
  // error code 5 reported by the unit
  f = mhiMosi(0x11, 0x02, 0x2C, 145, 5);
  d->spiFrame(f.data(), 20, miso, 20);
  EQS(s.error, "E5");
  // broken frame
  f[19] ^= 1;
  TEST_ASSERT_FALSE(d->spiFrame(f.data(), 20, miso, 30));
  // a change goes out on the next "double frame" (DB14 bit 2 set)
  Cmd c;
  c.mode = "cool", c.setpoint = 23, c.fan = "auto";
  d->set(c);
  bool sent = false;
  for (int i = 0; i < 4 && !sent; i++) {
    f = mhiMosi(0x11, 0x02, 0x2C, 145, 0);
    d->spiFrame(f.data(), 20, miso, 40 + i);
    if (miso[17] & 0x04) {
      TEST_ASSERT_EQUAL_HEX8(0x20 | 0x08 | 0x03, miso[3]);  // mode cool + switch on
      TEST_ASSERT_EQUAL_HEX8(0x80 | 46, miso[5]);
      TEST_ASSERT_EQUAL_HEX8(0x08 | 7, miso[4]);
      sent = true;
    }
  }
  TEST_ASSERT_TRUE(sent);
  TEST_ASSERT_FALSE(d->pending());
  // operating data: OUTDOOR (DB9 0x80, DB6 bit7 clear, DB10 type 0x10): (DB11-94)/4
  f = mhiMosi(0x11, 0x02, 0x2C, 145, 0);
  f[12] = 0x80, f[9] = 0x00, f[13] = 0x10, f[14] = 94 + 12;
  uint16_t cs = mhiChecksum(f.data());
  f[18] = cs >> 8, f[19] = cs & 0xFF;
  d->spiFrame(f.data(), 20, miso, 100);
  TEST_ASSERT_EQUAL_FLOAT(3, s.outdoor);
}

// ---------------------------------------------------------------- Midea
void test_midea() {
  auto d = make("midea");
  TEST_ASSERT_EQUAL('N', d->uart().parity);
  auto out = tickOut(*d, 1);  // network notify first
  TEST_ASSERT_EQUAL_HEX8(0xAA, out[0]);
  TEST_ASSERT_EQUAL_HEX8(0x0D, out[9]);
  TEST_ASSERT_EQUAL(out[1] + 1, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(out[1] ^ 0xAC, out[3]);
  TEST_ASSERT_EQUAL_HEX8(0x00, sum(out, 1));  // checksum
  out = tickOut(*d, 500);
  TEST_ASSERT_EQUAL_HEX8(0x03, out[9]);  // status query
  TEST_ASSERT_EQUAL_HEX8(0x41, out[10]);
  std::vector<uint8_t> body(out.begin() + 10, out.end() - 1);
  TEST_ASSERT_EQUAL_HEX8(0x00, mideaCrc8(body.data(), body.size()));  // CRC8 over body incl. its CRC
  // sample status (C0): on, heat (4<<5), 22 °C (6+16), fan 60, swing vertical, indoor 21.5 (93+50→… ), outdoor 2
  std::vector<uint8_t> st(24, 0);
  st[0] = 0xC0, st[1] = 0x01, st[2] = (4 << 5) | 6, st[3] = 60, st[7] = 0x3C;
  st[11] = 50 + 43, st[12] = 50 + 4, st[15] = 0x05;  // indoor 21 + .5, outdoor 2 + .0
  feed(*d, mideaFrame(0x03, st), 600);
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.known);
  TEST_ASSERT_TRUE(s.power);
  EQS(s.mode, "heat");
  TEST_ASSERT_EQUAL_FLOAT(22, s.setpoint);
  EQS(s.fan, "medium");
  EQS(s.vane, "auto");
  TEST_ASSERT_EQUAL_FLOAT(21.5, s.room);
  TEST_ASSERT_EQUAL_FLOAT(2, s.outdoor);
  Cmd c;
  c.setpoint = 23.5, c.mode = "cool";
  d->set(c);
  out = tickOut(*d, 1000);
  TEST_ASSERT_EQUAL_HEX8(0x02, out[9]);  // control
  TEST_ASSERT_EQUAL_HEX8(0x40, out[10]);
  uint8_t b2 = out[12];
  TEST_ASSERT_EQUAL(2, b2 >> 5);          // cool
  TEST_ASSERT_EQUAL(7, b2 & 15);          // 23 - 16
  TEST_ASSERT_TRUE(b2 & 16);              // + 0.5
  TEST_ASSERT_EQUAL(11, out[10 + 18] & 31);  // 23 - 12
  TEST_ASSERT_EQUAL_HEX8(0x00, sum(out, 1));
}

// ---------------------------------------------------------------- Gree
void test_gree() {
  auto d = make("gree");
  TEST_ASSERT_EQUAL(4800, (int)d->uart().baud);
  auto out = tickOut(*d, 1);
  TEST_ASSERT_EQUAL(2 + 1 + 1 + 45 + 1, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(0x7E, out[0]);
  TEST_ASSERT_EQUAL(47, out[2]);
  TEST_ASSERT_EQUAL_HEX8(0x01, out[3]);
  TEST_ASSERT_TRUE(out[4 + 11] & 0x08);   // "no change" keep-alive
  TEST_ASSERT_EQUAL_HEX8(0x02, out[4 + 39]);
  TEST_ASSERT_EQUAL_HEX8(sum(out, 2, out.size() - 1), out.back());
  // sample report 0x31: on, heat (4), set 24 (8<<4), fan medium (3/2), vertical swing full, room (60-16)/2 = 22
  std::vector<uint8_t> r(46, 0);
  r[4] = 0x80 | (4 << 4) | 2, r[5] = 8 << 4, r[18] = 3, r[8] = 1 << 4, r[42] = 60;
  feed(*d, greeFrame(0x31, r), 100);
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.known);
  TEST_ASSERT_TRUE(s.power);
  EQS(s.mode, "heat");
  TEST_ASSERT_EQUAL_FLOAT(24, s.setpoint);
  EQS(s.fan, "medium");
  EQS(s.vane, "auto");
  TEST_ASSERT_EQUAL_FLOAT(22, s.room);
  Cmd c;
  c.setpoint = 20;
  d->set(c);
  out = tickOut(*d, 1000);
  TEST_ASSERT_EQUAL_HEX8(0xAF, out[4 + 3]);   // change marker
  TEST_ASSERT_FALSE(out[4 + 11] & 0x08);
  TEST_ASSERT_EQUAL(4, out[4 + 5] >> 4);      // 20 - 16
  TEST_ASSERT_TRUE(out[4 + 4] & 0x80);        // still on
  TEST_ASSERT_EQUAL(4, (out[4 + 4] >> 4) & 7);  // still heat
  feed(*d, greeFrame(0x31, r), 1100);          // the unit answers every frame
  out = tickOut(*d, 1400);
  TEST_ASSERT_EQUAL_HEX8(0x00, out[4 + 3]);   // second frame without the marker
  feed(*d, greeFrame(0x31, r), 1500);
  out = tickOut(*d, 1800);
  TEST_ASSERT_TRUE(out[4 + 11] & 0x08);       // back to keep-alive
}

// ---------------------------------------------------------------- Daikin S21
void test_daikin() {
  auto d = make("daikin_s21");
  TEST_ASSERT_EQUAL(2, d->uart().stopBits);
  auto out = tickOut(*d, 1);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(s21Frame("F1").data(), out.data(), 5);
  TEST_ASSERT_EQUAL_HEX8('F' + '1', out[3]);
  d->rx(0x06, 50);                              // ACK
  feed(*d, s21Frame("G114FA"), 80);             // sample: on, heat, 'F' = (70-28)/2 = 21 °C, fan auto
  out = tickOut(*d, 90);
  TEST_ASSERT_EQUAL(1, (int)out.size());
  TEST_ASSERT_EQUAL_HEX8(0x06, out[0]);         // we ACK the reply
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.power);
  EQS(s.mode, "heat");
  TEST_ASSERT_EQUAL_FLOAT(21, s.setpoint);
  EQS(s.fan, "auto");
  out = tickOut(*d, 1200);                      // F5
  d->rx(0x06, 1210);
  feed(*d, s21Frame("G51?00"), 1250);
  EQS(s.vane, "auto");
  tickOut(*d, 1260);
  out = tickOut(*d, 2300);                      // RH
  d->rx(0x06, 2310);
  feed(*d, s21Frame("SH532+"), 2350);           // 23.5 °C (digits reversed, tenths)
  TEST_ASSERT_EQUAL_FLOAT(23.5, s.room);
  tickOut(*d, 2360);
  Cmd c;
  c.setpoint = 22.5, c.fan = "high";
  d->set(c);
  out = tickOut(*d, 2600);
  std::vector<uint8_t> want = s21Frame(std::string("D114") + (char)((225 + 3) / 5 + 28) + "6");
  TEST_ASSERT_EQUAL(want.size(), out.size());
  TEST_ASSERT_EQUAL_HEX8_ARRAY(want.data(), out.data(), want.size());
  d->rx(0x06, 2650);
  TEST_ASSERT_FALSE(d->pending());
}

// ---------------------------------------------------------------- Toshiba
void test_toshiba() {
  // recorded frames from esphome_toshiba_suzumi PROTOCOL.md (handshake table, issue #55, PR #70)
  auto f = toshibaFrame(0xFFFF, 0x00, 0, {});
  TEST_ASSERT_EQUAL_HEX8_ARRAY(hex("02 FF FF 00 00 00 00 02").data(), f.data(), 8);
  f = toshibaFrame(0xFFFF, 0x01, 0, {0x02});
  TEST_ASSERT_EQUAL_HEX8_ARRAY(hex("02 FF FF 01 00 00 01 02 FE").data(), f.data(), 9);
  f = toshibaFrame(0x0000, 0x00, 0, {0x02, 0x02});
  TEST_ASSERT_EQUAL_HEX8_ARRAY(hex("02 00 00 00 00 00 02 02 02 FA").data(), f.data(), 10);
  f = toshibaFrame(0x0001, 0x81, 1, {0x00, 0x00});
  TEST_ASSERT_EQUAL_HEX8_ARRAY(hex("02 00 01 81 01 00 02 00 00 7B").data(), f.data(), 10);
  auto d = make("toshiba");
  std::vector<uint8_t> out;
  for (int i = 0; i < 8; i++) {
    auto o = tickOut(*d, 1 + i * 300);
    out.insert(out.end(), o.begin(), o.end());
  }
  TEST_ASSERT_EQUAL_HEX8(0x02, out[0]);
  // recorded reply (issue #55): EPC 0xDB two data bytes – an unknown property is ignored, link is up
  feed(*d, hex("02 00 03 90 00 00 0A 01 30 01 00 00 00 03 DB 00 00 53"), 3000);
  TEST_ASSERT_TRUE(d->linkUp(3100));
  // sample replies: power on, heat, 21 °C, room 20, outdoor -7, fault code 0x17
  auto reply = [&](uint8_t epc, std::vector<uint8_t> data) {
    std::vector<uint8_t> fd = {0x01, 0x30, 0x01, 0x00, 0x00, 0x00, (uint8_t)(data.size() + 1), epc};
    fd.insert(fd.end(), data.begin(), data.end());
    feed(*d, toshibaFrame(0x0003, 0x90, 5, fd), 3200);
  };
  reply(0x80, {0x30});
  reply(0xB0, {0x43});
  reply(0xB3, {21});
  reply(0xA0, {0x35});
  reply(0xBB, {20});
  reply(0xBE, {(uint8_t)-7});
  reply(0x86, {0x05, 0, 0, 0x17, 0, 0, 0, 0x03, 0x17});
  const State& s = d->state();
  TEST_ASSERT_TRUE(s.power);
  EQS(s.mode, "heat");
  TEST_ASSERT_EQUAL_FLOAT(21, s.setpoint);
  EQS(s.fan, "high");
  TEST_ASSERT_EQUAL_FLOAT(20, s.room);
  TEST_ASSERT_EQUAL_FLOAT(-7, s.outdoor);
  EQS(s.error, "17");
  // a notify (IR remote changed the mode) is acknowledged with 0x91 and the same FN
  feed(*d, toshibaFrame(0x0003, 0x11, 0x2A, {0x01, 0x30, 0x01, 0x00, 0x02, 0xB0, 0x42}), 3300);
  EQS(s.mode, "cool");
  out = tickOut(*d, 4000);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(toshibaFrame(0x0003, 0x91, 0x2A, {0x00, 0x00, 0x01, 0x30, 0x01}).data(), out.data(), out.size());
  // a set: mode first, it switches on
  Cmd c;
  c.mode = "dry";
  d->set(c);
  tickOut(*d, 4300);
  out = tickOut(*d, 4600);
  auto setMode = toshibaSet(0xB0, 0x44, 0);
  TEST_ASSERT_EQUAL(setMode.size(), out.size());
  TEST_ASSERT_EQUAL_HEX8(0x10, out[3]);
  TEST_ASSERT_EQUAL_HEX8(0xB0, out[12]);
  TEST_ASSERT_EQUAL_HEX8(0x44, out[13]);
  out = tickOut(*d, 4900);
  TEST_ASSERT_EQUAL_HEX8(0x80, out[12]);
  TEST_ASSERT_EQUAL_HEX8(0x30, out[13]);
}

// ---------------------------------------------------------------- core integration
void test_core_wired() {
  using namespace ilp;
  Thermo t;
  std::string err;
  JsonDocument d;
  deserializeJson(d, R"({"cmd":"config","variant":"wired","brand":"midea"})");
  TEST_ASSERT_TRUE(applyConfig(d.as<JsonObjectConst>(), t, err));
  TEST_ASSERT_TRUE(t.wired());
  EQS(t.brand, "midea");
  deserializeJson(d, R"({"cmd":"config","brand":"MITSUBISHI_HEAVY_152"})");  // an IR name is not a driver
  TEST_ASSERT_FALSE(applyConfig(d.as<JsonObjectConst>(), t, err));
  deserializeJson(d, R"({"cmd":"config","variant":"usb"})");
  TEST_ASSERT_FALSE(applyConfig(d.as<JsonObjectConst>(), t, err));
  EQS(t.brand, "midea");
  // set → wired command with only the named fields
  bool changed = false;
  deserializeJson(d, R"({"cmd":"set","temp":23,"swing":true})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  hpw::Cmd c = wiredCmd(d.as<JsonObjectConst>(), t);
  TEST_ASSERT_EQUAL_FLOAT(23, c.setpoint);
  EQS(c.vane, "auto");
  TEST_ASSERT_EQUAL(-1, c.power);
  TEST_ASSERT_TRUE(c.mode.empty());
  deserializeJson(d, R"({"cmd":"set","mode":"off"})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  c = wiredCmd(d.as<JsonObjectConst>(), t);
  TEST_ASSERT_EQUAL(0, c.power);
  // faults: no answer from the unit after the grace time; a unit error code
  Inputs in;
  in.wifiConfigured = in.wifiUp = in.cloudUp = true;
  in.irConfigured = true;
  in.wired = true;
  in.hpLinkExpected = true;
  in.hpLink = false;
  in.room = NAN;  // no own sensor on variant B
  auto f = evalFaults(in);
  TEST_ASSERT_EQUAL(1, (int)f.size());
  EQS(f[0], "hp_link");
  in.hpLink = true;
  in.room = 21;
  in.hpError = "E5";
  f = evalFaults(in);
  TEST_ASSERT_EQUAL(1, (int)f.size());
  EQS(f[0], "hp_error");
  // status JSON carries the unit's extras
  hpw::State u;
  u.known = true, u.power = true, u.mode = "heat", u.setpoint = 21, u.fan = "low", u.vane = "off";
  u.outdoor = -4.25, u.compressorHz = 38, u.running = 1, u.error = "E5";
  adoptUnit(u, t);
  Snapshot s;
  s.room = 21;
  JsonDocument o;
  statusJson(o.to<JsonObject>(), t, s, "1.1.0", -60, 1700000000000LL, &u, true);
  EQS(o["variant"].as<std::string>(), "wired");
  TEST_ASSERT_TRUE(o["power"].as<bool>());
  TEST_ASSERT_EQUAL_FLOAT(21, o["setpoint"].as<float>());
  TEST_ASSERT_TRUE(o["hp"]["link"].as<bool>());
  TEST_ASSERT_EQUAL_FLOAT(-4.3, o["hp"]["outdoor"].as<float>());
  TEST_ASSERT_EQUAL_FLOAT(38, o["hp"]["compHz"].as<float>());
  EQS(o["hp"]["error"].as<std::string>(), "E5");
  // factory line with the variant and brand
  Identity id;
  err.clear();
  TEST_ASSERT_TRUE(parseProvision(
      R"(MPPROV {"id":"0123456789abcdef","secret":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","setup":"12345678","variant":"wired","brand":"mhi_spi"})",
      id, err));
  EQS(err, "");
  EQS(id.variant, "wired");
  EQS(id.brand, "mhi_spi");
  Identity back = identityFromJson(identityJson(id));
  EQS(back.brand, "mhi_spi");
  TEST_ASSERT_FALSE(parseProvision(
      R"(MPPROV {"id":"0123456789abcdef","secret":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","setup":"12345678","variant":"wired","brand":"x"})",
      id, err));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_registry);
  RUN_TEST(test_cn105);
  RUN_TEST(test_panasonic);
  RUN_TEST(test_mhi);
  RUN_TEST(test_midea);
  RUN_TEST(test_gree);
  RUN_TEST(test_daikin);
  RUN_TEST(test_toshiba);
  RUN_TEST(test_core_wired);
  return UNITY_END();
}
