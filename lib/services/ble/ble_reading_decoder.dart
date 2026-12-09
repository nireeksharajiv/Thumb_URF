import '../../core/models/sensor_reading.dart';

/// Result of decoding one BLE notification payload.
sealed class BleDecodeResult {
  const BleDecodeResult();
}

/// The payload contained one complete, valid reading.
class BleDecodedReading extends BleDecodeResult {
  const BleDecodedReading(this.reading, {this.lostBefore = 0, this.notice});
  final SensorReading reading;

  /// Packets the decoder detected as missing just before this one
  /// (sequence gap). They are reported, never filled in.
  final int lostBefore;

  /// Optional information for the user, e.g. that the glove restarted.
  final String? notice;
}

/// The payload was rejected. [reason] is shown to the user.
class BleDecodeRejected extends BleDecodeResult {
  const BleDecodeRejected(this.reason);
  final String reason;
}

/// Converts one glove notification payload into a [SensorReading].
///
/// Implementations must reject (never repair or default) payloads with
/// missing fields, malformed values, unexpected lengths or non-finite
/// numbers, so that no plausible-looking reading is ever fabricated.
///
/// [receivedAt] is the time the app received the notification. It should be
/// used as the reading timestamp only when the payload carries none.
abstract interface class BleReadingDecoder {
  BleDecodeResult decode(String payload, DateTime receivedAt);

  /// Forgets per-stream state (sequence and clock tracking). Called whenever
  /// monitoring starts or resumes.
  void reset();
}

/// The decoder used until the glove firmware's payload format is specified.
///
/// The repository defines the BLE transport (service/characteristic UUIDs,
/// UTF-8 text notifications) but not the content of a sensor payload: field
/// order, separators, units and timestamps are undocumented and no firmware
/// source is available. Rather than guess, every payload is rejected with an
/// explanation. Replace this with a decoder for the real format once known.
class UnconfiguredBleReadingDecoder implements BleReadingDecoder {
  const UnconfiguredBleReadingDecoder();

  static const message =
      'Glove data received, but this app version does not know the glove\'s '
      'sensor payload format, so no readings can be recorded.';

  @override
  BleDecodeResult decode(String payload, DateTime receivedAt) =>
      const BleDecodeRejected(message);

  @override
  void reset() {}
}

/// Builds a validated [SensorReading] from already-parsed field values.
///
/// Shared by concrete decoders. Any missing or non-finite value, or a value
/// that violates [SensorReading]'s constraints, yields [BleDecodeRejected].
BleDecodeResult buildValidatedReading({
  required DateTime timestamp,
  required double? ipAngle,
  required double? mcpAngle,
  required double? force,
  required double? angularVelocity,
  required double? motionMagnitude,
}) {
  final fields = {
    'IP angle': ipAngle,
    'MCP angle': mcpAngle,
    'force': force,
    'angular velocity': angularVelocity,
    'motion magnitude': motionMagnitude,
  };
  final missing = [
    for (final e in fields.entries)
      if (e.value == null) e.key,
  ];
  if (missing.isNotEmpty) {
    return BleDecodeRejected('Missing sensor value(s): ${missing.join(', ')}.');
  }
  final invalid = [
    for (final e in fields.entries)
      if (!e.value!.isFinite) e.key,
  ];
  if (invalid.isNotEmpty) {
    return BleDecodeRejected('Invalid sensor value(s): ${invalid.join(', ')}.');
  }
  try {
    return BleDecodedReading(
      SensorReading(
        timestamp: timestamp,
        ipAngle: ipAngle!,
        mcpAngle: mcpAngle!,
        force: force!,
        angularVelocity: angularVelocity!,
        motionMagnitude: motionMagnitude!,
      ),
    );
  } on ArgumentError catch (e) {
    return BleDecodeRejected('Out-of-range sensor value: ${e.name ?? ''} ${e.message}'.trim());
  }
}
