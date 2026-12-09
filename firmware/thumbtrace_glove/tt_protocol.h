// ThumbTrace BLE protocol v1 (TT1): packet construction.
//
// Specification: docs/ble_protocol/BLE_PROTOCOL_V1.md
// This module is plain C++ (no Arduino APIs) so it can be tested on a PC
// against docs/ble_protocol/tt1_test_vectors.txt.
#pragma once

#include <stddef.h>
#include <stdint.h>

namespace tt {

// Maximum line length in bytes, including the terminating '\n'.
const size_t kMaxLineBytes = 128;

// Validity flag bits (spec section 4).
const uint8_t FLAG_IMU_OK = 0x01;
const uint8_t FLAG_IP_ADC_OK = 0x02;
const uint8_t FLAG_MCP_ADC_OK = 0x04;
const uint8_t FLAG_FSR_ADC_OK = 0x08;
const uint8_t FLAG_FLEX_CALIBRATED = 0x10;
const uint8_t FLAG_FSR_CALIBRATED = 0x20;
const uint8_t FLAG_IMU_SATURATED = 0x40;
const uint8_t FLAG_RESERVED_MASK = 0x80;

// Format bounds (spec section 3). These are NOT sensor ranges.
const uint16_t kRawMax = 4095;
const int32_t kDdegLimit = 9999;
const uint32_t kForceMnMax = 999999;

// One packet's content. Which optional fields are written is decided only by
// [flags], exactly as the presence rules in spec section 4 require; values of
// fields that are not present are ignored.
struct Packet {
  uint16_t seq;
  uint32_t t_ms;
  uint16_t ip_raw;
  uint16_t mcp_raw;
  uint16_t fsr_raw;
  int32_t ip_ddeg;
  int32_t mcp_ddeg;
  uint32_t force_mN;
  int16_t accel_mg[3];   // x, y, z
  int16_t gyro_ddps[3];  // x, y, z
  uint8_t flags;
};

// CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, no reflection, xorout 0).
uint16_t crc16_ccitt_false(const uint8_t* data, size_t len);

// Writes the packet as one line including '\n' and a terminating NUL.
// Returns the line length in bytes (excluding the NUL), or 0 if the packet
// breaks a v1 rule (reserved flag set, value outside its format bound) or
// does not fit in [out_cap].
size_t build_line(const Packet& p, char* out, size_t out_cap);

}  // namespace tt
