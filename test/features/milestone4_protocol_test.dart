// Milestone 4: ThumbTrace BLE protocol v1 (TT1) decoder, framing and
// integration.
//
// Packets here are constructed by the tests and fed through a fake BLE
// transport. They prove the app follows the specification and agrees with
// the shared test vectors (which the firmware's builder is also checked
// against). They do NOT prove that a physical glove works.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumb_biomech_monitor_glove/core/models/monitoring_session.dart';
import 'package:thumb_biomech_monitor_glove/core/models/sensor_reading.dart';
import 'package:thumb_biomech_monitor_glove/core/services/demo_sensor_service.dart';
import 'package:thumb_biomech_monitor_glove/core/services/monitoring_session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/services/sensor_data_source.dart';
import 'package:thumb_biomech_monitor_glove/features/monitoring/application/monitoring_controller.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_line_framer.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_reading_decoder.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_sensor_data_source.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/ble_sensor_service.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/glove_hardware_config.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/thumbtrace_v1_decoder.dart';
import 'package:thumb_biomech_monitor_glove/services/ble/thumbtrace_v1_packet.dart';

const _axis = ThumbFlexionGyroAxis(ImuAxis.y, sign: -1);

void main() {
  group('CRC and shared test vectors', () {
    test('CRC-16/CCITT-FALSE check value', () {
      expect(crc16CcittFalse('123456789'.codeUnits), 0x29B1);
    });

    test('parser agrees with every shared vector', () {
      final file = File('docs/ble_protocol/tt1_test_vectors.txt');
      expect(file.existsSync(), isTrue);
      const codes = {
        'length': TtRejectCode.length,
        'header': TtRejectCode.header,
        'version': TtRejectCode.version,
        'crc': TtRejectCode.crc,
        'field_count': TtRejectCode.fieldCount,
        'grammar': TtRejectCode.grammar,
        'range': TtRejectCode.range,
        'flags_reserved': TtRejectCode.flagsReserved,
        'presence': TtRejectCode.presence,
      };
      var valid = 0, invalid = 0;
      for (final row in file.readAsLinesSync()) {
        if (row.startsWith('VALID ')) {
          final line = row.substring(6);
          expect(parseTt1Line(line), isA<TtParsed>(), reason: line);
          valid++;
        } else if (row.startsWith('INVALID ')) {
          final rest = row.substring(8);
          final space = rest.indexOf(' ');
          final code = codes[rest.substring(0, space)]!;
          final line = rest.substring(space + 1);
          final result = parseTt1Line(line);
          expect(result, isA<TtParseRejected>(), reason: line);
          expect((result as TtParseRejected).code, code, reason: line);
          invalid++;
        }
      }
      expect(valid, greaterThanOrEqualTo(8));
      expect(invalid, greaterThanOrEqualTo(30));
    });

    test('parsed fields match the line', () {
      final r = parseTt1Line(
        'TT1,1523,98234,2311,1874,512,452,318,1250,12,-985,140,-153,820,41,3F*4292',
      ) as TtParsed;
      final p = r.packet;
      expect([p.seq, p.tMs, p.ipRaw, p.mcpRaw, p.fsrRaw],
          [1523, 98234, 2311, 1874, 512]);
      expect([p.ipDdeg, p.mcpDdeg, p.forceMn], [452, 318, 1250]);
      expect(p.accelMg, [12, -985, 140]);
      expect(p.gyroDdps, [-153, 820, 41]);
      expect(p.flags, 0x3F);
    });

    test('uncalibrated packet parses with empty calibrated fields', () {
      final p = (parseTt1Line(_line(seq: 1, flags: 0x0F)) as TtParsed).packet;
      expect(p.ipDdeg, isNull);
      expect(p.mcpDdeg, isNull);
      expect(p.forceMn, isNull);
      expect(p.ipRaw, isNotNull);
    });
  });

  group('Line framing of BLE notifications', () {
    final t0 = DateTime.utc(2026);

    List<String> lines(List<BleFrame> frames) =>
        [for (final f in frames) if (f is BleFrameLine) f.line];

    test('a line split into 20-byte notifications is reassembled', () {
      final framer = BleLineFramer();
      final full = '${_line(seq: 1)}\n';
      final out = <BleFrame>[];
      for (var i = 0; i < full.length; i += 20) {
        out.addAll(framer.add(
          full.substring(i, math.min(i + 20, full.length)),
          t0.add(Duration(milliseconds: i)),
        ));
      }
      expect(lines(out), [_line(seq: 1)]);
      expect(framer.hasPartialLine, isFalse);
    });

    test('several lines and a partial line in one notification', () {
      final framer = BleLineFramer();
      final a = _line(seq: 1), b = _line(seq: 2, t: 1050), c = _line(seq: 3, t: 1100);
      var out = framer.add('$a\n$b\n${c.substring(0, 10)}', t0);
      expect(lines(out), [a, b]);
      out = framer.add('${c.substring(10)}\r\n', t0);
      expect(lines(out), [c]);
    });

    test('a stale partial line is discarded, not completed', () {
      final framer = BleLineFramer();
      final a = _line(seq: 1);
      framer.add(a.substring(0, 30), t0);
      final out = framer.add(
        '${a.substring(30)}\n',
        t0.add(const Duration(milliseconds: 400)),
      );
      expect(out.first, isA<BleFrameDiscarded>());
      // What remains is the tail of the old line, which the parser rejects.
      final tail = lines(out).single;
      expect(parseTt1Line(tail), isA<TtParseRejected>());
    });

    test('overflow discards input up to the next newline, then resyncs', () {
      final framer = BleLineFramer();
      final out = framer.add('X' * 200, t0);
      expect(out.whereType<BleFrameDiscarded>().single.reason,
          BleLineFramer.overflowReason);
      final more = framer.add('still junk\n${_line(seq: 5)}\n', t0);
      expect(lines(more), [_line(seq: 5)]);
    });

    test('empty lines are ignored and reset clears the buffer', () {
      final framer = BleLineFramer();
      expect(framer.add('\n\n', t0), isEmpty);
      framer.add('TT1,1,', t0);
      framer.reset();
      expect(framer.hasPartialLine, isFalse);
    });
  });

  group('ThumbTraceV1Decoder', () {
    final t0 = DateTime.utc(2026, 3, 1, 12);

    test('maps a valid calibrated packet onto SensorReading', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final r = d.decode(
        _line(seq: 1, t: 1000, ip: 452, mcp: 318, force: 1250,
            accel: [0, 0, 1500], gyro: [10, 820, -30]),
        t0,
      );
      final reading = (r as BleDecodedReading).reading;
      expect(reading.timestamp, t0);
      expect(reading.ipAngle, closeTo(45.2, 1e-9));
      expect(reading.mcpAngle, closeTo(31.8, 1e-9));
      expect(reading.force, closeTo(1.25, 1e-9));
      expect(reading.angularVelocity, closeTo(-82.0, 1e-9)); // y axis, sign -1
      expect(reading.motionMagnitude, closeTo(0.5, 1e-9)); // |1.5 g - 1 g|
    });

    test('motion magnitude is |sqrt(ax²+ay²+az²) - 1 g|', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final r = d.decode(_line(seq: 1, accel: [300, -400, 0]), t0)
          as BleDecodedReading;
      expect(r.reading.motionMagnitude, closeTo(0.5, 1e-9)); // |0.5 g - 1 g|
    });

    test('the configured axis and sign select the gyro value', () {
      for (final (axis, expected) in [
        (const ThumbFlexionGyroAxis(ImuAxis.x), 1.0),
        (const ThumbFlexionGyroAxis(ImuAxis.z, sign: -1), 3.0),
      ]) {
        final d = ThumbTraceV1Decoder(flexionAxis: axis);
        final r = d.decode(_line(seq: 1, gyro: [10, 20, -30]), t0)
            as BleDecodedReading;
        expect(r.reading.angularVelocity, closeTo(expected, 1e-9));
      }
    });

    test('uncalibrated glove: rejected, raw never converted', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      for (final flags in [0x0F, 0x1F, 0x2F]) {
        final r = d.decode(_line(seq: flags, t: 1000 + flags, flags: flags), t0);
        expect((r as BleDecodeRejected).reason,
            ThumbTraceV1Decoder.notCalibratedMessage);
      }
    });

    test('unconfigured flexion axis: every reading rejected', () {
      final d = ThumbTraceV1Decoder();
      final r = d.decode(_line(seq: 1), t0);
      expect((r as BleDecodeRejected).reason,
          ThumbTraceV1Decoder.orientationMissingMessage);
      expect(kThumbFlexionGyroAxis, isNull,
          reason: 'production axis must stay unset until confirmed');
    });

    test('sensor faults and saturation are rejected', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      expect((d.decode(_line(seq: 1, t: 1000, flags: 0x3E), t0)
              as BleDecodeRejected).reason, contains('MPU6050'));
      expect((d.decode(_line(seq: 2, t: 1050, flags: 0x3D), t0)
              as BleDecodeRejected).reason, contains('IP flex'));
      expect((d.decode(_line(seq: 3, t: 1100, flags: 0x3B), t0)
              as BleDecodeRejected).reason, contains('MCP flex'));
      expect((d.decode(_line(seq: 4, t: 1150, flags: 0x37), t0)
              as BleDecodeRejected).reason, contains('FSR'));
      expect((d.decode(_line(seq: 5, t: 1200, flags: 0x7F), t0)
              as BleDecodeRejected).reason, contains('full scale'));
    });

    test('negative angles are rejected, not altered', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final r = d.decode(_line(seq: 1, ip: -25), t0);
      expect((r as BleDecodeRejected).reason, contains('Negative'));
    });

    test('malformed, corrupted and unsupported-version packets', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final good = _line(seq: 1);
      final corrupted = good.replaceFirst(',1000,', ',1001,');
      expect(d.decode(corrupted, t0), isA<BleDecodeRejected>());
      expect((d.decode(_withCrc('TT2,1,1000'), t0) as BleDecodeRejected).reason,
          contains('version 2'));
      expect(d.decode('', t0), isA<BleDecodeRejected>());
      expect(d.decode(good.substring(0, 40), t0), isA<BleDecodeRejected>());
      // Rejected packets do not disturb tracking: the good one still decodes.
      expect(d.decode(good, t0), isA<BleDecodedReading>());
    });

    test('duplicate and out-of-order packets are rejected', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      expect(d.decode(_line(seq: 10, t: 1000), t0), isA<BleDecodedReading>());
      expect((d.decode(_line(seq: 10, t: 1000), t0) as BleDecodeRejected).reason,
          contains('Duplicate'));
      expect(d.decode(_line(seq: 11, t: 1050), t0), isA<BleDecodedReading>());
      expect((d.decode(_line(seq: 9, t: 950), t0) as BleDecodeRejected).reason,
          contains('Out-of-order'));
      expect(d.decode(_line(seq: 12, t: 1100), t0), isA<BleDecodedReading>());
    });

    test('sequence gaps are counted and never filled in', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      d.decode(_line(seq: 1, t: 1000), t0);
      final r = d.decode(_line(seq: 4, t: 1150), t0) as BleDecodedReading;
      expect(r.lostBefore, 2);
    });

    test('sequence wraps from 65535 to 0 without a gap', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      d.decode(_line(seq: 65535, t: 1000), t0);
      final r = d.decode(_line(seq: 0, t: 1050), t0) as BleDecodedReading;
      expect(r.lostBefore, 0);
    });

    test('glove restart re-anchors and is reported', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      d.decode(_line(seq: 500, t: 600000), t0);
      final r = d.decode(_line(seq: 0, t: 2500), t0.add(const Duration(seconds: 3)))
          as BleDecodedReading;
      expect(r.notice, ThumbTraceV1Decoder.restartNotice);
      expect(r.lostBefore, 0);
      expect(r.reading.timestamp, t0.add(const Duration(seconds: 3)));
    });

    test('timestamp not advancing, or inconsistent sequence, is rejected', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      d.decode(_line(seq: 1, t: 1000), t0);
      expect((d.decode(_line(seq: 2, t: 1000), t0) as BleDecodeRejected).reason,
          contains('did not advance'));
      expect((d.decode(_line(seq: 40000, t: 2000), t0) as BleDecodeRejected).reason,
          contains('inconsistent'));
    });

    test('glove sample spacing is kept when notifications arrive in a burst', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final burst = t0.add(const Duration(milliseconds: 200));
      final a = d.decode(_line(seq: 1, t: 1000), t0) as BleDecodedReading;
      final b = d.decode(_line(seq: 2, t: 1050), burst) as BleDecodedReading;
      final c = d.decode(_line(seq: 3, t: 1100), burst) as BleDecodedReading;
      expect(b.reading.timestamp.difference(a.reading.timestamp),
          const Duration(milliseconds: 50));
      expect(c.reading.timestamp.difference(b.reading.timestamp),
          const Duration(milliseconds: 50));
    });

    test('clock drift beyond 1 s re-anchors to receive time', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      d.decode(_line(seq: 1, t: 1000), t0);
      final late = t0.add(const Duration(seconds: 5));
      final r = d.decode(_line(seq: 2, t: 1050), late) as BleDecodedReading;
      expect(r.reading.timestamp, late);
      expect(d.clockResyncCount, 1);
    });

    test('t_ms wrap-around is handled', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final a = d.decode(_line(seq: 1, t: 4294967290), t0) as BleDecodedReading;
      final b = d.decode(_line(seq: 2, t: 40), t0) as BleDecodedReading;
      expect(b.reading.timestamp.difference(a.reading.timestamp),
          const Duration(milliseconds: 46));
      expect(b.notice, isNull);
    });

    test('timestamps stay strictly increasing', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      final a = d.decode(_line(seq: 1, t: 5000), t0) as BleDecodedReading;
      // A restart anchored at an earlier receive time must not go backwards.
      final b = d.decode(_line(seq: 0, t: 10), t0.subtract(const Duration(seconds: 1)))
          as BleDecodedReading;
      expect(b.reading.timestamp.isAfter(a.reading.timestamp), isTrue);
    });

    test('reset restarts tracking without reporting a gap', () {
      final d = ThumbTraceV1Decoder(flexionAxis: _axis);
      d.decode(_line(seq: 1, t: 1000), t0);
      d.reset();
      final r = d.decode(_line(seq: 300, t: 16000), t0.add(const Duration(seconds: 15)))
          as BleDecodedReading;
      expect(r.lostBefore, 0);
      expect(r.notice, isNull);
    });
  });

  group('Data source with framing and the v1 decoder', () {
    late _FakeBle ble;
    late BleSensorDataSource source;
    late List<SensorReading> received;
    StreamSubscription<SensorReading>? sub;

    setUp(() {
      ble = _FakeBle();
      source = BleSensorDataSource(
        bleService: ble,
        decoder: ThumbTraceV1Decoder(flexionAxis: _axis),
        framer: BleLineFramer(),
        stallAfter: const Duration(milliseconds: 80),
      );
      received = [];
      sub = source.readings.listen(received.add);
    });

    tearDown(() async {
      unawaited(sub?.cancel());
      await source.stop();
      source.dispose();
      await ble.close();
    });

    test('fragmented notifications produce exactly one reading each', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await ble.sendFragmented('${_line(seq: 1, t: 1000)}\n', 20);
      await ble.sendFragmented('${_line(seq: 2, t: 1050)}\n', 20);
      expect(received, hasLength(2));
      expect(source.streamStatus, HardwareStreamStatus.streaming);
    });

    test('uncalibrated glove: nothing recorded, reason shown', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await ble.send('${_line(seq: 1, flags: 0x0F)}\n');
      expect(received, isEmpty);
      expect(source.streamStatus, HardwareStreamStatus.connected);
      expect(source.statusMessage, ThumbTraceV1Decoder.notCalibratedMessage);

      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(source.streamStatus, HardwareStreamStatus.stalled);
      expect(source.statusMessage, contains('not calibrated'));
    });

    test('gaps are counted and shown', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await ble.send('${_line(seq: 1, t: 1000)}\n${_line(seq: 5, t: 1200)}\n');
      expect(received, hasLength(2));
      expect(source.lostPacketCount, 3);
      expect(source.statusMessage, contains('3 glove packet(s) lost'));
    });

    test('packets skipped while paused are not counted as lost', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      await ble.send('${_line(seq: 1, t: 1000)}\n');
      await source.pause();
      await ble.send('${_line(seq: 2, t: 1050)}\n');
      await source.resume();
      await ble.send('${_line(seq: 40, t: 3000)}\n');
      expect(received, hasLength(2));
      expect(source.lostPacketCount, 0);
    });

    test('corrupted fragment splice is rejected by the CRC', () async {
      await ble.setState(BleConnectionState.connected);
      await source.start();
      final a = _line(seq: 1, t: 1000);
      final b = _line(seq: 2, t: 1050);
      // Lose the end of line a and the start of line b.
      await ble.send('${a.substring(0, 40)}${b.substring(40)}\n');
      expect(received, isEmpty);
      expect(source.rejectedCount, 1);
    });
  });

  group('Monitoring integration with the v1 decoder', () {
    late _FakeBle ble;
    late BleSensorDataSource glove;
    late DemoSensorService demo;
    late _Repo repo;
    late MonitoringController controller;

    void build({ThumbFlexionGyroAxis? axis = _axis}) {
      glove = BleSensorDataSource(
        bleService: ble,
        decoder: ThumbTraceV1Decoder(flexionAxis: axis),
        framer: BleLineFramer(),
        stallAfter: const Duration(seconds: 30),
      );
      controller = MonitoringController(demo, repository: repo, gloveSource: glove);
    }

    setUp(() {
      ble = _FakeBle();
      demo = DemoSensorService();
      repo = _Repo();
    });

    tearDown(() async {
      if (controller.isActive || controller.isPaused) await controller.stop();
      controller.dispose();
      glove.dispose();
      await demo.dispose();
      await ble.close();
    });

    test('decoded glove packets are saved with the session', () async {
      build();
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      await ble.sendFragmented(
        '${_line(seq: 1, t: 1000, ip: 200)}\n${_line(seq: 2, t: 1050, ip: 250)}\n',
        20,
      );
      await controller.stop();
      expect(repo.sessions, hasLength(1));
      expect(repo.readings.values.single.map((r) => r.ipAngle), [20.0, 25.0]);
    });

    test('uncalibrated glove produces no saved session', () async {
      build();
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      await ble.send('${_line(seq: 1, flags: 0x0F)}\n');
      await controller.stop();
      expect(repo.sessions, isEmpty);
    });

    test('production configuration (axis unset) records nothing', () async {
      build(axis: kThumbFlexionGyroAxis);
      controller.setHardwareMode(true);
      await ble.setState(BleConnectionState.connected);
      await controller.start();
      await ble.send('${_line(seq: 1)}\n');
      expect(glove.statusMessage, ThumbTraceV1Decoder.orientationMissingMessage);
      expect(glove.streamStatus, isNot(HardwareStreamStatus.streaming));
      await controller.stop();
      expect(repo.sessions, isEmpty);
      expect(controller.sourceError, contains('no session was saved'));
    });

    test('demo mode is unaffected by the hardware decoder', () async {
      build();
      await controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 350));
      await controller.stop();
      expect(controller.usesSimulatedData, isTrue);
      expect(repo.sessions, hasLength(1));
    });
  });
}

