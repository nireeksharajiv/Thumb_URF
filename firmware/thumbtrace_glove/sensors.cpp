#include "sensors.h"

#include <Arduino.h>

#include "config.h"

namespace sensors {

AnalogSensor ipFlex("ip", TT_PIN_IP_FLEX, TT_IP_FLEX_ADC_VALID_MIN,
                    TT_IP_FLEX_ADC_VALID_MAX);
AnalogSensor mcpFlex("mcp", TT_PIN_MCP_FLEX, TT_MCP_FLEX_ADC_VALID_MIN,
                     TT_MCP_FLEX_ADC_VALID_MAX);
AnalogSensor fsr("fsr", TT_PIN_FSR, TT_FSR_ADC_VALID_MIN, TT_FSR_ADC_VALID_MAX);

void begin() {
  analogReadResolution(12);
  ipFlex.begin();
  mcpFlex.begin();
  fsr.begin();
}

}  // namespace sensors
