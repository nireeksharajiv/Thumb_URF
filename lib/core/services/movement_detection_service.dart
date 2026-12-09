import '../models/sensor_reading.dart';
import 'movement_detection_config.dart';

/// A completed, counted movement event (timestamps of the first and last
/// active readings).
class DetectedMovement {
  const DetectedMovement(this.start, this.end);

  final DateTime start;
  final DateTime end;

  Duration get duration => end.difference(start);
}

/// Analyses a stream of [SensorReading]s and identifies repetitive thumb
/// movement events.
///
/// This is the single movement detector used by both live monitoring and
/// saved-session analytics, so live counts and analysis counts agree.
///
/// ## Detection logic
/// For each pair of consecutive readings separated by `dt` (with
/// `0 < dt <= maxReadingGap`), the later reading is *active* when **both**:
///
/// 1. The flex-sensor rate crosses a threshold:
///    `|ΔipAngle| / dt >= ipAngleRateDegPerSec`
///    OR `|ΔmcpAngle| / dt >= mcpAngleRateDegPerSec`
///
/// 2. The IMU signal confirms motion:
///    `|angularVelocity| >= angularVelocityDegPerSec`
///    OR `motionMagnitude >= motionMagnitudeG`
///
/// Using rates (not per-sample deltas) makes detection independent of the
/// sampling rate.
///
/// ## Gaps, pauses and ordering
/// - A reading with `dt <= 0` (duplicate or out-of-order) is ignored.
/// - A gap larger than `maxReadingGap` closes any open event at its last
///   active reading and restarts from the new reading as a fresh baseline;
///   no movement is inferred across the gap.
/// - [markStopped] (called on pause and stop) does the same.
///
/// ## Event lifecycle
/// - Movement **starts** on the first active reading after a resting period.
/// - Movement **ends** once no active reading arrives for `movementEndDebounce`
///   (timestamp-based — no wall-clock timers).
/// - A completed event is counted only if it lasts at least
///   `minimumMovementDuration`.
///
/// All thresholds are provisional research parameters (see
/// [MovementDetectionConfig]); none is clinically validated.
///
/// **This is a biomechanical movement detector — not a medical diagnostic
/// instrument.**
class MovementDetectionService {
  /// Creates a detector.
  ///
  /// Flex thresholds may be given as rates ([ipAngleRateDegPerSec],
  /// [mcpAngleRateDegPerSec]) or, for backward compatibility, as legacy
  /// per-sample degrees ([ipAngleChangeDeg], [mcpAngleChangeDeg]), which are
  /// converted to rates using [MovementDetectionConfig.legacySampleInterval].
  /// A rate takes precedence when both are given.
  MovementDetectionService({
    double? ipAngleRateDegPerSec,
    double? mcpAngleRateDegPerSec,
    double? ipAngleChangeDeg,
    double? mcpAngleChangeDeg,
    double? angularVelocityDegPerSec,
    double? motionMagnitudeG,
    Duration? minimumMovementDuration,
    Duration? movementEndDebounce,
    Duration? maxReadingGap,
  }) : ipRateThreshold =
           ipAngleRateDegPerSec ??
           (ipAngleChangeDeg != null
               ? legacyDegreesToRate(ipAngleChangeDeg)
               : MovementDetectionConfig.ipAngleRateDegPerSec),
       mcpRateThreshold =
           mcpAngleRateDegPerSec ??
           (mcpAngleChangeDeg != null
               ? legacyDegreesToRate(mcpAngleChangeDeg)
               : MovementDetectionConfig.mcpAngleRateDegPerSec),
       angularVelocityThreshold =
           angularVelocityDegPerSec ??
           MovementDetectionConfig.angularVelocityDegPerSec,
       motionMagnitudeThreshold =
           motionMagnitudeG ?? MovementDetectionConfig.motionMagnitudeG,
       minimumDuration =
           minimumMovementDuration ??
           MovementDetectionConfig.minimumMovementDuration,
       debounce =
           movementEndDebounce ?? MovementDetectionConfig.movementEndDebounce,
       maxGap = maxReadingGap ?? MovementDetectionConfig.maxReadingGap;

  /// Converts a legacy per-sample threshold (degrees per reading) to °/s.
  static double legacyDegreesToRate(double degrees) =>
      degrees /
      (MovementDetectionConfig.legacySampleInterval.inMicroseconds / 1e6);

  // ── Effective thresholds ──────────────────────────────────────────────────

  final double ipRateThreshold;
  final double mcpRateThreshold;
  final double angularVelocityThreshold;
  final double motionMagnitudeThreshold;
  final Duration minimumDuration;
  final Duration debounce;
  final Duration maxGap;

  // ── Internal state ───────────────────────────────────────────────────────

