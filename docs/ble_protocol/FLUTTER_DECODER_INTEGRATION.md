# Flutter decoder integration (protocol v1)

## Data flow

```
Glove notification (UTF-8 text fragment)
  → BleSensorService.incomingData            (transport, unchanged)
  → BleSensorDataSource                       (Hardware Mode source)
      → BleLineFramer                         (reassemble "\n"-terminated lines)
      → ThumbTraceV1Decoder                   (validate, track, map)
          → parseTt1Line                      (structure, CRC, flags)
  → MonitoringController → session readings → repository
```

Wired in `lib/application/app_navigation_shell.dart`:

```dart
BleSensorDataSource(
  bleService: _bleService,
  decoder: ThumbTraceV1Decoder(flexionAxis: kThumbFlexionGyroAxis),
  framer: BleLineFramer(),
)
```

## Files

| File | Role |
|---|---|
| `lib/services/ble/ble_line_framer.dart` | Fragment reassembly, 250 ms fragment timeout, 128-byte limit, resync after overflow |
| `lib/services/ble/thumbtrace_v1_packet.dart` | Stateless line parser and CRC; reject codes match the shared test vectors |
| `lib/services/ble/thumbtrace_v1_decoder.dart` | Sequence/clock tracking and mapping to `SensorReading` |
| `lib/services/ble/glove_hardware_config.dart` | `kThumbFlexionGyroAxis` (currently `null`) |
| `lib/services/ble/ble_reading_decoder.dart` | Decoder interface (`decode`, `reset`) and `buildValidatedReading` |
| `lib/services/ble/ble_sensor_data_source.dart` | Applies framer and decoder; counts accepted, rejected and lost packets |

## What is accepted

A packet becomes a recorded reading only if it parses (header `TT1`, CRC,
16 fields, grammar, ranges, reserved flag clear, presence rules), passes
sequence/time tracking, has every sensor healthy, reports flex **and** FSR
calibration, is not IMU-saturated, the flexion axis is configured, and both
angles are non-negative. Everything else is rejected with a reason shown on
the Monitor and Device screens. Nothing is repaired, defaulted or derived
from raw ADC counts.

## Enabling Hardware Mode recordings

Two conditions remain before any real reading can be recorded:

1. **Glove calibration** — run and save the procedure in
   `docs/firmware/FIRMWARE_SETUP.md`.
2. **Flexion axis** — determine it with the orientation check in
   `docs/hardware/HARDWARE_TEST_CHECKLIST.md`, then set e.g.
   `const ThumbFlexionGyroAxis? kThumbFlexionGyroAxis =
   ThumbFlexionGyroAxis(ImuAxis.y, sign: -1);`

## Known limitations

- `SensorReading` cannot hold negative angles, so hyperextension readings are
  rejected.
- Raw ADC and three-axis IMU values are validated but not stored (no columns
  in the session data model).
- Sessions do not record whether they came from Demo or Hardware Mode.
- `motionMagnitude` is an acceleration-derived motion indicator
  (`abs(|a| − 1 g)`), not a measurement of thumb movement or biomechanical
  stress.

## Changing the protocol

Update `BLE_PROTOCOL_V1.md` (or create v2), regenerate
`tt1_test_vectors.txt`, then update the firmware (`tt_protocol.cpp`) and the
parser together. Both test suites read the same vectors file.
