import 'dart:async';
import 'package:flutter/foundation.dart';

import '../errors/supabase_exceptions.dart';
import '../models/monitoring_session.dart';
import '../models/sync_status.dart';
import 'auth_repository.dart';
import 'local_monitoring_session_repository.dart';
import 'monitoring_session_repository.dart';

/// Central coordinator managing the synchronization of completed monitoring sessions
/// and time-series sensor readings between local storage and Supabase cloud.
///
/// **Data Integrity Guarantees**:
/// - Local data is never deleted or overwritten on upload failure.
/// - Uploads are strictly bound to the authenticated user ID.
/// - Uploads are idempotent: syncing a session multiple times will not duplicate records.
class SessionSyncService extends ChangeNotifier {
  SessionSyncService({
    required this.localRepository,
    required this.cloudRepository,
    this.authRepository,
  });

  final LocalMonitoringSessionRepository localRepository;
  final MonitoringSessionRepository cloudRepository;
  final AuthRepository? authRepository;

  final Map<String, SessionSyncInfo> _syncStates = {};

  /// Current sync states for all tracked sessions.
  Map<String, SessionSyncInfo> get syncStates => Map.unmodifiable(_syncStates);

  /// Returns the current [SyncState] for [sessionId], defaulting to [SyncState.localOnly].
  SyncState getSyncState(String sessionId) {
    return _syncStates[sessionId]?.state ?? SyncState.localOnly;
  }

  /// Returns the full [SessionSyncInfo] metadata for [sessionId] if tracked.
  SessionSyncInfo? getSyncInfo(String sessionId) {
    return _syncStates[sessionId];
  }

  /// Synchronizes a single completed session and its sensor readings to the cloud.
  Future<SessionSyncInfo> syncSession(String sessionId) async {
    // 1. Check authentication
    final isAuth = authRepository?.isAuthenticated ?? false;
    if (!isAuth) {
      final failedInfo = SessionSyncInfo(
        sessionId: sessionId,
        state: SyncState.syncFailed,
        errorMessage: 'Authentication required. Please sign in to sync with Supabase cloud.',
      );
      _syncStates[sessionId] = failedInfo;
      notifyListeners();
      return failedInfo;
    }

    // 2. Load local session
    final localSession = await localRepository.getSessionById(sessionId);
    if (localSession == null) {
      final notFoundInfo = SessionSyncInfo(
        sessionId: sessionId,
        state: SyncState.syncFailed,
        errorMessage: 'Local session not found.',
      );
      _syncStates[sessionId] = notFoundInfo;
      notifyListeners();
      return notFoundInfo;
    }

    // 3. Mark in-progress
    _syncStates[sessionId] = SessionSyncInfo(
      sessionId: sessionId,
      state: SyncState.syncing,
    );
    notifyListeners();

    // 4. Perform upload with local data preservation
    try {
      final readings = await localRepository.getSensorReadings(sessionId);
      await cloudRepository.saveSession(localSession, readings: readings);

      final successInfo = SessionSyncInfo(
        sessionId: sessionId,
        state: SyncState.synced,
        syncedAt: DateTime.now().toUtc(),
      );
      _syncStates[sessionId] = successInfo;
      notifyListeners();
      return successInfo;
    } catch (e) {
      // Offline / Network / Cloud error: preserve local session untouched
      final String message;
      if (e is SupabaseException) {
        message = e.message;
      } else {
        message =
            'Unable to sync this session. Your local data is saved safely. Please retry when connection is available.';
      }
      final failedInfo = SessionSyncInfo(
        sessionId: sessionId,
        state: SyncState.syncFailed,
        errorMessage: message,
      );
      _syncStates[sessionId] = failedInfo;
      notifyListeners();
      return failedInfo;
    }
  }

