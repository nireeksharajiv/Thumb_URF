import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/models/sensor_reading.dart';
import '../../../core/services/demo_sensor_service.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/services/sensor_data_source.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../core/widgets/research_notice.dart';
import '../../monitoring/application/monitoring_controller.dart';
import '../../../services/ble/ble_sensor_service.dart';
import '../../../services/ble/thumbtrace_v1_decoder.dart';
import 'widgets/sensor_metric_card.dart';

class LiveMonitoringPage extends StatefulWidget {
  const LiveMonitoringPage({
    this.controller,
    this.repository,
    this.bleService,
    this.onViewSession,
    this.onOpenDevice,
    super.key,
  });

  final MonitoringController? controller;
  final MonitoringSessionRepository? repository;
  final BleSensorService? bleService;

  /// Opens the details of a completed session (by id) in Sessions.
  final ValueChanged<String>? onViewSession;

  /// Opens the glove connection page.
  final VoidCallback? onOpenDevice;

  @override
  State<LiveMonitoringPage> createState() => _LiveMonitoringPageState();
}

class _LiveMonitoringPageState extends State<LiveMonitoringPage> {
  late final MonitoringController _controller;
  DemoSensorService? _ownedService;
  BleConnectionState _connectionState = BleConnectionState.disconnected;
  StreamSubscription<BleConnectionState>? _bleSub;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
    } else {
      // Stand-alone mode (e.g. widget tests without a shell).
      _ownedService = DemoSensorService();
      _controller = MonitoringController(
        _ownedService!,
        repository: widget.repository,
      );
    }
    
    _connectionState = widget.bleService?.state ?? BleConnectionState.disconnected;
    _bleSub = widget.bleService?.stateStream.listen((state) {
      if (mounted) setState(() => _connectionState = state);
    });
  }

  @override
  void dispose() {
    _bleSub?.cancel();
    if (_ownedService != null) {
      unawaited(_ownedService!.dispose());
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) {
      final reading = _controller.currentReading;
      return AppPageScroll(
        storageKey: 'monitor_scroll',
        children: [
          const PageHeader(
            title: 'Live Monitoring',
            subtitle: 'Joint angles, thumb-tip force and motion in real time',
          ),
          _ConnectionStatusBanner(
            connectionState: _connectionState,
            usesSimulatedData: _controller.usesSimulatedData,
            onOpenDevice: widget.onOpenDevice,
          ),
          if (_controller.hasHardwareSource) ...[
            AppSpacing.gapSm,
            _ModeSelector(controller: _controller),
          ],
          AppSpacing.gapSm,
          _DataSourceBanner(controller: _controller),
          AppSpacing.gapMd,
          _SessionInformation(controller: _controller),
          // Post-stop completed-session notice (shown only after a session
          // has been finalised).
          if (_controller.status == MonitoringStatus.stopped &&
              _controller.lastCompletedSession != null) ...[
            AppSpacing.gapSm,
            _CompletedSessionBanner(
              activeDuration: _controller.lastCompletedDuration,
              movementCount: _controller.lastCompletedSession!.movementCount,
              // Only offer the link when the session was saved where
              // the Sessions page reads from.
              onViewSession: widget.onViewSession == null ||
                      _controller.hasPersistenceError
                  ? null
                  : () => widget.onViewSession!(
                        _controller.lastCompletedSession!.id,
                      ),
            ),
          ],
          if (_controller.hasPersistenceError) ...[
            AppSpacing.gapSm,
            _PersistenceErrorCard(
              details: _controller.persistenceError!,
              savedToFallback: _controller.savedToFallback,
            ),
          ],
          if (_controller.sourceError != null) ...[
            AppSpacing.gapSm,
            _SourceErrorCard(message: _controller.sourceError!),
          ],
          AppSpacing.gapXl,
          SectionHeader(
            title: 'Sensor readings',
            subtitle: _controller.usesSimulatedData
                ? 'Simulated values (Demo Mode)'
                : 'Values decoded from the glove',
          ),
          _SensorGrid(reading: reading),
          AppSpacing.gapMd,
          _MovementActivityCard(controller: _controller),
          AppSpacing.gapMd,
          const ResearchNotice(),
        ],
      );
    },
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets
// ─────────────────────────────────────────────────────────────────────────────

/// Glove link status. Describes the BLE connection only — it never implies
/// that the readings shown on this page come from the glove.
class _ConnectionStatusBanner extends StatelessWidget {
  const _ConnectionStatusBanner({
    required this.connectionState,
    required this.usesSimulatedData,
    this.onOpenDevice,
  });

  final BleConnectionState connectionState;
  final bool usesSimulatedData;
  final VoidCallback? onOpenDevice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isConnected = connectionState == BleConnectionState.connected;
    final tone = context.tone(isConnected ? AppTone.success : AppTone.neutral);

    return AppCard(
      key: const Key('monitor_connection_card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(
                icon: isConnected
                    ? Icons.bluetooth_connected
                    : Icons.bluetooth_disabled_outlined,
                tone: isConnected ? AppTone.success : AppTone.neutral,
                size: 36,
              ),
              AppSpacing.gapSm,
              Expanded(
                child: Text(
                  isConnected ? 'GLOVE CONNECTED' : 'GLOVE NOT CONNECTED',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tone.foreground,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              if (onOpenDevice != null)
                TextButton.icon(
                  key: const Key('monitor_open_device_button'),
                  onPressed: onOpenDevice,
                  icon: Icon(
                    isConnected ? Icons.tune : Icons.bluetooth_searching,
                    size: 18,
                  ),
                  label: Text(isConnected ? 'Device' : 'Connect glove'),
                ),
            ],
          ),
          if (isConnected && usesSimulatedData) ...[
            const SizedBox(height: 8),
            Text(
              'Glove link only. Its sensor data is not used for monitoring yet.',
              key: const Key('monitor_connection_only_note'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// Demo Mode / Hardware Mode switch. Locked while a session is running so a
/// session never mixes simulated and glove readings.
class _ModeSelector extends StatelessWidget {
  const _ModeSelector({required this.controller});
  final MonitoringController controller;

  @override
  Widget build(BuildContext context) {
    final locked =
        controller.status != MonitoringStatus.stopped || controller.isBusy;
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<bool>(
        key: const Key('monitor_mode_selector'),
        segments: const [
          ButtonSegment(
            value: false,
            icon: Icon(Icons.science_outlined),
            label: Text('Demo Mode'),
          ),
          ButtonSegment(
            value: true,
            icon: Icon(Icons.sensors),
            label: Text('Hardware Mode'),
          ),
        ],
        selected: {controller.isHardwareMode},
        onSelectionChanged: locked
            ? null
            : (selection) => controller.setHardwareMode(selection.first),
      ),
    );
  }
}

/// States where the displayed readings come from. In Hardware Mode the
/// wording follows the data stream, not the BLE link: "receiving" is shown
/// only while valid glove readings arrive.
class _DataSourceBanner extends StatelessWidget {
  const _DataSourceBanner({required this.controller});

  final MonitoringController controller;

  static (String, String) _hardwareText(
    HardwareStreamStatus status,
    bool sessionRunning,
  ) =>
      switch (status) {
        HardwareStreamStatus.notConnected => (
            'BLE DISCONNECTED',
            'Connect the glove from the device screen before starting.',
          ),
        HardwareStreamStatus.connecting => (
            'BLE CONNECTING',
            'Connecting to the glove...',
          ),
        HardwareStreamStatus.connected => (
            'BLE CONNECTED',
            sessionRunning
                ? 'Waiting for sensor data from the glove...'
                : 'Start monitoring to record glove readings.',
          ),
        HardwareStreamStatus.streaming => (
            'RECEIVING SENSOR DATA',
            'Readings below are received from the glove sensors.',
          ),
        HardwareStreamStatus.stalled => (
            'NO RECENT SENSOR DATA',
            'The glove is connected but valid readings have stopped arriving.',
          ),
        HardwareStreamStatus.connectionLost => (
            'CONNECTION LOST',
            'Monitoring was paused. Reconnect the glove, then resume.',
          ),
      };

  static AppTone _toneFor(HardwareStreamStatus status) => switch (status) {
        HardwareStreamStatus.streaming => AppTone.accent,
        HardwareStreamStatus.connected ||
        HardwareStreamStatus.connecting => AppTone.primary,
        HardwareStreamStatus.notConnected => AppTone.neutral,
        HardwareStreamStatus.stalled => AppTone.warning,
        HardwareStreamStatus.connectionLost => AppTone.error,
      };

  @override
  Widget build(BuildContext context) {
    final hardware = controller.hardwareSource;

    final String title;
    final String body;
    final AppTone tone;
    String? detail;
    if (hardware == null) {
      title = 'SIMULATED DATA';
      body = 'Demo Mode: readings below are generated by the app for '
          'demonstration. They do not come from the glove sensors.';
      tone = AppTone.warning;
    } else {
      final (statusLabel, statusBody) = _hardwareText(
        hardware.streamStatus,
        controller.status != MonitoringStatus.stopped,
      );
      title = 'HARDWARE MODE · $statusLabel';
      body = statusBody;
      detail = hardware.statusMessage;
      tone = _toneFor(hardware.streamStatus);
    }

    return ToneBanner(
      key: const Key('monitor_data_source_banner'),
      title: title,
      titleKey: const Key('monitor_data_source_title'),
      message: body,
      tone: tone,
      icon: hardware == null ? Icons.science_outlined : Icons.sensors,
      children: [
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(
            detail,
            key: const Key('monitor_hardware_detail'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.tone(tone).foreground,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ],
    );
  }
}

/// Data-source problems (glove not connected, connection lost, no readings).
class _SourceErrorCard extends StatelessWidget {
  const _SourceErrorCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => ToneBanner(
    key: const Key('monitor_source_error'),
    message: message,
    tone: AppTone.error,
    icon: Icons.sensors_off_outlined,
  );
}

class _SensorGrid extends StatelessWidget {
  const _SensorGrid({required this.reading});
  final SensorReading? reading;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Two columns on typical phones (≥ 340 dp screens) and wider; one
      // column only on very narrow screens.
      final columns = constraints.maxWidth >= 300 ? 2 : 1;
      final width =
          (constraints.maxWidth - AppSpacing.sm * (columns - 1)) / columns;
      // Capture a non-nullable local to allow Dart's flow analysis to promote.
      final r = reading;
      return Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          SizedBox(
            width: width,
            child: SensorMetricCard(
              title: 'IP JOINT ANGLE',
              location: 'IP joint · Flex sensor',
              value: r == null ? '—' : r.ipAngle.toStringAsFixed(1),
              unit: '°',
              progress: r == null ? 0 : r.ipAngle / 90,
              icon: Icons.straighten_outlined,
            ),
          ),
          SizedBox(
            width: width,
            child: SensorMetricCard(
              title: 'MCP JOINT ANGLE',
              location: 'MCP joint · Flex sensor',
              value: r == null ? '—' : r.mcpAngle.toStringAsFixed(1),
              unit: '°',
              progress: r == null ? 0 : r.mcpAngle / 70,
              icon: Icons.architecture_outlined,
              tone: AppTone.accent,
            ),
          ),
          SizedBox(
            width: width,
            child: SensorMetricCard(
              title: 'THUMB-TIP FORCE',
              location: 'Distal phalanx · FSR sensor',
              value: r == null ? '—' : r.force.toStringAsFixed(2),
              unit: 'N',
              progress: r == null ? 0 : r.force / 8,
              icon: Icons.touch_app_outlined,
              tone: AppTone.warning,
            ),
          ),
          SizedBox(
            width: width,
            child: SensorMetricCard(
              title: 'MOTION',
              location: 'Near CMC joint · MPU6050 IMU',
              value: r == null
                  ? '—'
                  : r.angularVelocity.abs().toStringAsFixed(1),
              unit: '°/s',
              progress: r == null ? 0 : r.motionMagnitude / 2.5,
              icon: Icons.motion_photos_on_outlined,
              tone: AppTone.success,
              secondaryValue: r == null
                  ? 'Motion magnitude: awaiting reading'
                  : 'Motion magnitude: ${r.motionMagnitude.toStringAsFixed(2)} g',
            ),
          ),
        ],
      );
    },
  );
}

/// Session timer, status and the start / pause / resume / stop controls.
class _SessionInformation extends StatelessWidget {
  const _SessionInformation({required this.controller});
  final MonitoringController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final durationLabel = formatClock(controller.elapsedDuration);
    final statusLabel = controller.isStopping
        ? 'Saving...'
        : switch (controller.status) {
            MonitoringStatus.stopped => 'Ready',
            MonitoringStatus.active => 'Recording',
            MonitoringStatus.paused => 'Paused',
          };
    final tone = controller.isStopping
        ? AppTone.primary
        : switch (controller.status) {
            MonitoringStatus.stopped => AppTone.neutral,
            MonitoringStatus.active => AppTone.error,
            MonitoringStatus.paused => AppTone.warning,
          };
    final hardware = controller.hardwareSource;

    return AppCard(
      key: const Key('monitor_session_card'),
      elevated: true,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Session Information',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              StatusDot(color: context.tone(tone).indicator, size: 10),
            ],
          ),
          AppSpacing.gapSm,
          Center(
            child: Text(
              durationLabel,
              key: const Key('monitor_session_timer'),
              style: theme.textTheme.displayMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          Center(
            child: Text('Active Duration', style: theme.textTheme.bodySmall),
          ),
          AppSpacing.gapSm,
          InfoRow(
            label: 'Data Source',
            value: controller.usesSimulatedData ? 'Simulated' : 'Glove sensors',
          ),
          InfoRow(label: 'Monitoring Status', value: statusLabel),
          if (hardware != null)
            _HardwareSensorStatus(
              status: hardware.streamStatus,
              message: hardware.statusMessage,
            ),
          AppSpacing.gapMd,
          _MonitoringControls(controller: controller),
        ],
      ),
    );
  }
}

