// One raw sample from all sensors, taken by the sampler at 100 Hz.
// Raw values only: calibration is applied when a packet is built.
#pragma once

#include <stdint.h>

struct GloveSample {
  uint32_t id;    // increments per sample; 0 = no sample yet
  uint32_t t_ms;  // millis() when the sample was taken

  uint16_t ip_raw;
  uint16_t mcp_raw;
  uint16_t fsr_raw;
  bool ip_ok;
  bool mcp_ok;
  bool fsr_ok;

  bool imu_ok;
  bool imu_saturated;
  int16_t accel_mg[3];
  int16_t gyro_ddps[3];
};
