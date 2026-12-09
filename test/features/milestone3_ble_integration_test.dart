// Milestone 3: BLE sensor data integration.
//
// These tests use a fake BLE transport and a TEST-ONLY payload decoder. They
// verify the app's handling of notifications (decoding hand-off, validation,
// stream lifecycle, controller integration and status display). They do NOT
// prove that a physical glove works with this app: the glove's real payload
// format is not defined in this repository.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumb_biomech_monitor_glove/core/models/monitoring_session.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sensor_reading.dart';
import 'package:thumb_biomech_monitor_glove/core/services/demo_sensor_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/sensor_data_source.dart';
import 'package:thumb_biomech_monitor_glove/features/device/presentation/device_page.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/application/monitoring_controller.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/presentation/live_monitoring_page.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_reading_decoder.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_sensor_data_source.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_sensor_service.dart';

void main() {
  group('Decoding and validation', () {
    final at = DateTime.utc(2026, 1, 1);

    test('unconfigured decoder rejects every payload', () {
      const decoder = UnconfiguredBleReadingDecoder();
      for (final payload in ['', '1,2,3,4,5', 'TEST|0|10|20|1|0|0.1', '{}']) {
        final result = decoder.decode(payload, at);
        expect(result, isA<BleDecodeRejected>());
        expect(
          (result as BleDecodeRejected).reason,
          UnconfiguredBleReadingDecoder.message,
        );
      }
    });

    test('valid fields produce a reading with those exact values', () {
      final result = buildValidatedReading(
        timestamp: at,
        ipAngle: 12.5,
        mcpAngle: 30,
        force: 2.25,
        angularVelocity: -15,
        motionMagnitude: 0.4,
      );
      final reading = (result as BleDecodedReading).reading;
      expect(reading.timestamp, at);
      expect(reading.ipAngle, 12.5);
      expect(reading.mcpAngle, 30);
      expect(reading.force, 2.25);
      expect(reading.angularVelocity, -15);
      expect(reading.motionMagnitude, 0.4);
    });

    test('missing values are rejected and named, never defaulted', () {
      final result = buildValidatedReading(
        timestamp: at,
        ipAngle: 1,
        mcpAngle: null,
        force: 1,
        angularVelocity: 0,
        motionMagnitude: null,
      );
      expect(result, isA<BleDecodeRejected>());
      final reason = (result as BleDecodeRejected).reason;
      expect(reason, contains('Missing'));
      expect(reason, contains('MCP angle'));
      expect(reason, contains('motion magnitude'));
    });

    test('non-finite values are rejected', () {
      for (final bad in [double.nan, double.infinity, double.negativeInfinity]) {
        final result = buildValidatedReading(
          timestamp: at,
          ipAngle: 1,
          mcpAngle: 1,
          force: 1,
          angularVelocity: bad,
          motionMagnitude: 1,
        );
        expect(result, isA<BleDecodeRejected>(), reason: '$bad');
        expect((result as BleDecodeRejected).reason, contains('Invalid'));
      }
    });

    test('out-of-range values are rejected', () {
      final result = buildValidatedReading(
        timestamp: at,
        ipAngle: -5,
        mcpAngle: 1,
        force: 1,
        angularVelocity: 0,
        motionMagnitude: 1,
      );
      expect(result, isA<BleDecodeRejected>());
      expect((result as BleDecodeRejected).reason, contains('Out-of-range'));
    });

    test('SensorReading rejects a non-finite angular velocity', () {
      expect(
        () => SensorReading(
          timestamp: at,
          ipAngle: 0,
          mcpAngle: 0,
          force: 0,
          angularVelocity: double.nan,
          motionMagnitude: 0,
        ),
        throwsArgumentError,
      );
    });

    test('test-only decoder rejects malformed and wrong-length payloads', () {
      const decoder = _TestOnlyDecoder();
      for (final payload in [
        '',
        'garbage',
        'TEST|1|2|3',
        'TEST|1|2|3|4|5|6|7',
        'TEST|1|x|3|4|5|6',
        'OTHER|1|2|3|4|5|6',
      ]) {
        expect(decoder.decode(payload, at), isA<BleDecodeRejected>(),
            reason: payload);
      }
    });
  });

  group('BleSensorDataSource stream handling', () {
    late _FakeBle ble;
    late BleSensorDataSource source;

    setUp(() {
      ble = _FakeBle();
      source = BleSensorDataSource(
        bleService: ble,
        decoder: const _TestOnlyDecoder(),
        stallAfter: const Duration(milliseconds: 80),
      );
    });

    tearDown(() async {
      source.dispose();
      await ble.close();
    });

    test('start without a connected glove throws and does not subscribe',
        () async {
      await expectLater(
        source.start(),
        throwsA(isA<HardwareNotConnectedException>()),
      );
      expect(source.isSubscribed, isFalse);
      expect(ble.activeDataListeners, 0);
      expect(source.streamStatus, HardwareStreamStatus.notConnected);
    });

    test('connected is not streaming until a valid reading arrives', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      expect(source.streamStatus, HardwareStreamStatus.connected);

      // A rejected payload keeps it non-streaming and surfaces the reason.
      await ble.send('garbage');
      expect(source.streamStatus, HardwareStreamStatus.connected);
      expect(source.rejectedCount, 1);
      expect(source.statusMessage, isNotNull);

      await ble.send(_payload(1000));
      expect(source.streamStatus, HardwareStreamStatus.streaming);
      expect(source.acceptedCount, 1);
      await source.stop();
    });

    test('consecutive valid readings are forwarded in order', () async {
      final received = <SensorReading>[];
      final sub = source.readings.listen(received.add);
      await ble.setState(BleConnectionState.connected);
      await source.start();

      await ble.send(_payload(1000, ip: 10));
      await ble.send(_payload(1050, ip: 11));
      await ble.send(_payload(1100, ip: 12));

      expect(received.map((r) => r.ipAngle), [10, 11, 12]);
      expect(source.acceptedCount, 3);
      await source.stop();
      unawaited(sub.cancel());
    });

    test('repeated and out-of-order notifications are rejected', () async {
      final received = <SensorReading>[];
      final sub = source.readings.listen(received.add);
      await ble.setState(BleConnectionState.connected);
      await source.start();

      await ble.send(_payload(2000, ip: 10));
      await ble.send(_payload(2000, ip: 10)); // repeated
      expect(source.statusMessage, contains('Repeated'));
      await ble.send(_payload(1500, ip: 9)); // older than the last one
      expect(source.statusMessage, contains('Out-of-order'));
      await ble.send(_payload(2100, ip: 11)); // delayed but in order

      expect(received.map((r) => r.ipAngle), [10, 11]);
      expect(source.rejectedCount, 2);
      await source.stop();
      unawaited(sub.cancel());
    });

    test('calling start twice holds a single subscription', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await source.start();
      expect(ble.activeDataListeners, 1);

      final received = <SensorReading>[];
      final sub = source.readings.listen(received.add);
      await ble.send(_payload(1000));
      expect(received, hasLength(1), reason: 'no duplicate delivery');

      await source.pause();
      await source.resume();
      expect(ble.activeDataListeners, 1);
      await source.stop();
      unawaited(sub.cancel());
    });

    test('stop cancels the notification subscription', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      expect(source.isSubscribed, isTrue);
      await source.stop();
      expect(source.isSubscribed, isFalse);
      expect(ble.activeDataListeners, 0);
    });

    test('paused source ignores notifications', () async {
      final received = <SensorReading>[];
      final sub = source.readings.listen(received.add);
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await source.pause();
      await ble.send(_payload(1000));
      expect(received, isEmpty);
      await source.stop();
      unawaited(sub.cancel());
    });

    test('unexpected disconnect reports connection lost on the stream',
        () async {
      final errors = <Object>[];
      final sub = source.readings.listen((_) {}, onError: errors.add);
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await ble.send(_payload(1000));

      await ble.setState(BleConnectionState.disconnected);
      expect(source.streamStatus, HardwareStreamStatus.connectionLost);
      expect(errors.single, isA<HardwareConnectionLostException>());
      await expectLater(
        source.resume(),
        throwsA(isA<HardwareNotConnectedException>()),
      );

      await ble.setState(BleConnectionState.connected);
      await source.resume();
      await ble.send(_payload(2000));
      expect(source.streamStatus, HardwareStreamStatus.streaming);
      await source.stop();
      unawaited(sub.cancel());
    });

    test('no valid readings for a while marks the stream as stalled',
        () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await ble.send(_payload(1000));
      expect(source.streamStatus, HardwareStreamStatus.streaming);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(source.streamStatus, HardwareStreamStatus.stalled);
      expect(source.statusMessage, contains('No valid glove readings'));
      await source.stop();
    });

    test('production default decoder records nothing from real payloads',
        () async {
      final prod = BleSensorDataSource(bleService: ble);
      final received = <SensorReading>[];
      final sub = prod.readings.listen(received.add);
      await ble.setState(BleConnectionState.connected);
      await prod.start();
      await ble.send(_payload(1000));
      await ble.send('anything');
      expect(received, isEmpty);
      expect(prod.streamStatus, isNot(HardwareStreamStatus.streaming));
      expect(prod.statusMessage, UnconfiguredBleReadingDecoder.message);
      await prod.stop();
      unawaited(sub.cancel());
      prod.dispose();
    });
  });

  group('MonitoringController with a hardware source', () {
    late _FakeBle ble;
    late BleSensorDataSource glove;
    late DemoSensorService demo;
    late _Repo repo;
    late MonitoringController controller;

    setUp(() {
      ble = _FakeBle();
      glove = BleSensorDataSource(
        bleService: ble,
        decoder: const _TestOnlyDecoder(),
        stallAfter: const Duration(seconds: 30),
      );
      demo = DemoSensorService();
      repo = _Repo();
      controller = MonitoringController(
        demo,
        repository: repo,
        gloveSource: glove,
      );
    });

    tearDown(() async {
      if (controller.isActive || controller.isPaused) await controller.stop();
      controller.dispose();
      glove.dispose();
      await demo.dispose();
      await ble.close();
    });

    test('defaults to demo mode and reports simulated data', () {
      expect(controller.hasHardwareSource, isTrue);
      expect(controller.isHardwareMode, isFalse);
      expect(controller.usesSimulatedData, isTrue);
    });

    test('demo mode still records simulated readings', () async {
      await controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await controller.stop();
      expect(controller.lastCompletedSession, isNotNull);
      expect(repo.sessions, hasLength(1));
      expect(repo.readings.values.single, isNotEmpty);
    });

    test('hardware mode without a glove refuses to start', () async {
      expect(controller.setHardwareMode(true), isTrue);
      expect(controller.usesSimulatedData, isFalse);
      await controller.start();
      expect(controller.isActive, isFalse);
      expect(controller.sourceError, contains('not connected'));
      expect(repo.sessions, isEmpty);
    });

    test('BLE readings reach the controller and are saved with the session',
        () async {
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      expect(controller.isActive, isTrue);

      await ble.send(_payload(1000, ip: 21, mcp: 31, force: 1.5));
      await ble.send(_payload(1100, ip: 22, mcp: 32, force: 1.6));
      expect(controller.currentReading?.ipAngle, 22);

      await controller.stop();
      expect(repo.sessions, hasLength(1));
      final saved = repo.readings[repo.sessions.single.id]!;
      expect(saved.map((r) => r.ipAngle), [21, 22]);
      expect(saved.map((r) => r.mcpAngle), [31, 32]);
      expect(repo.sessions.single.peakForce, 1.6);
    });

    test('hardware mode never records demo readings', () async {
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      // The demo generator would have produced readings by now.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(controller.currentReading, isNull);
      await ble.send(_payload(1000, ip: 40));
      await controller.stop();
      final saved = repo.readings.values.single;
      expect(saved.map((r) => r.ipAngle), [40]);
    });

    test('mode cannot change during a session, so sources never mix',
        () async {
      await controller.start();
      expect(controller.setHardwareMode(true), isFalse);
      expect(controller.isHardwareMode, isFalse);
      await controller.pause();
      expect(controller.setHardwareMode(true), isFalse);
      await controller.stop();
      expect(controller.setHardwareMode(true), isTrue);
      expect(controller.currentReading, isNull);
    });

    test('a hardware session with no valid readings is not saved', () async {
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      await ble.send('garbage');
      await controller.stop();
      expect(repo.sessions, isEmpty);
      expect(controller.lastCompletedSession, isNull);
      expect(controller.sourceError, contains('no session was saved'));
    });

    test('disconnect pauses the session; reconnect and resume continues it',
        () async {
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      await ble.send(_payload(1000, ip: 10));

      await ble.setState(BleConnectionState.disconnected);
      await pumpEventQueue();
      expect(controller.isPaused, isTrue);
      expect(controller.sourceError, contains('lost'));
      expect(glove.streamStatus, HardwareStreamStatus.connectionLost);

      // Resuming before reconnection fails and stays paused.
      await controller.resume();
      expect(controller.isPaused, isTrue);

      await ble.setState(BleConnectionState.connected);
      await controller.resume();
      expect(controller.isActive, isTrue);
      expect(controller.sourceError, isNull);
      await ble.send(_payload(2000, ip: 12));

      await controller.stop();
      expect(repo.readings.values.single.map((r) => r.ipAngle), [10, 12]);
      expect(glove.isSubscribed, isFalse);
    });

    test('stopping before disconnect leaves no subscription behind', () async {
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      await ble.send(_payload(1000));
      await controller.stop();
      expect(ble.activeDataListeners, 0);
      await ble.setState(BleConnectionState.disconnected);
      await pumpEventQueue();
      expect(controller.sourceError, isNull);
      expect(glove.streamStatus, HardwareStreamStatus.notConnected);
    });
  });

  group('Status display', () {
    testWidgets('Monitor shows hardware states and never live without data',
        (tester) async {
      final ble = _FakeBle();
      final glove = BleSensorDataSource(
        bleService: ble,
        decoder: const _TestOnlyDecoder(),
        stallAfter: const Duration(seconds: 30),
      );
      final demo = DemoSensorService();
      final controller = MonitoringController(demo, gloveSource: glove);
      addTearDown(() async {
        controller.dispose();
        glove.dispose();
        await demo.dispose();
        await ble.close();
      });

      await tester.pumpWidget(
        MaterialApp(home: LiveMonitoringPage(controller: controller)),
      );
      expect(find.byKey(const Key('monitor_mode_selector')), findsOneWidget);
      expect(find.text('SIMULATED DATA'), findsOneWidget);

      await tester.tap(find.text('Hardware Mode'));
      await tester.pump();
      expect(find.text('HARDWARE MODE · BLE DISCONNECTED'), findsOneWidget);
      expect(find.text('SIMULATED DATA'), findsNothing);

      await tester.runAsync(() => ble.setState(BleConnectionState.connected));
      await tester.pump();
      expect(find.text('HARDWARE MODE · BLE CONNECTED'), findsOneWidget);

      await tester.runAsync(controller.start);
      await tester.pump();
      expect(find.textContaining('RECEIVING SENSOR DATA'), findsNothing);

      await tester.runAsync(() => ble.send(_payload(1000)));
      await tester.pump();
      expect(find.text('HARDWARE MODE · RECEIVING SENSOR DATA'),
          findsOneWidget);

      await tester.runAsync(() async {
        await ble.setState(BleConnectionState.disconnected);
        await pumpEventQueue();
      });
      await tester.pump();
      expect(find.text('HARDWARE MODE · CONNECTION LOST'), findsOneWidget);
      expect(find.byKey(const Key('monitor_source_error')), findsOneWidget);

      await tester.runAsync(controller.stop);
      await tester.pump();
    });

    testWidgets('Monitor shows an error when hardware start is refused',
        (tester) async {
      final ble = _FakeBle();
      final glove = BleSensorDataSource(bleService: ble);
      final demo = DemoSensorService();
      final controller = MonitoringController(demo, gloveSource: glove);
      addTearDown(() async {
        controller.dispose();
        glove.dispose();
        await demo.dispose();
        await ble.close();
      });
      controller.setHardwareMode(true);

      await tester.pumpWidget(
        MaterialApp(home: LiveMonitoringPage(controller: controller)),
      );
      await tester.runAsync(controller.start);
      await tester.pump();
      expect(controller.isActive, isFalse);
      expect(find.byKey(const Key('monitor_source_error')), findsOneWidget);
    });

    testWidgets('Device page shows sensor-data status and connection loss',
        (tester) async {
      final ble = _FakeBle();
      final glove = BleSensorDataSource(
        bleService: ble,
        decoder: const _TestOnlyDecoder(),
        stallAfter: const Duration(seconds: 30),
      );
      addTearDown(() async {
        glove.dispose();
        await ble.close();
      });

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DevicePage(bleService: ble, hardwareSource: glove),
        ),
      ));
      expect(find.byKey(const Key('device_sensor_data_status')), findsNothing);

      await tester.runAsync(() => ble.setState(BleConnectionState.connected));
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('device_sensor_data_status')))
            .data,
        startsWith('Not recording sensor data'),
      );

      await tester.runAsync(() async {
        await glove.start();
        await ble.send(_payload(1000));
      });
      await tester.pump();
      expect(find.text('Receiving sensor data'), findsOneWidget);

      await tester.runAsync(glove.stop);
      // Unexpected drop (not via the Disconnect button).
      await tester.runAsync(
          () => ble.setState(BleConnectionState.disconnected));
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<Text>(find.descendant(
          of: find.byKey(const Key('device_status_message')),
          matching: find.textContaining('Connection lost'),
        )).data,
        contains('disconnected unexpectedly'),
      );
    });

    testWidgets('Device page does not report a user disconnect as lost',
        (tester) async {
      final ble = _FakeBle();
      addTearDown(ble.close);
      await tester.runAsync(() => ble.setState(BleConnectionState.connected));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: DevicePage(bleService: ble)),
      ));
      await tester.pump();

      await tester.tap(find.text('Disconnect'));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Connection lost'), findsNothing);
    });
  });
}