/// Link / data / calibration indicators for Hardware Mode. Every value is
/// derived from the hardware source's reported status; nothing is assumed.
class _HardwareSensorStatus extends StatelessWidget {
  const _HardwareSensorStatus({required this.status, required this.message});

  final HardwareStreamStatus status;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final linked = status != HardwareStreamStatus.notConnected &&
        status != HardwareStreamStatus.connecting &&
        status != HardwareStreamStatus.connectionLost;
    final (dataLabel, dataTone) = switch (status) {
      HardwareStreamStatus.streaming => ('Receiving', AppTone.success),
      HardwareStreamStatus.stalled => ('Stalled', AppTone.warning),
      HardwareStreamStatus.connectionLost => ('Lost', AppTone.error),
      _ => ('Waiting', AppTone.neutral),
    };
    final notCalibrated = message == ThumbTraceV1Decoder.notCalibratedMessage;
    final (calLabel, calTone) = notCalibrated
        ? ('Not calibrated', AppTone.warning)
        : status == HardwareStreamStatus.streaming
            ? ('Reported valid', AppTone.success)
            : ('Unknown', AppTone.neutral);

    Widget item(String label, String value, AppTone tone) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          StatusPill(label: value, tone: tone, showDot: true),
        ],
      ),
    );

    return Padding(
      key: const Key('monitor_hardware_status'),
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          item('Glove link', linked ? 'Linked' : 'No link',
              linked ? AppTone.success : AppTone.neutral),
          AppSpacing.gapXs,
          item('Sensor data', dataLabel, dataTone),
          AppSpacing.gapXs,
          item('Calibration', calLabel, calTone),
        ],
      ),
    );
  }
}

