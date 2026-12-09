#include "imu_mpu6050.h"

#include <Arduino.h>
#include <Wire.h>

#include "config.h"

// Register map and scale factors from the MPU-6000/6050 register map.
namespace {

const uint8_t REG_SMPLRT_DIV = 0x19;
const uint8_t REG_CONFIG = 0x1A;
const uint8_t REG_GYRO_CONFIG = 0x1B;
const uint8_t REG_ACCEL_CONFIG = 0x1C;
const uint8_t REG_ACCEL_XOUT_H = 0x3B;
const uint8_t REG_PWR_MGMT_1 = 0x6B;
const uint8_t REG_WHO_AM_I = 0x75;
const uint8_t WHO_AM_I_MPU6050 = 0x68;

const int32_t ACCEL_LSB_PER_G = 8192;   // +-4 g  (AFS_SEL = 1)
const int32_t GYRO_LSB_PER_10DPS = 655; // +-500 deg/s (FS_SEL = 1): 65.5 LSB per deg/s

const uint8_t kAddr = TT_MPU6050_I2C_ADDRESS;
uint8_t g_whoAmI = 0;
uint32_t g_failures = 0;

bool writeReg(uint8_t reg, uint8_t value) {
  Wire.beginTransmission(kAddr);
  Wire.write(reg);
  Wire.write(value);
  return Wire.endTransmission() == 0;
}

bool readRegs(uint8_t reg, uint8_t* out, size_t n) {
  Wire.beginTransmission(kAddr);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(kAddr, static_cast<uint8_t>(n)) != n) return false;
  for (size_t i = 0; i < n; ++i) out[i] = Wire.read();
  return true;
}

int16_t be16(const uint8_t* p) {
  return static_cast<int16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}

// Rounded integer division, half away from zero.
int32_t divRound(int32_t num, int32_t den) {
  return (num >= 0 ? num + den / 2 : num - den / 2) / den;
}

bool configure() {
  uint8_t who = 0;
  if (!readRegs(REG_WHO_AM_I, &who, 1)) return false;
  g_whoAmI = who;
  if (who != WHO_AM_I_MPU6050) return false;
  return writeReg(REG_PWR_MGMT_1, 0x01) &&    // wake, PLL with X gyro clock
         writeReg(REG_CONFIG, 0x03) &&        // DLPF ~44 Hz accel / 42 Hz gyro
         writeReg(REG_SMPLRT_DIV, 9) &&       // 1 kHz / (1 + 9) = 100 Hz
         writeReg(REG_GYRO_CONFIG, 0x08) &&   // +-500 deg/s
         writeReg(REG_ACCEL_CONFIG, 0x08);    // +-4 g
}

}  // namespace

namespace imu {

bool begin() {
  Wire.begin(TT_PIN_I2C_SDA, TT_PIN_I2C_SCL);
  Wire.setClock(TT_I2C_CLOCK_HZ);
  return configure();
}

ImuReading read() {
  ImuReading r = {};
  uint8_t buf[14];
  if (!readRegs(REG_ACCEL_XOUT_H, buf, sizeof(buf))) {
    // Try to recover roughly once a second at 100 Hz.
    if (++g_failures % 100 == 0) configure();
    r.ok = false;
    return r;
  }
  g_failures = 0;

  // Layout: accel x,y,z, temperature, gyro x,y,z (big-endian int16).
  for (int a = 0; a < 3; ++a) {
    const int16_t acc = be16(&buf[2 * a]);
    const int16_t gyr = be16(&buf[8 + 2 * a]);
    if (acc == INT16_MAX || acc == INT16_MIN || gyr == INT16_MAX ||
        gyr == INT16_MIN) {
      r.saturated = true;
    }
    r.accel_mg[a] = static_cast<int16_t>(divRound(acc * 1000, ACCEL_LSB_PER_G));
    r.gyro_ddps[a] = static_cast<int16_t>(divRound(gyr * 100, GYRO_LSB_PER_10DPS));
  }
  r.ok = true;
  return r;
}

uint8_t lastWhoAmI() { return g_whoAmI; }

}  // namespace imu
