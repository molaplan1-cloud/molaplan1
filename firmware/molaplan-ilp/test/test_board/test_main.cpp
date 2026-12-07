// Board pin maps and the board-bound OTA rules (host tests).
#include <unity.h>

#include <set>
#include <vector>

#include "ilp_board.h"
#include "mp_crypto.h"

using namespace ilp;

void setUp() {}
void tearDown() {}

static std::vector<int> used(const PinMap& m) {
  return {m.irTx, m.oneWire, m.sda, m.scl, m.button, m.led, m.hpRx, m.hpTx, m.mhiSck, m.mhiMosi, m.mhiMiso};
}

void test_lookup() {
  TEST_ASSERT_TRUE(pinMapById("esp32") == &kEsp32Pins);
  TEST_ASSERT_TRUE(pinMapById("xiao-c3") == &kXiaoC3Pins);
  TEST_ASSERT_TRUE(pinMapById("nope") == nullptr);
  TEST_ASSERT_EQUAL_STRING("esp32", buildPins().id);  // the native test build is not a C3 build
}

void test_c3_avoids_strapping_flash_and_usb_pins() {
  for (int p : used(kXiaoC3Pins)) {
    if (p < 0) continue;
    if (p == kXiaoC3Pins.button) continue;  // BOOT (GPIO9) is only read after the boot, never driven
    TEST_ASSERT_FALSE_MESSAGE(p == 2 || p == 8 || p == 9, "strapping pin");
    TEST_ASSERT_FALSE_MESSAGE(p >= 11 && p <= 19, "flash / USB pin");
    TEST_ASSERT_TRUE(pinUsable(kXiaoC3Pins, p, true));
  }
  TEST_ASSERT_EQUAL(9, kXiaoC3Pins.button);
  TEST_ASSERT_TRUE(kXiaoC3Pins.buttonActiveLow);
  TEST_ASSERT_EQUAL(1, kXiaoC3Pins.hpUart);
  TEST_ASSERT_EQUAL(21, kXiaoC3Pins.hpTx);  // D6
  TEST_ASSERT_EQUAL(20, kXiaoC3Pins.hpRx);  // D7
  TEST_ASSERT_EQUAL(0, kXiaoC3Pins.mhiCore);  // single core
  // Wiring diagrams: CNS SCK → D1, MOSI → D2, MISO → D3; IR LED on D10
  TEST_ASSERT_EQUAL(3, kXiaoC3Pins.mhiSck);
  TEST_ASSERT_EQUAL(4, kXiaoC3Pins.mhiMosi);
  TEST_ASSERT_EQUAL(5, kXiaoC3Pins.mhiMiso);
  TEST_ASSERT_EQUAL(10, kXiaoC3Pins.irTx);
  TEST_ASSERT_TRUE(kXiaoC3Pins.mhiPrio > 1 && kXiaoC3Pins.mhiPrio < 10);  // above the loop, below typical Wi-Fi tasks
  for (int p : {2, 8, 9, 12, 18, 19, 0, 1, 11}) TEST_ASSERT_FALSE(pinUsable(kXiaoC3Pins, p, false));
}

void test_c3_pins_do_not_collide() {
  // Every function has its own pad, except the DS18B20 which may share the I²C SDA pad (I²C is tried first).
  std::multiset<int> s;
  for (int p : used(kXiaoC3Pins))
    if (p >= 0 && p != kXiaoC3Pins.oneWire) s.insert(p);
  for (int p : s) TEST_ASSERT_EQUAL(1, (int)s.count(p));
  TEST_ASSERT_EQUAL(kXiaoC3Pins.sda, kXiaoC3Pins.oneWire);
}

