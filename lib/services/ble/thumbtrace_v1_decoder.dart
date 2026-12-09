import 'dart:math' as math;

import 'ble_reading_decoder.dart';
import 'glove_hardware_config.dart';
import 'thumbtrace_v1_packet.dart';

/// Production decoder for ThumbTrace protocol v1 (`TT1`).
///
/// Expects one complete line per call (use with `BleLineFramer`). It:
/// 1. validates the packet structure ([parseTt1Line]);
/// 2. tracks sequence numbers and the glove clock (spec sections 5 and 6);
/// 3. accepts a reading only if every sensor is healthy, the glove reports
///    valid calibration, the IMU is not saturated and the gyro flexion axis is
///    configured, then maps it to the app's existing `SensorReading`.
///
/// It never converts raw ADC counts into physical units and never fills in
/// missing packets.
class ThumbTraceV1Decoder implements BleReadingDecoder {
  ThumbTraceV1Decoder({
    this.flexionAxis,
    this.outOfOrderWindowMs = 1000,
    this.clockResyncThreshold = const Duration(milliseconds: 1000),
  });

  /// Gyro axis measuring thumb flexion; null until the mounting is confirmed.
  final ThumbFlexionGyroAxis? flexionAxis;

  /// Max backwards time step still treated as an out-of-order packet rather
  /// than a glove restart.
  final int outOfOrderWindowMs;

  /// Re-anchor the glove clock when it drifts this far from receive time.
  final Duration clockResyncThreshold;

  static const notCalibratedMessage =
      'Glove connected but not calibrated. Run the calibration procedure on '
      'the glove; no readings are recorded until it reports valid calibration.';
  static const orientationMissingMessage =
      'The glove motion sensor\'s mounting orientation is not configured in '
      'this app version, so angular velocity cannot be derived and no '
      'readings are recorded.';
  static const restartNotice =
      'The glove restarted; its clock was re-synchronised.';

  int? _prevSeq;
  int? _prevT;
  DateTime? _anchorTime;
  int? _anchorT;
  DateTime? _lastTimestamp;

  /// Times the glove clock was re-anchored after drifting (debugging counter).
  int clockResyncCount = 0;

  @override
  void reset() {
    _prevSeq = null;
    _prevT = null;
    _anchorTime = null;
    _anchorT = null;
    // _lastTimestamp is kept so readings stay strictly increasing.
  }

  @override
  BleDecodeResult decode(String payload, DateTime receivedAt) {
    final parsed = parseTt1Line(payload);
    final TtPacket p;
    switch (parsed) {
      case TtParseRejected(:final reason):
        return BleDecodeRejected(reason);
      case TtParsed(:final packet):
        p = packet;
    }

    // ── Sequence and clock tracking ────────────────────────────────────────
    var lost = 0;
    String? notice;
    final prevSeq = _prevSeq;
    final prevT = _prevT;
    if (prevSeq != null && prevT != null) {
      final d = (p.seq - prevSeq) & 0xFFFF;
      final dt = (p.tMs - prevT) & 0xFFFFFFFF;
      final timeBack = dt >= 0x80000000;
      if (d == 0) {
        return const BleDecodeRejected('Duplicate glove packet ignored.');
      }
      if (timeBack) {
        final backMs = 0x100000000 - dt;
        final behind = (prevSeq - p.seq) & 0xFFFF;
        if (backMs <= outOfOrderWindowMs && behind >= 1 && behind <= 1000) {
          return const BleDecodeRejected('Out-of-order glove packet ignored.');
        }
        // Glove restart: start tracking afresh from this packet.
        _anchorTime = null;
        _anchorT = null;
        notice = restartNotice;
      } else {
        if (dt == 0) {
          return const BleDecodeRejected(
            'Glove packet timestamp did not advance; packet ignored.',
          );
        }
        if (d > 32767) {
          return const BleDecodeRejected(
            'Glove packet sequence inconsistent with its timestamp; ignored.',
          );
        }
        lost = d - 1;
      }
    }
    _prevSeq = p.seq;
    _prevT = p.tMs;
    final timestamp = _mapTimestamp(p.tMs, receivedAt.toUtc());

    // ── Content: only healthy, calibrated, complete readings ───────────────
    if (!p.has(TtFlags.imuOk)) {
      return const BleDecodeRejected('Glove motion sensor (MPU6050) read failed.');
    }
    if (!p.has(TtFlags.ipAdcOk)) {
      return const BleDecodeRejected('Glove IP flex sensor reported a fault.');
    }
    if (!p.has(TtFlags.mcpAdcOk)) {
      return const BleDecodeRejected('Glove MCP flex sensor reported a fault.');
    }
    if (!p.has(TtFlags.fsrAdcOk)) {
      return const BleDecodeRejected('Glove force sensor (FSR) reported a fault.');
    }
    if (!p.has(TtFlags.flexCalibrated) || !p.has(TtFlags.fsrCalibrated)) {
      return const BleDecodeRejected(notCalibratedMessage);
    }
    if (p.has(TtFlags.imuSaturated)) {
      return const BleDecodeRejected(
        'Glove motion sensor at full scale; reading not recorded.',
      );
    }
    final axis = flexionAxis;
    if (axis == null) {
      return const BleDecodeRejected(orientationMissingMessage);
    }
    final ipDeg = p.ipDdeg! / 10;
    final mcpDeg = p.mcpDdeg! / 10;
    if (ipDeg < 0 || mcpDeg < 0) {
      return const BleDecodeRejected(
        'Negative joint angle (e.g. hyperextension) received; this app '
        'version cannot record negative angles.',
      );
    }

    final a = p.accelMg!;
    final g = p.gyroDdps!;
    final accelG = math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]) / 1000;
    final result = buildValidatedReading(
      timestamp: timestamp,
      ipAngle: ipDeg,
      mcpAngle: mcpDeg,
      force: p.forceMn! / 1000,
      angularVelocity: axis.sign * g[axis.axis.index] / 10,
      // Acceleration-derived motion indicator (spec section 9).
      motionMagnitude: (accelG - 1.0).abs(),
    );
    return switch (result) {
      BleDecodedReading(:final reading) =>
        BleDecodedReading(reading, lostBefore: lost, notice: notice),
      BleDecodeRejected() => result,
    };
  }

  DateTime _mapTimestamp(int tMs, DateTime receivedAt) {
    var anchorTime = _anchorTime;
    var anchorT = _anchorT;
    if (anchorTime == null || anchorT == null) {
      anchorTime = _anchorTime = receivedAt;
      anchorT = _anchorT = tMs;
    }
    final elapsed = (tMs - anchorT) & 0xFFFFFFFF;
    var ts = anchorTime.add(Duration(milliseconds: elapsed));
    if (ts.difference(receivedAt).abs() > clockResyncThreshold) {
      _anchorTime = receivedAt;
      _anchorT = tMs;
      ts = receivedAt;
      clockResyncCount++;
    }
    final last = _lastTimestamp;
    if (last != null && !ts.isAfter(last)) {
      ts = last.add(const Duration(microseconds: 1));
    }
    _lastTimestamp = ts;
    return ts;
  }
}
