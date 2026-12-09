import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../errors/supabase_exceptions.dart';
import '../models/monitoring_session.dart';
import '../models/sensor_reading.dart';
import '../models/supabase_mappers.dart';
import '../utils/uuid_generator.dart';
import 'auth_repository.dart';
import 'cloud_readings_transfer.dart';
import 'local_monitoring_session_repository.dart';
import 'monitoring_session_repository.dart';
import 'supabase_service.dart';

/// Supabase-backed repository for persisting and querying monitoring data on the cloud.
///
/// Implements [MonitoringSessionRepository] and extends [ChangeNotifier].
/// Strictly enforces data ownership by binding rows to the currently authenticated
/// Supabase user ID, and never trusts external or unauthenticated user IDs.
///
/// ## Data integrity (Milestone 5.0)
/// Uploads are verified before a session counts as complete:
/// 1. The session row is upserted with `reading_count = N` and
///    `readings_complete = false`.
/// 2. Old readings for the session are deleted, then the readings are
///    upserted in chunks on client-assigned ids (idempotent, retried).
/// 3. The stored reading count is checked against N.
/// 4. Only then is `readings_complete` set to true.
/// Any failure leaves the row marked incomplete, keeps the local copy and is
/// reported to the caller. Reads are paginated (Supabase returns at most
/// 1,000 rows per request) and refuse sessions marked incomplete.
///
/// Requires `supabase/migrations/002_session_data_integrity.sql`.
class SupabaseMonitoringSessionRepository extends ChangeNotifier
    implements MonitoringSessionRepository, CloudIntegrityReporter {
  SupabaseMonitoringSessionRepository({
    SupabaseClient? client,
    this.authRepository,
    this.localFallback,
    this.transfer = const CloudReadingsTransfer(),
  })  : _customClient = client;

  final SupabaseClient? _customClient;
  final AuthRepository? authRepository;
  final LocalMonitoringSessionRepository? localFallback;

  /// Paging, chunking and retry policy for reading transfers.
  final CloudReadingsTransfer transfer;

  Set<String> _incompleteIds = const {};

  @override
  Set<String> get incompleteSessionIds => _incompleteIds;

  /// Message shown when the cloud schema predates migration 002.
  static const schemaOutdatedMessage =
      'The cloud database needs the session data-integrity migration '
      '(002_session_data_integrity.sql) before sessions can be uploaded. '
      'Your session is saved on this device.';

  /// True when [e] means a column used by this version is missing.
  static bool isMissingColumnError(Object e) {
    if (e is PostgrestException) {
      return e.code == 'PGRST204' || e.code == '42703';
    }
    return false;
  }

  /// Returns why a session row's readings cannot be trusted as complete, or
  /// null when they can (or the row predates integrity tracking).
  ///
  /// [fetchedCount] is the number of readings actually retrieved, if known.
  static String? incompleteReason(
    Map<String, dynamic> row, {
    int? fetchedCount,
  }) {
    final complete = row['readings_complete'];
    final expected = row['reading_count'];
    if (complete == false) {
      return 'The upload of this session\'s readings did not finish.';
    }
    if (fetchedCount != null && expected is num && expected.toInt() != fetchedCount) {
      return 'Expected ${expected.toInt()} readings but retrieved $fetchedCount.';
    }
    return null;
  }

  SupabaseClient? get _client =>
      _customClient ?? SupabaseService.instance.clientOrNull;

  /// Returns the authenticated user's ID, or throws a [SupabaseAuthException]
  /// if no authenticated session exists.
  String _requireUserId({String? explicitUserId}) {
    if (explicitUserId != null && explicitUserId.isNotEmpty) {
      return explicitUserId;
    }
    final uid = authRepository?.currentUser?.id ?? _client?.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) {
      throw const SupabaseAuthException(
        'User must be authenticated to persist or query cloud sessions.',
      );
    }
    return uid;
  }

  @override
  Future<void> saveSession(
    MonitoringSession session, {
    List<SensorReading>? readings,
    String? userId,
  }) async {
    final effectiveUserId = _requireUserId(explicitUserId: userId);
    final client = _requireClient();

    final row = MonitoringSessionSupabaseMapper.toMap(
      session,
      userId: effectiveUserId,
    );
    final hasReadings = readings != null;
    if (hasReadings) {
      // Marked incomplete until the readings are stored and verified.
      row['reading_count'] = readings.length;
      row['readings_complete'] = readings.isEmpty;
    }

    try {
      await transfer.withRetry(
        () => client.from('monitoring_sessions').upsert(row, onConflict: 'id'),
        'Saving the session summary',
      );

      if (hasReadings && readings.isNotEmpty) {
        await saveSensorReadings(session.id, readings);
        // An UPDATE that matches no row (e.g. filtered out by RLS) succeeds
        // silently, so the updated row is requested back and checked.
        final marked = await transfer.withRetry(
          () => client
              .from('monitoring_sessions')
              .update({'readings_complete': true})
              .eq('id', session.id)
              .eq('user_id', effectiveUserId)
              .select('id'),
          'Marking the upload complete',
        );
        if (marked.isEmpty) {
          throw const SupabaseIncompleteDataException(
            'The cloud session could not be marked complete. It will be '
            'retried; local data is kept.',
          );
        }
      }

      // Also mirror to local fallback if configured
      if (localFallback != null) {
        await localFallback!.saveSession(session, readings: readings);
      }

      notifyListeners();
    } catch (e) {
      // Cloud save failed or could not be verified: keep the local copy so
      // no data is lost; the session stays pending sync.
      if (localFallback != null) {
        await localFallback!.saveSession(session, readings: readings);
      }
      throw _wrapSaveError(e);
    }
  }

  SupabaseRepositoryException _wrapSaveError(Object e) {
    final root = e is CloudTransferException ? (e.cause ?? e) : e;
    if (isMissingColumnError(root)) {
      return SupabaseRepositoryException(
        schemaOutdatedMessage,
        technicalDetails: root.toString(),
      );
    }
    if (e is SupabaseRepositoryException) return e;
    if (root is PostgrestException) {
      return SupabaseRepositoryException(
        'Failed to save monitoring session to cloud.',
        technicalDetails: '${root.message} (Code: ${root.code})',
      );
    }
    return SupabaseRepositoryException(
      'Network error saving session. Please check your connection.',
      technicalDetails: e.toString(),
    );
  }

  @override
  Future<List<MonitoringSession>> getSessions() async {
    final effectiveUserId = _requireUserId();
    return fetchSessions(userId: effectiveUserId);
  }

  /// Fetches all completed sessions belonging to [userId], ordered newest first.
  /// Maintained for backwards compatibility with Step 7A tests.
  Future<List<MonitoringSession>> fetchSessions({
    required String userId,
  }) async {
    final client = _requireClient();

    try {
      final data = await client
          .from('monitoring_sessions')
          .select()
          .eq('user_id', userId)
          .order('started_at', ascending: false);

      final rows = [
        for (final row in data as List) Map<String, dynamic>.from(row as Map),
      ];
      _incompleteIds = {
        for (final row in rows)
          if (incompleteReason(row) != null) row['id'].toString(),
      };
      return rows.map(MonitoringSessionSupabaseMapper.fromMap).toList();
    } on PostgrestException catch (e) {
      throw SupabaseRepositoryException(
        'Failed to fetch sessions from cloud.',
        technicalDetails: '${e.message} (Code: ${e.code})',
      );
    } catch (e) {
      throw SupabaseRepositoryException(
        'Network error fetching sessions.',
        technicalDetails: e.toString(),
      );
    }
  }

  @override
  Future<MonitoringSession?> getSessionById(String id) async {
    final effectiveUserId = _requireUserId();
    final client = _requireClient();

    try {
      final data = await client
          .from('monitoring_sessions')
          .select()
          .eq('id', id)
          .eq('user_id', effectiveUserId)
          .maybeSingle();

      if (data == null) return null;
      return MonitoringSessionSupabaseMapper.fromMap(
        Map<String, dynamic>.from(data),
      );
    } on PostgrestException catch (e) {
      throw SupabaseRepositoryException(
        'Failed to fetch session $id from cloud.',
        technicalDetails: '${e.message} (Code: ${e.code})',
      );
    } catch (e) {
      throw SupabaseRepositoryException(
        'Network error fetching session $id.',
        technicalDetails: e.toString(),
      );
    }
  }

  @override
  Future<void> deleteSession(String id) async {
    final effectiveUserId = _requireUserId();
    final client = _requireClient();

    try {
      await client
          .from('monitoring_sessions')
          .delete()
          .eq('id', id)
          .eq('user_id', effectiveUserId);

      if (localFallback != null) {
        await localFallback!.deleteSession(id);
      }

      notifyListeners();
    } on PostgrestException catch (e) {
      throw SupabaseRepositoryException(
        'Failed to delete session from cloud.',
        technicalDetails: '${e.message} (Code: ${e.code})',
      );
    } catch (e) {
      throw SupabaseRepositoryException(
        'Network error deleting session.',
        technicalDetails: e.toString(),
      );
    }
  }

  @override
  Future<void> saveSensorReadings(
    String sessionId,
    List<SensorReading> readings,
  ) async {
    await saveReadings(readings, sessionId: sessionId);
  }

  /// Batches and inserts raw [SensorReading]s into the `sensor_readings` table.
  /// Maintained for backwards compatibility with Step 7A tests.
  Future<void> saveReadings(
    List<SensorReading> readings, {
    required String sessionId,
    int batchSize = 250,
  }) async {
    if (readings.isEmpty) return;
    final client = _requireClient();

    // Client-assigned ids make every chunk upsert idempotent, so a retried
    // chunk whose first attempt actually succeeded cannot duplicate rows.
    final rows = [
      for (final r in readings)
        SensorReadingSupabaseMapper.toMap(
          r,
          sessionId: sessionId,
          id: generateUuid(),
        ),
    ];
    final chunked = CloudReadingsTransfer(
      pageSize: transfer.pageSize,
      chunkSize: batchSize,
      maxAttempts: transfer.maxAttempts,
      retryDelay: transfer.retryDelay,
      delay: transfer.delay,
    );

    try {
      // Replace any earlier (possibly partial) upload of this session.
      await transfer.withRetry(
        () => client.from('sensor_readings').delete().eq('session_id', sessionId),
        'Removing earlier readings',
      );

      await chunked.uploadInChunks(
        rows,
        (chunk) => client
            .from('sensor_readings')
            // ON CONFLICT DO NOTHING: needs only the existing INSERT policy.
            .upsert(chunk, onConflict: 'id', ignoreDuplicates: true),
      );

      // Verify the stored count before the upload may be called complete.
      final stored = await transfer.withRetry(
        () => client
            .from('sensor_readings')
            .count(CountOption.exact)
            .eq('session_id', sessionId),
        'Verifying uploaded readings',
      );
      if (stored != rows.length) {
        throw SupabaseIncompleteDataException(
          'Uploaded readings could not be verified (expected ${rows.length}, '
          'found $stored). The session will be retried; local data is kept.',
        );
      }
    } on SupabaseRepositoryException {
      rethrow;
    } on CloudTransferException catch (e) {
      final root = e.cause;
      if (root != null && isMissingColumnError(root)) {
        throw SupabaseRepositoryException(
          schemaOutdatedMessage,
          technicalDetails: root.toString(),
        );
      }
      throw SupabaseRepositoryException(
        'Failed to save sensor readings to cloud.',
        technicalDetails: e.toString(),
      );
    } catch (e) {
      throw SupabaseRepositoryException(
        'Network error saving sensor readings.',
        technicalDetails: e.toString(),
      );
    }
  }

  /// Returns every reading of [sessionId], ordered by timestamp.
  ///
  /// Reads all pages (more than 1,000 readings are supported). Throws
  /// [SupabaseIncompleteDataException] when the session is marked incomplete
  /// or the number retrieved differs from the stored count, so partial data
  /// is never analysed as a complete recording. Sessions saved before
  /// migration 002 have no stored count and are returned unverified.
  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async {
    final client = _requireClient();

    Map<String, dynamic>? sessionRow;
    try {
      final data = await client
          .from('monitoring_sessions')
          .select()
          .eq('id', sessionId)
          .maybeSingle();
      sessionRow = data == null ? null : Map<String, dynamic>.from(data);
    } catch (e) {
      throw SupabaseRepositoryException(
        'Network error fetching sensor readings.',
        technicalDetails: e.toString(),
      );
    }

    final before = sessionRow == null ? null : incompleteReason(sessionRow);
    if (before != null) {
      throw SupabaseIncompleteDataException(
        'This cloud session is incomplete: $before Sync it again from the '
        'device that recorded it.',
      );
    }

    final List<Map<String, dynamic>> rows;
    try {
      rows = await transfer.fetchAllPages(
        (from, to) async {
          final data = await client
              .from('sensor_readings')
              .select()
              .eq('session_id', sessionId)
              .order('timestamp', ascending: true)
              .order('id', ascending: true)
              .range(from, to);
          return [
            for (final row in data as List) Map<String, dynamic>.from(row as Map),
          ];
        },
      );
    } on CloudTransferException catch (e) {
      throw SupabaseRepositoryException(
        'Failed to fetch all sensor readings from cloud; no partial data was used.',
        technicalDetails: e.toString(),
      );
    }

    final after = sessionRow == null
        ? null
        : incompleteReason(sessionRow, fetchedCount: rows.length);
    if (after != null) {
      throw SupabaseIncompleteDataException(
        'This cloud session is incomplete: $after',
      );
    }

    try {
      return rows.map(SensorReadingSupabaseMapper.fromMap).toList();
    } catch (e) {
      throw SupabaseRepositoryException(
        'Cloud sensor readings could not be read.',
        technicalDetails: e.toString(),
      );
    }
  }

  SupabaseClient _requireClient() {
    final client = _client;
    if (client == null) {
      throw const SupabaseConfigException(
        'Supabase client is not available. Please ensure Supabase is configured.',
      );
    }
    return client;
  }
}

/// Backwards compatibility alias for [SupabaseMonitoringSessionRepository].
typedef SupabaseSessionRepository = SupabaseMonitoringSessionRepository;