// ── Helpers ────────────────────────────────────────────────────────────────

String _withCrc(String body) =>
    '$body*${crc16CcittFalse(body.codeUnits).toRadixString(16).toUpperCase().padLeft(4, '0')}';

/// Builds a v1 line following the spec's presence rules for [flags].
String _line({
  required int seq,
  int t = 1000,
  int ipRaw = 2311,
  int mcpRaw = 1874,
  int fsrRaw = 512,
  int ip = 452,
  int mcp = 318,
  int force = 1250,
  List<int> accel = const [12, -985, 140],
  List<int> gyro = const [-153, 820, 41],
  int flags = 0x3F,
}) {
  bool b(int m) => flags & m != 0;
  String opt(Object v, bool present) => present ? '$v' : '';
  final fields = [
    'TT1',
    '$seq',
    '$t',
    opt(ipRaw, b(TtFlags.ipAdcOk)),
    opt(mcpRaw, b(TtFlags.mcpAdcOk)),
    opt(fsrRaw, b(TtFlags.fsrAdcOk)),
    opt(ip, b(TtFlags.flexCalibrated) && b(TtFlags.ipAdcOk)),
    opt(mcp, b(TtFlags.flexCalibrated) && b(TtFlags.mcpAdcOk)),
    opt(force, b(TtFlags.fsrCalibrated) && b(TtFlags.fsrAdcOk)),
    for (final v in accel) opt(v, b(TtFlags.imuOk)),
    for (final v in gyro) opt(v, b(TtFlags.imuOk)),
    flags.toRadixString(16).toUpperCase().padLeft(2, '0'),
  ];
  return _withCrc(fields.join(','));
}

