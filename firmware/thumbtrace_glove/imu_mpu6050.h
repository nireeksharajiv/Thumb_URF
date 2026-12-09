// MPU6050 acquisition over I2C (register-level, no extra library).
#pragma once

#include <stdint.h>

struct ImuReading {
  bool ok;
  bool saturated;        // any axis at full scale
  int16_t accel_mg[3];   // milli-g, sensor axes
  int16_t gyro_ddps[3];  // 0.1 deg/s, sensor axes
};

namespace imu {

// Configures the bus and sensor. Returns false if the sensor does not answer
// with the expected WHO_AM_I value.
bool begin();

// Reads one sample. On any bus error returns ok = false. Re-initialises the
// sensor periodically after repeated failures.
ImuReading read();

// Last WHO_AM_I value read (for the serial status command).
uint8_t lastWhoAmI();

}  // namespace imu
