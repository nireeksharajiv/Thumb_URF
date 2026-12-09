// Regression tests for the Milestone 2 functionality and UI cleanup.
//
// Covers: Sync All reporting and re-entrancy, awaited deletion feedback,
// loading / error / empty states, Clear Cache scope, deep links between
// Home, Monitor, Sessions, Analytics and Recommendations, Monitor busy and
// persistence-error states, Device permission / timeout messaging, and the
// shared formatters.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:thumb_biomech_monitor_glove/application/app_navigation_shell.dart';
import 'package:thumb_biomech_monitor_glove/core/models/monitoring_session.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sensor_reading.dart';
import 'package:thumb_biomech_monitor_glove/core/services/auth_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/demo_sensor_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/session_sync_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/supabase_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/utils/formatters.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/presentation/analytics_page.dart';
import 'package:thumb_biomech_monitor_glove/features/device/application/bluetooth_permission_gateway.dart';
import 'package:thumb_biomech_monitor_glove/features/device/presentation/device_page.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/application/monitoring_controller.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/presentation/live_monitoring_page.dart';
import 'package:thumb_biomech_monitor_glove/features/recommendations/presentation/recommendations_page.dart';
import 'package:thumb_biomech_monitor_glove/features/sessions/presentation/sessions_page.dart';
import 'package:thumb_biomech_monitor_glove/features/settings/application/settings_service.dart';
import 'package:thumb_biomech_monitor_glove/features/settings/presentation/settings_page.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_sensor_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Helpers and fakes
// ─────────────────────────────────────────────────────────────────────────────

final _t0 = DateTime.utc(2026, 9, 10, 10, 0);

MonitoringSession _session(String id, {int minutesOffset = 0, int movements = 5}) {
  final start = _t0.add(Duration(minutes: minutesOffset));
  return MonitoringSession(
    id: id,
    startTime: start,
    endTime: start.add(const Duration(minutes: 5)),
    movementCount: movements,
    averageIpAngle: 25,
    maximumIpAngle: 40,
    averageMcpAngle: 15,
    maximumMcpAngle: 25,
    averageForce: 2,
    peakForce: 4,
    averageAngularVelocity: 8,
    averageMotionMagnitude: 0.4,
  );
}

SensorReading _reading(MonitoringSession s, int second) => SensorReading(
      timestamp: s.startTime.add(Duration(seconds: second)),
      ipAngle: 20,
      mcpAngle: 15,
      force: 2,
      angularVelocity: 10,
      motionMagnitude: 0.4,
    );

Widget _wrap(Widget child) =>
    MaterialApp(home: Scaffold(body: child));

class _Auth implements AuthRepository {
  _Auth({this.authenticated = true});
  bool authenticated;

  @override
  bool get isAuthenticated => authenticated;

  @override
  User? get currentUser => authenticated
      ? User(
          id: 'user-1',
          appMetadata: const {},
          userMetadata: const {},
          aud: 'authenticated',
          createdAt: DateTime.utc(2026, 1, 1).toIso8601String(),
        )
      : null;

  @override
  Session? get currentSession => null;

  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();

  @override
  Future<User?> signIn({required String email, required String password}) async =>
      currentUser;

  @override
  Future<User?> signUp({required String email, required String password}) async =>
      currentUser;

  @override
  Future<void> signOut() async => authenticated = false;
}

/// Cloud fake: fails for ids in [failingIds]; optional gate delays uploads.
class _Cloud extends SupabaseMonitoringSessionRepository {
  _Cloud({this.failingIds = const {}});
  final Set<String> failingIds;
  final Map<String, MonitoringSession> saved = {};
  Completer<void>? gate;

  @override
  Future<void> saveSession(
    MonitoringSession session, {
    List<SensorReading>? readings,
    String? userId,
  }) async {
    if (gate != null) await gate!.future;
    if (failingIds.contains(session.id)) {
      throw Exception('cloud rejected ${session.id}');
    }
    saved[session.id] = session;
  }

  @override
  Future<List<MonitoringSession>> getSessions() async => saved.values.toList();

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async => [];
}

/// Remote-style repository (not a local repository) with controllable
/// failures and latency.
class _RemoteRepo extends ChangeNotifier implements MonitoringSessionRepository {
  _RemoteRepo(this.sessions);

  List<MonitoringSession> sessions;
  final Map<String, List<SensorReading>> readings = {};
  bool failGetSessions = false;
  bool failReadings = false;
  bool failDelete = false;
  Completer<void>? loadGate;