/// Builds a payload in the TEST-ONLY format understood by [_TestOnlyDecoder].
String _payload(
  int millis, {
  double ip = 10,
  double mcp = 20,
  double force = 1,
  double av = 0,
  double motion = 0.1,
}) =>
    'TEST|$millis|$ip|$mcp|$force|$av|$motion';

/// TEST-ONLY decoder. This format was made up for automated tests and is NOT
/// the glove's protocol, which is not defined in this repository.
///
/// Format: `TEST|<epoch ms>|<ip>|<mcp>|<force>|<angular velocity>|<motion>`.
/// An empty field counts as missing.
class _TestOnlyDecoder implements BleReadingDecoder {
  const _TestOnlyDecoder();

  @override
  void reset() {}

  @override
  BleDecodeResult decode(String payload, DateTime receivedAt) {
    final parts = payload.split('|');
    if (parts.length != 7 || parts.first != 'TEST') {
      return const BleDecodeRejected('Unexpected payload length or header.');
    }
    final millis = int.tryParse(parts[1]);
    if (millis == null) return const BleDecodeRejected('Bad timestamp.');
    double? field(int i) {
      if (parts[i].isEmpty) return null;
      return double.tryParse(parts[i]) ?? double.nan;
    }

    return buildValidatedReading(
      timestamp: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
      ipAngle: field(2),
      mcpAngle: field(3),
      force: field(4),
      angularVelocity: field(5),
      motionMagnitude: field(6),
    );
  }
}