class _FakeBle implements BleSensorService {
  BleConnectionState _state = BleConnectionState.disconnected;
  final _states = StreamController<BleConnectionState>.broadcast();
  final _data = StreamController<String>.broadcast();

  Future<void> setState(BleConnectionState s) async {
    _state = s;
    _states.add(s);
    await pumpEventQueue();
  }

  Future<void> send(String payload) async {
    _data.add(payload);
    await pumpEventQueue();
  }

  Future<void> sendFragmented(String text, int size) async {
    for (var i = 0; i < text.length; i += size) {
      _data.add(text.substring(i, math.min(i + size, text.length)));
    }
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
  Stream<String> get incomingData => _data.stream;
  @override
  Future<void> connect() => setState(BleConnectionState.connected);
  @override
  Future<void> disconnect() => setState(BleConnectionState.disconnected);
  @override
  Future<void> dispose() => close();
  @override
  bool get isSubscribed => _data.hasListener;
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
  }

  @override
  Future<List<MonitoringSession>> getSessions() async => List.of(sessions);
  @override
  Future<MonitoringSession?> getSessionById(String id) async => null;
  @override
  Future<void> deleteSession(String id) async {}
  @override
  Future<void> saveSensorReadings(String id, List<SensorReading> r) async {}
  @override
  Future<List<SensorReading>> getSensorReadings(String id) async =>
      readings[id] ?? const [];
}
