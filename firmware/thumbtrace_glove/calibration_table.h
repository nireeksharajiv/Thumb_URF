// Piecewise-linear calibration table (raw ADC count -> physical value).
//
// Plain C++ (no Arduino APIs) so it can be tested on a PC.
// Points come only from a calibration procedure run on the real glove
// (see docs/firmware/FIRMWARE_SETUP.md). No default points exist.
#pragma once

#include <stdint.h>

namespace tt {

const int kMaxCalPoints = 8;

struct CalPoint {
  int32_t raw;    // averaged ADC count, 0-4095
  int32_t value;  // 0.1 degree for flex sensors, mN for the FSR
};

struct CalTable {
  uint8_t count;
  CalPoint pts[kMaxCalPoints];
};

// Sorts points by value and checks validity: 2..kMaxCalPoints points, raw
// counts within 0-4095, values strictly increasing, and raw counts strictly
// monotonic (all increasing or all decreasing). Returns false if invalid.
bool cal_table_normalise(CalTable& table);

// True if [table] is already normalised and valid.
bool cal_table_valid(const CalTable& table);

// Maps a raw count through a VALID table: linear interpolation between the
// neighbouring points, and linear extrapolation from the first or last
// segment outside the calibrated span. Rounds to the nearest integer.
int32_t cal_table_map(const CalTable& table, int32_t raw);

}  // namespace tt