/// Controllable BLE transport that counts active notification listeners.
class _FakeBle implements BleSensorService {
  BleConnectionState _state = BleConnectionState.disconnected;
  final _states = StreamController<BleConnectionState>.broadcast();
  final _data = StreamController<String>.broadcast();
  int activeDataListeners = 0;

  Future<void> setState(BleConnectionState s) async {
    _state = s;
    _states.add(s);
    await pumpEventQueue();
  }

  Future<void> send(String payload) async {
    _data.add(payload);
    await pumpEventQueue();
  }

  Future<void> close() async {
    await _states.close();
    await _data.close();
  }

  @override
  BleConnectionState get state => _state;

  @override
  Stream<BleConnectionState> get stateStream => _states.stream;

  @override
  Stream<String> get incomingData => Stream<String>.multi((c) {
        activeDataListeners++;
        final sub = _data.stream.listen(c.add, onError: c.addError);
        c.onCancel = () {
          activeDataListeners--;
          return sub.cancel();
        };
      }, isBroadcast: true);

  @override
  Future<void> connect() => setState(BleConnectionState.connected);

  @override
  Future<void> disconnect() async {
    _state = BleConnectionState.disconnecting;
    _states.add(_state);
    _state = BleConnectionState.disconnected;
    _states.add(_state);
  }

  @override
  Future<void> dispose() => close();

  @override
  bool get isSubscribed => activeDataListeners > 0;

  @override
  void handleRawData(List<int> value) {}

  @override
  void setMockSubscribed(bool value) {}
}

class _Repo extends ChangeNotifier implements MonitoringSessionRepository {
  final List<MonitoringSession> sessions = [];
  final Map<String, List<SensorReading>> readings = {};

  @override
  Future<void> saveSession(MonitoringSession session,
      {List<SensorReading>? readings}) async {
    sessions.add(session);
    if (readings != null) this.readings[session.id] = List.of(readings);
    notifyListeners();
  }

  @override
  Future<List<MonitoringSession>> getSessions() async => List.of(sessions);

  @override
  Future<MonitoringSession?> getSessionById(String id) async {
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  @override
  Future<void> deleteSession(String id) async {
    sessions.removeWhere((s) => s.id == id);
    readings.remove(id);
  }

  @override
  Future<void> saveSensorReadings(
      String sessionId, List<SensorReading> list) async {
    readings[sessionId] = List.of(list);
  }

  @override
  Future<List<SensorReading>> getSensorReadings(String sessionId) async =>
      readings[sessionId] ?? const [];
}
