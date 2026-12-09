// Packet construction: turns a raw GloveSample plus the active calibration
// into a protocol v1 packet (flags and calibrated fields).
//
// Plain C++ (no Arduino APIs) so it can be tested on a PC.
#pragma once

#include "calibration_table.h"
#include "glove_sample.h"
#include "tt_protocol.h"

namespace tt {

// tables/valid are indexed IP = 0, MCP = 1, FSR = 2.
//
// Rules:
// - *_ADC_OK and IMU_OK mirror the sample's health results.
// - FLEX_CALIBRATED only if BOTH flex channels have valid calibration;
//   FSR_CALIBRATED only if the FSR has valid calibration.
// - Calibrated values come only from the calibration tables. A force below
//   the zero-load reference is reported as 0 mN (no load).
// - A calibrated value outside the protocol's format bounds can only come
//   from a fault, so that channel's *_ADC_OK flag is cleared for the sample.
Packet assemble_packet(const GloveSample& s, uint16_t seq,
                       const CalTable tables[3], const bool valid[3]);

}  // namespace tt
