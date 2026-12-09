import 'package:permission_handler/permission_handler.dart';

/// Outcome of asking for the permissions needed to scan for the glove.
enum BluetoothPermissionResult {
  granted,
  denied,

  /// The user chose "don't ask again" (or the OS blocks the prompt); the
  /// permission can only be granted from the system settings.
  permanentlyDenied,
}

/// Abstraction over platform permission prompts so the Device page can be
/// tested without a device.
abstract interface class BluetoothPermissionGateway {
  Future<BluetoothPermissionResult> request();

  /// Opens this app's page in the system settings. Returns false if it could
  /// not be opened.
  Future<bool> openSettings();
}

/// Default implementation backed by `permission_handler`.
class PermissionHandlerBluetoothGateway implements BluetoothPermissionGateway {
  const PermissionHandlerBluetoothGateway();

  @override
  Future<BluetoothPermissionResult> request() async {
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();

    final required = [
      statuses[Permission.bluetoothScan],
      statuses[Permission.bluetoothConnect],
    ];
    if (required.any((s) => s?.isPermanentlyDenied ?? false)) {
      return BluetoothPermissionResult.permanentlyDenied;
    }
    if (required.any((s) => (s?.isDenied ?? false) || (s?.isRestricted ?? false))) {
      return BluetoothPermissionResult.denied;
    }
    return BluetoothPermissionResult.granted;
  }

  @override
  Future<bool> openSettings() => openAppSettings();
}
