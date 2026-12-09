import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

enum BleConnectionState {
  disconnected,
  scanning,
  connecting,
  connected,
  disconnecting,
}

/// Thrown when scanning is requested while the Bluetooth adapter is off.
class BleBluetoothOffException implements Exception {
  const BleBluetoothOffException();

  @override
  String toString() => 'Bluetooth is turned off.';
}

/// Thrown when no matching glove is found before the scan times out.
class BleScanTimeoutException implements Exception {
  const BleScanTimeoutException(this.deviceName, this.timeout);

  final String deviceName;
  final Duration timeout;

  @override
  String toString() =>
      'No "$deviceName" device found within ${timeout.inSeconds} seconds.';
}

/// Manages the low-level BLE scanning and connection lifecycle.
class BleDeviceManager {
  BleConnectionState _state = BleConnectionState.disconnected;
  BleConnectionState get state => _state;

  BluetoothDevice? _connectedDevice;
  BluetoothDevice? get connectedDevice => _connectedDevice;

  StreamSubscription<List<ScanResult>>? _scanSubscription;
  StreamSubscription<BluetoothConnectionState>? _connectionSubscription;

  final StreamController<BleConnectionState> _stateController = StreamController<BleConnectionState>.broadcast();
  Stream<BleConnectionState> get stateStream => _stateController.stream;

  void _updateState(BleConnectionState newState) {
    _state = newState;
    _stateController.add(_state);
  }

  Completer<void>? _scanCompleter;
  Timer? _scanTimer;

  /// Scans for devices matching [targetDeviceName] and auto-connects to the
  /// first one found.
  ///
  /// The returned future completes when the device is connected, or when the
  /// attempt is cancelled with [disconnect]. It fails with:
  /// - [BleBluetoothOffException] if the Bluetooth adapter is off;
  /// - [BleScanTimeoutException] if no matching device is found in [timeout];
  /// - the underlying error if connecting to a found device fails.
  Future<void> startScanAndConnect(String targetDeviceName, {Duration timeout = const Duration(seconds: 10)}) async {
    if (_state != BleConnectionState.disconnected) {
      await disconnect();
    }

    _updateState(BleConnectionState.scanning);
    final completer = Completer<void>();
    _scanCompleter = completer;

    try {
      // Ensure Bluetooth is on
      if (await FlutterBluePlus.adapterState.first == BluetoothAdapterState.off) {
        throw const BleBluetoothOffException();
      }

      await FlutterBluePlus.startScan(timeout: timeout);

      _scanSubscription = FlutterBluePlus.scanResults.listen(
        (results) {
          for (final r in results) {
            if (r.device.platformName == targetDeviceName || r.device.advName == targetDeviceName) {
              // Stop listening first so repeated scan batches cannot start
              // a second connection attempt.
              _scanSubscription?.cancel();
              _scanSubscription = null;
              _stopScanAndConnect(r.device);
              return;
            }
          }
        },
        onError: (Object e) {
          _updateState(BleConnectionState.disconnected);
          _finishScan(error: e);
        },
      );

      // Report a timeout if no device is found.
      _scanTimer = Timer(timeout, () {
        if (_state == BleConnectionState.scanning) {
          _scanSubscription?.cancel();
          _scanSubscription = null;
          _updateState(BleConnectionState.disconnected);
          _finishScan(
            error: BleScanTimeoutException(targetDeviceName, timeout),
          );
        }
      });
    } catch (e) {
      _updateState(BleConnectionState.disconnected);
      _finishScan(error: e);
    }
    return completer.future;
  }

  /// Completes the pending scan future, if any, exactly once.
  void _finishScan({Object? error}) {
    _scanTimer?.cancel();
    _scanTimer = null;
    final completer = _scanCompleter;
    _scanCompleter = null;
    if (completer == null || completer.isCompleted) return;
    if (error == null) {
      completer.complete();
    } else {
      completer.completeError(error);
    }
  }

  Future<void> _stopScanAndConnect(BluetoothDevice device) async {
    _scanTimer?.cancel();
    _scanTimer = null;
    try {
      await FlutterBluePlus.stopScan();
      await _scanSubscription?.cancel();
      _scanSubscription = null;

      // Cancelled midway: disconnect() has already completed the scan future.
      if (_state != BleConnectionState.scanning) return;

      _updateState(BleConnectionState.connecting);

      await device.connect(license: License.nonprofit, timeout: const Duration(seconds: 15));
      _connectedDevice = device;
      _updateState(BleConnectionState.connected);

      // Listen for unexpected disconnections
      _connectionSubscription = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _handleUnexpectedDisconnect();
        }
      });
      _finishScan();
    } catch (e) {
      // Reported through the startScanAndConnect future rather than thrown
      // inside the scan listener, where it would go unhandled.
      _updateState(BleConnectionState.disconnected);
      _finishScan(error: e);
    }
  }

  void _handleUnexpectedDisconnect() {
    _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _connectedDevice = null;
    _updateState(BleConnectionState.disconnected);
  }

  /// Disconnects gracefully from the current device.
  Future<void> disconnect() async {
    _finishScan(); // A pending scan was cancelled by the user.
    _updateState(BleConnectionState.disconnecting);
    await FlutterBluePlus.stopScan();
    await _scanSubscription?.cancel();
    _scanSubscription = null;

    if (_connectedDevice != null) {
      await _connectionSubscription?.cancel();
      _connectionSubscription = null;
      await _connectedDevice!.disconnect();
      _connectedDevice = null;
    }

    _updateState(BleConnectionState.disconnected);
  }

  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
  }
}
