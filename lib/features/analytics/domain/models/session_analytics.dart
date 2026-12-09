import 'package:flutter/foundation.dart';

/// Immutable domain model representing calculated biomechanical analytics
/// for a single monitoring session.
///
/// Contains aggregate session statistics derived from raw [SensorReading]s
/// and [MonitoringSession] metadata.
@immutable
class SessionAnalytics {
  const SessionAnalytics({
    required this.sessionId,
    required this.startTime,
    required this.endTime,
    required this.duration,
    required this.sampleCount,
    required this.movementCount,
    required this.movementsPerMinute,
    required this.averageIpAngle,
    this.minimumIpAngle,
    required this.maximumIpAngle,
    this.ipAngleExcursion,
    required this.averageMcpAngle,
    this.minimumMcpAngle,
    required this.maximumMcpAngle,
    this.mcpAngleExcursion,
    required this.averageForce,
    required this.peakForce,
    required this.averageAngularVelocity,
    this.peakAngularVelocity,
    required this.averageMotionMagnitude,
    this.peakMotionMagnitude,
    this.pausedDuration = Duration.zero,
  });

  /// Factory constructor for empty/zero-data sessions.
  factory SessionAnalytics.empty({
    required String sessionId,
    DateTime? startTime,
    DateTime? endTime,
    Duration? duration,
    int movementCount = 0,
  }) {
    final start = startTime ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final end = endTime ?? start;
    final dur = duration ?? end.difference(start);

    return SessionAnalytics(
      sessionId: sessionId,
      startTime: start,
      endTime: end,
      duration: dur < Duration.zero ? Duration.zero : dur,
      sampleCount: 0,
      movementCount: movementCount,
      movementsPerMinute: 0.0,
      averageIpAngle: 0.0,
      minimumIpAngle: null,
      maximumIpAngle: 0.0,
      ipAngleExcursion: null,
      averageMcpAngle: 0.0,
      minimumMcpAngle: null,
      maximumMcpAngle: 0.0,
      mcpAngleExcursion: null,
      averageForce: 0.0,
      peakForce: 0.0,
      averageAngularVelocity: 0.0,
      peakAngularVelocity: null,
      averageMotionMagnitude: 0.0,
      peakMotionMagnitude: null,
    );
  }

  final String sessionId;
  final DateTime startTime;
  final DateTime endTime;
  final Duration duration;
  final int sampleCount;
  final int movementCount;
  final double movementsPerMinute;

  // Interphalangeal (IP) Joint Metrics
  final double averageIpAngle;
  final double? minimumIpAngle;
  final double maximumIpAngle;
  final double? ipAngleExcursion;

  // Metacarpophalangeal (MCP) Joint Metrics
  final double averageMcpAngle;
  final double? minimumMcpAngle;
  final double maximumMcpAngle;
  final double? mcpAngleExcursion;

  // Thumb-tip Force Metrics (N)
  final double averageForce;
  final double peakForce;

  // Angular Velocity Metrics (°/s)
  final double averageAngularVelocity;
  final double? peakAngularVelocity;

  // Motion Magnitude Metrics
  final double averageMotionMagnitude;
  final double? peakMotionMagnitude;

  /// Paused time inside the session (zero for legacy sessions without
  /// pause records). [duration] is active monitoring time.
  final Duration pausedDuration;

  /// Whether raw sensor samples were available to compute these analytics.
  ///
  /// Minimums, excursions and peak angular velocity / motion magnitude can
  /// only be measured from samples; they are `null` (unavailable) when there
  /// are no readings, never estimated from session averages.
  bool get hasReadings => sampleCount > 0;

  static bool _close(double? a, double? b) {
    if (a == null || b == null) return a == b;
    return (a - b).abs() < 1e-6;
  }

  static String _fmt(double? v, int digits) =>
      v == null ? 'n/a' : v.toStringAsFixed(digits);

  Map<String, Object> toJson() => {
        'sessionId': sessionId,
        'startTime': startTime.toUtc().toIso8601String(),
        'endTime': endTime.toUtc().toIso8601String(),
        'durationMs': duration.inMilliseconds,
        'sampleCount': sampleCount,
        'movementCount': movementCount,
        'movementsPerMinute': movementsPerMinute,
        'averageIpAngle': averageIpAngle,
        'minimumIpAngle': ?minimumIpAngle,
        'maximumIpAngle': maximumIpAngle,
        'ipAngleExcursion': ?ipAngleExcursion,
        'averageMcpAngle': averageMcpAngle,
        'minimumMcpAngle': ?minimumMcpAngle,
        'maximumMcpAngle': maximumMcpAngle,
        'mcpAngleExcursion': ?mcpAngleExcursion,
        'averageForce': averageForce,
        'peakForce': peakForce,
        'averageAngularVelocity': averageAngularVelocity,
        'peakAngularVelocity': ?peakAngularVelocity,
        'averageMotionMagnitude': averageMotionMagnitude,
        'peakMotionMagnitude': ?peakMotionMagnitude,
        'pausedDurationMs': pausedDuration.inMilliseconds,
      };

