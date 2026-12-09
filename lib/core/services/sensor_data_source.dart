import 'package:flutter/foundation.dart';

import '../models/sensor_reading.dart';

/// Common lifecycle and reading contract for Demo and hardware sources.
///
/// Implementations own their transport or simulation details; consumers only
/// observe [readings] and control this lifecycle.
///
/// Errors added to [readings] mean the source can no longer deliver data
/// (for example a lost hardware connection). Consumers must not treat them as
/// readings.
abstract interface class SensorDataSource {
  Stream<SensorReading> get readings;

  Future<void> start();
  Future<void> stop();
  Future<void> pause();
  Future<void> resume();
}

/// Where a hardware source is in delivering data.
enum HardwareStreamStatus {
  /// No glove link.
  notConnected,

  /// Scanning for or connecting to the glove.
  connecting,

  /// Glove linked, but no valid sensor reading has arrived since monitoring
  /// started (or monitoring has not started).
  connected,

  /// Valid sensor readings are arriving.
  streaming,

  /// Linked, but valid readings stopped arriving for longer than expected.
  stalled,

  /// The glove disconnected while data was expected.
  connectionLost,
}

/// Marker for sources whose readings originate from physical glove hardware.
///
/// Any [SensorDataSource] that does not implement this interface is treated as
/// simulated, so the UI never presents generated readings as hardware data.
/// Hardware sources also report [streamStatus], so a link alone is never
/// presented as active data.
abstract interface class HardwareSensorDataSource
    implements SensorDataSource, Listenable {
  HardwareStreamStatus get streamStatus;

  /// The most recent problem worth showing the user (rejected payloads, a
  /// stall or a lost connection), or null.
  String? get statusMessage;
}

/// Thrown by a hardware source asked to start or resume without a link.
class HardwareNotConnectedException implements Exception {
  const HardwareNotConnectedException();

  @override
  String toString() =>
      'The glove is not connected. Connect it from the glove connection screen (Home or Monitor) first.';
}

/// Added to a hardware source's reading stream when its link drops.
class HardwareConnectionLostException implements Exception {
  const HardwareConnectionLostException();

  @override
  String toString() => 'Connection to the glove was lost.';
}