class _MovementActivityCard extends StatelessWidget {
  const _MovementActivityCard({required this.controller});
  final MonitoringController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final moving = controller.isMoving;
    final count = controller.movementCount;
    final freq = controller.movementsPerMinute;
    final dur = controller.currentMovementDuration;
    final stopped = controller.status == MonitoringStatus.stopped;

    final statusLabel = moving ? 'MOVING' : 'RESTING';
    final countLabel = stopped ? '—' : '$count';
    final freqLabel = stopped ? '—' : '${freq.toStringAsFixed(1)} /min';
    final durLabel = stopped
        ? '—'
        : moving
            ? '${(dur.inMilliseconds / 1000).toStringAsFixed(1)} s'
            : '0.0 s';

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.repeat_rounded, size: 36),
              AppSpacing.gapSm,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Movement Activity', style: theme.textTheme.titleMedium),
                    Text(
                      'Biomechanical movement monitoring',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          Row(
            children: [
              Expanded(
                child: Text('Movement Status', style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                )),
              ),
              StatusPill(
                label: statusLabel,
                tone: moving ? AppTone.primary : AppTone.neutral,
                showDot: true,
              ),
            ],
          ),
          InfoRow(label: 'Movement Count', value: countLabel),
          InfoRow(label: 'Movement Frequency', value: freqLabel),
          InfoRow(label: 'Current Duration', value: durLabel),
        ],
      ),
    );
  }
}

