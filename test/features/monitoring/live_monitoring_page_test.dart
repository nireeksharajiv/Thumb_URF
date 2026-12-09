import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sensor_reading.dart';
import 'package:thumb_biomech_monitor_glove/core/services/demo_sensor_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/sensor_data_source.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/application/monitoring_controller.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/presentation/live_monitoring_page.dart';

void main() {
  testWidgets('shows the live monitoring dashboard and controls', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LiveMonitoringPage()));

    // Verify static content visible in the upper portion of the page.
    expect(find.text('Live Monitoring'), findsOneWidget);
    expect(find.textContaining('NOT CONNECTED'), findsOneWidget);
    expect(find.text('IP JOINT ANGLE'), findsOneWidget);
    expect(find.text('MCP JOINT ANGLE'), findsOneWidget);
    expect(find.text('THUMB-TIP FORCE'), findsOneWidget);
    expect(find.text('MOTION'), findsOneWidget);

    // The button may be below the fold in the test viewport — scroll to it.
    final startFinder = find.text('Start Monitoring');
    expect(startFinder, findsOneWidget);
    await tester.ensureVisible(startFinder);
    await tester.pumpAndSettle();

    await tester.tap(startFinder);
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);

    final pauseFinder = find.text('Pause');
    await tester.ensureVisible(pauseFinder);
    await tester.pumpAndSettle();
    await tester.tap(pauseFinder);
    await tester.pump();
    expect(find.text('Resume'), findsOneWidget);

    final resumeFinder = find.text('Resume');
    await tester.ensureVisible(resumeFinder);
    await tester.pumpAndSettle();
    await tester.tap(resumeFinder);
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);

    final stopFinder = find.text('Stop');
    await tester.ensureVisible(stopFinder);
    await tester.pumpAndSettle();
    await tester.tap(stopFinder);
    await tester.pump();
    expect(find.text('Start Monitoring'), findsOneWidget);
  });

  testWidgets('labels demo readings as simulated', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LiveMonitoringPage()));

    expect(find.byKey(const Key('monitor_data_source_banner')), findsOneWidget);
    expect(find.text('SIMULATED DATA'), findsOneWidget);
    expect(find.text('LIVE GLOVE DATA'), findsNothing);
    expect(find.text('GLOVE NOT CONNECTED'), findsOneWidget);
    // No connection, so no connection-only note.
    expect(find.byKey(const Key('monitor_connection_only_note')), findsNothing);

    final dataSourceRow = find.text('Data Source');
    await tester.ensureVisible(dataSourceRow);
    expect(find.text('Simulated'), findsOneWidget);
  });

  test('controller treats any non-hardware source as simulated', () async {
    final demo = DemoSensorService();
    final demoController = MonitoringController(demo);
    expect(demoController.usesSimulatedData, isTrue);
    demoController.dispose();
    await demo.dispose();

    final hardware = _FakeHardwareSource();
    final hardwareController = MonitoringController(hardware);
    expect(hardwareController.usesSimulatedData, isFalse);
    hardwareController.dispose();
    await hardware.close();
  });

  testWidgets('shows live label only for an explicit hardware source', (tester) async {
    final hardware = _FakeHardwareSource();
    final controller = MonitoringController(hardware);
    addTearDown(() async {
      controller.dispose();
      await hardware.close();
    });

    await tester.pumpWidget(
      MaterialApp(home: LiveMonitoringPage(controller: controller)),
    );

    // A hardware source is labelled as Hardware Mode with its link status,
    // never as simulated data, and never as live data before any reading.
    expect(find.textContaining('HARDWARE MODE'), findsOneWidget);
    expect(find.text('HARDWARE MODE · BLE DISCONNECTED'), findsOneWidget);
    expect(find.textContaining('RECEIVING SENSOR DATA'), findsNothing);
    expect(find.text('SIMULATED DATA'), findsNothing);
  });
}

class _FakeHardwareSource extends ChangeNotifier
    implements HardwareSensorDataSource {
  @override
  HardwareStreamStatus get streamStatus => HardwareStreamStatus.notConnected;

  @override
  String? get statusMessage => null;

  final _controller = StreamController<SensorReading>.broadcast();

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

  Future<void> close() => _controller.close();
}

