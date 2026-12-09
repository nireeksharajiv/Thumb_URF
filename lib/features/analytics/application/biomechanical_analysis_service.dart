import 'dart:math' as math;

import '../../../core/models/monitoring_session.dart';
import '../../../core/models/sensor_reading.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../domain/models/biomechanical_analysis.dart';

/// Application service responsible for calculating detailed research-grade
/// biomechanical exposure and loading metrics.
///
/// Consumes sensor readings and sessions strictly through [MonitoringSessionRepository].
/// Decoupled from UI widgets, Supabase SDK, and hardware layers.
class BiomechanicalAnalysisService {
  const BiomechanicalAnalysisService(this._repository);

  final MonitoringSessionRepository _repository;

  /// Analyzes a specific session by [sessionId] using the configured repository.
  Future<BiomechanicalAnalysis> analyzeSession(
    String sessionId, {
    BiomechanicalAnalysisConfig config = const BiomechanicalAnalysisConfig(),
  }) async {
    final session = await _repository.getSessionById(sessionId);
    final readings = await _repository.getSensorReadings(sessionId);

    return analyze(
      sessionId: sessionId,
      session: session,
      readings: readings,
      config: config,
    );
  }

  /// Analyzes all recorded sessions in the repository, ordered newest first.
  Future<List<BiomechanicalAnalysis>> analyzeAllSessions({
    BiomechanicalAnalysisConfig config = const BiomechanicalAnalysisConfig(),
  }) async {
    final sessions = await _repository.getSessions();
    final results = <BiomechanicalAnalysis>[];

    for (final session in sessions) {
      final readings = await _repository.getSensorReadings(session.id);
      results.add(
        analyze(
          sessionId: session.id,
          session: session,
          readings: readings,
          config: config,
        ),
      );
    }

    return List.unmodifiable(results);
  }

  /// Pure, deterministic calculation function computing [BiomechanicalAnalysis]
  /// from a list of [SensorReading]s and optional session metadata.
  ///
  /// Data-integrity rules (Milestone 5.0):
  /// - Only *valid intervals* between consecutive readings are integrated or
  ///   used for angle changes: `0 < dt <= config.maxReadingGap` and not
  ///   overlapping a pause. Longer intervals are counted as data gaps
  ///   ([BiomechanicalAnalysis.excludedGapCount]) and never interpolated.
  /// - Paused time (from [pauses] or `session.pauses`) is excluded from
  ///   exposure and from movements per minute.
  /// - Movement events come from the shared [MovementDetectionService]
  ///   (same detector as live monitoring), with pause boundaries replayed.
  /// - With no readings, reading-derived metrics are unavailable
  ///   ([BiomechanicalAnalysis.hasReadings] is false); they are not
  ///   estimated from session averages.
  static BiomechanicalAnalysis analyze({
    required String sessionId,
    MonitoringSession? session,
    DateTime? startTime,
    DateTime? endTime,
    Duration? duration,
    int? movementCount,
    required List<SensorReading> readings,
    List<PauseInterval>? pauses,
    BiomechanicalAnalysisConfig config = const BiomechanicalAnalysisConfig(),
  }) {
    // 1. Resolve timing and duration boundaries.
    final effectiveStart = session?.startTime ??
        startTime ??
        (readings.isNotEmpty
            ? readings.first.timestamp
            : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));

    final effectiveEnd = session?.endTime ??
        endTime ??
        (readings.isNotEmpty ? readings.last.timestamp : effectiveStart);

    final rawDuration = session?.wallClockDuration ??
        duration ??
        effectiveEnd.difference(effectiveStart);

    final effectiveDuration = rawDuration < Duration.zero ? Duration.zero : rawDuration;

    final pauseList = pauses ?? session?.pauses ?? const <PauseInterval>[];
    final pausedDuration =
        pauseList.fold<Duration>(Duration.zero, (sum, p) => sum + p.duration);
    var activeDuration = effectiveDuration - pausedDuration;
    if (activeDuration < Duration.zero) activeDuration = Duration.zero;

    double perMinute(int count, Duration over) {
      final ms = over.inMilliseconds;
      return (ms > 0 && count > 0)
          ? count / (ms / Duration.millisecondsPerMinute)
          : 0.0;
    }

