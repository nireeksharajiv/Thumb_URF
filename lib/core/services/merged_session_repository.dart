import 'package:flutter/foundation.dart';

import '../models/monitoring_session.dart';
import '../models/sensor_reading.dart';
import 'cloud_readings_transfer.dart';
import 'local_monitoring_session_repository.dart';
import 'monitoring_session_repository.dart';

/// Signed-in view over the on-device store and the cloud store.
///
/// Pages read through this repository so that a signed-in user always sees
/// every session they own, wherever it currently lives:
/// - sessions recorded on this device (including ones whose upload failed);
/// - sessions that exist only in the cloud (e.g. recorded on another device
///   or removed from this device by Clear Cache).
///
/// Sessions are de-duplicated by [MonitoringSession.id]. When both stores
/// hold the same id the **local** copy wins: sessions are recorded on the
/// device and uploaded from it, so the cloud row is never newer than the
/// local one. Cloud data is never written into the local store here.
///
/// Cloud failures never hide local sessions: [getSessions] still returns the
/// local list and records the failure in [lastCloudError].
class MergedSessionRepository implements MonitoringSessionRepository {
  MergedSessionRepository({required this.local, required this.cloud});

  /// The on-device store (also the sync source).
  final LocalMonitoringSessionRepository local;

  /// The cloud store, e.g. `SupabaseMonitoringSessionRepository`.
  final MonitoringSessionRepository cloud;

  Set<String> _cloudIds = const {};
  Object? _lastCloudError;
  bool _cloudLoaded = false;

  /// Ids present in the cloud as of the last successful [getSessions].
  Set<String> get cloudSessionIds => _cloudIds;

  /// Cloud sessions whose readings are known to be incomplete (an upload
  /// that did not finish or could not be verified).
  Set<String> get incompleteCloudSessionIds {
    final c = cloud;
    if (c is! CloudIntegrityReporter) return const {};
    return (c as CloudIntegrityReporter)
        .incompleteSessionIds
        .intersection(_cloudIds);
  }

  /// Cloud sessions whose upload is complete (or predates verification).
  /// Only these may be shown as synced.
  Set<String> get verifiedCloudSessionIds =>
      _cloudIds.difference(incompleteCloudSessionIds);

  /// Ids currently stored on this device.
  Set<String> get localSessionIds => {for (final s in local.sessions) s.id};

  /// The error from the last cloud listing, or null if it succeeded.
  Object? get lastCloudError => _lastCloudError;

  /// Whether at least one cloud listing has succeeded.
  bool get hasLoadedCloud => _cloudLoaded;

  bool isOnDevice(String id) => local.sessions.any((s) => s.id == id);

  /// Merges [localSessions] and [cloudSessions] by id, preferring local
  /// copies, ordered newest first.
  static List<MonitoringSession> merge(
    Iterable<MonitoringSession> localSessions,
    Iterable<MonitoringSession> cloudSessions,
  ) {
    final byId = <String, MonitoringSession>{};
    for (final s in cloudSessions) {
      byId[s.id] = s;
    }
    for (final s in localSessions) {
      byId[s.id] = s; // Local wins.
    }
    return byId.values.toList()
      ..sort((a, b) => b.startTime.compareTo(a.startTime));
  }

  @override
  Future<List<MonitoringSession>> getSessions() async {
    final localSessions = await local.getSessions();
    try {
      final cloudSessions = await cloud.getSessions();
      _cloudIds = {for (final s in cloudSessions) s.id};
      _lastCloudError = null;
      _cloudLoaded = true;
      return merge(localSessions, cloudSessions);
    } catch (e) {
      debugPrint('MergedSessionRepository: cloud listing failed: $e');
      _lastCloudError = e;
      // Cloud-only sessions seen earlier cannot be shown without their data;
      // keep the local list visible.
      return merge(localSessions, const []);
    }
  }

  @override
  Future<MonitoringSession?> getSessionById(String id) async {
    final localSession = await local.getSessionById(id);
    if (localSession != null) return localSession;
    return cloud.getSessionById(id);
  }

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async {
    if (isOnDevice(sessionId)) {
      final localReadings = await local.getSensorReadings(sessionId);
      if (localReadings.isNotEmpty) return localReadings;
      try {
        return await cloud.getSensorReadings(sessionId);
      } catch (e) {
        debugPrint('MergedSessionRepository: cloud readings unavailable: $e');
        return localReadings;
      }
    }
    return cloud.getSensorReadings(sessionId);
  }

  /// Saves through the cloud store, which mirrors to (or falls back on) the
  /// local store.
  @override
  Future<void> saveSession(
    MonitoringSession session, {
    List<SensorReading>? readings,
  }) =>
      cloud.saveSession(session, readings: readings);

  @override
  Future<void> saveSensorReadings(
    String sessionId,
    List<SensorReading> readings,
  ) =>
      cloud.saveSensorReadings(sessionId, readings);

  /// Deletes from wherever the session lives. A session never uploaded is
  /// removed from the device without contacting the cloud.
  @override
  Future<void> deleteSession(String id) async {
    final inCloud = _cloudIds.contains(id) || !isOnDevice(id);
    if (inCloud) {
      await cloud.deleteSession(id);
      _cloudIds = {..._cloudIds}..remove(id);
    }
    if (isOnDevice(id)) await local.deleteSession(id);
  }

  @override
  void addListener(VoidCallback listener) {
    local.addListener(listener);
    cloud.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    local.removeListener(listener);
    cloud.removeListener(listener);
  }
}
