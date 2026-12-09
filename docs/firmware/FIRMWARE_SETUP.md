# ThumbTrace glove firmware — setup guide

Firmware: `firmware/thumbtrace_glove/` (Arduino sketch layout).
Protocol: [`docs/ble_protocol/BLE_PROTOCOL_V1.md`](../ble_protocol/BLE_PROTOCOL_V1.md).

Status: **written to the approved specification but not yet built for or run
on an ESP32.** The hardware-independent modules (`tt_protocol`,
`calibration_table`, `packet_assembly`) compile on a PC with
`-Wall -Wextra -Werror`; see "Host tests" below.

## 1. Architecture

| Module | Responsibility |
|---|---|
| `imu_mpu6050` | MPU6050 over I²C: ±4 g, ±500 °/s, ~44 Hz DLPF, 100 Hz; converts to milli-g and 0.1 °/s; flags saturation and read failures |
| `analog_sensor` + `sensors` | IP flex, MCP flex and FSR acquisition (three `AnalogSensor` instances): averaged raw 12-bit counts plus optional health window |
| `calibration` (+ `calibration_table`) | Per-glove piecewise-linear tables stored in flash (NVS). No defaults: uncalibrated until a procedure is saved |
| `sampler` | FreeRTOS task, fixed 100 Hz schedule (`vTaskDelayUntil`), publishes the latest raw sample. Never touches BLE |
| `packet_assembly` | Sample + calibration → protocol packet and validity flags |
| `tt_protocol` | Line format and CRC-16/CCITT-FALSE |
| `ble_link` | GATT server (unchanged name/UUIDs), 20 Hz transmit task, splits lines to the negotiated MTU, re-advertises after disconnect |
| `console` | USB serial: status, packet mirroring, calibration commands |

Sensor acquisition and BLE transmission run in separate tasks; the transmit
task only copies the latest sample, so BLE timing cannot delay sampling.
There are no blocking delays in either task.

## 2. Toolchain

The toolchain has not been chosen by the hardware team. The sketch targets
the **Arduino core for ESP32 (Espressif)** and uses only libraries bundled
with it (`Wire`, `Preferences`, ESP32 `BLE`). It has not been compiled
against a specific core version; confirm the build with the version you use.

1. Install Arduino IDE 2 and the "esp32 by Espressif Systems" board package.
2. Open `firmware/thumbtrace_glove/thumbtrace_glove.ino`.
3. Select the exact board the glove uses.

## 3. Hardware configuration (required)

Edit `firmware/thumbtrace_glove/hardware_config.h` and set every required
value from the verified build ([wiring table](../hardware/WIRING_AND_PINS.md)).
Until then the build stops with `#error ... is not set`. This is intentional.

Optionally set the ADC health windows once the normal range of each divider
has been measured; otherwise the build warns that faults will not be detected.

## 4. Build, upload, first check

1. Upload the sketch.
2. Open the serial monitor at 115200 baud and type `status`.
3. Check: `MPU6050 WHO_AM_I: 0x68`; raw counts change when you bend each
   sensor and press the FSR; `sampler late wakes` stays near 0.

If WHO_AM_I is not 0x68, check the address, wiring and module. Some modules
sold as MPU6050 report a different value; the firmware treats that as "IMU
not OK" rather than assuming compatibility.

## 5. Calibration procedure

Calibration is done on the glove and stored in its flash. The app records
nothing until **both** flex sensors and the FSR have valid calibration.

Reference equipment and the exact procedure must be defined by the research
team. The commands below only capture and store points.

**Flex sensors** (repeat for `ip` and `mcp`):

1. Hold the joint still at an angle measured with a goniometer.
2. Type `cal ip add <measured degrees>` (e.g. `cal ip add 0`). The firmware
   averages 50 samples (0.5 s) and prints the raw count and its spread. A
   large min–max spread means the joint moved; repeat the point.
3. Repeat for at least one more angle (up to 8 points). Cover the full range
   of motion: outside the calibrated span the firmware extrapolates linearly.

**FSR:**

1. With no load, type `cal fsr add 0` (the zero-load point is required).
2. Apply known forces and add each in millinewtons:
   `mN = grams × 9.80665` (e.g. 100 g → `cal fsr add 981`).
3. FSRs are strongly non-linear; use several points across the range of
   interest. Readings below the zero-load point are reported as 0 mN.

**Save:** `cal save` validates every pending table (2–8 points, distinct
values, raw counts changing in one direction only, FSR zero point) and stores
it. Invalid tables are refused and nothing is saved. `cal show` lists the
result; `cal erase yes` removes all calibration.

Calibration quality (linearity, repeatability, drift, hysteresis) has **not**
been assessed. Record the procedure, equipment and date for every glove.

## 6. Verifying BLE output

- `packets on` mirrors every transmitted line to the serial monitor.
- With a generic BLE app (e.g. nRF Connect), connect to `ThumbTrace Glove`,
  enable notifications on `FFE1`, and check that lines arrive at about 20 Hz,
  each ending in `\n`, with incrementing `seq`.

## 7. Host tests

```
cd firmware/test_host
g++ -std=c++11 -Wall -Wextra -I../thumbtrace_glove host_test.cpp ../thumbtrace_glove/tt_protocol.cpp ../thumbtrace_glove/calibration_table.cpp ../thumbtrace_glove/packet_assembly.cpp -o host_test
./host_test ../../docs/ble_protocol/tt1_test_vectors.txt
```

They check the CRC, rebuild every VALID shared test vector byte-for-byte,
and test calibration tables and packet assembly. They do not test sensors,
BLE or timing on an ESP32.
