// Regression tests for Milestone 2.1:
// - local + cloud session merging for signed-in users,
// - sync-status reset after Clear Cache,
// - accurate Settings > About data-source description.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:thumb_biomech_monitor_glove/core/models/monitoring_session.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sensor_reading.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sync_status.dart';
import 'package:thumb_biomech_monitor_glove/core/services/auth_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/demo_sensor_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/local_monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/merged_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/session_sync_service.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/application/monitoring_controller.dart';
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

/// In-memory cloud store with controllable failures.
class _Cloud extends ChangeNotifier implements MonitoringSessionRepository {
  _Cloud([List<MonitoringSession> initial = const []])
      : rows = {for (final s in initial) s.id: s};

  final Map<String, MonitoringSession> rows;
  bool failList = false;
  bool failSave = false;
  final List<String> deleted = [];

  @override
  Future<List<MonitoringSession>> getSessions() async {
    if (failList) throw Exception('cloud offline');
    return rows.values.toList();
  }

  @override
  Future<MonitoringSession?> getSessionById(String id) async => rows[id];

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async => const [];

  @override
  Future<void> saveSession(MonitoringSession session, {List<SensorReading>? readings}) async {
    if (failSave) throw Exception('upload failed');
    rows[session.id] = session;
    notifyListeners();
  }

  @override
  Future<void> saveSensorReadings(String sessionId, List<SensorReading> readings) async {}

  @override
  Future<void> deleteSession(String id) async {
    deleted.add(id);
    rows.remove(id);
    notifyListeners();
  }
}

class _FailingClearRepo extends SessionRepository {
  @override
  Future<List<String>> clearAll() async => throw Exception('disk is read-only');
}

class _FakeBle implements BleSensorService {
  _FakeBle(this._state);
  BleConnectionState _state;
  final _states = StreamController<BleConnectionState>.broadcast();
  final _data = StreamController<String>.broadcast();

  void emit(BleConnectionState s) {
    _state = s;
    _states.add(s);
  }

