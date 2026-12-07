#include <cstdio>
#include <unity.h>

#include "ilp_diag.h"

void setUp() {}
void tearDown() {}

void test_ring_wraps_and_keeps_latest() {
  ilp::DiagLog log;
  for (int i = 0; i < 80; i++) {
    char d[16];
    snprintf(d, sizeof d, "e%d", i);
    log.add(i * 10, "wifi", d);
  }
  TEST_ASSERT_EQUAL(ilp::kDiagLogCap, log.size());
  TEST_ASSERT_EQUAL_STRING("e16", log.at(0).detail);  // 80-64=16 is the oldest kept
  TEST_ASSERT_EQUAL_STRING("e79", log.at(log.size() - 1).detail);
}

void test_json_and_heartbeat_have_no_secret_fields() {
  ilp::DiagLog log;
  log.add(1000, "mqtt", "down 201");
  JsonDocument d;
  log.toJson(d.to<JsonArray>());
  std::string s;
  serializeJson(d, s);
  TEST_ASSERT_TRUE(s.find("\"k\":\"mqtt\"") != std::string::npos);
  TEST_ASSERT_TRUE(s.find("secret") == std::string::npos);
  std::string hb = ilp::diagHeartbeat("1.2.1", "xiao-c3", 42, -70, 2, 3, 80000, 10, 1, true);
  TEST_ASSERT_TRUE(hb.find("[hb]") == 0);
  TEST_ASSERT_TRUE(hb.find("xiao-c3") != std::string::npos);
  TEST_ASSERT_TRUE(hb.find("mqtt=up") != std::string::npos);
  TEST_ASSERT_TRUE(hb.find("secret") == std::string::npos);
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_ring_wraps_and_keeps_latest);
  RUN_TEST(test_json_and_heartbeat_have_no_secret_fields);
  return UNITY_END();
}
