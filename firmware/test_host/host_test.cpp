// PC-side tests for the firmware's hardware-independent modules:
// tt_protocol (line format, CRC), calibration_table and packet_assembly.
//
// Build and run (any C++11 compiler):
//   g++ -std=c++11 -Wall -Wextra -I../thumbtrace_glove host_test.cpp
//       ../thumbtrace_glove/tt_protocol.cpp
//       ../thumbtrace_glove/calibration_table.cpp
//       ../thumbtrace_glove/packet_assembly.cpp -o host_test
//   ./host_test ../../docs/ble_protocol/tt1_test_vectors.txt
//
// These tests do not exercise sensors, BLE or timing on a real ESP32.

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <initializer_list>
#include <sstream>
#include <string>
#include <vector>

#include "calibration_table.h"
#include "packet_assembly.h"
#include "tt_protocol.h"

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(cond)                                                    \
  do {                                                                 \
    ++g_checks;                                                        \
    if (!(cond)) {                                                     \
      ++g_failures;                                                    \
      std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    }                                                                  \
  } while (0)

static std::vector<std::string> split(const std::string& s, char sep) {
  std::vector<std::string> out;
  std::string cur;
  for (char c : s) {
    if (c == sep) {
      out.push_back(cur);
      cur.clear();
    } else {
      cur += c;
    }
  }
  out.push_back(cur);
  return out;
}

// Test-side parse of a VALID vector into a Packet, so the firmware builder
// can be checked to reproduce the exact line.
static tt::Packet packetFromLine(const std::string& line) {
  const std::string body = line.substr(0, line.find('*'));
  const std::vector<std::string> f = split(body, ',');
  tt::Packet p = {};
  p.seq = static_cast<uint16_t>(std::strtoul(f[1].c_str(), nullptr, 10));
  p.t_ms = static_cast<uint32_t>(std::strtoul(f[2].c_str(), nullptr, 10));
  p.ip_raw = static_cast<uint16_t>(std::atoi(f[3].c_str()));
  p.mcp_raw = static_cast<uint16_t>(std::atoi(f[4].c_str()));
  p.fsr_raw = static_cast<uint16_t>(std::atoi(f[5].c_str()));
  p.ip_ddeg = std::atoi(f[6].c_str());
  p.mcp_ddeg = std::atoi(f[7].c_str());
  p.force_mN = static_cast<uint32_t>(std::strtoul(f[8].c_str(), nullptr, 10));
  for (int a = 0; a < 3; ++a) {
    p.accel_mg[a] = static_cast<int16_t>(std::atoi(f[9 + a].c_str()));
    p.gyro_ddps[a] = static_cast<int16_t>(std::atoi(f[12 + a].c_str()));
  }
  p.flags = static_cast<uint8_t>(std::strtoul(f[15].c_str(), nullptr, 16));
  return p;
}

static void testCrc() {
  const char* check = "123456789";
  CHECK(tt::crc16_ccitt_false(reinterpret_cast<const uint8_t*>(check), 9) ==
        0x29B1);
}

static void testVectors(const char* path) {
  std::ifstream in(path);
  CHECK(in.good());
  std::string row;
  int valid = 0;
  while (std::getline(in, row)) {
    if (!row.empty() && row.back() == '\r') row.pop_back();
    if (row.rfind("VALID ", 0) != 0) continue;
    const std::string line = row.substr(6);
    char out[tt::kMaxLineBytes + 1];
    const size_t n = tt::build_line(packetFromLine(line), out, sizeof(out));
    const std::string expected = line + "\n";
    if (std::string(out, n) != expected) {
      std::fprintf(stderr, "  built:    %s  expected: %s", out, expected.c_str());
    }
    CHECK(std::string(out, n) == expected);
    ++valid;
  }
  CHECK(valid >= 8);
}