  factory SessionAnalytics.fromJson(Map<String, Object?> json) {
    double readNum(String key) {
      final v = json[key];
      if (v is num) return v.toDouble();
      throw FormatException('Expected numeric value for "$key".');
    }

    double? readOptional(String key) {
      final v = json[key];
      return v is num ? v.toDouble() : null;
    }

    int readInt(String key) {
      final v = json[key];
      if (v is num) return v.toInt();
      throw FormatException('Expected integer value for "$key".');
    }

    final startStr = json['startTime']?.toString();
    final endStr = json['endTime']?.toString();
    if (startStr == null || endStr == null) {
      throw const FormatException('Missing startTime or endTime in SessionAnalytics JSON.');
    }

    return SessionAnalytics(
      sessionId: json['sessionId']?.toString() ?? '',
      startTime: DateTime.parse(startStr).toUtc(),
      endTime: DateTime.parse(endStr).toUtc(),
      duration: Duration(milliseconds: readInt('durationMs')),
      sampleCount: readInt('sampleCount'),
      movementCount: readInt('movementCount'),
      movementsPerMinute: readNum('movementsPerMinute'),
      averageIpAngle: readNum('averageIpAngle'),
      minimumIpAngle: readOptional('minimumIpAngle'),
      maximumIpAngle: readNum('maximumIpAngle'),
      ipAngleExcursion: readOptional('ipAngleExcursion'),
      averageMcpAngle: readNum('averageMcpAngle'),
      minimumMcpAngle: readOptional('minimumMcpAngle'),
      maximumMcpAngle: readNum('maximumMcpAngle'),
      mcpAngleExcursion: readOptional('mcpAngleExcursion'),
      averageForce: readNum('averageForce'),
      peakForce: readNum('peakForce'),
      averageAngularVelocity: readNum('averageAngularVelocity'),
      peakAngularVelocity: readOptional('peakAngularVelocity'),
      averageMotionMagnitude: readNum('averageMotionMagnitude'),
      peakMotionMagnitude: readOptional('peakMotionMagnitude'),
      pausedDuration: Duration(
        milliseconds: (json['pausedDurationMs'] as num?)?.toInt() ?? 0,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SessionAnalytics &&
          runtimeType == other.runtimeType &&
          sessionId == other.sessionId &&
          startTime == other.startTime &&
          endTime == other.endTime &&
          duration == other.duration &&
          sampleCount == other.sampleCount &&
          movementCount == other.movementCount &&
          (movementsPerMinute - other.movementsPerMinute).abs() < 1e-6 &&
          (averageIpAngle - other.averageIpAngle).abs() < 1e-6 &&
          _close(minimumIpAngle, other.minimumIpAngle) &&
          (maximumIpAngle - other.maximumIpAngle).abs() < 1e-6 &&
          _close(ipAngleExcursion, other.ipAngleExcursion) &&
          (averageMcpAngle - other.averageMcpAngle).abs() < 1e-6 &&
          _close(minimumMcpAngle, other.minimumMcpAngle) &&
          (maximumMcpAngle - other.maximumMcpAngle).abs() < 1e-6 &&
          _close(mcpAngleExcursion, other.mcpAngleExcursion) &&
          (averageForce - other.averageForce).abs() < 1e-6 &&
          (peakForce - other.peakForce).abs() < 1e-6 &&
          (averageAngularVelocity - other.averageAngularVelocity).abs() < 1e-6 &&
          _close(peakAngularVelocity, other.peakAngularVelocity) &&
          (averageMotionMagnitude - other.averageMotionMagnitude).abs() < 1e-6 &&
          _close(peakMotionMagnitude, other.peakMotionMagnitude) &&
          pausedDuration == other.pausedDuration;

  @override
  int get hashCode => Object.hashAll([
        sessionId,
        startTime,
        endTime,
        duration,
        sampleCount,
        movementCount,
        movementsPerMinute,
        averageIpAngle,
        minimumIpAngle,
        maximumIpAngle,
        ipAngleExcursion,
        averageMcpAngle,
        minimumMcpAngle,
        maximumMcpAngle,
        mcpAngleExcursion,
        averageForce,
        peakForce,
        averageAngularVelocity,
        peakAngularVelocity,
        averageMotionMagnitude,
        peakMotionMagnitude,
      ]);

  @override
  String toString() => 'SessionAnalytics('
      'sessionId: $sessionId, '
      'samples: $sampleCount, '
      'duration: $duration, '
      'movements: $movementCount (${movementsPerMinute.toStringAsFixed(1)}/min), '
      'IP: avg=${averageIpAngle.toStringAsFixed(1)}° min=${_fmt(minimumIpAngle, 1)}° '
      'max=${maximumIpAngle.toStringAsFixed(1)}° exc=${_fmt(ipAngleExcursion, 1)}°, '
      'MCP: avg=${averageMcpAngle.toStringAsFixed(1)}° min=${_fmt(minimumMcpAngle, 1)}° '
      'max=${maximumMcpAngle.toStringAsFixed(1)}° exc=${_fmt(mcpAngleExcursion, 1)}°, '
      'Force: avg=${averageForce.toStringAsFixed(2)}N peak=${peakForce.toStringAsFixed(2)}N, '
      'AngVel: avg=${averageAngularVelocity.toStringAsFixed(1)}°/s peak=${_fmt(peakAngularVelocity, 1)}°/s, '
      'Motion: avg=${averageMotionMagnitude.toStringAsFixed(2)} peak=${_fmt(peakMotionMagnitude, 2)})';
}