    // Handle empty readings edge-case.
    if (readings.isEmpty) {
      if (session != null) {
        // Session summary values (averages, peak force, count) were measured
        // live and are kept. Reading-derived metrics are unavailable.
        final mCount = movementCount ?? session.movementCount;

        return BiomechanicalAnalysis(
          sessionId: sessionId,
          startTime: effectiveStart,
          endTime: effectiveEnd,
          duration: effectiveDuration,
          sampleCount: 0,
          config: config,
          movementCount: mCount,
          movementsPerMinute: perMinute(mCount, activeDuration),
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
          averageForce: session.averageForce,
          peakForce: session.peakForce,
          cumulativeForceExposure: 0.0,
          forceThresholdExceedanceDuration: Duration.zero,
          forceThresholdExceedancePercentage: 0.0,
          forceSampleExceedancePercentage: 0.0,
          averageAngularVelocity: session.averageAngularVelocity,
          peakAngularVelocity: 0.0,
          cumulativeAngularVelocityExposure: 0.0,
          angularVelocityThresholdExceedanceDuration: Duration.zero,
          angularVelocityThresholdExceedancePercentage: 0.0,
          angularVelocitySampleExceedancePercentage: 0.0,
          activeDuration: activeDuration,
          pausedDuration: pausedDuration,
        );
      }

      return BiomechanicalAnalysis.empty(
        sessionId: sessionId,
        startTime: effectiveStart,
        endTime: effectiveEnd,
        duration: effectiveDuration,
        movementCount: movementCount ?? 0,
        config: config,
      );
    }

    // 2. Classify every interval between consecutive readings.
    final maxGapMicros = config.maxReadingGap.inMicroseconds;
    bool overlapsPause(DateTime a, DateTime b) =>
        pauseList.any((p) => p.overlaps(a, b));

    final validInterval = List<bool>.filled(readings.length, false);
    final excludedSpans = <MovementEventInterval>[];
    var excludedGapCount = 0;
    var excludedGapMicros = 0;
    var observedMicros = 0;

    for (var i = 1; i < readings.length; i++) {
      final a = readings[i - 1].timestamp;
      final b = readings[i].timestamp;
      final micros = b.difference(a).inMicroseconds;
      if (micros <= 0) continue; // duplicate / out-of-order: no interval
      if (overlapsPause(a, b)) {
        excludedSpans.add(MovementEventInterval(startTime: a, endTime: b));
        continue;
      }
      if (micros > maxGapMicros) {
        excludedGapCount++;
        excludedGapMicros += micros;
        excludedSpans.add(MovementEventInterval(startTime: a, endTime: b));
        continue;
      }
      validInterval[i] = true;
      observedMicros += micros;
    }
    final observedDuration = Duration(microseconds: observedMicros);

    // 3. Movement events from the shared detector (same as live monitoring).
    final detector = config.createMovementDetector();
    SensorReading? lastProcessed;
    for (final r in readings) {
      final prev = lastProcessed;
      if (prev != null &&
          r.timestamp.isAfter(prev.timestamp) &&
          overlapsPause(prev.timestamp, r.timestamp)) {
        detector.markStopped(); // live monitoring calls this on pause
      }
      detector.processReading(r);
      if (prev == null || r.timestamp.isAfter(prev.timestamp)) {
        lastProcessed = r;
      }
    }
    detector.markStopped(); // live monitoring calls this on stop

    final movementIntervals = [
      for (final e in detector.completedMovements)
        MovementEventInterval(startTime: e.start, endTime: e.end),
    ];
    // The session's stored count was produced live by the same detector and
    // is authoritative; replaying complete recorded readings reproduces it
    // (see the live-vs-analysis agreement test). Without a session, the
    // replayed count is used.
    final finalMovementCount =
        movementCount ?? session?.movementCount ?? movementIntervals.length;

    var totalTimeMovingMs = 0;
    for (final interval in movementIntervals) {
      totalTimeMovingMs += interval.duration.inMilliseconds;
    }
    final totalTimeMoving = Duration(milliseconds: totalTimeMovingMs);

    final averageMovementDuration = movementIntervals.isNotEmpty
        ? Duration(milliseconds: (totalTimeMovingMs / movementIntervals.length).round())
        : Duration.zero;

    final observedMs = observedDuration.inMilliseconds;
    final percentageTimeMoving = observedMs > 0
        ? math.min(100.0, (totalTimeMovingMs / observedMs) * 100.0)
        : 0.0;

    final averageRestInterval =
        _calculateAverageRestInterval(movementIntervals, excludedSpans);

    final movementsPerMinute = perMinute(finalMovementCount, activeDuration);