static tt::Packet fullPacket() {
  tt::Packet p = {};
  p.seq = 65535;
  p.t_ms = 4294967295u;
  p.ip_raw = p.mcp_raw = p.fsr_raw = 4095;
  p.ip_ddeg = p.mcp_ddeg = -9999;
  p.force_mN = 999999;
  for (int a = 0; a < 3; ++a) {
    p.accel_mg[a] = -32768;
    p.gyro_ddps[a] = -32768;
  }
  p.flags = 0x7F;
  return p;
}

static void testBuilderRules() {
  char out[tt::kMaxLineBytes + 1];
  tt::Packet p = fullPacket();
  const size_t n = tt::build_line(p, out, sizeof(out));
  CHECK(n > 0 && n <= tt::kMaxLineBytes);  // worst case fits
  CHECK(n == 105);
  CHECK(out[n - 1] == '\n');

  p = fullPacket();
  p.flags = 0xFF;  // reserved bit
  CHECK(tt::build_line(p, out, sizeof(out)) == 0);

  p = fullPacket();
  p.ip_raw = 4096;
  CHECK(tt::build_line(p, out, sizeof(out)) == 0);

  p = fullPacket();
  p.mcp_ddeg = 10000;
  CHECK(tt::build_line(p, out, sizeof(out)) == 0);

  p = fullPacket();
  p.force_mN = 1000000;
  CHECK(tt::build_line(p, out, sizeof(out)) == 0);

  p = fullPacket();
  char small[40];
  CHECK(tt::build_line(p, small, sizeof(small)) == 0);
  CHECK(small[0] == '\0');

  // Out-of-bound values are ignored when their field is not present.
  p = fullPacket();
  p.flags = 0x0F;  // not calibrated
  p.ip_ddeg = 123456;
  CHECK(tt::build_line(p, out, sizeof(out)) > 0);
}

static tt::CalTable table(std::initializer_list<tt::CalPoint> pts) {
  tt::CalTable t = {};
  for (const tt::CalPoint& p : pts) t.pts[t.count++] = p;
  return t;
}

static void testCalibrationTable() {
  tt::CalTable t = table({{3000, 900}, {1000, 0}});
  CHECK(tt::cal_table_normalise(t));
  CHECK(t.pts[0].value == 0 && t.pts[1].value == 900);
  CHECK(tt::cal_table_map(t, 1000) == 0);
  CHECK(tt::cal_table_map(t, 3000) == 900);
  CHECK(tt::cal_table_map(t, 2000) == 450);
  CHECK(tt::cal_table_map(t, 1001) == 0);    // 0.45 rounds to 0
  CHECK(tt::cal_table_map(t, 1002) == 1);    // 0.9 rounds to 1
  CHECK(tt::cal_table_map(t, 3200) == 990);  // extrapolated
  CHECK(tt::cal_table_map(t, 800) == -90);   // extrapolated

  // Decreasing raw with increasing value.
  tt::CalTable d = table({{3000, 0}, {2000, 450}, {1000, 900}});
  CHECK(tt::cal_table_normalise(d));
  CHECK(tt::cal_table_map(d, 2500) == 225);
  CHECK(tt::cal_table_map(d, 1500) == 675);
  CHECK(tt::cal_table_map(d, 3100) == -45);

  tt::CalTable one = table({{1000, 0}});
  CHECK(!tt::cal_table_normalise(one));
  tt::CalTable dupValue = table({{1000, 0}, {2000, 0}});
  CHECK(!tt::cal_table_normalise(dupValue));
  tt::CalTable dupRaw = table({{1000, 0}, {1000, 100}});
  CHECK(!tt::cal_table_normalise(dupRaw));
  tt::CalTable zigzag = table({{1000, 0}, {2000, 100}, {1500, 200}});
  CHECK(!tt::cal_table_normalise(zigzag));
  tt::CalTable badRaw = table({{1000, 0}, {4096, 100}});
  CHECK(!tt::cal_table_normalise(badRaw));
  tt::CalTable empty = {};
  CHECK(!tt::cal_table_valid(empty));
}

