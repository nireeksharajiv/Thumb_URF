import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/models/sensor_reading.dart';
import '../../core/services/sensor_data_source.dart';
import 'ble_line_framer.dart';
import 'ble_reading_decoder.dart';
import 'ble_sensor_service.dart';

/// Hardware [SensorDataSource] fed by glove BLE notifications.
///
/// Sits between the transport ([BleSensorService]) and monitoring: it
/// decodes and validates payloads with a [BleReadingDecoder] and forwards
/// only valid readings. It never generates or repairs readings.
///
/// Lifecycle:
/// - [start] requires a connected glove and subscribes once to the
///   notification stream (repeated calls do not add subscriptions);
/// - [pause] stops forwarding without unsubscribing;
/// - [stop] cancels the subscription;
/// - a link drop while started sets [HardwareStreamStatus.connectionLost]
///   and adds a [HardwareConnectionLostException] to [readings].
class BleSensorDataSource extends ChangeNotifier
    implements HardwareSensorDataSource {
  BleSensorDataSource({
    required BleSensorService bleService,
    this.decoder = const UnconfiguredBleReadingDecoder(),
    this.framer,
    this.stallAfter = const Duration(seconds: 3),
    DateTime Function()? clock,
  })  : _ble = bleService,
        _clock = clock ?? DateTime.now {
    _status = _statusForLink(_ble.state);
    _linkSub = _ble.stateStream.listen(_onLinkState);
  }

  final BleSensorService _ble;
  /// Converts payloads to readings; see [UnconfiguredBleReadingDecoder].
  final BleReadingDecoder decoder;

  /// Reassembles newline-framed packets split across notifications. When
  /// null, each notification is decoded as one complete payload.
  final BleLineFramer? framer;
  final DateTime Function() _clock;

  /// How long without a valid reading before the stream counts as stalled.
  final Duration stallAfter;

  final StreamController<SensorReading> _readings =
      StreamController<SensorReading>.broadcast();
  StreamSubscription<BleConnectionState>? _linkSub;
  StreamSubscription<String>? _dataSub;
  Timer? _stallTimer;

  bool _active = false;
  bool _paused = false;
  bool _disposed = false;
  DateTime? _lastTimestamp;
  String? _lastPayload;

  late HardwareStreamStatus _status;
  String? _message;

  /// Valid readings forwarded since [start].
  int acceptedCount = 0;

  /// Payloads rejected since [start].
  int rejectedCount = 0;

  /// Packets the decoder reported missing (sequence gaps) since [start].
  int lostPacketCount = 0;

  String? _lastRejectReason;

  @override
  Stream<SensorReading> get readings => _readings.stream;

  @override
  HardwareStreamStatus get streamStatus => _status;

  @override
  String? get statusMessage => _message;

  /// Whether a notification subscription is currently held.
  bool get isSubscribed => _dataSub != null;

  bool get _linked => _ble.state == BleConnectionState.connected;

  static HardwareStreamStatus _statusForLink(BleConnectionState s) =>
      switch (s) {
        BleConnectionState.connected => HardwareStreamStatus.connected,
        BleConnectionState.scanning ||
        BleConnectionState.connecting =>
          HardwareStreamStatus.connecting,
        BleConnectionState.disconnecting ||
        BleConnectionState.disconnected =>
          HardwareStreamStatus.notConnected,
      };

  void _setStatus(HardwareStreamStatus status, {String? message, bool keepMessage = false}) {
    final newMessage = keepMessage ? _message : message;
    if (status == _status && newMessage == _message) return;
    _status = status;
    _message = newMessage;
    if (!_disposed) notifyListeners();
  }

  void _onLinkState(BleConnectionState state) {
    switch (state) {
      case BleConnectionState.disconnecting:
      case BleConnectionState.disconnected:
        _stallTimer?.cancel();
        if (_active && _status != HardwareStreamStatus.connectionLost) {
          _setStatus(
            HardwareStreamStatus.connectionLost,
            message: 'Connection to the glove was lost. Monitoring was paused; '
                'reconnect from the glove connection screen, then resume.',
          );
          if (!_readings.isClosed) {
            _readings.addError(const HardwareConnectionLostException());
          }
        } else if (!_active) {
          _setStatus(HardwareStreamStatus.notConnected);
        }
      case BleConnectionState.scanning:
      case BleConnectionState.connecting:
        // While a session waits for reconnection keep the loss visible.
        _setStatus(HardwareStreamStatus.connecting, keepMessage: _active);
      case BleConnectionState.connected:
        _setStatus(HardwareStreamStatus.connected, keepMessage: _active);
        if (_active && !_paused) _armStallTimer();
    }
  }

  @override
  Future<void> start() async {
    if (!_linked) throw const HardwareNotConnectedException();
    if (_active) return;
    _active = true;
    _paused = false;
    _lastTimestamp = null;
    _lastPayload = null;
    acceptedCount = 0;
    rejectedCount = 0;
    lostPacketCount = 0;
    _lastRejectReason = null;
    _resetDecoding();
    _subscribe();
    _setStatus(HardwareStreamStatus.connected);
    _armStallTimer();
  }

  @override
  Future<void> pause() async {
    _paused = true;
    _stallTimer?.cancel();
    if (_linked) _setStatus(HardwareStreamStatus.connected, keepMessage: true);
  }

  @override
  Future<void> resume() async {
    if (!_linked) throw const HardwareNotConnectedException();
    _paused = false;
    // Packets skipped while paused are not "lost": restart tracking.
    _resetDecoding();
    _subscribe();
    _setStatus(HardwareStreamStatus.connected);
    _armStallTimer();
  }

  @override
  Future<void> stop() async {
    _active = false;
    _paused = false;
    _stallTimer?.cancel();
    await _dataSub?.cancel();
    _dataSub = null;
    _setStatus(_statusForLink(_ble.state));
  }

  void _resetDecoding() {
    decoder.reset();
    framer?.reset();
  }

  void _subscribe() {
    _dataSub ??= _ble.incomingData.listen(_onPayload);
  }

  void _armStallTimer() {
    _stallTimer?.cancel();
    _stallTimer = Timer(stallAfter, () {
      if (_active && !_paused && _linked) {
        final reason = _lastRejectReason;
        _setStatus(
          HardwareStreamStatus.stalled,
          message: 'No valid glove readings received for '
              '${stallAfter.inSeconds} s.'
              '${reason == null ? '' : ' Last problem: $reason'}',
        );
      }
    });
  }

  void _onPayload(String payload) {
    if (!_active || _paused || _readings.isClosed) return;
    final f = framer;
    if (f == null) {
      _decodePayload(payload, _clock());
      return;
    }
    final now = _clock();
    for (final frame in f.add(payload, now)) {
      if (!_active || _paused) return;
      switch (frame) {
        case BleFrameDiscarded(:final reason):
          _reject(reason);
        case BleFrameLine(:final line):
          _decodePayload(line, now);
      }
    }
  }

  void _decodePayload(String payload, DateTime receivedAt) {
    final result = decoder.decode(payload, receivedAt);
    switch (result) {
      case BleDecodeRejected(:final reason):
        _reject(reason);
      case BleDecodedReading(:final reading, :final lostBefore, :final notice):
        final last = _lastTimestamp;
        if (last != null) {
          if (reading.timestamp.isBefore(last)) {
            _reject('Out-of-order glove reading ignored.');
            return;
          }
          if (reading.timestamp == last && payload == _lastPayload) {
            _reject('Repeated glove notification ignored.');
            return;
          }
        }
        _lastTimestamp = reading.timestamp;
        _lastPayload = payload;
        acceptedCount++;
        lostPacketCount += lostBefore;
        _lastRejectReason = null;
        _setStatus(
          HardwareStreamStatus.streaming,
          message: notice ??
              (lostPacketCount > 0
                  ? '$lostPacketCount glove packet(s) lost since monitoring '
                      'started (not filled in).'
                  : null),
        );
        _armStallTimer();
        _readings.add(reading);
    }
  }

  void _reject(String reason) {
    rejectedCount++;
    _lastRejectReason = reason;
    // Keep the current status (e.g. still streaming) but surface the reason.
    if (_message != reason) {
      _message = reason;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stallTimer?.cancel();
    _dataSub?.cancel();
    _linkSub?.cancel();
    _readings.close();
    super.dispose();
  }
}