  @override
  Future<List<MonitoringSession>> getSessions() async {
    if (loadGate != null) await loadGate!.future;
    if (failGetSessions) throw Exception('network down');
    return List.of(sessions);
  }

  @override
  Future<MonitoringSession?> getSessionById(String id) async =>
      sessions.where((s) => s.id == id).firstOrNull;

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async {
    if (failReadings) throw Exception('readings unavailable');
    return readings[sessionId] ?? const [];
  }

  @override
  Future<void> deleteSession(String id) async {
    if (failDelete) throw Exception('delete refused');
    sessions = sessions.where((s) => s.id != id).toList();
    notifyListeners();
  }

  @override
  Future<void> saveSession(MonitoringSession session, {List<SensorReading>? readings}) async {
    sessions = [session, ...sessions];
    notifyListeners();
  }

  @override
  Future<void> saveSensorReadings(String sessionId, List<SensorReading> r) async {
    readings[sessionId] = r;
  }
}

class _FakeBle implements BleSensorService {
  _FakeBle({this.connectError});
  final Object? connectError;
  int connectCalls = 0;
  final _states = StreamController<BleConnectionState>.broadcast();
  final _data = StreamController<String>.broadcast();
  BleConnectionState _state = BleConnectionState.disconnected;

  @override
  BleConnectionState get state => _state;
  @override
  Stream<BleConnectionState> get stateStream => _states.stream;
  @override
  Stream<String> get incomingData => _data.stream;

  @override
  Future<void> connect() async {
    connectCalls++;
    if (connectError != null) throw connectError!;
    _state = BleConnectionState.connected;
    _states.add(_state);
  }

  @override
  Future<void> disconnect() async {
    _state = BleConnectionState.disconnected;
    _states.add(_state);
  }

  @override
  Future<void> dispose() async {
    await _states.close();
    await _data.close();
  }

  @override
  bool get isSubscribed => false;
  @override
  void handleRawData(List<int> value) {}
  @override
  void setMockSubscribed(bool value) {}
}

class _Permissions implements BluetoothPermissionGateway {
  _Permissions(this.result);
  final BluetoothPermissionResult result;
  int openSettingsCalls = 0;

  @override
  Future<BluetoothPermissionResult> request() async => result;

  @override
  Future<bool> openSettings() async {
    openSettingsCalls++;
    return true;
  }
}

class _SlowSaveRepo extends _RemoteRepo {
  _SlowSaveRepo() : super([]);
  final saveGate = Completer<void>();
  int saveCalls = 0;

  @override
  Future<void> saveSession(MonitoringSession session, {List<SensorReading>? readings}) async {
    saveCalls++;
    await saveGate.future;
    await super.saveSession(session, readings: readings);
  }
}

class _FailingSaveRepo extends _RemoteRepo {
  _FailingSaveRepo() : super([]);
  @override
  Future<void> saveSession(MonitoringSession session, {List<SensorReading>? readings}) async {
    throw Exception('disk full');
  }
}

// ─────────────────────────────────────────────────────────────────────────────

