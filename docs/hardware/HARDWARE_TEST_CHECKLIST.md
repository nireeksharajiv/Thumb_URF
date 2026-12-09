# ThumbTrace glove — hardware test checklist

None of these steps has been performed yet. Record date, glove ID, firmware
build, app build and tester for each run. A step passes only when observed
on the physical glove.

## A. Build and bench checks (serial monitor, 115200 baud)

- [ ] `hardware_config.h` filled from the verified wiring table; build succeeds
- [ ] `status` shows `WHO_AM_I: 0x68`
- [ ] At rest, accel magnitude ≈ 1000 mg; gyro values near 0
- [ ] Each flex raw count changes monotonically when that joint bends
- [ ] FSR raw count changes with pressure and returns when released
- [ ] `sampler late wakes` stays near 0 over 5 minutes with BLE connected
- [ ] (If health windows set) unplugging a sensor clears its `*_ADC_OK` flag

## B. MPU6050 orientation (required before Hardware Mode can record)

1. Mount the glove as worn and keep the hand still.
2. Type `packets on`, then flex only the thumb repeatedly.
3. Note which gyro field (`gx`, `gy`, `gz` = fields 13–15) changes most, and
   whether it goes **positive** during flexion.
4. Set `kThumbFlexionGyroAxis` in `lib/services/ble/glove_hardware_config.dart`
   to that axis, with `sign: -1` if flexion reads negative.
5. Repeat with two more wearers; the axis must be consistent.

- [ ] Axis and sign confirmed and recorded

## C. Calibration

- [ ] IP flex: ≥ 2 points across the range of motion, saved
- [ ] MCP flex: ≥ 2 points across the range of motion, saved
- [ ] FSR: zero-load point plus several reference masses, saved
- [ ] Repeat a reference angle and mass: reported value within the
      tolerance the research team specifies
- [ ] Power-cycle: `cal show` still lists the calibration

## D. BLE link (generic BLE app)

- [ ] Device `ThumbTrace Glove` advertised with service `FFE0`
- [ ] Notifications on `FFE1` arrive ≈ 20 per second as complete lines
- [ ] `seq` increments by 1; flags `3F` when healthy and calibrated
- [ ] Glove re-advertises after the client disconnects

## E. App, Hardware Mode

- [ ] Connect tab: "Connected"; Device page shows sensor-data status
- [ ] Uncalibrated glove: Monitor shows the "not calibrated" message, no
      readings, no session saved
- [ ] Calibrated glove, axis set: status "RECEIVING SENSOR DATA"; values move
      with the thumb; IP/MCP angles match the goniometer within tolerance
- [ ] Stop: session appears in Sessions and Analytics with the recorded data
- [ ] Switch the glove off mid-session: "Connection lost", monitoring paused;
      reconnect and Resume continues recording
- [ ] Reset the glove mid-session: app reports the restart, keeps recording
- [ ] Move the phone away to induce packet loss: lost-packet count shown
- [ ] Demo Mode still shows "SIMULATED DATA" and records simulated sessions
- [ ] 30-minute session: no stalls, memory and battery behaviour noted
- [ ] Android and iOS both tested (MTU differs)
