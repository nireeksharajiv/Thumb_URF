import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/models/monitoring_session.dart';
import '../../../core/models/sensor_reading.dart';
import '../../../core/services/auth_repository.dart';
import '../../../core/services/local_monitoring_session_repository.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/services/movement_detection_service.dart';
import '../../../core/services/sensor_data_source.dart';
import '../../../core/services/session_statistics_accumulator.dart';
import '../../../core/services/session_sync_service.dart';
import '../../../core/utils/uuid_generator.dart';
import '../../settings/application/settings_service.dart';

enum MonitoringStatus { stopped, active, paused }

/// Converts a source-agnostic reading stream into UI-ready monitoring state.
///
/// Responsibilities:
/// - Tracks session lifecycle (start / pause / resume / stop).
/// - Measures active elapsed time, excluding paused intervals.
/// - Feeds readings into [MovementDetectionService] for event detection.
/// - Accumulates per-session sensor statistics via [SessionStatisticsAccumulator].
/// - Buffers raw [SensorReading]s during the active session.
/// - On stop, builds a completed [MonitoringSession] and persists both session
///   and readings via [MonitoringSessionRepository] (if provided).
/// - Gracefully captures persistence errors without disrupting monitoring UI.
/// - Automatically initiates cloud synchronization via [SessionSyncService] when
///   [SettingsService.settings.autoCloudSync] is enabled and user is authenticated.
class MonitoringController extends ChangeNotifier {
  MonitoringController(
    this._dataSource, {
    MovementDetectionService? detector,
    this.repository,
    this.fallbackRepository,
    this.settingsService,
    this.syncService,
    this.authRepository,
    this.gloveSource,
  })  : _detector = detector ?? MovementDetectionService(),
        _demoSource = _dataSource {
    _attachSource();
  }

  SensorDataSource _dataSource;
  final SensorDataSource _demoSource;
  /// The glove source used in Hardware Mode, if the app provides one.
  final HardwareSensorDataSource? gloveSource;
  StreamSubscription<SensorReading>? _readingSubscription;
  HardwareSensorDataSource? _listenedHardware;
  final MovementDetectionService _detector;
  final MonitoringSessionRepository? repository;
  final LocalMonitoringSessionRepository? fallbackRepository;
  final SettingsService? settingsService;
  final SessionSyncService? syncService;
  final AuthRepository? authRepository;
  final SessionStatisticsAccumulator _accumulator = SessionStatisticsAccumulator();
  final List<SensorReading> _sessionReadings = [];

  Timer? _elapsedTimer;

  // Active-duration tracking.
  DateTime? _activeSince;
  Duration _elapsedBeforePause = Duration.zero;

  // Wall-clock start of the current/last session (for MonitoringSession.startTime).
  DateTime? _sessionWallStart;

  // Pause tracking: closed pause intervals plus the start of an open pause.
  final List<PauseInterval> _pauses = [];
  DateTime? _pauseStartedAt;

  // Data source of the current session, fixed when the session starts.
  SessionDataSource _sessionDataSource = SessionDataSource.demo;

  /// True when the session is currently emitting data.
  bool get _isRunning => status == MonitoringStatus.active;

  // ── Public state ──────────────────────────────────────────────────────────

  SensorReading? currentReading;
  MonitoringStatus status = MonitoringStatus.stopped;

  /// Active (non-paused) duration of the most recently completed session.
  Duration lastCompletedDuration = Duration.zero;

  /// The most recently finalised [MonitoringSession], or null if none yet.
  MonitoringSession? lastCompletedSession;

  /// Error message if session persistence fails, or null if successful.
  String? persistenceError;

  bool get hasPersistenceError => persistenceError != null;

  /// True when the primary save failed but the session was stored in the
  /// on-device fallback repository instead.
  bool savedToFallback = false;

  bool _isBusy = false;
  bool _isStopping = false;

  /// True while a start / pause / resume / stop transition is in progress.
  /// Further lifecycle calls are ignored until it completes.
  bool get isBusy => _isBusy;

  /// True while [stop] is finalising and saving the session.
  bool get isStopping => _isStopping;

  /// Sensor readings captured during the most recent session.
  List<SensorReading> get lastSessionReadings =>
      List.unmodifiable(_sessionReadings);

  /// Whether displayed readings are simulated rather than from glove hardware.
  ///
  /// Defaults to `true` for any source not explicitly marked as
  /// [HardwareSensorDataSource]. A BLE connection alone never changes this.
  bool get usesSimulatedData => _dataSource is! HardwareSensorDataSource;

  // ── Data source / mode ────────────────────────────────────────────────────

  /// Error from the data source (e.g. glove not connected, connection lost),
  /// or null. Cleared when a session starts.
  String? sourceError;

  /// Whether a physical glove source is available to switch to.
  bool get hasHardwareSource => gloveSource != null;

  /// True when readings come from the glove (Hardware Mode).
  bool get isHardwareMode => _dataSource is HardwareSensorDataSource;