static GloveSample sample() {
  GloveSample s = {};
  s.id = 1;
  s.t_ms = 5000;
  s.ip_raw = 2000;
  s.mcp_raw = 2000;
  s.fsr_raw = 1500;
  s.ip_ok = s.mcp_ok = s.fsr_ok = s.imu_ok = true;
  s.accel_mg[2] = 1000;
  s.gyro_ddps[0] = -150;
  return s;
}

static std::string lineOf(const tt::Packet& p) {
  char out[tt::kMaxLineBytes + 1];
  const size_t n = tt::build_line(p, out, sizeof(out));
  return std::string(out, n);
}

static void testAssembly() {
  tt::CalTable tables[3] = {table({{1000, 0}, {3000, 900}}),
                            table({{1000, 0}, {3000, 900}}),
                            table({{1000, 0}, {2000, 10000}})};
  for (auto& t : tables) CHECK(tt::cal_table_normalise(t));

  // Uncalibrated: raw values only, calibration flags clear.
  bool none[3] = {false, false, false};
  tt::Packet p = tt::assemble_packet(sample(), 7, tables, none);
  CHECK(p.flags == 0x0F);
  CHECK(lineOf(p).find("TT1,7,5000,2000,2000,1500,,,,0,0,1000,-150,0,0,0F*") == 0);

  // Fully calibrated.
  bool all[3] = {true, true, true};
  p = tt::assemble_packet(sample(), 8, tables, all);
  CHECK(p.flags == 0x3F);
  CHECK(p.ip_ddeg == 450 && p.mcp_ddeg == 450 && p.force_mN == 5000);

  // Only one flex channel calibrated: no calibrated flex values at all.
  bool ipOnly[3] = {true, false, true};
  p = tt::assemble_packet(sample(), 9, tables, ipOnly);
  CHECK((p.flags & tt::FLAG_FLEX_CALIBRATED) == 0);
  CHECK(lineOf(p).find(",2000,2000,1500,,,5000,") != std::string::npos);

  // FSR below the zero-load reference reports 0 mN.
  GloveSample s = sample();
  s.fsr_raw = 900;
  p = tt::assemble_packet(s, 10, tables, all);
  CHECK(p.force_mN == 0 && (p.flags & tt::FLAG_FSR_ADC_OK));

  // A calibrated angle outside the format bound marks the channel faulty.
  tt::CalTable steep[3] = {table({{1000, 0}, {1100, 9000}}), tables[1],
                           tables[2]};
  CHECK(tt::cal_table_normalise(steep[0]));
  s = sample();
  s.ip_raw = 4095;  // (4095 - 1000) * 9000 / 100 = 278550 ddeg > 9999
  p = tt::assemble_packet(s, 11, steep, all);
  CHECK((p.flags & tt::FLAG_IP_ADC_OK) == 0);
  CHECK(lineOf(p).find("TT1,11,5000,,2000,1500,,450,") == 0);

  // IMU failure: IMU fields empty and no saturation flag.
  s = sample();
  s.imu_ok = false;
  s.imu_saturated = true;
  p = tt::assemble_packet(s, 12, tables, all);
  CHECK((p.flags & (tt::FLAG_IMU_OK | tt::FLAG_IMU_SATURATED)) == 0);
  CHECK(lineOf(p).find(",,,,,,,3E*") != std::string::npos);

  // Saturated IMU is flagged.
  s = sample();
  s.imu_saturated = true;
  p = tt::assemble_packet(s, 13, tables, all);
  CHECK(p.flags == 0x7F);

  // ADC fault: raw and calibrated value both omitted.
  s = sample();
  s.fsr_ok = false;
  p = tt::assemble_packet(s, 14, tables, all);
  CHECK(lineOf(p).find(",2000,2000,,450,450,,") != std::string::npos);
}

int main(int argc, char** argv) {
  if (argc < 2) {
    std::fprintf(stderr, "usage: host_test <tt1_test_vectors.txt>\n");
    return 2;
  }
  testCrc();
  testVectors(argv[1]);
  testBuilderRules();
  testCalibrationTable();
  testAssembly();
  std::printf("%d checks, %d failures\n", g_checks, g_failures);
  return g_failures == 0 ? 0 : 1;
}