    // 4. Joint kinematics: extremes over measured readings; angular change
    //    only across valid intervals.
    var minIp = readings.first.ipAngle;
    var maxIp = readings.first.ipAngle;
    var minMcp = readings.first.mcpAngle;
    var maxMcp = readings.first.mcpAngle;

    var sumIpDelta = 0.0;
    var sumMcpDelta = 0.0;
    var deltaCount = 0;

    for (var i = 0; i < readings.length; i++) {
      final r = readings[i];
      if (r.ipAngle < minIp) minIp = r.ipAngle;
      if (r.ipAngle > maxIp) maxIp = r.ipAngle;
      if (r.mcpAngle < minMcp) minMcp = r.mcpAngle;
      if (r.mcpAngle > maxMcp) maxMcp = r.mcpAngle;

      if (i > 0 && validInterval[i]) {
        final prev = readings[i - 1];
        sumIpDelta += (r.ipAngle - prev.ipAngle).abs();
        sumMcpDelta += (r.mcpAngle - prev.mcpAngle).abs();
        deltaCount++;
      }
    }

    final ipExcursion = maxIp - minIp;
    final mcpExcursion = maxMcp - minMcp;
    final averageIpChange = deltaCount > 0 ? sumIpDelta / deltaCount : 0.0;
    final averageMcpChange = deltaCount > 0 ? sumMcpDelta / deltaCount : 0.0;

    // 5. Sample statistics over measured readings.
    var sumForce = 0.0;
    var peakForce = readings.first.force;
    var sumAngVel = 0.0;
    var peakAngVel = readings.first.angularVelocity.abs();

    var forceSamplesAboveThreshold = 0;
    var angVelSamplesAboveThreshold = 0;

    for (final r in readings) {
      sumForce += r.force;
      if (r.force > peakForce) peakForce = r.force;
      if (r.force >= config.forceThreshold) forceSamplesAboveThreshold++;

      final absOmega = r.angularVelocity.abs();
      sumAngVel += absOmega;
      if (absOmega > peakAngVel) peakAngVel = absOmega;
      if (absOmega >= config.angularVelocityThreshold) angVelSamplesAboveThreshold++;
    }

    final averageForce = sumForce / readings.length;
    final averageAngVel = sumAngVel / readings.length;

    final forceSampleExceedancePercentage =
        (forceSamplesAboveThreshold / readings.length) * 100.0;
    final angVelSampleExceedancePercentage =
        (angVelSamplesAboveThreshold / readings.length) * 100.0;

    // 6. Time-series integration (trapezoidal rule) over valid intervals only.
    var cumulativeForceExposure = 0.0;
    var cumulativeAngVelExposure = 0.0;
    var forceExceedanceDurationSec = 0.0;
    var angVelExceedanceDurationSec = 0.0;
    var totalValidIntervalTimeSec = 0.0;

    for (var i = 1; i < readings.length; i++) {
      if (!validInterval[i]) continue;
      final prev = readings[i - 1];
      final curr = readings[i];

      final dt = curr.timestamp.difference(prev.timestamp).inMicroseconds / 1000000.0;
      totalValidIntervalTimeSec += dt;

      // Force trapezoidal integration (N·s)
      cumulativeForceExposure += ((prev.force + curr.force) / 2.0) * dt;

      // Angular velocity trapezoidal integration (degrees)
      final prevOmega = prev.angularVelocity.abs();
      final currOmega = curr.angularVelocity.abs();
      cumulativeAngVelExposure += ((prevOmega + currOmega) / 2.0) * dt;

      forceExceedanceDurationSec += _calculateThresholdExceedanceDuration(
        v0: prev.force,
        v1: curr.force,
        threshold: config.forceThreshold,
        dt: dt,
      );

      angVelExceedanceDurationSec += _calculateThresholdExceedanceDuration(
        v0: prevOmega,
        v1: currOmega,
        threshold: config.angularVelocityThreshold,
        dt: dt,
      );
    }

    final forceThresholdExceedanceDuration =
        Duration(microseconds: (forceExceedanceDurationSec * 1000000.0).round());
    final angVelThresholdExceedanceDuration =
        Duration(microseconds: (angVelExceedanceDurationSec * 1000000.0).round());

    final forceThresholdExceedancePercentage = totalValidIntervalTimeSec > 0
        ? math.min(100.0, (forceExceedanceDurationSec / totalValidIntervalTimeSec) * 100.0)
        : 0.0;

