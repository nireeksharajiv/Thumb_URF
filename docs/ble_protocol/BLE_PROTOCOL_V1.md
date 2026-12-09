# ThumbTrace BLE Protocol v1 (`TT1`)

Status: **approved specification, not yet verified on physical hardware.**

This document is the single source of truth for the glove firmware
(`firmware/thumbtrace_glove/`) and the Flutter decoder
(`lib/services/ble/thumbtrace_v1_decoder.dart`). Both are tested against the
shared vectors in [`tt1_test_vectors.txt`](tt1_test_vectors.txt).

## 1. Transport (unchanged)

| Item | Value |
|---|---|
| Advertised device name | `ThumbTrace Glove` |
| Service UUID | `0000ffe0-0000-1000-8000-00805f9b34fb` |
| Characteristic UUID | `0000ffe1-0000-1000-8000-00805f9b34fb` (notify) |
| Direction | Glove → app only. v1 defines no app → glove commands. |
| Encoding | ASCII text (a subset of UTF-8) |

The UUIDs and name are those already used by the app; there is no technical
reason to change them.

**MTU.** On Android, `flutter_blue_plus` 2.3.x requests a 512-byte MTU on
connect; iOS negotiates its own. The firmware splits each line into
notifications of at most `negotiated MTU − 3` bytes (20 bytes if the MTU is
unknown). Receivers MUST NOT assume one notification equals one line.

## 2. Packet framing

One sample = one line:

```
TT1,<seq>,<t_ms>,<ip_raw>,<mcp_raw>,<fsr_raw>,<ip_ddeg>,<mcp_ddeg>,<force_mN>,<ax_mg>,<ay_mg>,<az_mg>,<gx_ddps>,<gy_ddps>,<gz_ddps>,<flags>*<crc>\n
```

- Exactly **16 comma-separated fields** before `*`, the first being `TT1`.
- `*` is followed by exactly **4 uppercase hex digits** (CRC) and `\n` (0x0A).
- Receivers ignore one `\r` immediately before `\n`. Senders emit `\n` only.
- **Maximum line length: 128 bytes including `\n`.** The longest valid v1
  line is 105 bytes.
- No spaces anywhere. No other characters are permitted.

### CRC

CRC-16/CCITT-FALSE: polynomial `0x1021`, initial value `0xFFFF`, no input or
output reflection, final XOR `0x0000`. Check value: `CRC("123456789") = 0x29B1`.

The CRC covers every byte from the `T` of `TT1` up to, **not including**, the
`*`. It is written as 4 uppercase hex digits, most significant first.

BLE already protects each over-the-air packet with its own CRC; this CRC
detects corruption introduced when fragments are reassembled (for example a
dropped or spliced fragment).

## 3. Fields

| # | Name | Grammar | Range | Unit / meaning | Empty allowed |
|---|---|---|---|---|---|
| 1 | header | `TT1` | — | Magic `TT` + protocol major version `1` | no |
| 2 | `seq` | uint | 0–65535 | Packet sequence number | no |
| 3 | `t_ms` | uint | 0–4294967295 | Glove milliseconds since boot **when the sample was taken** | no |
| 4 | `ip_raw` | uint | 0–4095 | IP flex sensor, raw 12-bit ADC count | only if flag bit 1 = 0 |
| 5 | `mcp_raw` | uint | 0–4095 | MCP flex sensor, raw 12-bit ADC count | only if flag bit 2 = 0 |
| 6 | `fsr_raw` | uint | 0–4095 | FSR, raw 12-bit ADC count | only if flag bit 3 = 0 |
| 7 | `ip_ddeg` | int | −9999–9999 | Calibrated IP joint angle, **0.1 °** | see §4 |
| 8 | `mcp_ddeg` | int | −9999–9999 | Calibrated MCP joint angle, **0.1 °** | see §4 |
| 9 | `force_mN` | uint | 0–999999 | Calibrated thumb-tip force, **mN** | see §4 |
| 10–12 | `ax_mg`, `ay_mg`, `az_mg` | int | −32768–32767 | MPU6050 acceleration, **milli-g**, sensor axes | only if flag bit 0 = 0 |
| 13–15 | `gx_ddps`, `gy_ddps`, `gz_ddps` | int | −32768–32767 | MPU6050 angular rate, **0.1 °/s**, sensor axes | only if flag bit 0 = 0 |
| 16 | `flags` | 2 hex | `00`–`7F` | Validity bits (§4), uppercase | no |

Integer grammar (strict, to catch corruption):

- `uint` = `0` or `[1-9][0-9]*` (no sign, no leading zeros).
- `int` = `uint` or `-[1-9][0-9]*` (`-0` is invalid).
- **Missing value** = empty field (`,,`). Missing is never written as `0`,
  `NaN` or any placeholder.

Numeric precision is fixed by the units: 0.1 ° for angles, 1 mN for force,
1 mg for acceleration, 0.1 °/s for angular rate. No floating-point text.

The ranges above are **format bounds** only. They are not sensor ranges; the
actual ranges depend on the hardware and calibration (see the wiring table).

## 4. Validity flags

