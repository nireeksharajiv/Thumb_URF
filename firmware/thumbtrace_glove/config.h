// config.h — build configuration: verified hardware values plus software
// settings. Hardware values come from hardware_config.h and are checked here.
#pragma once

#include "hardware_config.h"

// ── Required hardware values: refuse to build without them ─────────────────
#ifndef TT_BOARD_NAME
#error "TT_BOARD_NAME is not set in hardware_config.h (exact ESP32 board/module)."
#endif
#ifndef TT_PIN_IP_FLEX
#error "TT_PIN_IP_FLEX is not set in hardware_config.h (verified GPIO required)."
#endif
#ifndef TT_PIN_MCP_FLEX
#error "TT_PIN_MCP_FLEX is not set in hardware_config.h (verified GPIO required)."
#endif
#ifndef TT_PIN_FSR
#error "TT_PIN_FSR is not set in hardware_config.h (verified GPIO required)."
#endif
#ifndef TT_PIN_I2C_SDA
#error "TT_PIN_I2C_SDA is not set in hardware_config.h (verified GPIO required)."
#endif
#ifndef TT_PIN_I2C_SCL
#error "TT_PIN_I2C_SCL is not set in hardware_config.h (verified GPIO required)."
#endif
#ifndef TT_MPU6050_I2C_ADDRESS
#error "TT_MPU6050_I2C_ADDRESS is not set in hardware_config.h (0x68 or 0x69, per AD0 wiring)."
#endif

// ── Optional health windows: default to the whole ADC range ────────────────
#if !defined(TT_IP_FLEX_ADC_VALID_MIN) || !defined(TT_IP_FLEX_ADC_VALID_MAX) || \
    !defined(TT_MCP_FLEX_ADC_VALID_MIN) || !defined(TT_MCP_FLEX_ADC_VALID_MAX) || \
    !defined(TT_FSR_ADC_VALID_MIN) || !defined(TT_FSR_ADC_VALID_MAX)
#warning "ADC health windows not set: sensor open/short faults will not be detected."
#endif
#ifndef TT_IP_FLEX_ADC_VALID_MIN
#define TT_IP_FLEX_ADC_VALID_MIN 0
#endif
#ifndef TT_IP_FLEX_ADC_VALID_MAX
#define TT_IP_FLEX_ADC_VALID_MAX 4095
#endif
#ifndef TT_MCP_FLEX_ADC_VALID_MIN
#define TT_MCP_FLEX_ADC_VALID_MIN 0
#endif
#ifndef TT_MCP_FLEX_ADC_VALID_MAX
#define TT_MCP_FLEX_ADC_VALID_MAX 4095
#endif
#ifndef TT_FSR_ADC_VALID_MIN
#define TT_FSR_ADC_VALID_MIN 0
#endif
#ifndef TT_FSR_ADC_VALID_MAX
#define TT_FSR_ADC_VALID_MAX 4095
#endif

// ── BLE identity (must match the app; see BLE_PROTOCOL_V1.md) ──────────────
#define TT_DEVICE_NAME "ThumbTrace Glove"
#define TT_SERVICE_UUID "0000ffe0-0000-1000-8000-00805f9b34fb"
#define TT_CHARACTERISTIC_UUID "0000ffe1-0000-1000-8000-00805f9b34fb"

// ── Timing (approved protocol v1 values) ────────────────────────────────────
#define TT_SAMPLE_RATE_HZ 100
#define TT_TRANSMIT_RATE_HZ 20

// ── Software settings (design choices, not hardware facts) ──────────────────
// ADC reads averaged per sample to reduce noise.
#define TT_ADC_OVERSAMPLE 4
// I2C clock. The MPU6050 supports 400 kHz; lower this if the bus's pull-ups
// or wiring length require it.
#define TT_I2C_CLOCK_HZ 400000
// MPU6050 full-scale ranges: +-4 g (8192 LSB/g) and +-500 deg/s (65.5 LSB per
// deg/s). Changing them requires changing the conversions in imu_mpu6050.cpp.
// Samples averaged when capturing a calibration point.
#define TT_CAL_CAPTURE_SAMPLES 50
#define TT_SERIAL_BAUD 115200