  /// Records that [cloudIds] are known to exist in the cloud (e.g. after a
  /// successful cloud listing), marking them [SyncState.synced].
  ///
  /// Sessions currently uploading are left alone, and sessions not listed
  /// keep their state, so a failed upload stays visible as failed.
  void markPresentInCloud(Iterable<String> cloudIds) {
    var changed = false;
    for (final id in cloudIds) {
      final current = _syncStates[id];
      if (current == null ||
          current.state == SyncState.localOnly ||
          current.state == SyncState.syncFailed) {
        _syncStates[id] = SessionSyncInfo(
          sessionId: id,
          state: SyncState.synced,
          syncedAt: current?.syncedAt,
        );
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Forgets in-memory sync status for [sessionIds], e.g. after their local
  /// copies were removed by Clear Cache. Cloud records are not touched.
  void clearSyncStates(Iterable<String> sessionIds) {
    var changed = false;
    for (final id in sessionIds) {
      changed = _syncStates.remove(id) != null || changed;
    }
    if (changed) notifyListeners();
  }

  bool _isSyncingAll = false;

  /// Whether a [syncAll] batch is currently running.
  bool get isSyncingAll => _isSyncingAll;

  /// Whether cloud synchronization is possible (a signed-in user exists).
  bool get canSync => authRepository?.isAuthenticated ?? false;

  /// Synchronizes every local session not yet marked [SyncState.synced] and
  /// reports how many were attempted, synced and failed.
  ///
  /// Concurrent calls are rejected: while a batch is running, a second call
  /// returns immediately with [SyncAllResult.alreadyRunning] set.
  Future<SyncAllResult> syncAll() async {
    if (_isSyncingAll) return const SyncAllResult(alreadyRunning: true);
    if (!canSync) {
      return const SyncAllResult(
        firstError:
            'Authentication required. Please sign in to sync with Supabase cloud.',
      );
    }

    _isSyncingAll = true;
    notifyListeners();
    var attempted = 0;
    var synced = 0;
    String? firstError;
    try {
      final sessions = await localRepository.getSessions();
      for (final s in sessions) {
        if (getSyncState(s.id) == SyncState.synced) continue;
        attempted++;
        final result = await syncSession(s.id);
        if (result.isSynced) {
          synced++;
        } else {
          firstError ??= result.errorMessage;
        }
      }
    } catch (e) {
      firstError ??= 'Unable to read local sessions: $e';
    } finally {
      _isSyncingAll = false;
      notifyListeners();
    }
    return SyncAllResult(
      attempted: attempted,
      synced: synced,
      firstError: firstError,
    );
  }

  /// Synchronizes all local sessions that are not yet marked as [SyncState.synced].
  ///
  /// Returns the number of sessions that synced successfully. Prefer [syncAll]
  /// when failures need to be reported.
  Future<int> syncAllUnsynced() async => (await syncAll()).synced;

  /// Pulls the authenticated user's sessions from Supabase cloud and merges them
  /// into the local repository if not already present.
  Future<List<MonitoringSession>> pullCloudSessions() async {
    final isAuth = authRepository?.isAuthenticated ?? false;
    if (!isAuth) return const [];

    try {
      final cloudSessions = await cloudRepository.getSessions();

      for (final cs in cloudSessions) {
        final localExisting = await localRepository.getSessionById(cs.id);
        if (localExisting == null) {
          final readings = await cloudRepository.getSensorReadings(cs.id);
          await localRepository.saveSession(cs, readings: readings);
        }
        _syncStates[cs.id] = SessionSyncInfo(
          sessionId: cs.id,
          state: SyncState.synced,
          syncedAt: DateTime.now().toUtc(),
        );
      }

      notifyListeners();
      return cloudSessions;
    } catch (e) {
      debugPrint('SessionSyncService.pullCloudSessions failed: $e');
      return const [];
    }
  }
}

/// Outcome of [SessionSyncService.syncAll].
@immutable
class SyncAllResult {
  const SyncAllResult({
    this.attempted = 0,
    this.synced = 0,
    this.firstError,
    this.alreadyRunning = false,
  });

  /// Sessions that needed syncing and were attempted.
  final int attempted;

  /// Sessions that synced successfully.
  final int synced;

  /// The first failure message, if any session failed or sync was refused.
  final String? firstError;

  /// True when the call was ignored because a batch was already running.
  final bool alreadyRunning;

  int get failed => attempted - synced;

  /// True when nothing failed and the call was not refused.
  bool get isSuccess => !alreadyRunning && firstError == null && failed == 0;

  /// A short user-facing summary of this result.
  String get message {
    if (alreadyRunning) return 'Sync already in progress';
    if (attempted == 0) {
      return firstError != null
          ? 'Sync failed: $firstError'
          : 'All sessions are already up to date';
    }
    if (failed == 0) return 'Synchronized $synced session(s) to cloud';
    final reason = firstError != null ? ': $firstError' : '';
    return synced > 0
        ? 'Synchronized $synced of $attempted session(s). $failed failed$reason'
        : 'Sync failed for $failed session(s)$reason';
  }
}