  @override
  BleConnectionState get state => _state;
  @override
  Stream<BleConnectionState> get stateStream => _states.stream;
  @override
  Stream<String> get incomingData => _data.stream;
  @override
  Future<void> connect() async => emit(BleConnectionState.connected);
  @override
  Future<void> disconnect() async => emit(BleConnectionState.disconnected);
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

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

Finder _badgeOn(String text) => find.text(text);

// ─────────────────────────────────────────────────────────────────────────────

void main() {
  group('MergedSessionRepository', () {
    test('merges by id, local copy wins, newest first', () async {
      final local = SessionRepository()
        ..add(_session('shared', movements: 7))
        ..add(_session('local-only', minutesOffset: 20));
      final cloud = _Cloud([
        _session('shared', movements: 1), // stale cloud copy
        _session('cloud-only', minutesOffset: 10),
      ]);
      final repo = MergedSessionRepository(local: local, cloud: cloud);

      final sessions = await repo.getSessions();

      expect(sessions.map((s) => s.id), ['local-only', 'cloud-only', 'shared']);
      expect(sessions.where((s) => s.id == 'shared'), hasLength(1));
      expect(sessions.firstWhere((s) => s.id == 'shared').movementCount, 7,
          reason: 'stale cloud data must not replace local data');
      expect(repo.cloudSessionIds, {'shared', 'cloud-only'});
      expect(repo.lastCloudError, isNull);
      expect(local.sessions.map((s) => s.id), isNot(contains('cloud-only')),
          reason: 'cloud rows are not written into the local store');
    });

    test('cloud failure keeps local sessions and records the error', () async {
      final local = SessionRepository()..add(_session('local-1'));
      final cloud = _Cloud([_session('cloud-1')])..failList = true;
      final repo = MergedSessionRepository(local: local, cloud: cloud);

      final sessions = await repo.getSessions();

      expect(sessions.map((s) => s.id), ['local-1']);
      expect(repo.lastCloudError.toString(), contains('cloud offline'));
    });

    test('deleting a never-uploaded session does not touch the cloud', () async {
      final local = SessionRepository()..add(_session('local-only'));
      final cloud = _Cloud([_session('cloud-1')]);
      final repo = MergedSessionRepository(local: local, cloud: cloud);
      await repo.getSessions();

      await repo.deleteSession('local-only');
      expect(cloud.deleted, isEmpty);
      expect(local.sessions, isEmpty);

      await repo.deleteSession('cloud-1');
      expect(cloud.deleted, ['cloud-1']);
    });

    test('a session whose upload failed stays readable from the device', () async {
      final local = SessionRepository();
      final cloud = _Cloud()..failSave = true;
      final repo = MergedSessionRepository(local: local, cloud: cloud);
      final source = DemoSensorService();
      final controller = MonitoringController(
        source,
        repository: repo,
        fallbackRepository: local,
      );

      await controller.start();
      await controller.stop();

      final id = controller.lastCompletedSession!.id;
      expect(controller.hasPersistenceError, isTrue);
      expect(controller.savedToFallback, isTrue);
      final listed = await repo.getSessions();
      expect(listed.map((s) => s.id), contains(id));
      expect(await repo.getSessionById(id), isNotNull);

      controller.dispose();
      await source.dispose();
    });
  });

  group('Signed-in Sessions page', () {
    late SessionRepository local;
    late _Cloud cloud;
    late MergedSessionRepository repo;
    late SessionSyncService sync;

    setUp(() {
      local = SessionRepository()
        ..add(_session('pending', minutesOffset: 20))
        ..add(_session('shared', minutesOffset: 10));
      cloud = _Cloud([_session('shared', minutesOffset: 10), _session('cloud-only')]);
      repo = MergedSessionRepository(local: local, cloud: cloud);
      sync = SessionSyncService(
        localRepository: local,
        cloudRepository: cloud,
        authRepository: _Auth(),
      );
    });

    tearDown(() => sync.dispose());

    // Tall viewport so every session card is built by the lazy list.
    void useTallViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('shows local and cloud sessions once each with distinct status',
        (tester) async {
      useTallViewport(tester);
      await tester.pumpWidget(_wrap(SessionsPage(repository: repo, syncService: sync)));
      await tester.pump();
      await tester.pump();

      expect(find.text('Completed session'), findsNWidgets(3),
          reason: 'shared session is not duplicated');
      expect(find.textContaining('3 records'), findsOneWidget);
      expect(_badgeOn('Pending sync'), findsOneWidget);
      expect(_badgeOn('Synced'), findsOneWidget);
      expect(_badgeOn('Cloud only'), findsOneWidget);
      expect(sync.getSyncState('shared'), SyncState.synced);
      expect(sync.getSyncState('pending'), SyncState.localOnly);
    });

    testWidgets('pending session becomes Synced after uploading', (tester) async {
      useTallViewport(tester);
      await tester.pumpWidget(_wrap(SessionsPage(repository: repo, syncService: sync)));
      await tester.pump();
      await tester.pump();
      expect(_badgeOn('Pending sync'), findsOneWidget);

      await tester.runAsync(() => sync.syncSession('pending'));
      await tester.pump();

      expect(_badgeOn('Pending sync'), findsNothing);
      expect(_badgeOn('Synced'), findsNWidgets(2));
    });

    testWidgets('cloud failure shows a banner but keeps local sessions', (tester) async {
      useTallViewport(tester);
      cloud.failList = true;
      await tester.pumpWidget(_wrap(SessionsPage(repository: repo, syncService: sync)));
      await tester.pump();
      await tester.pump();

      expect(find.text('Completed session'), findsNWidgets(2));
      expect(find.textContaining('Cloud sessions could not be loaded'), findsOneWidget);
      expect(find.text('Sessions could not be loaded'), findsNothing,
          reason: 'local sessions are not replaced by an error state');
      expect(_badgeOn('Pending sync'), findsNWidgets(2));
    });

    testWidgets('cloud-only session details explain there is nothing to upload',
        (tester) async {
      await tester.pumpWidget(_wrap(SessionsPage(
        repository: repo,
        syncService: sync,
        initialSessionId: 'cloud-only',
      )));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Session ID: cloud-only'), findsOneWidget);
      expect(find.textContaining('Stored in your cloud account only'), findsOneWidget);
      expect(find.byKey(const Key('sync_session_button')), findsNothing);
    });

    testWidgets('demo users see Local only, not Pending sync', (tester) async {
      final demoSync = SessionSyncService(
        localRepository: local,
        cloudRepository: cloud,
        authRepository: _Auth(authenticated: false),
      );
      await tester.pumpWidget(_wrap(SessionsPage(repository: local, syncService: demoSync)));

      expect(_badgeOn('Local only'), findsNWidgets(2));
      expect(_badgeOn('Pending sync'), findsNothing);
      demoSync.dispose();
    });
  });

  group('Clear Cache', () {
    testWidgets('clears local copies, resets their badges, leaves the cloud alone',
        (tester) async {
      final local = SessionRepository()
        ..add(_session('pending', minutesOffset: 20))
        ..add(_session('shared', minutesOffset: 10));
      final cloud = _Cloud([_session('shared', minutesOffset: 10)]);
      final repo = MergedSessionRepository(local: local, cloud: cloud);
      final auth = _Auth();
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: cloud,
        authRepository: auth,
      );
      final settings = SettingsService(isInitialized: true);

      // Put real sync states in memory first.
      sync.markPresentInCloud({'shared'});
      await sync.syncSession('missing-id'); // records a failure state
      expect(sync.getSyncState('shared'), SyncState.synced);

      await tester.pumpWidget(_wrap(SettingsPage(
        settingsService: settings,
        repository: repo,
        syncService: sync,
        authRepository: auth,
      )));
      await tester.pump();
      expect(find.text('2 completed session(s) persisted locally.'), findsOneWidget);

      final clear = find.byKey(const Key('clear_cache_button'));
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('confirm_clear_cache_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(local.sessions, isEmpty);
      expect(find.text('Local session cache cleared.'), findsOneWidget);
      expect(sync.getSyncInfo('shared'), isNull, reason: 'stale badge removed');
      expect(sync.getSyncInfo('pending'), isNull);
      expect(sync.getSyncInfo('missing-id'), isNotNull,
          reason: 'unrelated sync metadata is preserved');
      expect(cloud.rows.keys, ['shared'], reason: 'cloud records untouched');
      expect(cloud.deleted, isEmpty);

      // The Sessions page now shows the cloud copy as cloud-only.
      await tester.pumpWidget(_wrap(SessionsPage(repository: repo, syncService: sync)));
      await tester.pump();
      await tester.pump();
      expect(find.text('Completed session'), findsOneWidget);
      expect(_badgeOn('Cloud only'), findsOneWidget);

      sync.dispose();
      settings.dispose();
    });

    testWidgets('a failed clear reports the error and keeps data and badges',
        (tester) async {
      final local = _FailingClearRepo()..add(_session('keep'));
      final auth = _Auth();
      final sync = SessionSyncService(
        localRepository: local,
        cloudRepository: _Cloud(),
        authRepository: auth,
      );
      sync.markPresentInCloud({'keep'});
      final settings = SettingsService(isInitialized: true);

      await tester.pumpWidget(_wrap(SettingsPage(
        settingsService: settings,
        repository: local,
        syncService: sync,
        authRepository: auth,
      )));
      await tester.pump();

      final clear = find.byKey(const Key('clear_cache_button'));
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('confirm_clear_cache_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Could not clear the local cache'), findsOneWidget);
      expect(find.text('Local session cache cleared.'), findsNothing);
      expect(local.sessions, hasLength(1));
      expect(sync.getSyncState('keep'), SyncState.synced);

      sync.dispose();
      settings.dispose();
    });

    test('clearAll restores memory when the disk write fails', () async {
      // A directory path cannot be written as a file.
      final dir = await Directory.systemTemp.createTemp('thumb_clear_');
      final repo = LocalMonitoringSessionRepository(
        storageFile: File(dir.path),
        isInitialized: true,
      )..add(_session('survivor'));

      await expectLater(repo.clearAll(), throwsA(anything));
      expect(repo.sessions.map((s) => s.id), ['survivor']);

      await dir.delete(recursive: true);
    });
  });

