#include "analog_sensor.h"

#include <Arduino.h>

#include "config.h"

AnalogSensor::AnalogSensor(const char* name, int pin, uint16_t validMin,
                           uint16_t validMax)
    : name_(name), pin_(pin), validMin_(validMin), validMax_(validMax) {}

void AnalogSensor::begin() {
  pinMode(pin_, INPUT);
  // 11 dB attenuation gives the widest input range. Whether it suits the
  // divider's output voltage must be confirmed with the hardware team.
  analogSetPinAttenuation(pin_, ADC_11db);
}

AnalogResult AnalogSensor::read() {
  uint32_t sum = 0;
  for (int i = 0; i < TT_ADC_OVERSAMPLE; ++i) sum += analogRead(pin_);
  const uint16_t raw = static_cast<uint16_t>(
      (sum + TT_ADC_OVERSAMPLE / 2) / TT_ADC_OVERSAMPLE);
  AnalogResult r;
  r.raw = raw > 4095 ? 4095 : raw;
  r.ok = raw <= 4095 && raw >= validMin_ && raw <= validMax_;
  return r;
}
