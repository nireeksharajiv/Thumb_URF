// The three analogue sensors: IP flex, MCP flex and thumb-tip FSR.
#pragma once

#include "analog_sensor.h"

namespace sensors {

extern AnalogSensor ipFlex;
extern AnalogSensor mcpFlex;
extern AnalogSensor fsr;

void begin();

}  // namespace sensors
