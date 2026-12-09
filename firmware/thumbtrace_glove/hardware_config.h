// hardware_config.h — VERIFIED glove hardware values.
//
// Every required value below is deliberately left undefined. The firmware
// will NOT compile until each one is set from the actual, verified glove
// build (see docs/hardware/WIRING_AND_PINS.md). Do not copy values from
// examples or other projects: wrong pins or addresses produce wrong data.
#pragma once

// ── Required ────────────────────────────────────────────────────────────────

// Exact board/module, for the build record, e.g. the full board name.
// #define TT_BOARD_NAME "<exact ESP32 board and module>"

// Analogue inputs. Use ADC1-capable GPIOs (on the classic ESP32, ADC2 cannot
// be read while the radio driver is using it).
// #define TT_PIN_IP_FLEX  <gpio>
// #define TT_PIN_MCP_FLEX <gpio>
// #define TT_PIN_FSR      <gpio>

// MPU6050 I2C bus and address (AD0 low -> 0x68, AD0 high -> 0x69).
// #define TT_PIN_I2C_SDA <gpio>
// #define TT_PIN_I2C_SCL <gpio>
// #define TT_MPU6050_I2C_ADDRESS <0x68 or 0x69>

// ── Optional: ADC health windows ────────────────────────────────────────────
// Raw counts outside [MIN, MAX] mark that channel as faulty for the sample
// (its *_ADC_OK flag is cleared). Only set these once the hardware team has
// measured the normal range of each divider. If undefined, the whole ADC
// range is accepted, i.e. NO open/short-circuit detection is performed.
// #define TT_IP_FLEX_ADC_VALID_MIN  <count>
// #define TT_IP_FLEX_ADC_VALID_MAX  <count>
// #define TT_MCP_FLEX_ADC_VALID_MIN <count>
// #define TT_MCP_FLEX_ADC_VALID_MAX <count>
// #define TT_FSR_ADC_VALID_MIN      <count>
// #define TT_FSR_ADC_VALID_MAX      <count>
