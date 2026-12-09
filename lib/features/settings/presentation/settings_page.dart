import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/ble_status_presentation.dart';

import '../../../core/services/auth_repository.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/local_monitoring_session_repository.dart';
import '../../../core/services/merged_session_repository.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/services/session_sync_service.dart';
import '../../../core/services/supabase_session_repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../services/ble/ble_sensor_service.dart';
import '../application/settings_service.dart';

/// Settings, telemetry baseline configuration, appearance, and local storage management page.
///
/// **Non-Diagnostic Notice**: All parameters configured here represent engineering
/// research baselines and simulation parameters. They are strictly non-clinical.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.authRepository,
    this.onSignOut,
    this.settingsService,
    this.repository,
    this.syncService,
    this.usesSimulatedData = true,
    this.bleService,
    this.onOpenDevice,
  });

  final AuthRepository? authRepository;
  final VoidCallback? onSignOut;
  final SettingsService? settingsService;
  final MonitoringSessionRepository? repository;
  final SessionSyncService? syncService;

  /// Whether monitoring readings are generated in the app rather than read
  /// from glove hardware. Defaults to true: it never claims hardware data.
  final bool usesSimulatedData;

  /// The shared glove BLE link, used only to report its connection state.
  final BleSensorService? bleService;

  /// Opens the glove connection page.
  final VoidCallback? onOpenDevice;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final SettingsService _settingsService;
  bool _ownsService = false;
  int _localSessionCount = 0;
  bool _loadingSessionCount = true;
  StreamSubscription<BleConnectionState>? _bleSub;
  BleConnectionState _bleState = BleConnectionState.disconnected;

  void _listenToBle() {
    _bleSub?.cancel();
    _bleState = widget.bleService?.state ?? BleConnectionState.disconnected;
    _bleSub = widget.bleService?.stateStream.listen((state) {
      if (mounted) setState(() => _bleState = state);
    });
  }

  /// How monitoring data is produced, for the About section.
  String get _dataSourceDescription => widget.usesSimulatedData
      ? 'Simulated (generated in app)'
      : 'Glove sensors via BLE';

  /// The glove link state. A connection is never presented as the source of
  /// monitoring data while readings are simulated.
  String get _gloveLinkDescription {
    if (widget.bleService == null) return 'Not available';
    if (_bleState.isConnected && widget.usesSimulatedData) {
      return 'Connected (data not used yet)';
    }
    return _bleState.label;
  }

  AuthRepository get _auth => widget.authRepository ?? AuthService();

  @override
  void initState() {
    super.initState();
    if (widget.settingsService != null) {
      _settingsService = widget.settingsService!;
    } else {
      _settingsService = SettingsService(isInitialized: true);
      _ownsService = true;
    }
    _settingsService.addListener(_onSettingsChanged);
    _refreshSessionCount();
    _listenToBle();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settingsService != widget.settingsService) {
      oldWidget.settingsService?.removeListener(_onSettingsChanged);
      if (widget.settingsService != null) {
        _settingsService = widget.settingsService!;
        _ownsService = false;
      }
      _settingsService.addListener(_onSettingsChanged);
    }
    if (oldWidget.bleService != widget.bleService) _listenToBle();
    if (oldWidget.repository != widget.repository ||
        oldWidget.syncService != widget.syncService) {
      _refreshSessionCount();
    }
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettingsChanged);
    _listenedRepo?.removeListener(_onLocalRepoChanged);
    _bleSub?.cancel();
    if (_ownsService) {
      _settingsService.dispose();
    }
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  /// The on-device session store, regardless of which repository the app
  /// reads from. Clearing the cache must never touch cloud copies.
  LocalMonitoringSessionRepository? get _localRepo {
    final repo = widget.repository;
    if (repo is LocalMonitoringSessionRepository) return repo;
    if (repo is MergedSessionRepository) return repo.local;
    if (repo is SupabaseMonitoringSessionRepository &&
        repo.localFallback != null) {
      return repo.localFallback;
    }
    return widget.syncService?.localRepository;
  }

  LocalMonitoringSessionRepository? _listenedRepo;

  void _listenToLocalRepo() {
    final local = _localRepo;
    if (identical(local, _listenedRepo)) return;
    _listenedRepo?.removeListener(_onLocalRepoChanged);
    _listenedRepo = local;
    local?.addListener(_onLocalRepoChanged);
  }

  void _onLocalRepoChanged() => _refreshSessionCount();

  bool get _isSignedIn =>
      widget.syncService?.canSync ??
      (widget.authRepository?.isAuthenticated ?? false);

  Future<void> _refreshSessionCount() async {
    _listenToLocalRepo();
    final local = _localRepo;
    if (mounted) {
      setState(() {
        _localSessionCount = local?.sessions.length ?? 0;
        _loadingSessionCount = false;
      });
    }
  }

  Future<void> _clearLocalCache() async {
    final local = _localRepo;
    if (local == null) return;
    final signedIn = _isSignedIn;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Local Sessions?'),
        content: Text(
          signedIn
              ? 'This will remove the $_localSessionCount session(s) and telemetry stored on this device. '
                  'Sessions already synced to your cloud account are not affected. '
                  'Unsynced sessions will be lost. This action cannot be undone.'
              : 'This will remove all $_localSessionCount demo session(s) and telemetry stored on this device. '
                  'This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_clear_cache_button'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final messenger = ScaffoldMessenger.of(context);
      final errorColor = Theme.of(context).colorScheme.error;
      try {
        final removedIds = await local.clearAll();
        // Drop sync badges that described the removed local copies. Sessions
        // still in the cloud are re-marked when the cloud list next loads.
        widget.syncService?.clearSyncStates(removedIds);
        await _refreshSessionCount();
        messenger.showSnackBar(
          const SnackBar(content: Text('Local session cache cleared.')),
        );
      } catch (e) {
        debugPrint('SettingsPage: clearing local cache failed: $e');
        await _refreshSessionCount();
        messenger.showSnackBar(
          SnackBar(
            content: Text('Could not clear the local cache. Nothing was removed. $e'),
            backgroundColor: errorColor,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = _auth.currentUser;
    final settings = _settingsService.settings;
    final theme = Theme.of(context);

    return AppPageScroll(
      storageKey: 'settings_scroll',
      children: [
        const PageHeader(
          title: 'Settings',
          subtitle: 'Account, glove, research preferences and app information',
        ),

        // ── 1. Account & Cloud Section ─────────────────────────────────────
        _SettingsSection(
          icon: Icons.account_circle_outlined,
          title: 'Account',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      user?.email ??
                          'Offline session — not signed in to Supabase cloud.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  AppSpacing.gapSm,
                  OutlinedButton(
                    key: const Key('settings_sign_out_button'),
                    onPressed: widget.onSignOut,
                    child: Text(user != null ? 'Sign Out' : 'Sign In'),
                  ),
                ],
              ),
              const Divider(height: 28),
              SwitchListTile.adaptive(
                key: const Key('auto_cloud_sync_switch'),
                contentPadding: EdgeInsets.zero,
                title: Text('Auto Cloud Sync', style: theme.textTheme.titleSmall),
                subtitle: Text(
                  'Automatically synchronize completed monitoring sessions with Supabase cloud.',
                  style: theme.textTheme.bodySmall,
                ),
                value: settings.autoCloudSync,
                onChanged: (val) {
                  _settingsService.updateAutoCloudSync(val);
                },
              ),
            ],
          ),
        ),
        AppSpacing.gapMd,

        // ── 2. Device configuration & connection ──────────────────────────
        _SettingsSection(
          icon: Icons.bluetooth,
          title: 'Glove & connection',
          subtitle: 'ThumbTrace glove link over Bluetooth Low Energy.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Connection', style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    )),
                  ),
                  StatusPill(
                    key: const Key('settings_glove_status'),
                    label: widget.bleService == null
                        ? 'Unavailable'
                        : _bleState.label,
                    tone: widget.bleService == null
                        ? AppTone.neutral
                        : _bleState.tone,
                    showDot: true,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text('Monitoring source', style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    )),
                  ),
                  SourceBadge(isSimulated: widget.usesSimulatedData),
                ],
              ),
              if (widget.onOpenDevice != null) ...[
                AppSpacing.gapSm,
                FilledButton.tonalIcon(
                  key: const Key('settings_open_device_button'),
                  onPressed: widget.onOpenDevice,
                  icon: const Icon(Icons.bluetooth_searching, size: 18),
                  label: const Text('Manage glove connection'),
                ),
              ],
            ],
          ),
        ),
        AppSpacing.gapMd,

        // ── 3. Monitoring Preferences & Research Thresholds ───────────────
        _SettingsSection(
          icon: Icons.tune_outlined,
          title: 'Monitoring preferences',
          subtitle: 'Configure experimental telemetry baseline thresholds. '
              'These parameters govern exposure calculations and are strictly non-diagnostic.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Force Threshold Slider
              _buildSliderTile(
                title: 'Force Exceedance Threshold',
                currentDisplay: '${settings.forceThreshold.toStringAsFixed(1)} N',
                description:
                    'Minimum force considered a biomechanical exposure event.',
                value: settings.forceThreshold,
                min: 0.5,
                max: 10.0,
                divisions: 19,
                onChanged: (v) => _settingsService.updateForceThreshold(v),
                minLabel: '0.5 N',
                maxLabel: '10.0 N',
                theme: theme,
              ),
              AppSpacing.gapMd,

              // Angular Velocity Threshold Slider
              _buildSliderTile(
                title: 'Angular Velocity Threshold',
                currentDisplay:
                    '${settings.angularVelocityThreshold.toStringAsFixed(0)} °/s',
                description:
                    'Velocity threshold for categorizing rapid motion dynamics.',
                value: settings.angularVelocityThreshold,
                min: 10.0,
                max: 150.0,
                divisions: 28,
                onChanged: (v) =>
                    _settingsService.updateAngularVelocityThreshold(v),
                minLabel: '10 °/s',
                maxLabel: '150 °/s',
                theme: theme,
              ),
              AppSpacing.gapMd,

              // Movement Frequency Baseline Slider
              _buildSliderTile(
                title: 'Reference Movement Frequency',
                currentDisplay:
                    '${settings.refMovementsPerMinute.toStringAsFixed(0)} /min',
                description:
                    'Normalization denominator for research exposure frequency index.',
                value: settings.refMovementsPerMinute,
                min: 10.0,
                max: 80.0,
                divisions: 14,
                onChanged: (v) =>
                    _settingsService.updateRefMovementsPerMinute(v),
                minLabel: '10 /min',
                maxLabel: '80 /min',
                theme: theme,
              ),
              AppSpacing.gapMd,

              // Reset Defaults Button
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  key: const Key('reset_settings_button'),
                  icon: const Icon(Icons.restore, size: 18),
                  label: const Text('Reset to Research Defaults'),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await _settingsService.resetToDefaults();
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Settings reset to research default baselines.',
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        AppSpacing.gapMd,

        // ── 4. Appearance Section ──────────────────────────────────────────
        _SettingsSection(
          icon: Icons.palette_outlined,
          title: 'Appearance',
          subtitle:
              'Customize application theme mode for lab and field readability.',
          child: SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                value: ThemeMode.system,
                icon: Icon(Icons.brightness_auto, size: 18),
                label: Text('System'),
              ),
              ButtonSegment(
                value: ThemeMode.light,
                icon: Icon(Icons.light_mode_outlined, size: 18),
                label: Text('Light'),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                icon: Icon(Icons.dark_mode_outlined, size: 18),
                label: Text('Dark'),
              ),
            ],
            selected: {settings.themeMode},
            onSelectionChanged: (Set<ThemeMode> newSelection) {
              _settingsService.updateThemeMode(newSelection.first);
            },
          ),
        ),
        AppSpacing.gapMd,

        // ── 5. Local Data & Cache Management ──────────────────────────────
        _SettingsSection(
          icon: Icons.storage_outlined,
          title: 'Local Storage & Cache',
          subtitle: 'Manage locally recorded sessions and time-series telemetry.',
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Stored Sessions', style: theme.textTheme.titleSmall),
                    Text(
                      _loadingSessionCount
                          ? 'Checking storage...'
                          : _localRepo == null
                              ? 'No on-device session storage available.'
                              : '$_localSessionCount completed session(s) persisted locally.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              AppSpacing.gapSm,
              OutlinedButton.icon(
                key: const Key('clear_cache_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                  side: BorderSide(color: context.tone(AppTone.error).border),
                ),
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('Clear Cache'),
                onPressed: _localRepo == null || _localSessionCount == 0
                    ? null
                    : _clearLocalCache,
              ),
            ],
          ),
        ),
        AppSpacing.gapMd,

        // ── 6. About & Research Disclaimer ─────────────────────────────────
        _SettingsSection(
          icon: Icons.science_outlined,
          title: 'About this project',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildInfoRow('Software Version', '1.0.0 (Research Prototype)'),
              _buildInfoRow(
                'App Mode',
                _isSignedIn
                    ? 'Signed in (cloud sync available)'
                    : 'Demo mode (sessions stay on this device)',
                valueKey: const Key('about_app_mode'),
              ),
              _buildInfoRow(
                'Monitoring Data',
                _dataSourceDescription,
                valueKey: const Key('about_data_source'),
              ),
              _buildInfoRow(
                'Glove Link (BLE)',
                _gloveLinkDescription,
                valueKey: const Key('about_glove_link'),
              ),
              _buildInfoRow('Target Subsystem', 'Thumb MCP/IP Kinematics'),
              AppSpacing.gapSm,
              const ToneBanner(
                message:
                    'Engineering Research Prototype: Developed for biomechanical '
                    'telemetry acquisition and joint kinematics analysis. '
                    'Does not provide medical diagnoses, clinical risk assessment, '
                    'or therapeutic recommendations.',
                tone: AppTone.warning,
                icon: Icons.info_outline,
              ),
              AppSpacing.gapXs,
              const ToneBanner(
                message:
                    'Data notice: Demo Mode sessions contain simulated readings '
                    'generated by the app and are labelled "Demo". Only sessions '
                    'labelled "Glove" were recorded from the glove sensors. '
                    'Exposure indices are unvalidated research measures.',
                tone: AppTone.primary,
                icon: Icons.fact_check_outlined,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSliderTile({
    required String title,
    required String currentDisplay,
    required String description,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required String minLabel,
    required String maxLabel,
    required ThemeData theme,
  }) {
    final small = theme.textTheme.bodySmall?.copyWith(fontSize: 11);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
            StatusPill(label: currentDisplay, tone: AppTone.primary),
          ],
        ),
        const SizedBox(height: 2),
        Text(description, style: theme.textTheme.bodySmall),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(minLabel, style: small),
              Text(maxLabel, style: small),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value, {Key? valueKey}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          )),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              key: valueKey,
              textAlign: TextAlign.end,
              style: theme.textTheme.labelLarge,
            ),
          ),
        ],
      ),
    );
  }
}

/// Settings card with an icon, title and optional description.
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.icon,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.lg - 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconBadge(icon: icon, size: 36),
              AppSpacing.gapSm,
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          if (subtitle != null) ...[
            AppSpacing.gapXs,
            Text(subtitle!, style: theme.textTheme.bodySmall),
          ],
          AppSpacing.gapMd,
          child,
        ],
      ),
    );
  }
}
