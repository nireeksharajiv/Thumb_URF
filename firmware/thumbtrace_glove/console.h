// USB serial console for status and the calibration procedure.
// Non-blocking: call poll() from loop().
#pragma once

namespace console {

void begin();
void poll();

}  // namespace console
