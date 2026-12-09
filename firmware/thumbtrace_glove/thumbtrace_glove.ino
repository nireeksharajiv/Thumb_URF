// ThumbTrace glove firmware — BLE protocol v1 (TT1).
//
// Modules:
//   imu_mpu6050      MPU6050 acquisition (I2C)
//   sensors          IP flex, MCP flex and FSR acquisition (AnalogSensor)
//   calibration      stored per-glove calibration (no defaults)
//   sampler          100 Hz sampling task
//   packet_assembly  sample + calibration -> protocol packet
//   tt_protocol      line format and CRC
//   ble_link         GATT server and 20 Hz transmit task
//   console          serial status and calibration commands
//
// Required hardware values live in hardware_config.h; the build fails until
// they are set. See docs/firmware/FIRMWARE_SETUP.md.

#include "ble_link.h"
#include "calibration.h"
#include "config.h"
#include "console.h"
#include "imu_mpu6050.h"
#include "sampler.h"
#include "sensors.h"

void setup() {
  Serial.begin(TT_SERIAL_BAUD);

  sensors::begin();
  if (!imu::begin()) {
    Serial.printf("MPU6050 not detected at 0x%02X (WHO_AM_I 0x%02X); IMU "
                  "fields will be reported as invalid.\n",
                  TT_MPU6050_I2C_ADDRESS, imu::lastWhoAmI());
  }
  calibration::begin();
  sampler::begin();
  ble_link::begin();
  console::begin();
}

void loop() {
  console::poll();
  delay(5);  // loop task only; sampling and BLE run in their own tasks
}
