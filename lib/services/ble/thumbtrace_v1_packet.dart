/// Stateless parser for one ThumbTrace protocol v1 (`TT1`) line.
///
/// Implements sections 2-4 of docs/ble_protocol/BLE_PROTOCOL_V1.md and is
/// tested against docs/ble_protocol/tt1_test_vectors.txt, the same vectors
/// the firmware's packet builder is checked against.
library;

/// Why a line was rejected. Names match the test-vector reason keys.
enum TtRejectCode {
  length,
  header,
  version,
  crc,
  fieldCount,
  grammar,
  range,
  flagsReserved,
  presence,
}

/// Validity flag bits (spec section 4).
abstract final class TtFlags {
  static const imuOk = 0x01;
  static const ipAdcOk = 0x02;
  static const mcpAdcOk = 0x04;
  static const fsrAdcOk = 0x08;
  static const flexCalibrated = 0x10;
  static const fsrCalibrated = 0x20;
  static const imuSaturated = 0x40;
  static const reserved = 0x80;
}

/// A structurally valid v1 packet. Optional fields are null when empty.
class TtPacket {
  const TtPacket({
    required this.seq,
    required this.tMs,
    required this.ipRaw,
    required this.mcpRaw,
    required this.fsrRaw,
    required this.ipDdeg,
    required this.mcpDdeg,
    required this.forceMn,
    required this.accelMg,
    required this.gyroDdps,
    required this.flags,
  });

  final int seq;
  final int tMs;
  final int? ipRaw;
  final int? mcpRaw;
  final int? fsrRaw;
  final int? ipDdeg;
  final int? mcpDdeg;
  final int? forceMn;

  /// x, y, z in milli-g; null when the IMU read failed.
  final List<int>? accelMg;

  /// x, y, z in 0.1 deg/s; null when the IMU read failed.
  final List<int>? gyroDdps;
  final int flags;

  bool has(int flag) => flags & flag != 0;
}

sealed class TtParseResult {
  const TtParseResult();
}

class TtParsed extends TtParseResult {
  const TtParsed(this.packet);
  final TtPacket packet;
}

class TtParseRejected extends TtParseResult {
  const TtParseRejected(this.code, this.reason);
  final TtRejectCode code;
  final String reason;
}

const int kTtMaxLineBytes = 128;
const int _fieldCount = 16;

/// CRC-16/CCITT-FALSE over [bytes].
int crc16CcittFalse(Iterable<int> bytes) {
  var crc = 0xFFFF;
  for (final b in bytes) {
    crc ^= (b & 0xFF) << 8;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) & 0xFFFF : (crc << 1) & 0xFFFF;
    }
  }
  return crc;
}

final _uintPattern = RegExp(r'^(0|[1-9][0-9]*)$');
final _intPattern = RegExp(r'^(0|-?[1-9][0-9]*)$');
final _hex2Pattern = RegExp(r'^[0-9A-F]{2}$');
final _hex4Pattern = RegExp(r'^[0-9A-F]{4}$');
final _versionHeader = RegExp(r'^TT[0-9]+$');

TtParseRejected _reject(TtRejectCode code, String reason) =>
    TtParseRejected(code, reason);

