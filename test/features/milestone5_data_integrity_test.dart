// Milestone 5.0 regression tests: session data integrity.
//
// Covers data-source tracking, pause-aware durations, the unified rate-based
// movement detector, gap-aware analysis, empty-data fallbacks, recommendation
// timestamps, paginated / verified cloud transfers, sync integrity and the
// simulated-data disclosure.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:thumb_biomech_monitor_glove/core/errors/supabase_exceptions.dart';
import 'package:thumb_biomech_monitor_glove/core/models/monitoring_session.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sensor_reading.dart';
import 'package:thumb_biomech_monitor_glove/core/models/supabase_mappers.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sync_status.dart';
import 'package:thumb_biomech_monitor_glove/core/services/cloud_readings_transfer.dart';
import 'package:thumb_biomech_monitor_glove/core/services/local_monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/merged_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/movement_detection_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/sensor_data_source.dart';
import 'package:thumb_biomech_monitor_glove/core/services/session_sync_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/supabase_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/application/analytics_service.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/application/biomechanical_analysis_service.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/application/research_exposure_index_service.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/domain/models/biomechanical_analysis.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/domain/models/session_analytics.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/presentation/analytics_page.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/application/monitoring_controller.dart';
import 'package:thumb_biomech_monitor_glove/features/recommendations/application/recommendation_service.dart';
import 'package:thumb_biomech_monitor_glove/features/recommendations/domain/models/research_recommendation.dart';
import 'package:thumb_biomech_monitor_glove/features/recommendations/presentation/recommendations_page.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Helpers
// ─────────────────────────────────────────────────────────────────────────────

final _t0 = DateTime.utc(2026, 3, 1, 9);

MonitoringSession _session({
  String id = 's1',
  DateTime? start,
  Duration length = const Duration(minutes: 1),
  int movements = 0,
  SessionDataSource source = SessionDataSource.demo,
  List<PauseInterval>? pauses,
}) {
  final s = start ?? _t0;
  return MonitoringSession(
    id: id,
    startTime: s,
    endTime: s.add(length),
    movementCount: movements,
    averageIpAngle: 30,
    maximumIpAngle: 50,
    averageMcpAngle: 20,
    maximumMcpAngle: 35,
    averageForce: 2,
    peakForce: 4,
    averageAngularVelocity: 12,
    averageMotionMagnitude: 0.3,
    dataSource: source,
    pauses: pauses,
  );
}

SensorReading _r(
  DateTime t, {
  double ip = 20,
  double mcp = 15,
  double force = 1,
  double av = 0,
  double mm = 0,
}) => SensorReading(
  timestamp: t,
  ipAngle: ip,
  mcpAngle: mcp,
  force: force,
  angularVelocity: av,
  motionMagnitude: mm,
);

/// Readings at [hz] covering [seconds]; IP ramps at 100 °/s (with IMU
/// confirmation) inside each [bursts] window and is constant otherwise.
List<SensorReading> _sampled(
  int hz,
  double seconds,
  List<(double, double)> bursts,
) {
  final out = <SensorReading>[];
  final stepMs = 1000 ~/ hz;
  var ip = 20.0;
  for (var ms = 0; ms <= seconds * 1000; ms += stepMs) {
    final t = ms / 1000.0;
    final active = bursts.any((b) => t > b.$1 && t <= b.$2);
    if (active) ip += 100.0 * stepMs / 1000.0;
    out.add(_r(
      _t0.add(Duration(milliseconds: ms)),
      ip: ip,
      av: active ? 20 : 0,
      mm: active ? 0.4 : 0,
    ));
  }
  return out;
}

class _FakeSource implements SensorDataSource {
  final _controller = StreamController<SensorReading>.broadcast(sync: true);

  void emit(SensorReading r) => _controller.add(r);

  @override
  Stream<SensorReading> get readings => _controller.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
}

class _FakeHardwareSource extends _FakeSource
    with ChangeNotifier
    implements HardwareSensorDataSource {
  @override
  HardwareStreamStatus get streamStatus => HardwareStreamStatus.streaming;
  @override
  String? get statusMessage => null;
}

class _MemoryRepo extends ChangeNotifier implements MonitoringSessionRepository {
  final sessions = <MonitoringSession>[];
  final readings = <String, List<SensorReading>>{};

  void add(MonitoringSession s, List<SensorReading> r) {
    sessions.add(s);
    readings[s.id] = r;
  }

  @override
  Future<void> saveSession(MonitoringSession session, {List<SensorReading>? readings}) async {
    sessions.removeWhere((s) => s.id == session.id);
    sessions.add(session);
    if (readings != null) this.readings[session.id] = readings;
  }

  @override
  Future<List<MonitoringSession>> getSessions() async =>
      List.of(sessions)..sort((a, b) => b.startTime.compareTo(a.startTime));

