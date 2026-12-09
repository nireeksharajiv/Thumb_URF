# ThumbTrace glove — sensor wiring and pin assignment

Status: **no wiring has been verified.** This table lists only what is
confirmed; every unknown value is marked as required. Do not fill it in from
example projects, datasheet demo circuits or guesses — copy values only from
the actual glove build, and record who verified them and when.

## Confirmed

| Item | Source |
|---|---|
| Controller: an ESP32 (exact board/module unknown) | README |
| Motion sensor: MPU6050 (I²C) | README |
| IP joint flex sensor | README |
| MCP joint flex sensor | README |
| Thumb-tip FSR | README |
| BLE name `ThumbTrace Glove`, service `0000ffe0-…`, characteristic `0000ffe1-…` | App source (`lib/services/ble/ble_protocol.dart`) |

## Pin assignment (all REQUIRED — not verified)

| Signal | Firmware setting (`hardware_config.h`) | GPIO | Verified by / date |
|---|---|---|---|
| IP flex sensor (analogue) | `TT_PIN_IP_FLEX` | **required** | |
| MCP flex sensor (analogue) | `TT_PIN_MCP_FLEX` | **required** | |
| FSR (analogue) | `TT_PIN_FSR` | **required** | |
| MPU6050 SDA | `TT_PIN_I2C_SDA` | **required** | |
| MPU6050 SCL | `TT_PIN_I2C_SCL` | **required** | |
| MPU6050 I²C address | `TT_MPU6050_I2C_ADDRESS` | **required** (0x68 if AD0 low, 0x69 if high) | |
| MPU6050 INT | not used by the firmware | — | |
| Board / module | `TT_BOARD_NAME` | **required** | |

The firmware does not compile until every required value is set.

## Electrical details (all REQUIRED — not verified)

| Item | Needed for | Value |
|---|---|---|
| Flex sensor part numbers and lengths | Expected resistance range | **required** |
| Flex divider resistor values and topology | Expected ADC range; health window | **required** |
| FSR part number and active area | Force range | **required** |
| FSR divider resistor and topology | Expected ADC range; health window | **required** |
| Sensor supply voltage | ADC attenuation choice (firmware uses 11 dB) | **required** |
| Normal ADC range per channel | `TT_*_ADC_VALID_MIN/MAX` (fault detection) | **required** (optional for building; without it faults are not detected) |
| I²C pull-up resistors | I²C clock (firmware uses 400 kHz) | **required** |
| Battery and regulator | ADC reference stability | **required** |
| MPU6050 mounting position and axis orientation | App gyro flexion axis (`kThumbFlexionGyroAxis`) | **required** |
| Calibration equipment (goniometer, reference masses) | Calibration procedure | **required** |

## Constraints to respect when assigning pins

- Analogue sensors should use **ADC1** channels. On the classic ESP32, ADC2
  is shared with the radio driver. Which GPIOs are ADC1 depends on the exact
  ESP32 variant, so it must be checked against that variant's datasheet.
- Avoid the variant's strapping and flash pins.
- The MPU6050 module's I²C address depends on its AD0 pin wiring.