/// Parses one line (without its newline).
TtParseResult parseTt1Line(String line) {
  if (line.length + 1 > kTtMaxLineBytes) {
    return _reject(TtRejectCode.length, 'Glove packet too long.');
  }
  for (final unit in line.codeUnits) {
    if (unit < 0x20 || unit > 0x7E) {
      return _reject(TtRejectCode.grammar, 'Glove packet contains invalid characters.');
    }
  }

  // Header and version first: a future version may change everything after it.
  final comma = line.indexOf(',');
  final header = comma < 0 ? line.split('*').first : line.substring(0, comma);
  if (header != 'TT1') {
    if (_versionHeader.hasMatch(header)) {
      return _reject(
        TtRejectCode.version,
        'Unsupported glove protocol version ${header.substring(2)} '
        '(this app supports version 1). Update the app or the glove firmware.',
      );
    }
    return _reject(TtRejectCode.header, 'Unrecognised glove packet.');
  }

  // CRC.
  final star = line.indexOf('*');
  if (star < 0 || star != line.lastIndexOf('*') || line.length - star - 1 != 4) {
    return _reject(TtRejectCode.crc, 'Glove packet has no valid checksum.');
  }
  final crcText = line.substring(star + 1);
  final body = line.substring(0, star);
  if (!_hex4Pattern.hasMatch(crcText) ||
      int.parse(crcText, radix: 16) != crc16CcittFalse(body.codeUnits)) {
    return _reject(TtRejectCode.crc, 'Glove packet failed its checksum (corrupted).');
  }

  final f = body.split(',');
  if (f.length != _fieldCount) {
    return _reject(
      TtRejectCode.fieldCount,
      'Glove packet has ${f.length} fields; version 1 requires $_fieldCount.',
    );
  }

  // Grammar of every non-empty field.
  bool okUint(String s) => s.isEmpty || _uintPattern.hasMatch(s);
  bool okInt(String s) => s.isEmpty || _intPattern.hasMatch(s);
  final grammarOk = okUint(f[1]) &&
      okUint(f[2]) &&
      okUint(f[3]) &&
      okUint(f[4]) &&
      okUint(f[5]) &&
      okInt(f[6]) &&
      okInt(f[7]) &&
      okUint(f[8]) &&
      [for (var i = 9; i <= 14; i++) f[i]].every(okInt) &&
      _hex2Pattern.hasMatch(f[15]);
  if (!grammarOk) {
    return _reject(TtRejectCode.grammar, 'Glove packet contains a malformed value.');
  }

  // Ranges (format bounds, not sensor ranges). Values are at most 11 digits,
  // so int.parse is exact.
  int? val(String s) => s.isEmpty ? null : int.parse(s);
  bool inRange(int? v, int min, int max) => v == null || (v >= min && v <= max);
  final seq = val(f[1]);
  final tMs = val(f[2]);
  final ipRaw = val(f[3]);
  final mcpRaw = val(f[4]);
  final fsrRaw = val(f[5]);
  final ipDdeg = val(f[6]);
  final mcpDdeg = val(f[7]);
  final forceMn = val(f[8]);
  final imu = [for (var i = 9; i <= 14; i++) val(f[i])];
  final rangeOk = inRange(seq, 0, 65535) &&
      inRange(tMs, 0, 0xFFFFFFFF) &&
      inRange(ipRaw, 0, 4095) &&
      inRange(mcpRaw, 0, 4095) &&
      inRange(fsrRaw, 0, 4095) &&
      inRange(ipDdeg, -9999, 9999) &&
      inRange(mcpDdeg, -9999, 9999) &&
      inRange(forceMn, 0, 999999) &&
      imu.every((v) => inRange(v, -32768, 32767));
  if (!rangeOk) {
    return _reject(TtRejectCode.range, 'Glove packet contains an out-of-range value.');
  }

  final flags = int.parse(f[15], radix: 16);
  if (flags & TtFlags.reserved != 0) {
    return _reject(TtRejectCode.flagsReserved, 'Glove packet sets reserved flags.');
  }

  // Presence rules (spec section 4).
  bool bit(int m) => flags & m != 0;
  bool presentIff(Object? value, bool required) => (value != null) == required;
  final imuOk = bit(TtFlags.imuOk);
  final presenceOk = seq != null &&
      tMs != null &&
      presentIff(ipRaw, bit(TtFlags.ipAdcOk)) &&
      presentIff(mcpRaw, bit(TtFlags.mcpAdcOk)) &&
      presentIff(fsrRaw, bit(TtFlags.fsrAdcOk)) &&
      presentIff(ipDdeg, bit(TtFlags.flexCalibrated) && bit(TtFlags.ipAdcOk)) &&
      presentIff(mcpDdeg, bit(TtFlags.flexCalibrated) && bit(TtFlags.mcpAdcOk)) &&
      presentIff(forceMn, bit(TtFlags.fsrCalibrated) && bit(TtFlags.fsrAdcOk)) &&
      imu.every((v) => presentIff(v, imuOk));
  if (!presenceOk) {
    return _reject(
      TtRejectCode.presence,
      'Glove packet fields do not match its validity flags.',
    );
  }

  return TtParsed(
    TtPacket(
      seq: seq,
      tMs: tMs,
      ipRaw: ipRaw,
      mcpRaw: mcpRaw,
      fsrRaw: fsrRaw,
      ipDdeg: ipDdeg,
      mcpDdeg: mcpDdeg,
      forceMn: forceMn,
      accelMg: imuOk ? [imu[0]!, imu[1]!, imu[2]!] : null,
      gyroDdps: imuOk ? [imu[3]!, imu[4]!, imu[5]!] : null,
      flags: flags,
    ),
  );
}
