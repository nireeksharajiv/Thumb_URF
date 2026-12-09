/// Reassembles newline-framed glove packets from BLE notifications.
///
/// Implements section 8 of docs/ble_protocol/BLE_PROTOCOL_V1.md: one
/// notification may hold part of a line, a whole line or several lines.
/// Incomplete or oversized lines are discarded and reported, never repaired.
library;

/// One output of [BleLineFramer.add].
sealed class BleFrame {
  const BleFrame();
}

/// A complete line, without its terminating newline (or a trailing `\r`).
class BleFrameLine extends BleFrame {
  const BleFrameLine(this.line);
  final String line;
}

/// Input that was discarded. [reason] is shown to the user.
class BleFrameDiscarded extends BleFrame {
  const BleFrameDiscarded(this.reason);
  final String reason;
}

class BleLineFramer {
  BleLineFramer({
    this.maxLineBytes = 128,
    this.fragmentTimeout = const Duration(milliseconds: 250),
  });

  /// Maximum line length including the newline.
  final int maxLineBytes;

  /// A partial line older than this when the next fragment arrives is
  /// discarded.
  final Duration fragmentTimeout;

  final StringBuffer _buffer = StringBuffer();
  DateTime? _lastFragmentAt;
  bool _discardingToNewline = false;

  static const timeoutReason =
      'Incomplete glove packet discarded (the rest did not arrive in time).';
  static const overflowReason =
      'Oversized glove packet discarded (no line end within 128 bytes).';

  /// Whether a partial line is currently buffered.
  bool get hasPartialLine => _buffer.isNotEmpty;

  List<BleFrame> add(String chunk, DateTime receivedAt) {
    final out = <BleFrame>[];
    final last = _lastFragmentAt;
    if (_buffer.isNotEmpty &&
        last != null &&
        receivedAt.difference(last) > fragmentTimeout) {
      _buffer.clear();
      out.add(const BleFrameDiscarded(timeoutReason));
    }
    _lastFragmentAt = receivedAt;

    for (final unit in chunk.codeUnits) {
      if (unit == 0x0A) {
        if (_discardingToNewline) {
          _discardingToNewline = false;
        } else {
          var line = _buffer.toString();
          if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
          if (line.isNotEmpty) out.add(BleFrameLine(line));
        }
        _buffer.clear();
        continue;
      }
      if (_discardingToNewline) continue;
      _buffer.writeCharCode(unit);
      // + 1 for the newline still to come.
      if (_buffer.length + 1 > maxLineBytes) {
        _buffer.clear();
        _discardingToNewline = true;
        out.add(const BleFrameDiscarded(overflowReason));
      }
    }
    return out;
  }

  void reset() {
    _buffer.clear();
    _lastFragmentAt = null;
    _discardingToNewline = false;
  }
}
