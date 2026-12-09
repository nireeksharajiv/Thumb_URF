import 'package:flutter/material.dart';

import '../../services/ble/ble_device_manager.dart';
import '../theme/app_theme.dart';

/// Single source of truth for how a glove connection state is presented.
///
/// Used by Home, Device and Monitor so the same state always shows the same
/// wording and colour.
extension BleStatusPresentation on BleConnectionState {
  String get label => switch (this) {
        BleConnectionState.connected => 'Connected',
        BleConnectionState.scanning => 'Scanning...',
        BleConnectionState.connecting => 'Connecting...',
        BleConnectionState.disconnecting => 'Disconnecting...',
        BleConnectionState.disconnected => 'Not connected',
      };

  bool get isConnected => this == BleConnectionState.connected;

  /// Scanning, connecting or disconnecting.
  bool get isTransitioning =>
      this == BleConnectionState.scanning ||
      this == BleConnectionState.connecting ||
      this == BleConnectionState.disconnecting;

  Color statusColor(ColorScheme cs) => switch (this) {
        BleConnectionState.connected => AppColors.success,
        BleConnectionState.scanning ||
        BleConnectionState.connecting =>
          AppColors.warning,
        BleConnectionState.disconnected ||
        BleConnectionState.disconnecting =>
          cs.onSurface.withAlpha(100),
      };

  /// Tone used for pills and banners describing this state.
  AppTone get tone => switch (this) {
        BleConnectionState.connected => AppTone.success,
        BleConnectionState.scanning ||
        BleConnectionState.connecting =>
          AppTone.warning,
        BleConnectionState.disconnected ||
        BleConnectionState.disconnecting =>
          AppTone.neutral,
      };
}
