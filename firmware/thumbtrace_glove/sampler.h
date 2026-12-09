// Sampling and timing: a FreeRTOS task reads every sensor on a fixed
// TT_SAMPLE_RATE_HZ schedule (vTaskDelayUntil, no blocking delays) and
// publishes the latest sample. It never touches BLE.
#pragma once

#include "glove_sample.h"

namespace sampler {

void begin();

// Copy of the most recent sample (id == 0 before the first sample).
GloveSample latest();

// Samples that started after their scheduled tick (debugging counter).
uint32_t overrunCount();

}  // namespace sampler
