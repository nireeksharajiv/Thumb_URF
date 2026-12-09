#include "sampler.h"

#include <Arduino.h>

#include "config.h"
#include "imu_mpu6050.h"
#include "sensors.h"

namespace sampler {

namespace {

portMUX_TYPE g_mux = portMUX_INITIALIZER_UNLOCKED;
GloveSample g_latest = {};
volatile uint32_t g_overruns = 0;

void samplerTask(void*) {
  const TickType_t period = pdMS_TO_TICKS(1000 / TT_SAMPLE_RATE_HZ);
  TickType_t lastWake = xTaskGetTickCount();
  uint32_t id = 0;

  for (;;) {
    vTaskDelayUntil(&lastWake, period);
    // Woke after the scheduled tick: the previous sample overran its slot
    // or the task was delayed by a higher-priority task.
    if (xTaskGetTickCount() != lastWake) g_overruns++;

    GloveSample s = {};
    s.t_ms = millis();

    const ImuReading imuReading = imu::read();
    s.imu_ok = imuReading.ok;
    s.imu_saturated = imuReading.ok && imuReading.saturated;
    for (int a = 0; a < 3; ++a) {
      s.accel_mg[a] = imuReading.accel_mg[a];
      s.gyro_ddps[a] = imuReading.gyro_ddps[a];
    }

    const AnalogResult ip = sensors::ipFlex.read();
    const AnalogResult mcp = sensors::mcpFlex.read();
    const AnalogResult fsr = sensors::fsr.read();
    s.ip_raw = ip.raw;
    s.ip_ok = ip.ok;
    s.mcp_raw = mcp.raw;
    s.mcp_ok = mcp.ok;
    s.fsr_raw = fsr.raw;
    s.fsr_ok = fsr.ok;

    if (++id == 0) ++id;  // 0 is reserved for "no sample"
    s.id = id;

    portENTER_CRITICAL(&g_mux);
    g_latest = s;
    portEXIT_CRITICAL(&g_mux);
  }
}

}  // namespace

void begin() {
  // Higher priority than the BLE transmit task so sampling stays periodic.
  xTaskCreate(samplerTask, "tt_sampler", 4096, nullptr, 3, nullptr);
}

GloveSample latest() {
  portENTER_CRITICAL(&g_mux);
  GloveSample s = g_latest;
  portEXIT_CRITICAL(&g_mux);
  return s;
}

uint32_t overrunCount() { return g_overruns; }

}  // namespace sampler