    final angVelThresholdExceedancePercentage = totalValidIntervalTimeSec > 0
        ? math.min(100.0, (angVelExceedanceDurationSec / totalValidIntervalTimeSec) * 100.0)
        : 0.0;

    return BiomechanicalAnalysis(
      sessionId: sessionId,
      startTime: effectiveStart,
      endTime: effectiveEnd,
      duration: effectiveDuration,
      sampleCount: readings.length,
      config: config,
      // 1. Movement Metrics
      movementCount: finalMovementCount,
      movementsPerMinute: movementsPerMinute,
      totalTimeMoving: totalTimeMoving,
      averageMovementDuration: averageMovementDuration,
      percentageTimeMoving: percentageTimeMoving,
      averageRestInterval: averageRestInterval,
      movementIntervals: List.unmodifiable(movementIntervals),
      // 2. Joint Motion Metrics
      ipAngleExcursion: ipExcursion,
      mcpAngleExcursion: mcpExcursion,
      averageIpAngularChange: averageIpChange,
      averageMcpAngularChange: averageMcpChange,
      cumulativeAbsoluteIpAngularChange: sumIpDelta,
      cumulativeAbsoluteMcpAngularChange: sumMcpDelta,
      // 3. Force Exposure Metrics
      averageForce: averageForce,
      peakForce: peakForce,
      cumulativeForceExposure: cumulativeForceExposure,
      forceThresholdExceedanceDuration: forceThresholdExceedanceDuration,
      forceThresholdExceedancePercentage: forceThresholdExceedancePercentage,
      forceSampleExceedancePercentage: forceSampleExceedancePercentage,
      // 4. Motion Intensity Metrics
      averageAngularVelocity: averageAngVel,
      peakAngularVelocity: peakAngVel,
      cumulativeAngularVelocityExposure: cumulativeAngVelExposure,
      angularVelocityThresholdExceedanceDuration: angVelThresholdExceedanceDuration,
      angularVelocityThresholdExceedancePercentage: angVelThresholdExceedancePercentage,
      angularVelocitySampleExceedancePercentage: angVelSampleExceedancePercentage,
      // 5. Data coverage
      activeDuration: activeDuration,
      observedDuration: observedDuration,
      pausedDuration: pausedDuration,
      excludedGapCount: excludedGapCount,
      excludedGapDuration: Duration(microseconds: excludedGapMicros),
    );
  }

  // ── Private helpers ────────────────────────────────────────────────────────

  /// Calculates the average rest interval between consecutive movement events.
  ///
  /// A rest that spans a pause or a data gap ([excluded]) is not a measured
  /// rest and is left out.
  static Duration _calculateAverageRestInterval(
    List<MovementEventInterval> intervals,
    List<MovementEventInterval> excluded,
  ) {
    if (intervals.length < 2) return Duration.zero;

    var totalRestMs = 0;
    var restCount = 0;

    for (var i = 1; i < intervals.length; i++) {
      final prevEnd = intervals[i - 1].endTime;
      final currStart = intervals[i].startTime;
      final restDiff = currStart.difference(prevEnd).inMilliseconds;
      final spansExcluded = excluded.any(
        (x) => x.startTime.isBefore(currStart) && x.endTime.isAfter(prevEnd),
      );
      if (restDiff > 0 && !spansExcluded) {
        totalRestMs += restDiff;
        restCount++;
      }
    }

    return restCount > 0
        ? Duration(milliseconds: (totalRestMs / restCount).round())
        : Duration.zero;
  }

  /// Computes the duration in seconds where a linearly interpolated signal
  /// exceeds [threshold] during interval [dt].
  static double _calculateThresholdExceedanceDuration({
    required double v0,
    required double v1,
    required double threshold,
    required double dt,
  }) {
    if (dt <= 0) return 0.0;

    final above0 = v0 >= threshold;
    final above1 = v1 >= threshold;

    if (above0 && above1) {
      return dt;
    } else if (!above0 && !above1) {
      return 0.0;
    }

    // Linear interpolation crossing
    final deltaV = (v1 - v0).abs();
    if (deltaV < 1e-9) return 0.0;

    if (!above0 && above1) {
      // Crossing from below to above
      final fractionAbove = (v1 - threshold) / deltaV;
      return math.max(0.0, math.min(dt, fractionAbove * dt));
    } else {
      // Crossing from above to below
      final fractionAbove = (v0 - threshold) / deltaV;
      return math.max(0.0, math.min(dt, fractionAbove * dt));
    }
  }
}
