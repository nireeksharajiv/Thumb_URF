/// Configurable engineering thresholds for the movement detection algorithm.
///
/// **Provisional research parameters.** None of these values is clinically
/// validated. They were chosen so the deterministic Demo Mode signal produces
/// plausible event counts, and they must be re-evaluated against real glove
/// recordings. Adjust as needed during prototype evaluation.
///
/// Flex-sensor thresholds are expressed as angular *rates* (°/s) computed
/// from the elapsed time between consecutive readings, so detection behaves
/// the same at 10 Hz (Demo Mode), 20 Hz or 100 Hz (glove) sampling.
abstract final class MovementDetectionConfig {
  // ── Angle-change-rate triggers (flex sensors) ───────────────────────────

  /// Minimum IP joint angle change rate (°/s) for the flex signal to
  /// contribute to movement detection.
  ///
  /// 80 °/s equals the previous per-sample rule of 8° per 100 ms Demo Mode
  /// sample, so Demo Mode results are unchanged at its native rate.
  static const double ipAngleRateDegPerSec = 80.0;

  /// Minimum MCP joint angle change rate (°/s); 60 °/s equals the previous
  /// 6° per 100 ms rule.
  static const double mcpAngleRateDegPerSec = 60.0;

  /// Reference interval used only to convert legacy per-sample thresholds
  /// (degrees per reading) into rates: rate = degrees / referenceInterval.
  static const Duration legacySampleInterval = Duration(milliseconds: 100);

  /// Legacy per-sample IP threshold (°), kept for reference and conversion.
  static const double ipAngleChangeDeg = 8.0;

  /// Legacy per-sample MCP threshold (°), kept for reference and conversion.
  static const double mcpAngleChangeDeg = 6.0;

  // ── IMU confirmation triggers ────────────────────────────────────────────

  /// Minimum absolute angular velocity (°/s) from the MPU6050 required for
  /// the IMU signal to confirm movement.
  static const double angularVelocityDegPerSec = 15.0;

  /// Minimum motion magnitude (g) from the MPU6050 required for the IMU
  /// signal to confirm movement.
  static const double motionMagnitudeG = 0.30;

  // ── Temporal gating ─────────────────────────────────────────────────────

  /// A movement event must span at least this long to be counted.
  /// Short transients (sensor noise, micro-vibrations) are excluded.
  static const Duration minimumMovementDuration = Duration(milliseconds: 200);

  /// After the last active reading, wait at least this long before closing
  /// a movement event. Prevents a single continuous gesture from being split
  /// into multiple events due to brief inter-peak lulls.
  static const Duration movementEndDebounce = Duration(milliseconds: 300);

  /// Largest gap between consecutive readings that is treated as continuous
  /// data. A longer gap (dropped packets, a stalled connection, a pause)
  /// closes any open movement and is never integrated by exposure metrics.
  ///
  /// 500 ms is five Demo Mode samples or ten 20 Hz glove notifications.
  static const Duration maxReadingGap = Duration(milliseconds: 500);
}
