// Host tests for the ILP device rules (pio test -e native).
#include <unity.h>

#include "ilp_core.h"
#include "mp_crypto.h"

using namespace ilp;
#define EQS(a, b) TEST_ASSERT_EQUAL_STRING(std::string(a).c_str(), std::string(b).c_str())

void setUp() {}
void tearDown() {}

static const char* kSecret = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789-_abcd";

void test_provision_line() {
  Identity i;
  std::string err;
  std::string line = std::string("MPPROV {\"id\":\"0123456789abcdef\",\"secret\":\"") + kSecret + "A\",\"setup\":\"12345678\"}";
  TEST_ASSERT_TRUE_MESSAGE(parseProvision(line, i, err), err.c_str());
  EQS(i.id, "0123456789abcdef");
  TEST_ASSERT_TRUE(i.valid());
  EQS(i.setupHash, mp::sha256Hex("12345678"));
  Identity j = identityFromJson(identityJson(i));
  EQS(j.secret, i.secret);
  EQS(j.setupHash, i.setupHash);
  TEST_ASSERT_TRUE(j.valid());
  TEST_ASSERT_FALSE(parseProvision("MPPROV {\"id\":\"XYZ\",\"secret\":\"a\",\"setup\":\"1\"}", i, err));
  TEST_ASSERT_FALSE(parseProvision("hello", i, err));
  TEST_ASSERT_FALSE(parseProvision(std::string("MPPROV {\"id\":\"0123456789abcdef\",\"secret\":\"") + kSecret + "A\",\"setup\":\"1234567\"}", i, err));
}

void test_ssid_and_pin() {
  EQS(apSsid("0123456789abcdef"), "Molaplan-CDEF");
  std::string h = mp::sha256Hex("87654321");
  TEST_ASSERT_TRUE(checkCode(h, "87654321"));
  TEST_ASSERT_FALSE(checkCode(h, "87654320"));
  TEST_ASSERT_FALSE(checkCode(h, ""));
  EQS(maskPin("87654321"), "******21");
}

void test_pin_guard_locks_and_doubles() {
  PinGuard g;
  for (int i = 0; i < 4; i++) g.failed(1000);
  TEST_ASSERT_TRUE(g.allowed(1000));
  g.failed(1000);
  TEST_ASSERT_FALSE(g.allowed(1000));
  TEST_ASSERT_EQUAL_UINT32(60000, g.lockedForMs(1000));
  TEST_ASSERT_TRUE(g.allowed(61000));
  for (int i = 0; i < 5; i++) g.failed(62000);
  TEST_ASSERT_EQUAL_UINT32(120000, g.lockedForMs(62000));
  g.succeeded();
  TEST_ASSERT_TRUE(g.allowed(62000));
}

void test_cooldown() {
  Cooldown c(3000);
  TEST_ASSERT_TRUE(c.take(100));
  TEST_ASSERT_FALSE(c.take(2000));
  TEST_ASSERT_EQUAL_UINT32(1100, c.waitMs(2000));
  TEST_ASSERT_TRUE(c.take(3100));
}

void test_faults() {
  Inputs in;
  in.wifiConfigured = true;
  in.wifiUp = true;
  in.cloudUp = true;
  in.sensorPresent = in.sensorOk = true;
  in.room = 21;
  in.irConfigured = true;
  TEST_ASSERT_EQUAL(0, (int)evalFaults(in).size());
  in.room = 3;
  EQS(evalFaults(in)[0], "frost");
  in.room = 21;
  in.wifiUp = false;
  in.cloudUp = false;
  EQS(evalFaults(in)[0], "no_wifi");
  in.wifiUp = true;
  in.cloudDownMs = 30000;
  TEST_ASSERT_EQUAL(0, (int)evalFaults(in).size());  // short outages are not faults
  in.cloudDownMs = 200000;
  EQS(evalFaults(in)[0], "no_cloud");
  in.cloudUp = true;
  in.sensorOk = false;
  EQS(evalFaults(in)[0], "sensor");
  in.sensorOk = true;
  in.irOk = false;
  EQS(evalFaults(in)[0], "hp_comm");
  in.irConfigured = false;
  EQS(evalFaults(in)[0], "ir");
}