  @override
  Future<MonitoringSession?> getSessionById(String id) async {
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  @override
  Future<void> deleteSession(String id) async => sessions.removeWhere((s) => s.id == id);

  @override
  Future<void> saveSensorReadings(String sessionId, List<SensorReading> r) async =>
      readings[sessionId] = r;

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async =>
      readings[sessionId] ?? const [];
}

class _IntegrityCloud extends _MemoryRepo implements CloudIntegrityReporter {
  @override
  Set<String> incompleteSessionIds = {};
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

const _noDelay = CloudReadingsTransfer(delay: _skipDelay);
Future<void> _skipDelay(Duration _) async {}

List<Map<String, dynamic>> _rows(int n, {int offset = 0}) => [
  for (var i = 0; i < n; i++) {'id': 'r${i + offset}', 'n': i + offset},
];

/// Simulates a PostgREST table returning at most [cap] rows per request.
CloudPageFetcher _table(List<Map<String, dynamic>> all, {int? cap, void Function(int from)? onCall}) =>
    (from, to) async {
      onCall?.call(from);
      if (from >= all.length) return const [];
      var end = to + 1 > all.length ? all.length : to + 1;
      if (cap != null && end - from > cap) end = from + cap;
      return all.sublist(from, end);
    };

// ─────────────────────────────────────────────────────────────────────────────

void main() {
  // ── 1. Data source ─────────────────────────────────────────────────────────
  group('1. Session data source', () {
    test('defaults to demo and round-trips both sources through JSON', () {
      expect(_session().dataSource, SessionDataSource.demo);
      expect(_session().isSimulated, isTrue);

      for (final source in SessionDataSource.values) {
        final restored = MonitoringSession.fromJson(
          _session(source: source).toJson(),
        );
        expect(restored.dataSource, source);
      }
      expect(_session(source: SessionDataSource.hardware).toJson()['dataSource'], 'hardware');
    });

    test('legacy or malformed values are never read as hardware', () {
      final legacy = _session(source: SessionDataSource.hardware).toJson()
        ..remove('dataSource');
      expect(MonitoringSession.fromJson(legacy).dataSource, SessionDataSource.demo);

      for (final bad in [null, '', 'glove', 'hw', 1, true, 'real']) {
        expect(SessionDataSource.parse(bad), SessionDataSource.demo, reason: '$bad');
      }
      expect(SessionDataSource.parse('hardware'), SessionDataSource.hardware);
    });

    test('Supabase mapper writes data_source and defaults legacy rows to demo', () {
      final hw = _session(source: SessionDataSource.hardware);
      final row = MonitoringSessionSupabaseMapper.toMap(hw, userId: 'u1');
      expect(row['data_source'], 'hardware');
      expect(MonitoringSessionSupabaseMapper.fromMap(row).dataSource, SessionDataSource.hardware);

      final legacyRow = Map<String, dynamic>.from(row)..remove('data_source');
      expect(MonitoringSessionSupabaseMapper.fromMap(legacyRow).dataSource, SessionDataSource.demo);
    });

    test('local repository persists the source across a restart', () async {
      final dir = await Directory.systemTemp.createTemp('m5_source');
      final file = File('${dir.path}/sessions.json');
      try {
        final repo1 = LocalMonitoringSessionRepository(storageFile: file);
        await repo1.init();
        await repo1.saveSession(_session(id: 'demo'));
        await repo1.saveSession(_session(
          id: 'glove',
          start: _t0.add(const Duration(hours: 1)),
          source: SessionDataSource.hardware,
        ));

        final repo2 = LocalMonitoringSessionRepository(storageFile: file);
        await repo2.init();
        expect((await repo2.getSessionById('demo'))!.dataSource, SessionDataSource.demo);
        expect((await repo2.getSessionById('glove'))!.dataSource, SessionDataSource.hardware);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('controller records demo for Demo Mode and hardware for the glove', () async {
      final demo = _FakeSource();
      final glove = _FakeHardwareSource();
      final c = MonitoringController(demo, gloveSource: glove);

      await c.start();
      demo.emit(_r(DateTime.now().toUtc()));
      await c.stop();
      expect(c.lastCompletedSession!.dataSource, SessionDataSource.demo);

      expect(c.setHardwareMode(true), isTrue);
      await c.start();
      glove.emit(_r(DateTime.now().toUtc()));
      await c.stop();
      expect(c.lastCompletedSession!.dataSource, SessionDataSource.hardware);
      c.dispose();
    });
  });

  // ── 2. Pause-aware duration ────────────────────────────────────────────────
  group('2. Pause-aware session duration', () {
    test('model: no pauses, one pause, multiple pauses', () {
      final none = _session(pauses: const []);
      expect(none.activeDuration, const Duration(minutes: 1));
      expect(none.wallClockDuration, const Duration(minutes: 1));

      final one = _session(pauses: [
        PauseInterval(start: _t0.add(const Duration(seconds: 10)), end: _t0.add(const Duration(seconds: 25))),
      ]);
      expect(one.totalPausedDuration, const Duration(seconds: 15));
      expect(one.activeDuration, const Duration(seconds: 45));
      expect(one.wallClockDuration, const Duration(minutes: 1));

      final many = _session(pauses: [
        PauseInterval(start: _t0.add(const Duration(seconds: 5)), end: _t0.add(const Duration(seconds: 10))),
        PauseInterval(start: _t0.add(const Duration(seconds: 20)), end: _t0.add(const Duration(seconds: 30))),
        PauseInterval(start: _t0.add(const Duration(seconds: 50)), end: _t0.add(const Duration(seconds: 60))),
      ]);
      expect(many.activeDuration, const Duration(seconds: 35));

      final restored = MonitoringSession.fromJson(many.toJson());
      expect(restored.pauses, many.pauses);
      expect(restored.activeDuration, const Duration(seconds: 35));
    });

    test('model: legacy sessions have unknown pauses and active == wall', () {
      final legacy = _session();
      expect(legacy.pausesRecorded, isFalse);
      expect(legacy.activeDuration, legacy.wallClockDuration);
      expect(MonitoringSession.fromJson(legacy.toJson()).pauses, isNull);
    });

    test('model: invalid pause intervals are rejected, corrupt stored ones ignored', () {
      expect(
        () => _session(pauses: [
          PauseInterval(start: _t0.subtract(const Duration(seconds: 1)), end: _t0.add(const Duration(seconds: 5))),
        ]),
        throwsArgumentError,
      );
      expect(
        () => _session(pauses: [
          PauseInterval(start: _t0.add(const Duration(seconds: 10)), end: _t0.add(const Duration(seconds: 20))),
          PauseInterval(start: _t0.add(const Duration(seconds: 15)), end: _t0.add(const Duration(seconds: 30))),
        ]),
        throwsArgumentError,
      );
      final json = _session().toJson()..['pauses'] = [{'start': 'garbage'}];
      final restored = MonitoringSession.fromJson(json);
      expect(restored.pauses, isNull, reason: 'session kept, pause history unknown');
    });

    test('controller: session without pauses has active ≈ wall duration', () async {
      final src = _FakeSource();
      final c = MonitoringController(src);
      await c.start();
      await _wait(60);
      await c.stop();
      final s = c.lastCompletedSession!;
      expect(s.pauses, isEmpty);
      expect(s.activeDuration, s.wallClockDuration);
      c.dispose();
    });

    test('controller: one pause is excluded from active duration', () async {
      final src = _FakeSource();
      final c = MonitoringController(src);
      await c.start();
      await _wait(40);
      await c.pause();
      await _wait(150);
      await c.resume();
      await _wait(40);
      await c.stop();
      final s = c.lastCompletedSession!;
      expect(s.pauses, hasLength(1));
      expect(s.totalPausedDuration.inMilliseconds, greaterThanOrEqualTo(140));
      expect(s.activeDuration, s.wallClockDuration - s.totalPausedDuration);
      expect(s.activeDuration, lessThan(s.wallClockDuration - const Duration(milliseconds: 140)));
      expect((s.activeDuration - c.lastCompletedDuration).inMilliseconds.abs(), lessThan(30));
      c.dispose();
    });

    test('controller: multiple pause/resume cycles are all recorded in order', () async {
      final src = _FakeSource();
      final c = MonitoringController(src);
      await c.start();
      for (var i = 0; i < 3; i++) {
        await _wait(20);
        await c.pause();
        await _wait(60);
        await c.resume();
      }
      await c.stop();
      final s = c.lastCompletedSession!;
      expect(s.pauses, hasLength(3));
      for (var i = 1; i < 3; i++) {
        expect(s.pauses![i].start.isBefore(s.pauses![i - 1].end), isFalse);
      }
      expect(s.totalPausedDuration.inMilliseconds, greaterThanOrEqualTo(170));
      expect(s.activeDuration, s.wallClockDuration - s.totalPausedDuration);
      c.dispose();
    });

    test('controller: finalising while paused closes the pause at the end time', () async {
      final src = _FakeSource();
      final c = MonitoringController(src);
      await c.start();
      await _wait(30);
      await c.pause();
      await _wait(120);
      await c.stop();
      final s = c.lastCompletedSession!;
      expect(s.pauses, hasLength(1));
      expect(s.pauses!.single.end, s.endTime);
      expect(s.totalPausedDuration.inMilliseconds, greaterThanOrEqualTo(110));
      expect(s.activeDuration.inMilliseconds, lessThan(s.wallClockDuration.inMilliseconds - 110));
      c.dispose();
    });

    test('controller: empty demo session is valid; empty glove session is not saved', () async {
      final demo = _FakeSource();
      final glove = _FakeHardwareSource();
      final c = MonitoringController(demo, gloveSource: glove);
      await c.start();
      await c.stop();
      final s = c.lastCompletedSession!;
      expect(s.pauses, isEmpty);
      expect(s.activeDuration, s.wallClockDuration);
      expect(s.isSimulated, isTrue);

      c.setHardwareMode(true);
      await c.start();
      await c.stop();
      expect(c.lastCompletedSession, isNull);
      expect(c.sourceError, contains('No valid glove readings'));
      c.dispose();
    });

    test('live movements per minute uses active time, not paused time', () async {
      final src = _FakeSource();
      final c = MonitoringController(src);
      await c.start();
      await _wait(50);
      await c.pause();
      final beforePause = c.elapsedDuration;
      await _wait(200);
      expect(c.elapsedDuration, beforePause, reason: 'clock stops while paused');
      await c.stop();
      c.dispose();
    });
  });

  // ── 4. Unified movement detection ──────────────────────────────────────────
  group('4. Unified rate-based movement detection', () {
    const bursts = [(1.0, 1.6), (3.0, 3.8), (6.0, 6.5)];

    test('same motion gives the same events at 10 Hz, 20 Hz and 100 Hz', () {
      final results = <int, List<DetectedMovement>>{};
      for (final hz in [10, 20, 100]) {
        final d = MovementDetectionService();
        for (final r in _sampled(hz, 8, bursts)) {
          d.processReading(r);
        }
        d.markStopped();
        results[hz] = d.completedMovements;
      }
      for (final hz in [10, 20, 100]) {
        expect(results[hz], hasLength(3), reason: '$hz Hz');
      }
      // Durations agree within one 10 Hz sample.
      for (var i = 0; i < 3; i++) {
        final ref = results[10]![i].duration.inMilliseconds;
        for (final hz in [20, 100]) {
          expect((results[hz]![i].duration.inMilliseconds - ref).abs(), lessThanOrEqualTo(100),
              reason: 'event $i at $hz Hz');
        }
      }
    });

    test('a slow drift spread over many samples is not counted as movement', () {
      // 1° per 100 ms = 10 °/s, far below the 80 °/s provisional threshold,
      // even though the per-sample IMU signal is active.
      final d = MovementDetectionService();
      for (var i = 0; i < 50; i++) {
        d.processReading(_r(_t0.add(Duration(milliseconds: i * 100)), ip: 20.0 + i, av: 20, mm: 0.4));
      }
      d.markStopped();
      expect(d.movementCount, 0);
    });

    test('a large timestamp gap closes the event and infers no motion across it', () {
      final d = MovementDetectionService();
      d.processReading(_r(_t0, ip: 20));
      d.processReading(_r(_t0.add(const Duration(milliseconds: 100)), ip: 30, av: 20)); // start
      d.processReading(_r(_t0.add(const Duration(milliseconds: 200)), ip: 40, av: 20));
      d.processReading(_r(_t0.add(const Duration(milliseconds: 300)), ip: 50, av: 20));
      expect(d.isMoving, isTrue);
      // 5 s gap with a large angle jump: closed at the last active reading,
      // and the jump itself is not treated as movement.
      d.processReading(_r(_t0.add(const Duration(seconds: 5)), ip: 90, av: 20));
      expect(d.isMoving, isFalse);
      expect(d.movementCount, 1);
      expect(d.completedMovements.single.end, _t0.add(const Duration(milliseconds: 300)));
    });

    test('duplicate and out-of-order readings are ignored', () {
      final d = MovementDetectionService();
      d.processReading(_r(_t0, ip: 20));
      d.processReading(_r(_t0, ip: 60, av: 20)); // duplicate timestamp
      d.processReading(_r(_t0.subtract(const Duration(milliseconds: 50)), ip: 90, av: 20));
      expect(d.isMoving, isFalse);
    });

    test('markStopped at a pause prevents a delta across the pause boundary', () {
      final d = MovementDetectionService();
      d.processReading(_r(_t0, ip: 20, av: 20));
      d.markStopped(); // pause
      // First reading after resume, 100 ms later, 40° away: no baseline yet.
      d.processReading(_r(_t0.add(const Duration(milliseconds: 100)), ip: 60, av: 20));
      expect(d.isMoving, isFalse);
    });

    test('legacy per-sample thresholds are converted to rates', () {
      final d = MovementDetectionService(ipAngleChangeDeg: 5.0, mcpAngleChangeDeg: 4.0);
      expect(d.ipRateThreshold, closeTo(50.0, 1e-9));
      expect(d.mcpRateThreshold, closeTo(40.0, 1e-9));
      final cfg = const BiomechanicalAnalysisConfig();
      expect(cfg.effectiveIpAngleRate, closeTo(80.0, 1e-9));
      expect(cfg.movementAngularVelocityDegPerSec, 15.0);
    });

    test('saved-session analysis replays the live detector (with pauses)', () {
      // Live: process readings, markStopped on pause, skip paused readings,
      // markStopped on stop — exactly what MonitoringController does.
      // The second burst (3.9-5.0 s) is interrupted by a pause (4.25-4.55 s)
      // and continues after it.
      final all = _sampled(10, 10, const [(1.0, 1.6), (3.9, 5.0), (7.0, 7.8)]);
      final pauseStart = _t0.add(const Duration(milliseconds: 4250));
      final pauseEnd = _t0.add(const Duration(milliseconds: 4550));
      final live = MovementDetectionService();
      final recorded = <SensorReading>[];
      var paused = false;
      for (final r in all) {
        if (!paused && !r.timestamp.isBefore(pauseStart) && r.timestamp.isBefore(pauseEnd)) {
          paused = true;
          live.markStopped();
        }
        if (paused && !r.timestamp.isBefore(pauseEnd)) paused = false;
        if (paused) continue;
        live.processReading(r);
        recorded.add(r);
      }
      live.markStopped();

      final analysis = BiomechanicalAnalysisService.analyze(
        sessionId: 'agree',
        readings: recorded,
        pauses: [PauseInterval(start: pauseStart, end: pauseEnd)],
      );
      expect(analysis.movementCount, live.movementCount);
      expect(analysis.movementIntervals.map((i) => (i.startTime, i.endTime)).toList(),
          live.completedMovements.map((e) => (e.start, e.end)).toList());
      // The pause split the second burst: 4 events, not 3.
      expect(live.movementCount, 4);
    });

    test('MonitoringController live count equals the saved-session replay', () async {
      const minDur = Duration(milliseconds: 40);
      const debounce = Duration(milliseconds: 60);
      final src = _FakeSource();
      final c = MonitoringController(
        src,
        detector: MovementDetectionService(
          minimumMovementDuration: minDur,
          movementEndDebounce: debounce,
        ),
      );
      var ip = 20.0;
      Future<void> burst(int n) async {
        for (var i = 0; i < n; i++) {
          ip = ip == 20.0 ? 40.0 : 20.0;
          src.emit(_r(DateTime.now().toUtc(), ip: ip, av: 30, mm: 0.5));
          await _wait(20);
        }
      }

      Future<void> rest(int n) async {
        for (var i = 0; i < n; i++) {
          src.emit(_r(DateTime.now().toUtc(), ip: ip));
          await _wait(20);
        }
      }

      await c.start();
      await rest(2);
      await burst(6);
      await rest(6);
      await burst(6);
      await c.pause(); // mid-movement
      await _wait(80);
      await c.resume();
      await rest(2);
      await burst(6);
      await c.stop(); // mid-movement

      final s = c.lastCompletedSession!;
      expect(s.movementCount, greaterThanOrEqualTo(2));
      final replay = BiomechanicalAnalysisService.analyze(
        sessionId: s.id,
        startTime: s.startTime,
        endTime: s.endTime,
        readings: c.lastSessionReadings,
        pauses: s.pauses,
        config: const BiomechanicalAnalysisConfig(
          minimumMovementDuration: minDur,
          movementEndDebounce: debounce,
        ),
      );
      expect(replay.movementCount, s.movementCount);
      c.dispose();
    });
  });

  // ── 3. Gap-aware analysis ──────────────────────────────────────────────────
  group('3. Gap-aware biomechanical analysis', () {
    test('a large gap is excluded from force and angular-velocity exposure', () {
      // Two 1 s clusters at 10 Hz (force 2 N, |ω| 10 °/s) separated by 10 s.
      final readings = [
        for (var i = 0; i <= 10; i++) _r(_t0.add(Duration(milliseconds: i * 100)), force: 2, av: 10),
        for (var i = 0; i <= 10; i++)
          _r(_t0.add(Duration(milliseconds: 11000 + i * 100)), force: 2, av: 10),
      ];
      final a = BiomechanicalAnalysisService.analyze(sessionId: 'gap', readings: readings);
      expect(a.cumulativeForceExposure, closeTo(4.0, 1e-6)); // 2 N × 2 s, not 2 N × 12 s
      expect(a.cumulativeAngularVelocityExposure, closeTo(20.0, 1e-6));
      expect(a.excludedGapCount, 1);
      expect(a.excludedGapDuration, const Duration(seconds: 10));
      expect(a.observedDuration, const Duration(seconds: 2));
      expect(a.dataCoveragePercentage, closeTo(2 / 12 * 100, 1e-6));
    });

    test('the maximum integration interval is configurable', () {
      final readings = [
        _r(_t0, force: 2),
        _r(_t0.add(const Duration(seconds: 1)), force: 2),
      ];
      final strict = BiomechanicalAnalysisService.analyze(sessionId: 'a', readings: readings);
      final relaxed = BiomechanicalAnalysisService.analyze(
        sessionId: 'a',
        readings: readings,
        config: const BiomechanicalAnalysisConfig(maxReadingGap: Duration(seconds: 2)),
      );
      expect(strict.cumulativeForceExposure, 0.0);
      expect(strict.excludedGapCount, 1);
      expect(relaxed.cumulativeForceExposure, closeTo(2.0, 1e-9));
      expect(relaxed.excludedGapCount, 0);
    });

    test('paused intervals are excluded and do not dilute movements per minute', () {
      final pause = PauseInterval(
        start: _t0.add(const Duration(seconds: 10)),
        end: _t0.add(const Duration(seconds: 40)),
      );
      final session = _session(movements: 6, pauses: [pause]); // 60 s wall, 30 s active
      final readings = [
        for (var i = 0; i <= 100; i++) _r(_t0.add(Duration(milliseconds: i * 100)), force: 1),
        for (var i = 0; i <= 200; i++) _r(_t0.add(Duration(milliseconds: 40000 + i * 100)), force: 1),
      ];
      final a = BiomechanicalAnalysisService.analyze(sessionId: session.id, session: session, readings: readings);
      expect(a.pausedDuration, const Duration(seconds: 30));
      expect(a.effectiveActiveDuration, const Duration(seconds: 30));
      expect(a.wallClockDuration, const Duration(minutes: 1));
      expect(a.excludedGapCount, 0, reason: 'a pause is not a data gap');
      expect(a.cumulativeForceExposure, closeTo(30.0, 1e-6)); // 1 N × 30 s observed
      expect(a.movementsPerMinute, closeTo(12.0, 1e-9)); // 6 / 0.5 min

      final analytics = AnalyticsService.calculate(sessionId: session.id, session: session, readings: readings);
      expect(analytics.movementsPerMinute, closeTo(12.0, 1e-9));
      expect(analytics.pausedDuration, const Duration(seconds: 30));
    });

    test('angular change is summed only over valid intervals', () {
      final readings = [
        _r(_t0, ip: 10),
        _r(_t0.add(const Duration(milliseconds: 100)), ip: 12),
        _r(_t0.add(const Duration(seconds: 5)), ip: 80), // after a gap: not a measured change
        _r(_t0.add(const Duration(milliseconds: 5100)), ip: 83),
      ];
      final a = BiomechanicalAnalysisService.analyze(sessionId: 'ang', readings: readings);
      expect(a.cumulativeAbsoluteIpAngularChange, closeTo(5.0, 1e-9));
      expect(a.averageIpAngularChange, closeTo(2.5, 1e-9));
      expect(a.ipAngleExcursion, 73.0, reason: 'extremes are still measured values');
    });

    test('a rest interval spanning a gap is not reported as measured rest', () {
      final readings = [
        ..._sampled(10, 3, const [(1.0, 1.6)]),
        ..._sampled(10, 3, const [(1.0, 1.6)])
            .map((r) => _r(r.timestamp.add(const Duration(seconds: 20)), ip: r.ipAngle, av: r.angularVelocity, mm: r.motionMagnitude)),
      ];
      final a = BiomechanicalAnalysisService.analyze(sessionId: 'rest', readings: readings);
      expect(a.movementCount, 2);
      expect(a.averageRestInterval, Duration.zero);
    });

    test('exposure index angular-change rate uses observed time', () {
      final readings = [
        for (var i = 0; i <= 10; i++) _r(_t0.add(Duration(milliseconds: i * 100)), ip: i.isEven ? 10 : 20),
        _r(_t0.add(const Duration(seconds: 61)), ip: 10),
      ];
      final a = BiomechanicalAnalysisService.analyze(sessionId: 'rate', readings: readings);
      expect(a.observedDuration, const Duration(seconds: 1));
      final idx = ResearchExposureIndexService.calculate(a);
      // 100° of change in 1 s observed = 100 °/s, capped at 100 component.
      expect(idx.jointMotionComponent, greaterThan(50));
    });
  });

  // ── 5. Empty-data and timestamp fallbacks ──────────────────────────────────
  group('5. Analytics edge cases', () {
    test('session without readings: min, excursion and peaks are unavailable', () {
      final s = _session(movements: 3);
      final a = AnalyticsService.calculate(sessionId: s.id, session: s, readings: const []);
      expect(a.hasReadings, isFalse);
      expect(a.minimumIpAngle, isNull);
      expect(a.minimumMcpAngle, isNull);
      expect(a.ipAngleExcursion, isNull);
      expect(a.mcpAngleExcursion, isNull);
      expect(a.peakAngularVelocity, isNull, reason: 'was the average (12) before');
      expect(a.peakMotionMagnitude, isNull, reason: 'was the average (0.3) before');
      // Live-measured summaries are still reported.
      expect(a.averageIpAngle, 30);
      expect(a.maximumIpAngle, 50);
      expect(a.peakForce, 4);

      final restored = SessionAnalytics.fromJson(a.toJson());
      expect(restored, a);
      expect(restored.peakAngularVelocity, isNull);
    });

    test('biomechanical analysis without readings does not fabricate values', () {
      final s = _session(movements: 3);
      final a = BiomechanicalAnalysisService.analyze(sessionId: s.id, session: s, readings: const []);
      expect(a.hasReadings, isFalse);
      expect(a.peakAngularVelocity, 0.0, reason: 'placeholder, not the session average');
      expect(a.ipAngleExcursion, 0.0, reason: 'placeholder, not max - average');
      expect(a.dataCoveragePercentage, isNull);
      expect(a.averageForce, 2.0);
      expect(a.peakForce, 4.0);
    });

    test('recommendations use the actual generation time', () {
      final before = DateTime.now().toUtc().subtract(const Duration(seconds: 1));
      final rec = ResearchRecommendation(
        id: 'x',
        title: 't',
        description: 'd',
        category: RecommendationCategory.general,
        priority: RecommendationPriority.informational,
        evidence: 'e',
      );
      expect(rec.generatedAt.isAfter(before), isTrue);
      expect(rec.generatedAt.isUtc, isTrue);
      expect(rec.generatedAt, isNot(DateTime.utc(2026, 9, 10)));

      final analysis = BiomechanicalAnalysisService.analyze(
        sessionId: 'r',
        readings: [
          for (var i = 0; i <= 600; i++)
            _r(_t0.add(Duration(milliseconds: i * 100)), force: 9, av: 200, mm: 0.5),
        ],
      );
      final recs = const RecommendationService().generateRecommendations(analysis);
      expect(recs, isNotEmpty);
      for (final r in recs) {
        expect(r.generatedAt.isAfter(before), isTrue);
      }
      final fixed = DateTime.utc(2025, 1, 2);
      expect(
        const RecommendationService()
            .generateRecommendations(analysis, timestamp: fixed)
            .first
            .generatedAt,
        fixed,
      );
    });
  });

  // ── 6. Pagination ──────────────────────────────────────────────────────────
  group('6. Cloud reading pagination', () {
    for (final n in [0, 999, 1000, 1001, 2500]) {
      test('retrieves all $n rows in order', () async {
        final all = _rows(n);
        final calls = <int>[];
        final got = await _noDelay.fetchAllPages(_table(all, onCall: calls.add));
        expect(got.length, n);
        expect(got.map((r) => r['n']).toList(), List.generate(n, (i) => i));
        expect(calls.last, n, reason: 'stops on the first empty page');
      });
    }

    test('works when the server caps pages below the requested size', () async {
      final got = await _noDelay.fetchAllPages(_table(_rows(2300), cap: 500));
      expect(got.length, 2300);
    });

    test('a page that fails transiently is retried', () async {
      var failures = 0;
      final inner = _table(_rows(2100));
      final got = await _noDelay.fetchAllPages((from, to) {
        if (from == 1000 && failures < 2) {
          failures++;
          throw Exception('timeout');
        }
        return inner(from, to);
      });
      expect(got.length, 2100);
      expect(failures, 2);
    });

    test('a page that keeps failing fails the whole read (no partial data)', () async {
      final inner = _table(_rows(2100));
      expect(
        () => _noDelay.fetchAllPages((from, to) {
          if (from == 1000) throw Exception('server error');
          return inner(from, to);
        }),
        throwsA(isA<CloudTransferException>()),
      );
    });

    test('duplicate rows across pages are kept once', () async {
      final all = _rows(1500);
      final got = await _noDelay.fetchAllPages((from, to) async {
        if (from >= all.length) return const [];
        // Each page repeats the last 10 rows of the previous one.
        final start = from == 0 ? 0 : from - 10;
        final end = to + 1 > all.length ? all.length : to + 1;
        return all.sublist(start, end);
      });
      expect(got.length, 1500);
      expect(got.map((r) => r['id']).toSet().length, 1500);
    });

    test('a server that ignores the range cannot cause an endless loop', () async {
      final page = _rows(1000);
      expect(
        () => _noDelay.fetchAllPages((from, to) async => page),
        throwsA(isA<CloudTransferException>()),
      );
    });

    test('uploads in chunks and retries a failed chunk', () async {
      final written = <List<Map<String, dynamic>>>[];
      var failed = false;
      const t = CloudReadingsTransfer(chunkSize: 250, delay: _skipDelay);
      await t.uploadInChunks(_rows(1001), (chunk) async {
        if (!failed && written.length == 2) {
          failed = true;
          throw Exception('flaky');
        }
        written.add(chunk);
      });
      expect(written.length, 5);
      expect(written.expand((c) => c).length, 1001);
    });

    test('an upload chunk that keeps failing fails the upload', () async {
      const t = CloudReadingsTransfer(chunkSize: 100, maxAttempts: 2, delay: _skipDelay);
      expect(
        () => t.uploadInChunks(_rows(300), (chunk) async {
          if (chunk.first['n'] == 100) throw Exception('down');
        }),
        throwsA(isA<CloudTransferException>()),
      );
    });
  });

  // ── 7. Integrity and synchronisation ───────────────────────────────────────
  group('7. Data integrity and synchronisation', () {
    test('incomplete uploads are detected from the session row', () {
      final reason = SupabaseMonitoringSessionRepository.incompleteReason;
      expect(reason({'readings_complete': false, 'reading_count': 10}), isNotNull);
      expect(reason({'readings_complete': true, 'reading_count': 10}, fetchedCount: 9), isNotNull);
      expect(reason({'readings_complete': true, 'reading_count': 10}, fetchedCount: 10), isNull);
      expect(reason({'readings_complete': null, 'reading_count': null}, fetchedCount: 5), isNull,
          reason: 'legacy rows are returned unverified');
      expect(reason(<String, dynamic>{}), isNull);
    });

    test('missing-column errors are recognised (migration 002 not applied)', () {
      expect(
        SupabaseMonitoringSessionRepository.isMissingColumnError(
          const PostgrestException(message: 'column not found', code: 'PGRST204'),
        ),
        isTrue,
      );
      expect(
        SupabaseMonitoringSessionRepository.isMissingColumnError(
          const PostgrestException(message: 'other', code: '23505'),
        ),
        isFalse,
      );
      expect(SupabaseIncompleteDataException('x'), isA<SupabaseRepositoryException>());
    });

    test('an incomplete cloud session is never marked synced', () async {
      final local = LocalMonitoringSessionRepository(isInitialized: true);
      final cloud = _IntegrityCloud();
      final merged = MergedSessionRepository(local: local, cloud: cloud);
      cloud.add(_session(id: 'ok'), const []);
      cloud.add(_session(id: 'partial', start: _t0.add(const Duration(hours: 1))), const []);
      cloud.incompleteSessionIds = {'partial'};

      await merged.getSessions();
      expect(merged.cloudSessionIds, {'ok', 'partial'});
      expect(merged.incompleteCloudSessionIds, {'partial'});
      expect(merged.verifiedCloudSessionIds, {'ok'});

      final sync = SessionSyncService(localRepository: local, cloudRepository: cloud);
      sync.markPresentInCloud(merged.verifiedCloudSessionIds);
      expect(sync.getSyncState('ok'), SyncState.synced);
      expect(sync.getSyncState('partial'), isNot(SyncState.synced));
    });
  });

  // ── 8. Simulated-data disclosure ───────────────────────────────────────────
  group('8. Simulated-data disclosure', () {
    List<SensorReading> readings() => [
      for (var i = 0; i <= 20; i++) _r(_t0.add(Duration(milliseconds: i * 100)), force: 2, av: 10),
    ];

    Future<void> pumpPage(WidgetTester tester, Widget page) async {
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('Analytics marks a Demo Mode session as simulated', (tester) async {
      final repo = _MemoryRepo()..add(_session(), readings());
      await pumpPage(tester, AnalyticsPage(repository: repo));
      expect(find.byKey(const Key('analytics_data_source_notice')), findsOneWidget);
      expect(find.text('Demo Mode · Simulated data'), findsOneWidget);
      expect(find.textContaining('not measurements from the glove'), findsOneWidget);
    });

    testWidgets('Analytics does not mark a glove session as simulated', (tester) async {
      final repo = _MemoryRepo()..add(_session(source: SessionDataSource.hardware), readings());
      await pumpPage(tester, AnalyticsPage(repository: repo));
      expect(find.text('Demo Mode · Simulated data'), findsNothing);
      expect(find.text('Glove recording · research prototype measurements'), findsOneWidget);
    });

    testWidgets('Recommendations marks a Demo Mode session as simulated', (tester) async {
      final repo = _MemoryRepo()..add(_session(), readings());
      await pumpPage(tester, RecommendationsPage(repository: repo));
      expect(find.byKey(const Key('recommendations_data_source_notice')), findsOneWidget);
      expect(find.text('Demo Mode · Simulated data'), findsOneWidget);
    });

    testWidgets('Recommendations does not mark a glove session as simulated', (tester) async {
      final repo = _MemoryRepo()..add(_session(source: SessionDataSource.hardware), readings());
      await pumpPage(tester, RecommendationsPage(repository: repo));
      expect(find.text('Demo Mode · Simulated data'), findsNothing);
      expect(find.text('Glove recording · research prototype measurements'), findsOneWidget);
    });
  });
}
