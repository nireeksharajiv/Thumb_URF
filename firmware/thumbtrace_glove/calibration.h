// Sensor calibration: stored per-glove calibration tables for the IP flex,
// MCP flex and FSR channels.
//
// There are NO default calibration constants. Until a calibration procedure
// has been run on the glove and saved, the channels are uncalibrated and
// packets carry no calibrated values (FLEX_CALIBRATED / FSR_CALIBRATED clear).
#pragma once

#include <Arduino.h>

#include "calibration_table.h"

namespace calibration {

enum Channel { IP = 0, MCP = 1, FSR = 2, CHANNEL_COUNT = 3 };

// Loads saved tables from flash. Invalid or corrupted entries are ignored.
void begin();

// Thread-safe copy of the active tables. valid[c] is false when channel c
// has no valid calibration.
void snapshot(tt::CalTable tables[CHANNEL_COUNT], bool valid[CHANNEL_COUNT]);

// ── Calibration session (serial console) ───────────────────────────────────
// Points are collected into a pending table and only take effect on save().

// Adds a point to the pending table. value: 0.1 deg (flex) or mN (FSR).
bool addPendingPoint(Channel c, int32_t raw, int32_t value, String& error);
void clearPending(Channel c);

// Validates every non-empty pending table, writes it to flash and activates
// it. Returns false (and changes nothing) if any pending table is invalid.
bool savePending(String& error);

// Erases all stored calibration; every channel becomes uncalibrated.
void eraseAll();

void print(Print& out);

const char* channelName(Channel c);

}  // namespace calibration