void test_commands() {
  Thermo t;
  std::string err;
  bool changed = false;
  JsonDocument d;
  deserializeJson(d, R"({"cmd":"set","mode":"cool","temp":40,"fan":"high"})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  TEST_ASSERT_TRUE(changed);
  TEST_ASSERT_TRUE(t.st.power);  // a mode switches the pump on
  EQS(t.st.mode, "cool");
  TEST_ASSERT_EQUAL_FLOAT(31, t.st.temp);  // clamped
  deserializeJson(d, R"({"cmd":"set","mode":"cool","temp":31,"fan":"high"})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  TEST_ASSERT_FALSE(changed);
  deserializeJson(d, R"({"cmd":"set","mode":"party","temp":20})");
  TEST_ASSERT_FALSE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  TEST_ASSERT_EQUAL_FLOAT(31, t.st.temp);  // bad command changes nothing
  deserializeJson(d, R"({"cmd":"set","power":false})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  TEST_ASSERT_FALSE(t.st.power);
  deserializeJson(d, R"({"cmd":"config","brand":"MITSUBISHI_HEAVY_152"})");
  TEST_ASSERT_TRUE(applyConfig(d.as<JsonObjectConst>(), t, err));
  deserializeJson(d, R"({"cmd":"config","brand":"bad brand;"})");
  TEST_ASSERT_FALSE(applyConfig(d.as<JsonObjectConst>(), t, err));
  EQS(t.brand, "MITSUBISHI_HEAVY_152");
}

void test_change_tracker() {
  ChangeTracker c(5000);
  Snapshot s;
  s.power = true;
  s.mode = "heat";
  s.setpoint = 21;
  s.room = 20.0;
  TEST_ASSERT_TRUE(c.shouldPublish(s, 0));
  c.published(s, 0);
  s.room = 20.3;
  TEST_ASSERT_FALSE(c.shouldPublish(s, 10000));  // small drift: no message
  s.room = 20.6;
  TEST_ASSERT_TRUE(c.shouldPublish(s, 10000));
  c.published(s, 10000);
  s.faults = {"sensor"};
  TEST_ASSERT_FALSE(c.shouldPublish(s, 12000));  // not more often than every 5 s
  TEST_ASSERT_TRUE(c.shouldPublish(s, 15001));
  c.published(s, 15001);
  TEST_ASSERT_TRUE(c.shouldPublish(s, 21000, true));  // on request
}

void test_status_json() {
  Thermo t;
  t.brand = "DAIKIN";
  Snapshot s;
  s.room = 20.44;
  s.faults = {"frost"};
  JsonDocument d;
  statusJson(d.to<JsonObject>(), t, s, "1.0.0", -60, 1700000000000LL);
  TEST_ASSERT_EQUAL_FLOAT(20.4, d["room"].as<float>());
  EQS(d["faults"][0].as<std::string>(), "frost");
  TEST_ASSERT_TRUE(d["secret"].isNull());
}

void test_louver_and_seq() {
  Thermo t;
  t.brand = "DAIKIN";
  JsonDocument d;
  std::string err;
  bool changed = false;
  deserializeJson(d, R"({"cmd":"set","vane":"low","hvane":"leftmax"})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  TEST_ASSERT_TRUE(changed);
  EQS(t.st.vane, "low");
  EQS(t.st.hvane, "leftmax");
  JsonDocument bad;
  deserializeJson(bad, R"({"cmd":"set","hvane":"sideways"})");
  TEST_ASSERT_FALSE(applySet(bad.as<JsonObjectConst>(), t, err, changed));
  EQS(t.st.hvane, "leftmax");  // a bad value changes nothing
  deserializeJson(d, R"({"cmd":"set","hswing":true})");
  TEST_ASSERT_TRUE(applySet(d.as<JsonObjectConst>(), t, err, changed));
  EQS(t.st.hvane, "auto");
  // louver change is a real change for the tracker
  Snapshot a, b;
  a.setpoint = b.setpoint = 21;
  b.hvane = "left";
  ChangeTracker c(0);
  c.published(a, 0);
  TEST_ASSERT_TRUE(c.shouldPublish(b, 10));
  // status carries louver state, capabilities, seq and source
  Snapshot s;
  JsonDocument o;
  statusJson(o.to<JsonObject>(), t, s, "1.2.3", -60, 1, nullptr, false, 1700000000123ULL, "unit");
  EQS(o["hvane"].as<std::string>(), "auto");
  EQS(o["caps"]["vane"].as<std::string>(), "pos");
  TEST_ASSERT_TRUE(o["caps"]["hvane"].as<bool>());
  EQS(o["src"].as<std::string>(), "unit");
  TEST_ASSERT_TRUE(o["seq"].as<double>() > 1.6e12);
  // last change wins: older seq is refused, equal/newer applies, 0 (old clients) always applies
  SeqGate g;
  TEST_ASSERT_TRUE(g.accept(100));
  TEST_ASSERT_FALSE(g.accept(99));
  TEST_ASSERT_TRUE(g.accept(100));
  TEST_ASSERT_TRUE(g.accept(0));
  TEST_ASSERT_TRUE(g.accept(101));
  TEST_ASSERT_EQUAL(101, (int)g.last());
}

void test_ota_message_differs_from_bridge() {
  std::string m = otaMessageIlp("1.0.1", 10001, 1000, std::string(64, 'a'));
  TEST_ASSERT_TRUE(m.rfind("molaplan-ilp-ota|v1|", 0) == 0);
}

int main(int, char**) {
  UNITY_BEGIN();
  RUN_TEST(test_provision_line);
  RUN_TEST(test_ssid_and_pin);
  RUN_TEST(test_pin_guard_locks_and_doubles);
  RUN_TEST(test_cooldown);
  RUN_TEST(test_faults);
  RUN_TEST(test_commands);
  RUN_TEST(test_change_tracker);
  RUN_TEST(test_status_json);
  RUN_TEST(test_louver_and_seq);
  RUN_TEST(test_ota_message_differs_from_bridge);
  return UNITY_END();
}
