import 'package:flutter/foundation.dart';

import '../../../../core/services/movement_detection_config.dart';
import '../../../../core/services/movement_detection_service.dart';

/// Configurable parameters for research-grade biomechanical exposure analysis.
///
/// Contains explicit parameters with neutral research defaults.
/// Does NOT contain clinical, medical, or diagnostic thresholds. All
/// movement-detection values are provisional research parameters (see
/// [MovementDetectionConfig]).
@immutable
class BiomechanicalAnalysisConfig {
  const BiomechanicalAnalysisConfig({
    this.forceThreshold = 2.0,
    this.angularVelocityThreshold = 30.0,
    this.ipAngleChangeDeg = MovementDetectionConfig.ipAngleChangeDeg,
    this.mcpAngleChangeDeg = MovementDetectionConfig.mcpAngleChangeDeg,
    this.ipAngleRateDegPerSec,
    this.mcpAngleRateDegPerSec,
    this.movementAngularVelocityDegPerSec =
        MovementDetectionConfig.angularVelocityDegPerSec,
    this.motionMagnitudeG = MovementDetectionConfig.motionMagnitudeG,
    this.minimumMovementDuration = MovementDetectionConfig.minimumMovementDuration,
    this.movementEndDebounce = MovementDetectionConfig.movementEndDebounce,
    this.maxReadingGap = MovementDetectionConfig.maxReadingGap,
  });

  /// Configurable force exposure threshold in Newtons (N).
  final double forceThreshold;

  /// Angular velocity *exposure* threshold (°/s) used for exceedance metrics.
  /// This is separate from [movementAngularVelocityDegPerSec], which only
  /// confirms movement events.
  final double angularVelocityThreshold;

  /// Legacy per-sample IP threshold (degrees per
  /// [MovementDetectionConfig.legacySampleInterval]). Used to derive the
  /// angle-change rate when [ipAngleRateDegPerSec] is not set.
  final double ipAngleChangeDeg;

  /// Legacy per-sample MCP threshold; see [ipAngleChangeDeg].
  final double mcpAngleChangeDeg;

  /// Explicit IP angle-change-rate threshold (°/s); overrides
  /// [ipAngleChangeDeg] when set.
  final double? ipAngleRateDegPerSec;

  /// Explicit MCP angle-change-rate threshold (°/s); overrides
  /// [mcpAngleChangeDeg] when set.
  final double? mcpAngleRateDegPerSec;

  /// IMU angular velocity (°/s) that confirms a movement event. Same default
  /// as live monitoring so live and saved-session counts agree.
  final double movementAngularVelocityDegPerSec;

  /// Accelerometer motion magnitude threshold in g.
  final double motionMagnitudeG;

  /// Minimum measured movement event duration to be classified as a movement.
  final Duration minimumMovementDuration;

  /// Inactivity period before finalizing an active movement event.
  final Duration movementEndDebounce;

  /// Largest interval between consecutive readings that is integrated or
  /// used for angle-change rates. Longer intervals are reported as data gaps
  /// and contribute no exposure. Default 500 ms.
  final Duration maxReadingGap;

  /// Effective IP angle-change-rate threshold in °/s.
  double get effectiveIpAngleRate =>
      ipAngleRateDegPerSec ??
      MovementDetectionService.legacyDegreesToRate(ipAngleChangeDeg);

  /// Effective MCP angle-change-rate threshold in °/s.
  double get effectiveMcpAngleRate =>
      mcpAngleRateDegPerSec ??
      MovementDetectionService.legacyDegreesToRate(mcpAngleChangeDeg);

  /// Creates the shared movement detector configured with these parameters.
  MovementDetectionService createMovementDetector() => MovementDetectionService(
        ipAngleRateDegPerSec: effectiveIpAngleRate,
        mcpAngleRateDegPerSec: effectiveMcpAngleRate,
        angularVelocityDegPerSec: movementAngularVelocityDegPerSec,
        motionMagnitudeG: motionMagnitudeG,
        minimumMovementDuration: minimumMovementDuration,
        movementEndDebounce: movementEndDebounce,
        maxReadingGap: maxReadingGap,
      );

