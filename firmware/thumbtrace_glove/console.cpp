#include "console.h"

#include <Arduino.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>

#include "ble_link.h"
#include "calibration.h"
#include "config.h"
#include "imu_mpu6050.h"
#include "sampler.h"

namespace console {

namespace {

char g_buf[96];
size_t g_len = 0;

void printHelp() {
  Serial.println(F(
      "Commands:\n"
      "  status                 sensors, BLE and calibration state\n"
      "  packets on|off         mirror transmitted BLE lines to serial\n"
      "  cal show               active calibration and pending points\n"
      "  cal ip add <deg>       capture IP flex raw at a measured angle\n"
      "  cal mcp add <deg>      capture MCP flex raw at a measured angle\n"
      "  cal fsr add <mN>       capture FSR raw under a known force (0 = no load)\n"
      "  cal <ip|mcp|fsr> clear discard pending points for a channel\n"
      "  cal save               validate pending points and store them\n"
      "  cal erase yes          delete ALL stored calibration"));
}

void printStatus() {
  const GloveSample s = sampler::latest();
  Serial.printf("board: %s\n", TT_BOARD_NAME);
  Serial.printf("MPU6050 WHO_AM_I: 0x%02X (expected 0x68)\n", imu::lastWhoAmI());
  if (s.id == 0) {
    Serial.println("no sample yet");
  } else {
    Serial.printf("t_ms %lu  ip %u%s  mcp %u%s  fsr %u%s\n",
                  (unsigned long)s.t_ms, s.ip_raw, s.ip_ok ? "" : "(FAULT)",
                  s.mcp_raw, s.mcp_ok ? "" : "(FAULT)", s.fsr_raw,
                  s.fsr_ok ? "" : "(FAULT)");
    if (s.imu_ok) {
      Serial.printf("accel mg %d %d %d  gyro 0.1dps %d %d %d%s\n",
                    s.accel_mg[0], s.accel_mg[1], s.accel_mg[2], s.gyro_ddps[0],
                    s.gyro_ddps[1], s.gyro_ddps[2],
                    s.imu_saturated ? "  SATURATED" : "");
    } else {
      Serial.println("IMU: read FAILED");
    }
  }
  Serial.printf("sampler late wakes: %lu\n", (unsigned long)sampler::overrunCount());
  Serial.printf("BLE: %s, notifications %s, MTU %u, sent %lu, build errors %lu\n",
                ble_link::isConnected() ? "connected" : "advertising",
                ble_link::notificationsEnabled() ? "on" : "off",
                ble_link::currentMtu(), (unsigned long)ble_link::packetsSent(),
                (unsigned long)ble_link::buildErrors());
  calibration::print(Serial);
}

// Averages TT_CAL_CAPTURE_SAMPLES distinct samples of one channel. Runs in
// the loop task, so it does not affect the sampler or BLE tasks.
bool captureRaw(calibration::Channel c, int32_t& rawOut) {
  uint32_t lastId = 0;
  int n = 0;
  int64_t sum = 0;
  uint16_t lo = 4095, hi = 0;
  const uint32_t deadline = millis() + 5000;
  while (n < TT_CAL_CAPTURE_SAMPLES && (int32_t)(deadline - millis()) > 0) {
    const GloveSample s = sampler::latest();
    if (s.id != 0 && s.id != lastId) {
      lastId = s.id;
      const bool ok = c == calibration::IP ? s.ip_ok
                    : c == calibration::MCP ? s.mcp_ok : s.fsr_ok;
      if (!ok) {
        Serial.println("error: channel reported a fault during capture.");
        return false;
      }
      const uint16_t raw = c == calibration::IP ? s.ip_raw
                         : c == calibration::MCP ? s.mcp_raw : s.fsr_raw;
      sum += raw;
      if (raw < lo) lo = raw;
      if (raw > hi) hi = raw;
      n++;
    }
    delay(2);
  }
  if (n < TT_CAL_CAPTURE_SAMPLES) {
    Serial.println("error: not enough samples captured.");
    return false;
  }
  rawOut = (int32_t)((sum + n / 2) / n);
  Serial.printf("captured raw %ld (min %u, max %u over %d samples)\n",
                (long)rawOut, lo, hi, n);
  return true;
}

bool parseChannel(const char* s, calibration::Channel& c) {
  if (strcmp(s, "ip") == 0) c = calibration::IP;
  else if (strcmp(s, "mcp") == 0) c = calibration::MCP;
  else if (strcmp(s, "fsr") == 0) c = calibration::FSR;
  else return false;
  return true;
}

void handleCal(char* args) {
  char* sub = strtok(args, " ");
  if (sub == nullptr || strcmp(sub, "show") == 0) {
    calibration::print(Serial);
    return;
  }
  if (strcmp(sub, "save") == 0) {
    String error;
    if (calibration::savePending(error)) {
      Serial.println("calibration saved.");
      calibration::print(Serial);
    } else {
      Serial.printf("error: %s Nothing was saved.\n", error.c_str());
    }
    return;
  }
  if (strcmp(sub, "erase") == 0) {
    char* confirm = strtok(nullptr, " ");
    if (confirm != nullptr && strcmp(confirm, "yes") == 0) {
      calibration::eraseAll();
      Serial.println("all calibration erased; glove is now uncalibrated.");
    } else {
      Serial.println("type 'cal erase yes' to confirm.");
    }
    return;
  }

  calibration::Channel c;
  if (!parseChannel(sub, c)) {
    printHelp();
    return;
  }
  char* action = strtok(nullptr, " ");
  if (action != nullptr && strcmp(action, "clear") == 0) {
    calibration::clearPending(c);
    Serial.printf("%s: pending points cleared.\n", calibration::channelName(c));
    return;
  }
  if (action == nullptr || strcmp(action, "add") != 0) {
    printHelp();
    return;
  }
  char* valueText = strtok(nullptr, " ");
  if (valueText == nullptr) {
    Serial.println("error: missing value.");
    return;
  }
  char* end = nullptr;
  int32_t value;
  if (c == calibration::FSR) {
    const long mN = strtol(valueText, &end, 10);
    if (*end != '\0' || mN < 0 || mN > 999999) {
      Serial.println("error: force must be a whole number of mN, 0-999999.");
      return;
    }
    value = (int32_t)mN;
  } else {
    const double deg = strtod(valueText, &end);
    if (*end != '\0' || !isfinite(deg) || fabs(deg) > 999.9) {
      Serial.println("error: angle must be a number of degrees.");
      return;
    }
    value = (int32_t)lround(deg * 10.0);
  }

  int32_t raw;
  if (!captureRaw(c, raw)) return;
  String error;
  if (calibration::addPendingPoint(c, raw, value, error)) {
    Serial.printf("%s: point added (not saved yet; use 'cal save').\n",
                  calibration::channelName(c));
  } else {
    Serial.printf("error: %s\n", error.c_str());
  }
}

void handleLine(char* line) {
  char* cmd = strtok(line, " ");
  if (cmd == nullptr) return;
  if (strcmp(cmd, "help") == 0) {
    printHelp();
  } else if (strcmp(cmd, "status") == 0) {
    printStatus();
  } else if (strcmp(cmd, "packets") == 0) {
    char* arg = strtok(nullptr, " ");
    const bool on = arg != nullptr && strcmp(arg, "on") == 0;
    ble_link::setMirrorToSerial(on);
    Serial.printf("packet mirroring %s\n", on ? "on" : "off");
  } else if (strcmp(cmd, "cal") == 0) {
    handleCal(strtok(nullptr, ""));
  } else {
    printHelp();
  }
}

}  // namespace

void begin() {
  Serial.println("ThumbTrace glove firmware (protocol TT1). Type 'help'.");
}

void poll() {
  while (Serial.available() > 0) {
    const char c = (char)Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      g_buf[g_len] = '\0';
      handleLine(g_buf);
      g_len = 0;
    } else if (g_len < sizeof(g_buf) - 1) {
      g_buf[g_len++] = c;
    }
  }
}

}  // namespace console