void main() {
  group('Formatters', () {
    test('format dates, times and durations consistently', () {
      final dt = DateTime(2026, 9, 3, 7, 5, 9);
      expect(formatDate(dt), '03/09/2026');
      expect(formatTime(dt), '07:05');
      expect(formatShortDateTime(dt), '03/09 07:05');
      expect(formatFullDateTime(dt), '03/09/2026 07:05:09');
      expect(formatClock(const Duration(minutes: 72, seconds: 4)), '72:04');
      expect(formatDurationShort(const Duration(minutes: 5, seconds: 3)), '5m 3s');
    });
  });

  group('SessionSyncService.syncAll', () {
    test('reports partial failures instead of "up to date"', () async {
      final local = SessionRepository()
        ..add(_session('ok'))
        ..add(_session('bad', minutesOffset: 10));
      final cloud = _Cloud(failingIds: {'bad'});
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: cloud,
        authRepository: _Auth(),
      );

      final result = await sync.syncAll();

      expect(result.attempted, 2);
      expect(result.synced, 1);
      expect(result.failed, 1);
      expect(result.isSuccess, isFalse);
      expect(result.message, contains('1 failed'));
      expect(result.message, isNot(contains('up to date')));
      sync.dispose();
    });

    test('all failing is reported as a failure, not "already up to date"', () async {
      final local = SessionRepository()..add(_session('bad'));
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: _Cloud(failingIds: {'bad'}),
        authRepository: _Auth(),
      );

      final result = await sync.syncAll();

      expect(result.synced, 0);
      expect(result.message, startsWith('Sync failed for 1 session(s)'));
      // Legacy API still returns the success count.
      expect(await sync.syncAllUnsynced(), 0);
      sync.dispose();
    });

    test('unauthenticated sync is refused with a sign-in message', () async {
      final local = SessionRepository()..add(_session('a'));
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: _Cloud(),
        authRepository: _Auth(authenticated: false),
      );

      expect(sync.canSync, isFalse);
      final result = await sync.syncAll();
      expect(result.isSuccess, isFalse);
      expect(result.message, contains('Authentication required'));
      sync.dispose();
    });

    test('a second Sync All while one is running is ignored', () async {
      final local = SessionRepository()..add(_session('a'));
      final cloud = _Cloud()..gate = Completer<void>();
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: cloud,
        authRepository: _Auth(),
      );

      final first = sync.syncAll();
      await Future<void>.delayed(Duration.zero);
      expect(sync.isSyncingAll, isTrue);

      final second = await sync.syncAll();
      expect(second.alreadyRunning, isTrue);

      cloud.gate!.complete();
      final firstResult = await first;
      expect(firstResult.synced, 1);
      expect(sync.isSyncingAll, isFalse);
      sync.dispose();
    });
  });

  group('SessionsPage', () {
    testWidgets('Sync All shows progress, blocks repeats, then reports failures',
        (tester) async {
      final local = SessionRepository()..add(_session('bad'));
      final cloud = _Cloud(failingIds: {'bad'})..gate = Completer<void>();
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: cloud,
        authRepository: _Auth(),
      );

      await tester.pumpWidget(_wrap(SessionsPage(repository: local, syncService: sync)));
      await tester.tap(find.byKey(const Key('sync_all_button')));
      await tester.pump();

      expect(find.byKey(const Key('sync_all_progress')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('sync_all_button')),
          matching: find.text('Syncing...'),
        ),
        findsOneWidget,
      );
      final button = tester.widget<TextButton>(find.byKey(const Key('sync_all_button')));
      expect(button.onPressed, isNull, reason: 'repeat taps are disabled');

      cloud.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Sync All'), findsOneWidget);
      expect(find.textContaining('Sync failed for 1 session(s)'), findsOneWidget);
      expect(find.text('All sessions are already up to date'), findsNothing);
      sync.dispose();
    });

    testWidgets('Sync All is hidden when the user cannot sync (demo mode)', (tester) async {
      final local = SessionRepository()..add(_session('a'));
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: _Cloud(),
        authRepository: _Auth(authenticated: false),
      );

      await tester.pumpWidget(_wrap(SessionsPage(repository: local, syncService: sync)));
      expect(find.byKey(const Key('sync_all_button')), findsNothing);

      await tester.tap(find.text('Completed session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('sync_session_button')), findsNothing);
      expect(find.text('Sign in to sync sessions to the cloud.'), findsOneWidget);
      sync.dispose();
    });

    testWidgets('failed delete shows an error and keeps the session', (tester) async {
      final repo = _RemoteRepo([_session('keep')])..failDelete = true;

      await tester.pumpWidget(_wrap(SessionsPage(repository: repo)));
      await tester.pump();
      await tester.tap(find.text('Completed session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byKey(const Key('delete_session_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('confirm_delete_session_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Could not delete session'), findsOneWidget);
      expect(find.text('Session Summary'), findsOneWidget, reason: 'sheet stays open');
      expect(repo.sessions, hasLength(1));
    });

    testWidgets('successful delete is awaited before closing with feedback', (tester) async {
      final repo = _RemoteRepo([_session('gone')]);

      await tester.pumpWidget(_wrap(SessionsPage(repository: repo)));
      await tester.pump();
      await tester.tap(find.text('Completed session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byKey(const Key('delete_session_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('confirm_delete_session_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Session deleted.'), findsOneWidget);
      expect(find.text('Session Summary'), findsNothing);
      expect(find.text('No completed sessions yet'), findsOneWidget);
    });

    testWidgets('shows a spinner while loading and an error state with Retry',
        (tester) async {
      final repo = _RemoteRepo([_session('a')])
        ..loadGate = Completer<void>()
        ..failGetSessions = true;

      await tester.pumpWidget(_wrap(SessionsPage(repository: repo)));
      expect(find.byKey(const Key('sessions_loading')), findsOneWidget);

      repo.loadGate!.complete();
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('sessions_loading')), findsNothing,
          reason: 'spinner must stop on error');
      expect(find.text('Sessions could not be loaded'), findsOneWidget);
      expect(find.textContaining('network down'), findsOneWidget);

      repo
        ..loadGate = null
        ..failGetSessions = false;
      await tester.tap(find.byKey(const Key('sessions_retry_button')));
      await tester.pump();
      await tester.pump();

      expect(find.text('Completed session'), findsOneWidget);
    });

    testWidgets('initialSessionId opens that session; a missing id is reported',
        (tester) async {
      final repo = SessionRepository()
        ..add(_session('first', movements: 3))
        ..add(_session('second', minutesOffset: 10, movements: 9));
      var handled = 0;

      await tester.pumpWidget(_wrap(SessionsPage(
        repository: repo,
        initialSessionId: 'first',
        onInitialSessionHandled: () => handled++,
      )));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Session Summary'), findsOneWidget);
      expect(find.text('Session ID: first'), findsOneWidget);
      expect(handled, 1);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_wrap(SessionsPage(
        repository: repo,
        initialSessionId: 'deleted-id',
      )));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('could not be found'), findsOneWidget);
      expect(find.text('Session Summary'), findsNothing);
    });

    testWidgets('details sheet links to Analytics and Recommendations for that session',
        (tester) async {
      final repo = SessionRepository()..add(_session('s-1'));
      String? analyticsId;
      String? recommendationsId;

      await tester.pumpWidget(_wrap(SessionsPage(
        repository: repo,
        onOpenAnalytics: (id) => analyticsId = id,
        onOpenRecommendations: (id) => recommendationsId = id,
      )));
      await tester.tap(find.text('Completed session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final analyticsButton = find.byKey(const Key('session_open_analytics_button'));
      await tester.ensureVisible(analyticsButton);
      await tester.tap(analyticsButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(analyticsId, 's-1');
      expect(find.text('Session Summary'), findsNothing, reason: 'sheet closes');

      await tester.tap(find.text('Completed session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final recButton = find.byKey(const Key('session_open_recommendations_button'));
      await tester.ensureVisible(recButton);
      await tester.tap(recButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(recommendationsId, 's-1');
    });

    testWidgets('empty state offers Start Monitoring', (tester) async {
      var started = false;
      await tester.pumpWidget(_wrap(SessionsPage(
        repository: SessionRepository(),
        onStartMonitoring: () => started = true,
      )));
      await tester.tap(find.byKey(const Key('sessions_start_monitoring_button')));
      expect(started, isTrue);
    });
  });

  group('Settings Clear Cache', () {
    testWidgets('authenticated users only clear the on-device copy', (tester) async {
      final local = SessionRepository()..add(_session('local-1'));
      final cloudRepo = SupabaseMonitoringSessionRepository(localFallback: local);
      final settings = SettingsService(isInitialized: true);
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: _Cloud(),
        authRepository: _Auth(),
      );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            settingsService: settings,
            repository: cloudRepo,
            syncService: sync,
            authRepository: _Auth(),
          ),
        ),
      ));
      await tester.pump();

      expect(find.text('1 completed session(s) persisted locally.'), findsOneWidget);
      final clear = find.byKey(const Key('clear_cache_button'));
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('synced to your cloud account are not affected'),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_clear_cache_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(local.sessions, isEmpty);
      expect(find.text('0 completed session(s) persisted locally.'), findsOneWidget);
      final button = tester.widget<OutlinedButton>(clear);
      expect(button.onPressed, isNull, reason: 'nothing left to clear');

      sync.dispose();
      settings.dispose();
    });

    testWidgets('demo users see demo wording', (tester) async {
      final local = SessionRepository()..add(_session('demo-1'));
      final settings = SettingsService(isInitialized: true);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            settingsService: settings,
            repository: local,
            authRepository: _Auth(authenticated: false),
          ),
        ),
      ));
      await tester.pump();

      final clear = find.byKey(const Key('clear_cache_button'));
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('demo session(s)'), findsOneWidget);
      settings.dispose();
    });
  });

  group('Analytics and Recommendations states', () {
    testWidgets('Analytics: session load failure shows error with Retry', (tester) async {
      final repo = _RemoteRepo([_session('a')])..failGetSessions = true;
      await tester.pumpWidget(MaterialApp(home: AnalyticsPage(repository: repo)));
      await tester.pump();
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Sessions could not be loaded'), findsOneWidget);
      expect(find.byKey(const Key('analytics_retry_button')), findsOneWidget);
    });

    testWidgets('Analytics: computation failure stops the spinner and shows an error',
        (tester) async {
      final repo = _RemoteRepo([_session('a')])..failReadings = true;
      await tester.pumpWidget(MaterialApp(home: AnalyticsPage(repository: repo)));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('analytics_error_banner')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('Analytics: initialSessionId selects the requested session', (tester) async {
      final older = _session('older', movements: 3);
      final newer = _session('newer', minutesOffset: 30, movements: 11);
      final repo = _RemoteRepo([newer, older]);
      repo.readings['older'] = [_reading(older, 0), _reading(older, 30)];
      repo.readings['newer'] = [_reading(newer, 0), _reading(newer, 30)];

      await tester.pumpWidget(MaterialApp(
        home: AnalyticsPage(repository: repo, initialSessionId: 'older'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final dropdown = tester.widget<DropdownButton<String>>(
        find.byKey(const Key('session_selector_dropdown')),
      );
      expect(dropdown.value, 'older');
    });

    testWidgets('Recommendations: failure shows error banner, not an endless spinner',
        (tester) async {
      final repo = _RemoteRepo([_session('a')])..failReadings = true;
      await tester.pumpWidget(MaterialApp(home: RecommendationsPage(repository: repo)));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('recommendations_error_banner')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('Recommendations: initialSessionId selects the requested session',
        (tester) async {
      final older = _session('older');
      final newer = _session('newer', minutesOffset: 30);
      final repo = _RemoteRepo([newer, older]);
      await tester.pumpWidget(MaterialApp(
        home: RecommendationsPage(repository: repo, initialSessionId: 'older'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final dropdown = tester.widget<DropdownButton<String>>(
        find.byKey(const Key('session_selector_dropdown')),
      );
      expect(dropdown.value, 'older');
    });
  });

  group('Monitoring', () {
    test('lifecycle calls are ignored while a stop is saving', () async {
      final source = DemoSensorService();
      final repo = _SlowSaveRepo();
      final controller = MonitoringController(source, repository: repo);

      await controller.start();
      final stopping = controller.stop();
      await Future<void>.delayed(Duration.zero);
      expect(controller.isBusy, isTrue);
      expect(controller.isStopping, isTrue);

      // Repeated stop and an early start must not create extra sessions or
      // corrupt the one being saved.
      await controller.stop();
      await controller.start();
      expect(controller.status, MonitoringStatus.stopped);

      repo.saveGate.complete();
      await stopping;
      expect(repo.saveCalls, 1);
      expect(controller.isBusy, isFalse);
      expect(controller.lastCompletedSession, isNotNull);

      controller.dispose();
      await source.dispose();
    });

    testWidgets('persistence failure is shown and View Session is withheld',
        (tester) async {
      final source = DemoSensorService();
      final controller = MonitoringController(source, repository: _FailingSaveRepo());
      String? viewed;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LiveMonitoringPage(
            controller: controller,
            onViewSession: (id) => viewed = id,
          ),
        ),
      ));
      await tester.runAsync(() async {
        await controller.start();
        await controller.stop();
      });
      await tester.pump();

      expect(controller.persistenceError, contains('disk full'));
      expect(find.byKey(const Key('monitor_persistence_error')), findsOneWidget);
      expect(find.text('Session could not be saved'), findsOneWidget);
      expect(find.byKey(const Key('monitor_view_session_button')), findsNothing);
      expect(viewed, isNull);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      await source.dispose();
    });

    testWidgets('completed banner opens the saved session; duplicates removed',
        (tester) async {
      final source = DemoSensorService();
      final repo = _RemoteRepo([]);
      final controller = MonitoringController(source, repository: repo);
      String? viewed;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: LiveMonitoringPage(
            controller: controller,
            onViewSession: (id) => viewed = id,
          ),
        ),
      ));

      // Static sensor chips and the duplicate activity row are gone.
      expect(find.text('Sensor Status'), findsNothing);
      expect(find.text('Current Sensor Status'), findsNothing);
      expect(find.text('Movement Activity'), findsOneWidget);
      expect(find.text('Monitoring Status'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);
      // Simulated labelling intact.
      expect(find.text('SIMULATED DATA'), findsOneWidget);

      await tester.runAsync(() async {
        await controller.start();
        await controller.stop();
      });
      await tester.pump();

      final view = find.byKey(const Key('monitor_view_session_button'));
      await tester.ensureVisible(view);
      await tester.tap(view);
      expect(viewed, controller.lastCompletedSession!.id);
      expect(find.textContaining('View in Sessions'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      await source.dispose();
    });
  });

  group('Device', () {
    testWidgets('permanently denied permission offers Open Settings', (tester) async {
      final ble = _FakeBle();
      final permissions = _Permissions(BluetoothPermissionResult.permanentlyDenied);

      await tester.pumpWidget(_wrap(DevicePage(bleService: ble, permissionGateway: permissions)));
      await tester.tap(find.byKey(const Key('connect_scan_button')));
      await tester.pump();

      expect(find.byKey(const Key('device_status_message')), findsOneWidget);
      expect(find.textContaining('system settings'), findsOneWidget);
      expect(ble.connectCalls, 0);

      await tester.tap(find.byKey(const Key('device_open_settings_button')));
      await tester.pump();
      expect(permissions.openSettingsCalls, 1);
    });

    testWidgets('denied permission explains why without Open Settings', (tester) async {
      final ble = _FakeBle();
      await tester.pumpWidget(_wrap(DevicePage(
        bleService: ble,
        permissionGateway: _Permissions(BluetoothPermissionResult.denied),
      )));
      await tester.tap(find.byKey(const Key('connect_scan_button')));
      await tester.pump();

      expect(find.textContaining('permission is required'), findsOneWidget);
      expect(find.byKey(const Key('device_open_settings_button')), findsNothing);
      expect(ble.connectCalls, 0);
    });

    testWidgets('scan timeout shows a meaningful message', (tester) async {
      final ble = _FakeBle(
        connectError: const BleScanTimeoutException('ThumbTrace', Duration(seconds: 10)),
      );
      await tester.pumpWidget(_wrap(DevicePage(
        bleService: ble,
        permissionGateway: _Permissions(BluetoothPermissionResult.granted),
      )));
      await tester.tap(find.byKey(const Key('connect_scan_button')));
      await tester.pump();

      expect(ble.connectCalls, 1);
      expect(find.textContaining('No ThumbTrace glove found within 10 seconds'),
          findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
    });

    testWidgets('Bluetooth off is reported plainly', (tester) async {
      final ble = _FakeBle(connectError: const BleBluetoothOffException());
      await tester.pumpWidget(_wrap(DevicePage(
        bleService: ble,
        permissionGateway: _Permissions(BluetoothPermissionResult.granted),
      )));
      await tester.tap(find.byKey(const Key('connect_scan_button')));
      await tester.pump();

      expect(find.textContaining('Bluetooth is turned off'), findsOneWidget);
    });
  });

  group('Shell navigation', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('Home "View Session" opens that session\'s details', (tester) async {
      final repo = SessionRepository()..add(_session('latest-1'));
      final settings = SettingsService(isInitialized: true);

      await tester.pumpWidget(MaterialApp(
        home: AppNavigationShell(repository: repo, settingsService: settings),
      ));
      await settle(tester);

      final view = find.byKey(const Key('home_view_session_button'));
      await tester.ensureVisible(view);
      await tester.tap(view);
      await settle(tester);

      expect(find.text('Session Summary'), findsOneWidget);
      expect(find.text('Session ID: latest-1'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      settings.dispose();
    });

    testWidgets('Sessions → Analytics → back returns to Sessions, then Home',
        (tester) async {
      final repo = SessionRepository()..add(_session('s-nav'));
      final settings = SettingsService(isInitialized: true);

      await tester.pumpWidget(MaterialApp(
        home: AppNavigationShell(repository: repo, settingsService: settings),
      ));
      await settle(tester);

      final view = find.byKey(const Key('home_view_session_button'));
      await tester.ensureVisible(view);
      await tester.tap(view);
      await settle(tester);
      // The details sheet opens after the Sessions page's first frame.
      await settle(tester);

      final analytics = find.byKey(const Key('session_open_analytics_button'));
      await tester.ensureVisible(analytics);
      await tester.tap(analytics);
      await settle(tester);
      // The Analytics page heading (the bottom bar also has an Analytics tab).
      expect(
        find.descendant(
            of: find.byType(AnalyticsPage), matching: find.text('Analytics')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('secondary_back_button')));
      await settle(tester);
      expect(find.text('Completed session'), findsOneWidget,
          reason: 'back from Analytics returns to Sessions');
      expect(find.text('Session Summary'), findsNothing,
          reason: 'the deep link is not replayed');

      await tester.tap(find.byKey(const Key('secondary_back_button')));
      await settle(tester);
      expect(find.textContaining('Hello,'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      settings.dispose();
    });
  });
}
