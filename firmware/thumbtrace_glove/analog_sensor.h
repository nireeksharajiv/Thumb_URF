// Analogue sensor acquisition, shared by the IP flex, MCP flex and FSR
// channels (each is a separate AnalogSensor instance; see sensors.h).
//
// Returns raw 12-bit ADC counts only. Conversion to degrees or newtons is
// done by the calibration module and only with valid stored calibration.
#pragma once

#include <stdint.h>

struct AnalogResult {
  uint16_t raw;  // averaged 12-bit count, 0-4095
  bool ok;       // inside the configured health window
};

class AnalogSensor {
 public:
  AnalogSensor(const char* name, int pin, uint16_t validMin, uint16_t validMax);

  void begin();
  AnalogResult read();
  const char* name() const { return name_; }

 private:
  const char* name_;
  int pin_;
  uint16_t validMin_;
  uint16_t validMax_;
};