  Map<String, Object> toJson() {
    final map = <String, Object>{
      'forceThreshold': forceThreshold,
      'angularVelocityThreshold': angularVelocityThreshold,
      'ipAngleChangeDeg': ipAngleChangeDeg,
      'mcpAngleChangeDeg': mcpAngleChangeDeg,
      'movementAngularVelocityDegPerSec': movementAngularVelocityDegPerSec,
      'motionMagnitudeG': motionMagnitudeG,
      'minimumMovementDurationMs': minimumMovementDuration.inMilliseconds,
      'movementEndDebounceMs': movementEndDebounce.inMilliseconds,
      'maxReadingGapMs': maxReadingGap.inMilliseconds,
    };
    if (ipAngleRateDegPerSec != null) {
      map['ipAngleRateDegPerSec'] = ipAngleRateDegPerSec!;
    }
    if (mcpAngleRateDegPerSec != null) {
      map['mcpAngleRateDegPerSec'] = mcpAngleRateDegPerSec!;
    }
    return map;
  }

  factory BiomechanicalAnalysisConfig.fromJson(Map<String, Object?> json) {
    Duration? ms(String key) {
      final v = json[key];
      return v is num ? Duration(milliseconds: v.toInt()) : null;
    }

    return BiomechanicalAnalysisConfig(
      forceThreshold: (json['forceThreshold'] as num?)?.toDouble() ?? 2.0,
      angularVelocityThreshold: (json['angularVelocityThreshold'] as num?)?.toDouble() ?? 30.0,
      ipAngleChangeDeg: (json['ipAngleChangeDeg'] as num?)?.toDouble() ?? MovementDetectionConfig.ipAngleChangeDeg,
      mcpAngleChangeDeg: (json['mcpAngleChangeDeg'] as num?)?.toDouble() ?? MovementDetectionConfig.mcpAngleChangeDeg,
      ipAngleRateDegPerSec: (json['ipAngleRateDegPerSec'] as num?)?.toDouble(),
      mcpAngleRateDegPerSec: (json['mcpAngleRateDegPerSec'] as num?)?.toDouble(),
      movementAngularVelocityDegPerSec:
          (json['movementAngularVelocityDegPerSec'] as num?)?.toDouble() ??
              MovementDetectionConfig.angularVelocityDegPerSec,
      motionMagnitudeG: (json['motionMagnitudeG'] as num?)?.toDouble() ?? MovementDetectionConfig.motionMagnitudeG,
      minimumMovementDuration:
          ms('minimumMovementDurationMs') ?? MovementDetectionConfig.minimumMovementDuration,
      movementEndDebounce:
          ms('movementEndDebounceMs') ?? MovementDetectionConfig.movementEndDebounce,
      maxReadingGap: ms('maxReadingGapMs') ?? MovementDetectionConfig.maxReadingGap,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BiomechanicalAnalysisConfig &&
          runtimeType == other.runtimeType &&
          forceThreshold == other.forceThreshold &&
          angularVelocityThreshold == other.angularVelocityThreshold &&
          ipAngleChangeDeg == other.ipAngleChangeDeg &&
          mcpAngleChangeDeg == other.mcpAngleChangeDeg &&
          ipAngleRateDegPerSec == other.ipAngleRateDegPerSec &&
          mcpAngleRateDegPerSec == other.mcpAngleRateDegPerSec &&
          movementAngularVelocityDegPerSec == other.movementAngularVelocityDegPerSec &&
          motionMagnitudeG == other.motionMagnitudeG &&
          minimumMovementDuration == other.minimumMovementDuration &&
          movementEndDebounce == other.movementEndDebounce &&
          maxReadingGap == other.maxReadingGap;

  @override
  int get hashCode => Object.hash(
        forceThreshold,
        angularVelocityThreshold,
        ipAngleChangeDeg,
        mcpAngleChangeDeg,
        ipAngleRateDegPerSec,
        mcpAngleRateDegPerSec,
        movementAngularVelocityDegPerSec,
        motionMagnitudeG,
        minimumMovementDuration,
        movementEndDebounce,
        maxReadingGap,
      );
}

/// Immutable record of a single detected movement interval.
@immutable
class MovementEventInterval {
  const MovementEventInterval({
    required this.startTime,
    required this.endTime,
  });

  final DateTime startTime;
  final DateTime endTime;

  Duration get duration {
    final diff = endTime.difference(startTime);
    return diff < Duration.zero ? Duration.zero : diff;
  }

  Map<String, Object> toJson() => {
        'startTime': startTime.toIso8601String(),
        'endTime': endTime.toIso8601String(),
        'durationMs': duration.inMilliseconds,
      };

  factory MovementEventInterval.fromJson(Map<String, Object?> json) {
    return MovementEventInterval(
      startTime: DateTime.parse(json['startTime'] as String).toUtc(),
      endTime: DateTime.parse(json['endTime'] as String).toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MovementEventInterval &&
          runtimeType == other.runtimeType &&
          startTime == other.startTime &&
          endTime == other.endTime;

  @override
  int get hashCode => Object.hash(startTime, endTime);
}

/// Immutable domain model representing in-depth biomechanical exposure metrics
/// for an engineering research monitoring session.
///
/// **Non-Diagnostic Notice**: All metrics represent engineering research telemetry
/// and biomechanical loading exposure. Does NOT represent clinical stress,
/// RSI risk, disease diagnosis, or medical evaluation.
@immutable
class BiomechanicalAnalysis {
  const BiomechanicalAnalysis({
    required this.sessionId,
    required this.startTime,
    required this.endTime,
    required this.duration,
    required this.sampleCount,
    required this.config,
    // 1. Movement Metrics
    required this.movementCount,
    required this.movementsPerMinute,
    required this.totalTimeMoving,
    required this.averageMovementDuration,
    required this.percentageTimeMoving,
    required this.averageRestInterval,
    this.movementIntervals = const [],
    // 2. Joint Motion Metrics
    required this.ipAngleExcursion,
    required this.mcpAngleExcursion,
    required this.averageIpAngularChange,
    required this.averageMcpAngularChange,
    required this.cumulativeAbsoluteIpAngularChange,
    required this.cumulativeAbsoluteMcpAngularChange,
    // 3. Force Exposure Metrics
    required this.averageForce,
    required this.peakForce,
    required this.cumulativeForceExposure,
    required this.forceThresholdExceedanceDuration,
    required this.forceThresholdExceedancePercentage,
    required this.forceSampleExceedancePercentage,
    // 4. Motion Intensity Metrics
    required this.averageAngularVelocity,
    required this.peakAngularVelocity,
    required this.cumulativeAngularVelocityExposure,
    required this.angularVelocityThresholdExceedanceDuration,
    required this.angularVelocityThresholdExceedancePercentage,
    required this.angularVelocitySampleExceedancePercentage,
    // 5. Data coverage (Milestone 5.0)
    this.activeDuration,
    this.observedDuration = Duration.zero,
    this.pausedDuration = Duration.zero,
    this.excludedGapCount = 0,
    this.excludedGapDuration = Duration.zero,
  });

  /// Factory constructor for empty/zero-data sessions.
  factory BiomechanicalAnalysis.empty({
    required String sessionId,
    DateTime? startTime,
    DateTime? endTime,
    Duration? duration,
    int movementCount = 0,
    BiomechanicalAnalysisConfig config = const BiomechanicalAnalysisConfig(),
  }) {
    final start = startTime ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final end = endTime ?? start;
    final dur = duration ?? end.difference(start);

    return BiomechanicalAnalysis(
      sessionId: sessionId,
      startTime: start,
      endTime: end,
      duration: dur < Duration.zero ? Duration.zero : dur,
      sampleCount: 0,
      config: config,
      movementCount: movementCount,
      movementsPerMinute: 0.0,
      totalTimeMoving: Duration.zero,
      averageMovementDuration: Duration.zero,
      percentageTimeMoving: 0.0,
      averageRestInterval: Duration.zero,
      movementIntervals: const [],
      ipAngleExcursion: 0.0,
      mcpAngleExcursion: 0.0,
      averageIpAngularChange: 0.0,
      averageMcpAngularChange: 0.0,
      cumulativeAbsoluteIpAngularChange: 0.0,
      cumulativeAbsoluteMcpAngularChange: 0.0,
      averageForce: 0.0,
      peakForce: 0.0,
      cumulativeForceExposure: 0.0,
      forceThresholdExceedanceDuration: Duration.zero,
      forceThresholdExceedancePercentage: 0.0,
      forceSampleExceedancePercentage: 0.0,
      averageAngularVelocity: 0.0,
      peakAngularVelocity: 0.0,
      cumulativeAngularVelocityExposure: 0.0,
      angularVelocityThresholdExceedanceDuration: Duration.zero,
      angularVelocityThresholdExceedancePercentage: 0.0,
      angularVelocitySampleExceedancePercentage: 0.0,
    );
  }

  final String sessionId;
  final DateTime startTime;
  final DateTime endTime;
  final Duration duration;
  final int sampleCount;
  final BiomechanicalAnalysisConfig config;

  // 1. Movement Metrics
  final int movementCount;
  final double movementsPerMinute;
  final Duration totalTimeMoving;
  final Duration averageMovementDuration;
  final double percentageTimeMoving;
  final Duration averageRestInterval;
  final List<MovementEventInterval> movementIntervals;

  // 2. Joint Motion Metrics
  final double ipAngleExcursion;
  final double mcpAngleExcursion;
  final double averageIpAngularChange;
  final double averageMcpAngularChange;
  final double cumulativeAbsoluteIpAngularChange;
  final double cumulativeAbsoluteMcpAngularChange;

  // 3. Force Exposure Metrics
  final double averageForce;
  final double peakForce;
  /// Cumulative force exposure in Newton-seconds (N·s) via trapezoidal numerical integration.
  final double cumulativeForceExposure;
  final Duration forceThresholdExceedanceDuration;
  final double forceThresholdExceedancePercentage;
  final double forceSampleExceedancePercentage;

  // 4. Motion Intensity Metrics
  final double averageAngularVelocity;
  final double peakAngularVelocity;
  /// Cumulative angular velocity exposure in degrees (°) via trapezoidal numerical integration.
  final double cumulativeAngularVelocityExposure;
  final Duration angularVelocityThresholdExceedanceDuration;
  final double angularVelocityThresholdExceedancePercentage;
  final double angularVelocitySampleExceedancePercentage;

  // 5. Data coverage

  /// Monitoring time excluding pauses, or null when not computed (in which
  /// case [effectiveActiveDuration] falls back to the wall-clock [duration]).
  final Duration? activeDuration;

  /// Total time covered by valid reading intervals (positive, not longer
  /// than the configured maximum gap and not overlapping a pause). Exposure
  /// integrals and time percentages are computed over this time only.
  final Duration observedDuration;

  /// Total paused time inside the session.
  final Duration pausedDuration;

  /// Number of reading intervals longer than the maximum gap (outside
  /// pauses). They are reported here and never integrated or interpolated.
  final int excludedGapCount;

  /// Total time of the excluded gaps.
  final Duration excludedGapDuration;

  /// Wall-clock span of the session (start to end, including pauses).
  Duration get wallClockDuration => duration;

  Duration get effectiveActiveDuration => activeDuration ?? duration;

  /// Share of active monitoring time covered by valid readings, or null when
  /// no readings or no active time exist.
  double? get dataCoveragePercentage {
    final activeMs = effectiveActiveDuration.inMicroseconds;
    if (!hasReadings || activeMs <= 0) return null;
    final pct = observedDuration.inMicroseconds / activeMs * 100.0;
    return pct > 100.0 ? 100.0 : pct;
  }

  /// True when reading-derived metrics (excursions, peaks, exposures,
  /// angular changes) are available. When false those fields hold 0 as a
  /// placeholder and must be shown as unavailable, not as measured zeros.
  bool get hasReadings => sampleCount > 0;

  Map<String, Object> toJson() => {
        'sessionId': sessionId,
        'startTime': startTime.toIso8601String(),
        'endTime': endTime.toIso8601String(),
        'durationMs': duration.inMilliseconds,
        'sampleCount': sampleCount,
        'config': config.toJson(),
        'movementCount': movementCount,
        'movementsPerMinute': movementsPerMinute,
        'totalTimeMovingMs': totalTimeMoving.inMilliseconds,
        'averageMovementDurationMs': averageMovementDuration.inMilliseconds,
        'percentageTimeMoving': percentageTimeMoving,
        'averageRestIntervalMs': averageRestInterval.inMilliseconds,
        'movementIntervals': movementIntervals.map((i) => i.toJson()).toList(),
        'ipAngleExcursion': ipAngleExcursion,
        'mcpAngleExcursion': mcpAngleExcursion,
        'averageIpAngularChange': averageIpAngularChange,
        'averageMcpAngularChange': averageMcpAngularChange,
        'cumulativeAbsoluteIpAngularChange': cumulativeAbsoluteIpAngularChange,
        'cumulativeAbsoluteMcpAngularChange': cumulativeAbsoluteMcpAngularChange,
        'averageForce': averageForce,
        'peakForce': peakForce,
        'cumulativeForceExposure': cumulativeForceExposure,
        'forceThresholdExceedanceDurationMs': forceThresholdExceedanceDuration.inMilliseconds,
        'forceThresholdExceedancePercentage': forceThresholdExceedancePercentage,
        'forceSampleExceedancePercentage': forceSampleExceedancePercentage,
        'averageAngularVelocity': averageAngularVelocity,
        'peakAngularVelocity': peakAngularVelocity,
        'cumulativeAngularVelocityExposure': cumulativeAngularVelocityExposure,
        'angularVelocityThresholdExceedanceDurationMs':
            angularVelocityThresholdExceedanceDuration.inMilliseconds,
        'angularVelocityThresholdExceedancePercentage':
            angularVelocityThresholdExceedancePercentage,
        'angularVelocitySampleExceedancePercentage':
            angularVelocitySampleExceedancePercentage,
        if (activeDuration != null) 'activeDurationMs': activeDuration!.inMilliseconds,
        'observedDurationMs': observedDuration.inMilliseconds,
        'pausedDurationMs': pausedDuration.inMilliseconds,
        'excludedGapCount': excludedGapCount,
        'excludedGapDurationMs': excludedGapDuration.inMilliseconds,
      };

  factory BiomechanicalAnalysis.fromJson(Map<String, Object?> json) {
    final intervalsRaw = json['movementIntervals'];
    final intervals = <MovementEventInterval>[];
    if (intervalsRaw is List) {
      for (final item in intervalsRaw) {
        if (item is Map<String, Object?>) {
          intervals.add(MovementEventInterval.fromJson(item));
        }
      }
    }

    final configRaw = json['config'];
    final config = configRaw is Map<String, Object?>
        ? BiomechanicalAnalysisConfig.fromJson(configRaw)
        : const BiomechanicalAnalysisConfig();

    return BiomechanicalAnalysis(
      sessionId: json['sessionId'] as String? ?? '',
      startTime: DateTime.parse(json['startTime'] as String).toUtc(),
      endTime: DateTime.parse(json['endTime'] as String).toUtc(),
      duration: Duration(milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0),
      sampleCount: (json['sampleCount'] as num?)?.toInt() ?? 0,
      config: config,
      movementCount: (json['movementCount'] as num?)?.toInt() ?? 0,
      movementsPerMinute: (json['movementsPerMinute'] as num?)?.toDouble() ?? 0.0,
      totalTimeMoving: Duration(milliseconds: (json['totalTimeMovingMs'] as num?)?.toInt() ?? 0),
      averageMovementDuration:
          Duration(milliseconds: (json['averageMovementDurationMs'] as num?)?.toInt() ?? 0),
      percentageTimeMoving: (json['percentageTimeMoving'] as num?)?.toDouble() ?? 0.0,
      averageRestInterval:
          Duration(milliseconds: (json['averageRestIntervalMs'] as num?)?.toInt() ?? 0),
      movementIntervals: List.unmodifiable(intervals),
      ipAngleExcursion: (json['ipAngleExcursion'] as num?)?.toDouble() ?? 0.0,
      mcpAngleExcursion: (json['mcpAngleExcursion'] as num?)?.toDouble() ?? 0.0,
      averageIpAngularChange: (json['averageIpAngularChange'] as num?)?.toDouble() ?? 0.0,
      averageMcpAngularChange: (json['averageMcpAngularChange'] as num?)?.toDouble() ?? 0.0,
      cumulativeAbsoluteIpAngularChange:
          (json['cumulativeAbsoluteIpAngularChange'] as num?)?.toDouble() ?? 0.0,
      cumulativeAbsoluteMcpAngularChange:
          (json['cumulativeAbsoluteMcpAngularChange'] as num?)?.toDouble() ?? 0.0,
      averageForce: (json['averageForce'] as num?)?.toDouble() ?? 0.0,
      peakForce: (json['peakForce'] as num?)?.toDouble() ?? 0.0,
      cumulativeForceExposure: (json['cumulativeForceExposure'] as num?)?.toDouble() ?? 0.0,
      forceThresholdExceedanceDuration:
          Duration(milliseconds: (json['forceThresholdExceedanceDurationMs'] as num?)?.toInt() ?? 0),
      forceThresholdExceedancePercentage:
          (json['forceThresholdExceedancePercentage'] as num?)?.toDouble() ?? 0.0,
      forceSampleExceedancePercentage:
          (json['forceSampleExceedancePercentage'] as num?)?.toDouble() ?? 0.0,
      averageAngularVelocity: (json['averageAngularVelocity'] as num?)?.toDouble() ?? 0.0,
      peakAngularVelocity: (json['peakAngularVelocity'] as num?)?.toDouble() ?? 0.0,
      cumulativeAngularVelocityExposure:
          (json['cumulativeAngularVelocityExposure'] as num?)?.toDouble() ?? 0.0,
      angularVelocityThresholdExceedanceDuration: Duration(
          milliseconds:
              (json['angularVelocityThresholdExceedanceDurationMs'] as num?)?.toInt() ?? 0),
      angularVelocityThresholdExceedancePercentage:
          (json['angularVelocityThresholdExceedancePercentage'] as num?)?.toDouble() ?? 0.0,
      angularVelocitySampleExceedancePercentage:
          (json['angularVelocitySampleExceedancePercentage'] as num?)?.toDouble() ?? 0.0,
      activeDuration: json['activeDurationMs'] is num
          ? Duration(milliseconds: (json['activeDurationMs'] as num).toInt())
          : null,
      observedDuration:
          Duration(milliseconds: (json['observedDurationMs'] as num?)?.toInt() ?? 0),
      pausedDuration:
          Duration(milliseconds: (json['pausedDurationMs'] as num?)?.toInt() ?? 0),
      excludedGapCount: (json['excludedGapCount'] as num?)?.toInt() ?? 0,
      excludedGapDuration:
          Duration(milliseconds: (json['excludedGapDurationMs'] as num?)?.toInt() ?? 0),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BiomechanicalAnalysis &&
          runtimeType == other.runtimeType &&
          sessionId == other.sessionId &&
          startTime == other.startTime &&
          endTime == other.endTime &&
          duration == other.duration &&
          sampleCount == other.sampleCount &&
          config == other.config &&
          movementCount == other.movementCount &&
          (movementsPerMinute - other.movementsPerMinute).abs() < 1e-6 &&
          totalTimeMoving == other.totalTimeMoving &&
          averageMovementDuration == other.averageMovementDuration &&
          (percentageTimeMoving - other.percentageTimeMoving).abs() < 1e-6 &&
          averageRestInterval == other.averageRestInterval &&
          listEquals(movementIntervals, other.movementIntervals) &&
          (ipAngleExcursion - other.ipAngleExcursion).abs() < 1e-6 &&
          (mcpAngleExcursion - other.mcpAngleExcursion).abs() < 1e-6 &&
          (averageIpAngularChange - other.averageIpAngularChange).abs() < 1e-6 &&
          (averageMcpAngularChange - other.averageMcpAngularChange).abs() < 1e-6 &&
          (cumulativeAbsoluteIpAngularChange - other.cumulativeAbsoluteIpAngularChange).abs() <
              1e-6 &&
          (cumulativeAbsoluteMcpAngularChange - other.cumulativeAbsoluteMcpAngularChange).abs() <
              1e-6 &&
          (averageForce - other.averageForce).abs() < 1e-6 &&
          (peakForce - other.peakForce).abs() < 1e-6 &&
          (cumulativeForceExposure - other.cumulativeForceExposure).abs() < 1e-6 &&
          forceThresholdExceedanceDuration == other.forceThresholdExceedanceDuration &&
          (forceThresholdExceedancePercentage - other.forceThresholdExceedancePercentage).abs() <
              1e-6 &&
          (forceSampleExceedancePercentage - other.forceSampleExceedancePercentage).abs() < 1e-6 &&
          (averageAngularVelocity - other.averageAngularVelocity).abs() < 1e-6 &&
          (peakAngularVelocity - other.peakAngularVelocity).abs() < 1e-6 &&
          (cumulativeAngularVelocityExposure - other.cumulativeAngularVelocityExposure).abs() <
              1e-6 &&
          angularVelocityThresholdExceedanceDuration ==
              other.angularVelocityThresholdExceedanceDuration &&
          (angularVelocityThresholdExceedancePercentage -
                      other.angularVelocityThresholdExceedancePercentage)
                  .abs() <
              1e-6 &&
          (angularVelocitySampleExceedancePercentage -
                      other.angularVelocitySampleExceedancePercentage)
                  .abs() <
              1e-6 &&
          activeDuration == other.activeDuration &&
          observedDuration == other.observedDuration &&
          pausedDuration == other.pausedDuration &&
          excludedGapCount == other.excludedGapCount &&
          excludedGapDuration == other.excludedGapDuration;

  @override
  int get hashCode => Object.hash(
        sessionId,
        startTime,
        endTime,
        duration,
        sampleCount,
        config,
        movementCount,
        movementsPerMinute,
        totalTimeMoving,
        averageMovementDuration,
        percentageTimeMoving,
        averageRestInterval,
        ipAngleExcursion,
        mcpAngleExcursion,
        cumulativeForceExposure,
        cumulativeAngularVelocityExposure,
      );

  @override
  String toString() =>
      'BiomechanicalAnalysis(sessionId: $sessionId, movements: $movementCount, '
      'timeMoving: ${totalTimeMoving.inMilliseconds}ms, '
      'forceExposure: ${cumulativeForceExposure.toStringAsFixed(2)} N·s, '
      'angVelExposure: ${cumulativeAngularVelocityExposure.toStringAsFixed(2)}°)';
}