  /// The active hardware source, or null in Demo Mode.
  HardwareSensorDataSource? get hardwareSource =>
      _dataSource is HardwareSensorDataSource
          ? _dataSource as HardwareSensorDataSource
          : null;

  /// Switches between Demo Mode and Hardware Mode.
  ///
  /// Only allowed while no session is running, so a session never mixes
  /// simulated and glove readings. Returns false if the switch was refused.
  bool setHardwareMode(bool enabled) {
    if (status != MonitoringStatus.stopped || _isBusy) return false;
    final target = enabled ? gloveSource : _demoSource;
    if (target == null) return false;
    if (identical(target, _dataSource)) return true;
    _dataSource = target;
    currentReading = null;
    sourceError = null;
    _attachSource();
    notifyListeners();
    return true;
  }

  /// Subscribes to the current source only (cancelling any previous one).
  void _attachSource() {
    _readingSubscription?.cancel();
    _readingSubscription = _dataSource.readings.listen(
      _onReading,
      onError: _onSourceError,
    );
    _listenedHardware?.removeListener(notifyListeners);
    _listenedHardware = hardwareSource;
    _listenedHardware?.addListener(notifyListeners);
  }

  void _onReading(SensorReading reading) {
    currentReading = reading;
    if (_isRunning) {
      _detector.processReading(reading);
      _accumulator.add(reading);
      _sessionReadings.add(reading);
    }
    notifyListeners();
  }

  /// The source can no longer deliver data: keep what was recorded, pause
  /// the session and explain why. Nothing is substituted for missing data.
  void _onSourceError(Object error) {
    sourceError = error.toString();
    if (isActive && !_isBusy) {
      unawaited(pause());
    } else {
      notifyListeners();
    }
  }

  bool get isActive => status == MonitoringStatus.active;
  bool get isPaused => status == MonitoringStatus.paused;

  // ── Elapsed active time ───────────────────────────────────────────────────

  /// Active (non-paused) elapsed time for the current session.
  Duration get elapsedDuration {
    if (_activeSince == null) return _elapsedBeforePause;
    return _elapsedBeforePause + DateTime.now().difference(_activeSince!);
  }

  // ── Movement detection passthrough ────────────────────────────────────────

  /// Whether the thumb is currently in an active movement phase.
  bool get isMoving => _detector.isMoving;

  /// Total completed movement events in the current session.
  int get movementCount => _detector.movementCount;

  /// Duration of the ongoing movement, or [Duration.zero] when resting.
  Duration get currentMovementDuration => _detector.currentMovementDuration;

  /// Movement frequency (movements per minute) over active monitoring time.
  ///
  /// Paused time is excluded, so pausing does not dilute the rate. This uses
  /// the same definition as saved-session analytics
  /// (movement count / active duration).
  double get movementsPerMinute {
    final minutes = elapsedDuration.inMilliseconds / 60000.0;
    if (minutes <= 0) return 0.0;
    return _detector.movementCount / minutes;
  }

  /// Pause intervals recorded so far in the current session (closed ones).
  List<PauseInterval> get recordedPauses => List.unmodifiable(_pauses);

  // ── Session lifecycle ─────────────────────────────────────────────────────

  /// Runs a lifecycle transition, rejecting overlapping calls.
  Future<void> _transition(Future<void> Function() action) async {
    if (_isBusy) return;
    _isBusy = true;
    notifyListeners();
    try {
      await action();
    } finally {
      _isBusy = false;
      _isStopping = false;
      notifyListeners();
    }
  }

  Future<void> start() async {
    if (status != MonitoringStatus.stopped) return;
    await _transition(() async {
      sourceError = null;
      // Start the source first: Hardware Mode must not begin a session (or
      // fall back to demo data) when the glove is not connected.
      try {
        await _dataSource.start();
      } catch (e) {
        sourceError = e.toString();
        return;
      }
      _elapsedBeforePause = Duration.zero;
      _activeSince = DateTime.now();
      _sessionWallStart = _activeSince;
      _pauses.clear();
      _pauseStartedAt = null;
      _sessionDataSource = usesSimulatedData
          ? SessionDataSource.demo
          : SessionDataSource.hardware;
      status = MonitoringStatus.active;
      _detector.reset();
      _accumulator.reset();
      _sessionReadings.clear();
      lastCompletedSession = null;
      persistenceError = null;
      savedToFallback = false;
      _startElapsedTimer();
    });
  }

  Future<void> pause() async {
    if (!isActive) return;
    await _transition(() async {
      final now = DateTime.now();
      _elapsedBeforePause = _activeSince == null
          ? _elapsedBeforePause
          : _elapsedBeforePause + now.difference(_activeSince!);
      _activeSince = null;
      _pauseStartedAt = now.toUtc();
      _elapsedTimer?.cancel();
      status = MonitoringStatus.paused;
      _detector.markStopped();
      await _dataSource.pause();
    });
  }

