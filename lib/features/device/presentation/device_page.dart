import 'dart:async';
import 'package:flutter/material.dart';

import '../../../core/presentation/ble_status_presentation.dart';
import '../../../core/services/sensor_data_source.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../services/ble/ble_sensor_service.dart';
import '../application/bluetooth_permission_gateway.dart';

/// Connect page — the primary destination for wearable device pairing.
///
/// Shows current connection state and a Scan CTA.
/// Implements real BLE scanning to discover and connect to the ESP32.
class DevicePage extends StatefulWidget {
  const DevicePage({
    required this.bleService,
    this.permissionGateway = const PermissionHandlerBluetoothGateway(),
    this.hardwareSource,
    super.key,
  });

  final BleSensorService bleService;
  final BluetoothPermissionGateway permissionGateway;

  /// Hardware Mode source, used to report whether sensor data is arriving.
  final HardwareSensorDataSource? hardwareSource;

  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> {
  StreamSubscription<BleConnectionState>? _stateSub;

  BleConnectionState _connectionState = BleConnectionState.disconnected;

  /// Inline feedback about the last scan / permission attempt.
  String? _message;
  bool _messageIsError = false;
  bool _showOpenSettings = false;
  bool _requestingPermission = false;

  @override
  void initState() {
    super.initState();
    _connectionState = widget.bleService.state;

    _stateSub = widget.bleService.stateStream.listen((state) {
      if (!mounted) return;
      final wasConnected = _connectionState == BleConnectionState.connected;
      setState(() {
        _connectionState = state;
        if (state == BleConnectionState.connected) {
          _clearMessage();
          _userDisconnecting = false;
        } else if (state == BleConnectionState.disconnected) {
          if (wasConnected && !_userDisconnecting) {
            _message = 'Connection lost: the glove disconnected unexpectedly. '
                'Check it is switched on and nearby, then scan again.';
            _messageIsError = true;
            _showOpenSettings = false;
          }
          _userDisconnecting = false;
        }
      });
    });
    widget.hardwareSource?.addListener(_onHardwareChanged);
  }

  @override
  void didUpdateWidget(DevicePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hardwareSource != widget.hardwareSource) {
      oldWidget.hardwareSource?.removeListener(_onHardwareChanged);
      widget.hardwareSource?.addListener(_onHardwareChanged);
    }
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    widget.hardwareSource?.removeListener(_onHardwareChanged);
    super.dispose();
  }

  void _onHardwareChanged() {
    if (mounted) setState(() {});
  }

  /// True while the user asked to disconnect, so the resulting disconnect is
  /// not reported as a lost connection.
  bool _userDisconnecting = false;

  /// Sensor-data line for the status card, or null when not applicable.
  String? get _sensorDataLabel {
    final source = widget.hardwareSource;
    if (source == null || !_connectionState.isConnected) return null;
    return switch (source.streamStatus) {
      HardwareStreamStatus.streaming => 'Receiving sensor data',
      HardwareStreamStatus.stalled => 'No recent sensor data',
      HardwareStreamStatus.connectionLost => 'Connection lost',
      _ => 'Not recording sensor data (start Hardware Mode monitoring)',
    };
  }

  void _clearMessage() {
    _message = null;
    _messageIsError = false;
    _showOpenSettings = false;
  }