| Bit | Mask | Name | Set when |
|---|---|---|---|
| 0 | `0x01` | `IMU_OK` | The MPU6050 read for this sample succeeded |
| 1 | `0x02` | `IP_ADC_OK` | The IP flex ADC value passed the firmware health check |
| 2 | `0x04` | `MCP_ADC_OK` | The MCP flex ADC value passed the firmware health check |
| 3 | `0x08` | `FSR_ADC_OK` | The FSR ADC value passed the firmware health check |
| 4 | `0x10` | `FLEX_CALIBRATED` | Valid stored calibration exists for **both** flex sensors |
| 5 | `0x20` | `FSR_CALIBRATED` | Valid stored calibration exists for the FSR |
| 6 | `0x40` | `IMU_SATURATED` | Any accelerometer or gyroscope axis is at full scale |
| 7 | `0x80` | reserved | MUST be 0 in v1 |

Field presence rules (a packet violating them is malformed):

- `ip_raw` present ⇔ bit 1; `mcp_raw` ⇔ bit 2; `fsr_raw` ⇔ bit 3.
- All six IMU fields present ⇔ bit 0.
- `ip_ddeg` present ⇔ bits 4 **and** 1; `mcp_ddeg` ⇔ bits 4 **and** 2.
- `force_mN` present ⇔ bits 5 **and** 3.

The glove never sends a calibrated value without valid calibration, and the
app never derives one from raw counts.

**Recording rule (app).** A packet becomes a recorded reading only if bits
0–5 are all set and bit 6 is clear. Otherwise it is rejected with a reason
(for example "Glove connected but not calibrated").

## 5. Sequence numbers

- `seq` starts at 0 after boot, increments by 1 for every packet sent and
  wraps 65535 → 0. A sample is never sent twice.
- Let `d = (seq − prev_seq) mod 65536` and `dt = (t_ms − prev_t_ms) mod 2³²`.
  "Time went backwards" means `dt ≥ 2³¹`, measured as `back = 2³² − dt` ms.

| Condition | Receiver action |
|---|---|
| `d = 0` | Reject: duplicate packet |
| time backwards, `back ≤ 1000` ms and seq behind by 1–1000 | Reject: out-of-order packet |
| time backwards otherwise | Glove restart: reset tracking, accept, re-anchor clock, report |
| time not backwards, `dt = 0` | Reject: timestamp did not advance |
| time forwards, `1 ≤ d ≤ 32767` | Accept; `d − 1` packets were lost (reported, not filled in) |
| time forwards, `d > 32767` | Reject: inconsistent sequence |

The receiver resets tracking whenever monitoring starts or resumes, so packets
skipped while paused are not reported as lost.

## 6. Timestamps

`t_ms` is the sample time on the glove clock. The receiver maps it to UTC:

- The first accepted packet anchors `t_ms` to the phone's receive time.
- Later readings get `anchor_time + (t_ms − anchor_t_ms)`, preserving the
  glove's true sample spacing even when notifications arrive in bursts.
- If that differs from the receive time by more than **1000 ms**, the clock
  is re-anchored to the receive time (the result is kept strictly increasing).
- `t_ms` wraps after about 49.7 days; differences are computed modulo 2³².

## 7. Timing

| Item | v1 value |
|---|---|
| Sensor sampling | 100 Hz (fixed schedule on the glove) |
| BLE transmission | 20 Hz: each packet carries the latest complete sample |
| Packets sent only while | a client has enabled notifications |

## 8. Fragmentation and buffering (receiver)

- Text is appended to a buffer until `\n`; each complete line is decoded.
- A partial line is discarded if no further fragment arrives within
  **250 ms**, or if the buffer would exceed **128 bytes** without `\n`. After
  an overflow the receiver discards input up to the next `\n`.
- A discarded partial line is reported as rejected; it is never repaired.
- One notification may contain several lines, or the end of one and the start
  of the next.

## 9. Mapping to the app's `SensorReading`

| `SensorReading` | Source | Note |
|---|---|---|
| `timestamp` | §6 | UTC |
| `ipAngle` (°) | `ip_ddeg / 10` | Glove-calibrated |
| `mcpAngle` (°) | `mcp_ddeg / 10` | Glove-calibrated |
| `force` (N) | `force_mN / 1000` | Glove-calibrated |
| `angularVelocity` (°/s) | `sign × g<axis> / 10` | `axis` and `sign` are **app configuration** that depends on the MPU6050's physical mounting; Hardware Mode rejects readings until they are set |
| `motionMagnitude` (g) | `abs(sqrt(ax² + ay² + az²) − 1 g)` | See below |

**Motion magnitude** is an *acceleration-derived motion indicator*: the
deviation of the total measured acceleration from 1 g. It is not a direct
measurement of thumb movement or of biomechanical stress, it does not separate
gravity by orientation, and it must not be used to claim validated wear
prediction.

**Negative angles.** The protocol can carry negative calibrated angles (for
example hyperextension), but `SensorReading` requires non-negative angles, so
the app rejects such readings rather than altering them.

Raw ADC counts and the three-axis IMU values are validated but not stored,
because the session data model has no fields for them.

## 10. Version compatibility

- The header carries the major version. The app accepts `TT1` only. A packet
  whose header is `TT` followed by other digits is rejected as
  "unsupported protocol version"; anything else is rejected as malformed.
- Any change to field count, order, units or flag meaning requires a new major
  version (`TT2`). v1 has no minor versions and no optional trailing fields.

## 11. Example

```
TT1,1523,98234,2311,1874,512,452,318,1250,12,-985,140,-153,820,41,3F*4292
```

(The CRC for this and other lines is in the test vectors file.)