  SensorReading? _previousReading;
  bool _isMoving = false;
  DateTime? _movementStart;
  DateTime? _lastActiveTimestamp;
  int _movementCount = 0;
  DateTime? _sessionStart;
  DateTime? _latestTimestamp;
  final List<DetectedMovement> _events = [];

  // ── Public interface ─────────────────────────────────────────────────────

  /// Whether the thumb is currently in an active movement phase.
  bool get isMoving => _isMoving;

  /// Total completed movement events since [reset] was last called.
  int get movementCount => _movementCount;

  /// Completed, counted movement events in chronological order.
  List<DetectedMovement> get completedMovements => List.unmodifiable(_events);

  /// Duration of the ongoing movement event, or [Duration.zero] when resting.
  ///
  /// Based on sensor timestamps (deterministic in tests).
  Duration get currentMovementDuration {
    if (!_isMoving || _movementStart == null || _lastActiveTimestamp == null) {
      return Duration.zero;
    }
    return _lastActiveTimestamp!.difference(_movementStart!);
  }

  /// Movement frequency over the span of reading timestamps since [reset],
  /// in movements per minute. Callers that know about pauses should divide
  /// [movementCount] by active time instead (as the monitoring controller
  /// and the analysis service do).
  double get movementsPerMinute {
    final start = _sessionStart;
    final latest = _latestTimestamp;
    if (start == null || latest == null || _movementCount == 0) return 0;
    final elapsedMs = latest.difference(start).inMilliseconds;
    if (elapsedMs < 1) return 0;
    final minutes = elapsedMs / Duration.millisecondsPerMinute;
    return _movementCount / minutes;
  }

  // ── Lifecycle ────────────────────────────────────────────────────────────

  /// Resets all counters and internal state for a new monitoring session.
  void reset() {
    _previousReading = null;
    _isMoving = false;
    _movementStart = null;
    _lastActiveTimestamp = null;
    _movementCount = 0;
    _sessionStart = null;
    _latestTimestamp = null;
    _events.clear();
  }

  /// Closes any open movement event without waiting for the debounce period
  /// and forgets the previous reading, so no angle change is inferred across
  /// the stop/pause boundary.
  void markStopped() {
    if (_isMoving) {
      _closeMovementEvent(_lastActiveTimestamp);
    }
    _previousReading = null;
  }

  /// Processes one [SensorReading] from the sensor data source.
  void processReading(SensorReading reading) {
    final prev = _previousReading;
    if (prev != null && !reading.timestamp.isAfter(prev.timestamp)) {
      // Duplicate or out-of-order reading: no valid interval.
      return;
    }

    _sessionStart ??= reading.timestamp;
    _latestTimestamp = reading.timestamp;

    if (prev == null) {
      // Need at least two readings to compute an angle-change rate.
      _previousReading = reading;
      return;
    }

    final dt = reading.timestamp.difference(prev.timestamp);
    if (dt > maxGap) {
      // Data gap: close at the last active reading, start a fresh baseline.
      markStopped();
      _previousReading = reading;
      return;
    }
    _previousReading = reading;

    final active = _isReadingActive(reading, prev, dt);

    if (active) {
      _lastActiveTimestamp = reading.timestamp;
      if (!_isMoving) {
        _movementStart = reading.timestamp;
        _isMoving = true;
      }
    } else if (_isMoving) {
      // Debounce: close the event only after sustained inactivity.
      final sinceActive = reading.timestamp.difference(_lastActiveTimestamp!);
      if (sinceActive >= debounce) {
        _closeMovementEvent(_lastActiveTimestamp);
      }
    }
  }

  // ── Private helpers ───────────────────────────────────────────────────────

  bool _isReadingActive(
    SensorReading reading,
    SensorReading previous,
    Duration dt,
  ) {
    final seconds = dt.inMicroseconds / 1e6;
    final ipRate = (reading.ipAngle - previous.ipAngle).abs() / seconds;
    final mcpRate = (reading.mcpAngle - previous.mcpAngle).abs() / seconds;
    // Small tolerance so exact threshold values are not lost to rounding.
    const eps = 1e-9;
    final flexSignal =
        ipRate + eps >= ipRateThreshold || mcpRate + eps >= mcpRateThreshold;

    final imuSignal =
        reading.angularVelocity.abs() >= angularVelocityThreshold ||
        reading.motionMagnitude >= motionMagnitudeThreshold;

    return flexSignal && imuSignal;
  }

  void _closeMovementEvent(DateTime? endTimestamp) {
    final start = _movementStart;
    final end = endTimestamp;
    if (start != null && end != null) {
      if (end.difference(start) >= minimumDuration) {
        _movementCount++;
        _events.add(DetectedMovement(start, end));
      }
    }
    _isMoving = false;
    _movementStart = null;
    _lastActiveTimestamp = null;
  }
}