  void _setMessage(String message, {bool openSettings = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _messageIsError = true;
      _showOpenSettings = openSettings;
    });
  }

  Future<void> _requestPermissionsAndScan() async {
    setState(() {
      _clearMessage();
      _requestingPermission = true;
    });
    BluetoothPermissionResult result;
    try {
      result = await widget.permissionGateway.request();
    } catch (e) {
      result = BluetoothPermissionResult.denied;
      debugPrint('DevicePage: permission request failed: $e');
    }
    if (!mounted) return;
    setState(() => _requestingPermission = false);

    switch (result) {
      case BluetoothPermissionResult.permanentlyDenied:
        _setMessage(
          'Bluetooth permission is turned off for ThumbTrace. '
          'Enable "Nearby devices" (and Location if requested) in system settings to find the glove.',
          openSettings: true,
        );
        return;
      case BluetoothPermissionResult.denied:
        _setMessage(
          'Bluetooth scan permission is required to find the glove. '
          'Tap "Scan for devices" to be asked again.',
        );
        return;
      case BluetoothPermissionResult.granted:
        break;
    }

    try {
      await widget.bleService.connect();
    } on BleScanTimeoutException catch (e) {
      _setMessage(
        'No ThumbTrace glove found within ${e.timeout.inSeconds} seconds. '
        'Make sure the glove is switched on, charged and nearby, then scan again.',
      );
    } on BleBluetoothOffException {
      _setMessage('Bluetooth is turned off. Turn it on and scan again.');
    } catch (e) {
      _setMessage('Could not connect to the glove: $e');
    }
  }

  Future<void> _openSettings() async {
    final opened = await widget.permissionGateway.openSettings();
    if (!opened) {
      _setMessage(
        'System settings could not be opened. Open them manually and allow Bluetooth for ThumbTrace.',
        openSettings: true,
      );
    }
  }

  Future<void> _disconnect() async {
    _userDisconnecting = true;
    await widget.bleService.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final bool isConnected = _connectionState.isConnected;
    final bool isBusy =
        _connectionState.isTransitioning || _requestingPermission;

    return AppPageScroll(
      storageKey: 'device_scroll',
      children: [
        const PageHeader(
          title: 'Glove connection',
          subtitle: 'Pair the ThumbTrace glove over Bluetooth Low Energy',
        ),

        // ── Connection status card ────────────────────────────────────────
        AppCard(
          key: const Key('device_connection_card'),
          elevated: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconBadge(
                    icon: isConnected
                        ? Icons.bluetooth_connected
                        : Icons.bluetooth,
                    tone: isConnected ? AppTone.success : AppTone.primary,
                    size: 52,
                  ),
                  AppSpacing.gapMd,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ThumbTrace Glove', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 6),
                        StatusPill(
                          label: _connectionState.label,
                          tone: _connectionState.tone,
                          showDot: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_sensorDataLabel != null) ...[
                AppSpacing.gapSm,
                Row(
                  children: [
                    Icon(Icons.sensors, size: 16,
                        color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _sensorDataLabel!,
                        key: const Key('device_sensor_data_status'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                if (widget.hardwareSource?.statusMessage != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.hardwareSource!.statusMessage!,
                    key: const Key('device_sensor_data_detail'),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
              const Divider(height: 32),
              Text(
                'Turn on your ThumbTrace glove and make sure Bluetooth is enabled.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (_message != null) ...[
                AppSpacing.gapMd,
                _DeviceMessage(
                  message: _message!,
                  isError: _messageIsError,
                  onOpenSettings: _showOpenSettings ? _openSettings : null,
                ),
              ],
              AppSpacing.gapLg,
              FilledButton.icon(
                key: const Key('connect_scan_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: isBusy
                    ? null
                    : (isConnected ? _disconnect : _requestPermissionsAndScan),
                icon: Icon(isConnected
                    ? Icons.bluetooth_disabled
                    : Icons.bluetooth_searching_outlined),
                label: Text(
                  isConnected
                      ? 'Disconnect'
                      : _connectionState == BleConnectionState.scanning
                          ? 'Scanning for glove...'
                          : 'Scan for devices',
                ),
              ),
            ],
          ),
        ),

        AppSpacing.gapXl,

        // ── Sensor suite ──────────────────────────────────────────────────
        const SectionHeader(
          title: 'ThumbTrace Sensor Suite',
          subtitle: 'Sensors on the glove prototype',
        ),
        const AppCard(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
          child: Column(
            children: [
              _SensorRow(
                icon: Icons.rotate_90_degrees_cw_outlined,
                name: 'MPU-6050 IMU',
                description: 'Angular velocity & motion magnitude',
                tone: AppTone.success,
              ),
              _SensorRow(
                icon: Icons.straighten_outlined,
                name: 'IP Flex Sensor',
                description: 'Interphalangeal joint angle',
              ),
              _SensorRow(
                icon: Icons.architecture_outlined,
                name: 'MCP Flex Sensor',
                description: 'Metacarpophalangeal joint angle',
                tone: AppTone.accent,
              ),
              _SensorRow(
                icon: Icons.touch_app_outlined,
                name: 'Thumb-tip FSR',
                description: 'Distal phalanx contact force',
                tone: AppTone.warning,
              ),
            ],
          ),
        ),

        AppSpacing.gapMd,

        // ── Connection technology notice ──────────────────────────────────
        const ToneBanner(
          message:
              'Connects via Bluetooth Low Energy (BLE) through the ESP32 microcontroller.',
          tone: AppTone.neutral,
          icon: Icons.bluetooth_outlined,
        ),
      ],
    );
  }
}

/// Inline scan / permission feedback with an optional Open Settings action.
class _DeviceMessage extends StatelessWidget {
  const _DeviceMessage({
    required this.message,
    required this.isError,
    this.onOpenSettings,
  });

  final String message;
  final bool isError;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final tone = isError ? AppTone.error : AppTone.primary;
    final fg = context.tone(tone).foreground;
    return ToneBanner(
      key: const Key('device_status_message'),
      message: message,
      tone: tone,
      icon: isError ? Icons.error_outline : Icons.info_outline,
      children: [
        if (onOpenSettings != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('device_open_settings_button'),
              onPressed: onOpenSettings,
              icon: Icon(Icons.settings_outlined, size: 18, color: fg),
              label: Text('Open Settings', style: TextStyle(color: fg)),
            ),
          ),
      ],
    );
  }
}

class _SensorRow extends StatelessWidget {
  const _SensorRow({
    required this.icon,
    required this.name,
    required this.description,
    this.tone = AppTone.primary,
  });
  final IconData icon;
  final String name;
  final String description;
  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          IconBadge(icon: icon, tone: tone, size: 36),
          AppSpacing.gapSm,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.titleSmall),
                Text(description, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