  group('Settings About', () {
    Future<void> pumpSettings(
      WidgetTester tester, {
      required bool signedIn,
      bool usesSimulatedData = true,
      BleSensorService? ble,
    }) async {
      final settings = SettingsService(isInitialized: true);
      addTearDown(settings.dispose);
      await tester.pumpWidget(_wrap(SettingsPage(
        settingsService: settings,
        repository: SessionRepository(),
        authRepository: _Auth(authenticated: signedIn),
        usesSimulatedData: usesSimulatedData,
        bleService: ble,
      )));
      await tester.pump();
    }

    String valueOf(WidgetTester tester, String key) =>
        tester.widget<Text>(find.byKey(Key(key))).data!;

    testWidgets('demo mode is described without the outdated class name', (tester) async {
      final ble = _FakeBle(BleConnectionState.disconnected);
      await pumpSettings(tester, signedIn: false, ble: ble);

      expect(find.textContaining('DemoSensorService'), findsNothing);
      expect(valueOf(tester, 'about_app_mode'), 'Demo mode (sessions stay on this device)');
      expect(valueOf(tester, 'about_data_source'), 'Simulated (generated in app)');
      expect(valueOf(tester, 'about_glove_link'), 'Not connected');
      await ble.dispose();
    });

    testWidgets('a connected glove is not presented as the data source', (tester) async {
      final ble = _FakeBle(BleConnectionState.disconnected);
      await pumpSettings(tester, signedIn: true, ble: ble);

      ble.emit(BleConnectionState.connected);
      await tester.pump();
      await tester.pump();

      expect(valueOf(tester, 'about_app_mode'), 'Signed in (cloud sync available)');
      expect(valueOf(tester, 'about_data_source'), 'Simulated (generated in app)');
      expect(valueOf(tester, 'about_glove_link'), 'Connected (data not used yet)');
      await ble.dispose();
    });

    testWidgets('hardware data mode does not claim a connection', (tester) async {
      final ble = _FakeBle(BleConnectionState.disconnected);
      await pumpSettings(tester, signedIn: true, usesSimulatedData: false, ble: ble);

      expect(valueOf(tester, 'about_data_source'), 'Glove sensors via BLE');
      expect(valueOf(tester, 'about_glove_link'), 'Not connected');

      ble.emit(BleConnectionState.connected);
      await tester.pump();
      await tester.pump();
      expect(valueOf(tester, 'about_glove_link'), 'Connected');
      await ble.dispose();
    });

    testWidgets('without a BLE service the link is reported as unavailable',
        (tester) async {
      await pumpSettings(tester, signedIn: false);
      expect(valueOf(tester, 'about_glove_link'), 'Not available');
    });
  });
}