  Future<void> resume() async {
    if (!isPaused) return;
    await _transition(() async {
      try {
        await _dataSource.resume();
      } catch (e) {
        sourceError = e.toString();
        return; // Stay paused.
      }
      sourceError = null;
      final now = DateTime.now();
      _closeOpenPause(now.toUtc());
      _activeSince = now;
      status = MonitoringStatus.active;
      _startElapsedTimer();
    });
  }

  Future<void> stop() async {
    if (status == MonitoringStatus.stopped) return;
    await _transition(() async {
      _isStopping = true;
      final stopTime = DateTime.now().toUtc();
      // Finalising while paused: the open pause ends when the session ends.
      _closeOpenPause(stopTime);
      final activeDuration = elapsedDuration;
      _elapsedBeforePause = Duration.zero;
      _activeSince = null;
      _elapsedTimer?.cancel();
      status = MonitoringStatus.stopped;
      lastCompletedDuration = activeDuration;
      _detector.markStopped();
      notifyListeners();
      await _dataSource.stop();
      await _finaliseSession(stopTime);
    });
  }

  void _closeOpenPause(DateTime end) {
    final started = _pauseStartedAt;
    if (started == null) return;
    _pauseStartedAt = null;
    final safeEnd = end.isBefore(started) ? started : end;
    _pauses.add(PauseInterval(start: started, end: safeEnd));
  }

  // ── Private helpers ───────────────────────────────────────────────────────

  Future<void> _finaliseSession(DateTime stopTime) async {
    final wallStart = _sessionWallStart;
    if (wallStart == null) return;

    // A hardware session with no valid readings has no measurements; saving
    // it would store placeholder zeros as if they were measured.
    if (isHardwareMode && _sessionReadings.isEmpty) {
      sourceError = 'No valid glove readings were received, so no session was saved.';
      _sessionWallStart = null;
      return;
    }

    final wallEnd = stopTime;
    // Ensure endTime is never before startTime (e.g. if stop() is called
    // within the same millisecond as start()).
    final safeEnd = wallEnd.isAfter(wallStart.toUtc())
        ? wallEnd
        : wallStart.toUtc().add(const Duration(milliseconds: 1));

    // Keep every pause inside [start, end] even with clock jitter.
    final start = wallStart.toUtc();
    final pauses = <PauseInterval>[];
    var cursor = start;
    for (final p in _pauses) {
      var ps = p.start.isBefore(cursor) ? cursor : p.start;
      var pe = p.end.isAfter(safeEnd) ? safeEnd : p.end;
      if (ps.isAfter(safeEnd)) ps = safeEnd;
      if (pe.isBefore(ps)) pe = ps;
      pauses.add(PauseInterval(start: ps, end: pe));
      cursor = pe;
    }

    final session = MonitoringSession(
      id: generateUuid(),
      startTime: wallStart,
      endTime: safeEnd,
      dataSource: _sessionDataSource,
      pauses: pauses,
      movementCount: _detector.movementCount,
      averageIpAngle: _accumulator.averageIpAngle,
      maximumIpAngle: _accumulator.maximumIpAngle,
      averageMcpAngle: _accumulator.averageMcpAngle,
      maximumMcpAngle: _accumulator.maximumMcpAngle,
      averageForce: _accumulator.averageForce,
      peakForce: _accumulator.peakForce,
      averageAngularVelocity: _accumulator.averageAngularVelocity,
      averageMotionMagnitude: _accumulator.averageMotionMagnitude,
    );

    lastCompletedSession = session;
    final readingsToPersist = List<SensorReading>.unmodifiable(_sessionReadings);
    persistenceError = null;
    savedToFallback = false;

    final repo = repository;
    if (repo != null) {
      try {
        await repo.saveSession(session, readings: readingsToPersist);
      } catch (e) {
        persistenceError = 'Persistence error: $e';
        // Fall back to local persistence if repository is remote and fallback provided
        final fallback = fallbackRepository;
        if (fallback != null && fallback != repo) {
          try {
            await fallback.saveSession(session, readings: readingsToPersist);
            savedToFallback = true;
          } catch (fallbackError) {
            // Primary persistenceError remains the reported error.
            debugPrint(
              'MonitoringController: fallback save also failed: $fallbackError',
            );
          }
        }
      }
    }

    // Auto Cloud Sync integration (Step 14)
    final autoSync = settingsService?.settings.autoCloudSync ?? false;
    final isAuth = authRepository?.isAuthenticated ?? false;
    if (autoSync && isAuth && syncService != null) {
      try {
        await syncService!.syncSession(session.id);
      } catch (e) {
        debugPrint('MonitoringController: Auto cloud sync failed non-blockingly: $e');
      }
    }

    _sessionWallStart = null;
  }

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _readingSubscription?.cancel();
    _listenedHardware?.removeListener(notifyListeners);
    super.dispose();
  }
}
