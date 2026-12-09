import 'package:flutter/foundation.dart';

import '../models/monitoring_session.dart';
import '../models/sensor_reading.dart';

/// Abstract contract for managing and persisting biomechanical monitoring sessions
/// and raw sensor readings.
///
/// Extends [Listenable] so UI components (such as `SessionsPage`) can rebuild
/// reactively when sessions are saved or removed.
abstract class MonitoringSessionRepository implements Listenable {
  /// Persists a completed [session], optionally with associated [readings].
  Future<void> saveSession(
    MonitoringSession session, {
    List<SensorReading>? readings,
  });

  /// Retrieves all available sessions, ordered newest first.
  Future<List<MonitoringSession>> getSessions();

  /// Retrieves a specific [MonitoringSession] by its [id], or `null` if not found.
  Future<MonitoringSession?> getSessionById(String id);

  /// Deletes a session and its associated sensor readings by [id].
  Future<void> deleteSession(String id);

  /// Persists a batch of raw [readings] for a specific [sessionId].
  Future<void> saveSensorReadings(
    String sessionId,
    List<SensorReading> readings,
  );

  /// Retrieves raw sensor readings associated with [sessionId], ordered by timestamp ascending.
  Future<List<SensorReading>> getSensorReadings(String sessionId);
}

/// A read-only repository with no sessions.
///
/// Used as a safe placeholder when a page is built without a repository.
class EmptyMonitoringSessionRepository implements MonitoringSessionRepository {
  const EmptyMonitoringSessionRepository();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  Future<void> deleteSession(String id) async {}

  @override
  Future<MonitoringSession?> getSessionById(String id) async => null;

  @override
  Future<List<MonitoringSession>> getSessions() async => const [];

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async =>
      const [];

  @override
  Future<void> saveSensorReadings(
    String sessionId,
    List<SensorReading> readings,
  ) async {}

  @override
  Future<void> saveSession(
    MonitoringSession session, {
    List<SensorReading>? readings,
  }) async {}
}