/// Shown after a session is stopped, summarising the just-completed session.
class _CompletedSessionBanner extends StatelessWidget {
  const _CompletedSessionBanner({
    required this.activeDuration,
    required this.movementCount,
    this.onViewSession,
  });

  final Duration activeDuration;
  final int movementCount;
  final VoidCallback? onViewSession;

  @override
  Widget build(BuildContext context) => ToneBanner(
    title: 'Session completed',
    message: 'Active time ${formatClock(activeDuration)} · $movementCount '
        'movement event${movementCount == 1 ? '' : 's'} detected',
    tone: AppTone.success,
    icon: Icons.check_circle_outline,
    trailing: onViewSession == null
        ? null
        : TextButton(
            key: const Key('monitor_view_session_button'),
            onPressed: onViewSession,
            child: const Text('View Session'),
          ),
  );
}

/// Explains a failed save in plain terms, keeping the technical detail
/// available underneath.
class _PersistenceErrorCard extends StatelessWidget {
  const _PersistenceErrorCard({
    required this.details,
    required this.savedToFallback,
  });

  final String details;
  final bool savedToFallback;

  @override
  Widget build(BuildContext context) {
    final tone = savedToFallback ? AppTone.warning : AppTone.error;
    return ToneBanner(
      key: const Key('monitor_persistence_error'),
      title: savedToFallback
          ? 'Session saved on this device only'
          : 'Session could not be saved',
      message: savedToFallback
          ? 'The cloud save failed, so a copy was kept locally. '
              'You can sync it later from Sessions.'
          : 'The recorded data was not stored. Details: $details',
      tone: tone,
      icon: Icons.error_outline,
      children: [
        if (savedToFallback) ...[
          const SizedBox(height: 2),
          Text(
            details,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.tone(tone).foreground.withAlpha(200),
            ),
          ),
        ],
      ],
    );
  }
}