void test_classic_pins_unchanged() {
  TEST_ASSERT_EQUAL(4, kEsp32Pins.irTx);
  TEST_ASSERT_EQUAL(16, kEsp32Pins.hpRx);
  TEST_ASSERT_EQUAL(17, kEsp32Pins.hpTx);
  TEST_ASSERT_EQUAL(2, kEsp32Pins.hpUart);
  TEST_ASSERT_EQUAL(1, kEsp32Pins.mhiCore);
  TEST_ASSERT_TRUE(pinUsable(kEsp32Pins, 23, true));
  TEST_ASSERT_FALSE(pinUsable(kEsp32Pins, 12, false));   // strap pin
  TEST_ASSERT_FALSE(pinUsable(kEsp32Pins, 8, false));    // flash
  TEST_ASSERT_FALSE(pinUsable(kEsp32Pins, 34, true));    // input only…
  TEST_ASSERT_TRUE(pinUsable(kEsp32Pins, 34, false));
  TEST_ASSERT_FALSE(pinUsable(kEsp32Pins, 24, false));   // does not exist
}

void test_ota_message_binds_the_board() {
  std::string sha(64, 'a');
  std::string c3 = otaMessageIlpBoard("xiao-c3", "1.2.0", 10200, 1000, sha);
  std::string cl = otaMessageIlpBoard("esp32", "1.2.0", 10200, 1000, sha);
  TEST_ASSERT_TRUE(c3.rfind("molaplan-ilp-ota|v2|xiao-c3|1.2.0|10200|1000|", 0) == 0);
  TEST_ASSERT_TRUE(c3 != cl);
}

// Vector made by ../molaplan-bridge/tools/sign_ota.py --product ilp --board xiao-c3 (seed 0x07 × 32, image "test image").
void test_signed_manifest_vector_binds_board() {
  mp::Bytes pub, sig;
  TEST_ASSERT_TRUE(mp::unb64url("6kpsY-KcUgq-9VB7Ey7F-ZVHdq6-vnuSQh7qaRRG0iw", pub));
  TEST_ASSERT_TRUE(mp::unb64url(
      "PgmXa6IaEAXvHuFzTNxxUXdbKJMDX45Uq8NFlQeABo3QrtVnMvS2fUZobc6onD1APM7J_vTLY1HWEdyBjoAWCA", sig));
  std::string sha = "1187327c6d0f0b0b19b33ab211a549023aa9a41f359c6d0a827d7bd99f8d5994";
  std::string ok = otaMessageIlpBoard("xiao-c3", "1.2.0", 10200, 10, sha);
  std::string other = otaMessageIlpBoard("esp32", "1.2.0", 10200, 10, sha);
  TEST_ASSERT_TRUE(mp::ed25519Verify(pub, sig, (const uint8_t*)ok.data(), ok.size()));
  TEST_ASSERT_FALSE(mp::ed25519Verify(pub, sig, (const uint8_t*)other.data(), other.size()));
}

void test_image_header_chip_check() {
  uint8_t h[16] = {0xE9, 3, 2, 0x20, 0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0};  // ESP32-C3 image
  std::string err;
  TEST_ASSERT_TRUE(imageHeaderOk(h, kXiaoC3Pins, err));
  TEST_ASSERT_FALSE(imageHeaderOk(h, kEsp32Pins, err));
  TEST_ASSERT_EQUAL_STRING("firmware image is for another chip", err.c_str());
  h[12] = 0;  // classic ESP32
  TEST_ASSERT_TRUE(imageHeaderOk(h, kEsp32Pins, err));
  TEST_ASSERT_FALSE(imageHeaderOk(h, kXiaoC3Pins, err));
  h[0] = 0x00;
  TEST_ASSERT_FALSE(imageHeaderOk(h, kEsp32Pins, err));
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_lookup);
  RUN_TEST(test_c3_avoids_strapping_flash_and_usb_pins);
  RUN_TEST(test_c3_pins_do_not_collide);
  RUN_TEST(test_classic_pins_unchanged);
  RUN_TEST(test_ota_message_binds_the_board);
  RUN_TEST(test_signed_manifest_vector_binds_board);
  RUN_TEST(test_image_header_chip_check);
  return UNITY_END();
}