class _MonitoringControls extends StatelessWidget {
  const _MonitoringControls({required this.controller});
  final MonitoringController controller;

  static const _spinner = SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  @override
  Widget build(BuildContext context) {
    final busy = controller.isBusy;
    const height = Size.fromHeight(52);
    if (controller.status == MonitoringStatus.stopped) {
      final saving = controller.isStopping;
      return FilledButton.icon(
        key: const Key('monitor_start_button'),
        style: FilledButton.styleFrom(minimumSize: height),
        onPressed: busy ? null : controller.start,
        icon: busy ? _spinner : const Icon(Icons.play_arrow_rounded),
        label: Text(saving ? 'Saving session...' : 'Start Monitoring'),
      );
    }
    final errorTone = context.tone(AppTone.error);
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('monitor_pause_button'),
            style: OutlinedButton.styleFrom(minimumSize: height),
            onPressed: busy
                ? null
                : controller.isPaused
                    ? controller.resume
                    : controller.pause,
            icon: Icon(
              controller.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            ),
            label: Text(controller.isPaused ? 'Resume' : 'Pause'),
          ),
        ),
        AppSpacing.gapSm,
        Expanded(
          child: FilledButton.icon(
            key: const Key('monitor_stop_button'),
            style: FilledButton.styleFrom(
              minimumSize: height,
              backgroundColor: Theme.of(context).brightness == Brightness.dark
                  ? errorTone.indicator
                  : AppColors.errorText,
              foregroundColor: Colors.white,
            ),
            onPressed: busy ? null : controller.stop,
            icon: const Icon(Icons.stop_rounded),
            label: const Text('Stop'),
          ),
        ),
      ],
    );
  }
}
