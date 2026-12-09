import 'dart:async';
import 'package:flutter/material.dart';

import '../../../application/app_navigation_shell.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/models/monitoring_session.dart';
import '../../../core/services/auth_repository.dart';
import '../../../core/presentation/ble_status_presentation.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../core/widgets/research_notice.dart';
import '../../../services/ble/ble_sensor_service.dart';
import '../../monitoring/application/monitoring_controller.dart';

/// ThumbTrace command centre — the primary landing page after authentication.
///
/// Shows a dynamic greeting, device connection status, primary monitoring CTA,
/// the latest completed session, quick-access research destinations,
/// and a brief non-diagnostic research notice.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.authRepository,
    this.repository,
    this.onNavigate,
    this.onOpenSession,
    this.bleService,
    this.controller,
  });

  final AuthRepository? authRepository;
  final MonitoringSessionRepository? repository;
  final ValueChanged<AppSection>? onNavigate;

  /// Opens the details of a specific session (by id).
  final ValueChanged<String>? onOpenSession;
  final BleSensorService? bleService;

  /// Shared monitoring controller, used to show the current monitoring
  /// status. Optional so Home can be shown on its own (e.g. in tests).
  final MonitoringController? controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  MonitoringSession? _latestSession;
  List<MonitoringSession> _sessions = const [];
  bool _loadingSession = true;
  BleConnectionState _connectionState = BleConnectionState.disconnected;
  StreamSubscription<BleConnectionState>? _bleSub;

  @override
  void initState() {
    super.initState();
    _loadLatestSession();
    widget.repository?.addListener(_onRepositoryChanged);
    _connectionState = widget.bleService?.state ?? BleConnectionState.disconnected;
    _bleSub = widget.bleService?.stateStream.listen((state) {
      if (mounted) setState(() => _connectionState = state);
    });
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository?.removeListener(_onRepositoryChanged);
      widget.repository?.addListener(_onRepositoryChanged);
      _loadLatestSession();
    }
  }

  @override
  void dispose() {
    widget.repository?.removeListener(_onRepositoryChanged);
    _bleSub?.cancel();
    super.dispose();
  }

  void _onRepositoryChanged() => _loadLatestSession();

  Future<void> _loadLatestSession() async {
    final repo = widget.repository;
    if (repo == null) {
      // No repository — mark loading done synchronously without triggering
      // an async I/O cycle that would cause pumpAndSettle to time out in tests.
      if (mounted) setState(() => _loadingSession = false);
      return;
    }
    try {
      // Copy: repositories may return an unmodifiable list.
      final sessions = List.of(await repo.getSessions());
      if (!mounted) return;
      sessions.sort((a, b) => b.startTime.compareTo(a.startTime));
      setState(() {
        _sessions = sessions;
        _latestSession = sessions.isNotEmpty ? sessions.first : null;
        _loadingSession = false;
      });
    } catch (e) {
      debugPrint('HomePage: failed to load latest session: $e');
      if (mounted) setState(() => _loadingSession = false);
    }
  }

  /// Resolves a friendly display name from the authenticated user.
  ///
  /// Priority: full_name → name → email prefix → 'there'
  String get _displayName {
    final user = widget.authRepository?.currentUser;
    if (user == null) return 'there';
    final meta = user.userMetadata;
    if (meta != null) {
      final fullName = meta['full_name'] as String?;
      if (fullName != null && fullName.trim().isNotEmpty) {
        return fullName.trim().split(' ').first;
      }
      final name = meta['name'] as String?;
      if (name != null && name.trim().isNotEmpty) {
        return name.trim().split(' ').first;
      }
    }
    final email = user.email;
    if (email != null && email.contains('@')) {
      final prefix = email.split('@').first;
      if (prefix.isNotEmpty) return _capitalise(prefix);
    }
    return 'there';
  }

  String _capitalise(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  void _navigate(AppSection section) => widget.onNavigate?.call(section);


  void _openLatest(MonitoringSession session) {
    final open = widget.onOpenSession;
    if (open != null) {
      open(session.id);
    } else {
      _navigate(AppSection.sessions);
    }
  }

  @override
  Widget build(BuildContext context) => AppPageScroll(
    storageKey: 'home_scroll',
    children: [
      _Header(displayName: _displayName),
      AppSpacing.gapLg,
      _DeviceStatusCard(
        connectionState: _connectionState,
        onConnect: () => _navigate(AppSection.device),
      ),
      AppSpacing.gapSm,
      _MonitoringStatusCard(
        controller: widget.controller,
        onOpenMonitor: () => _navigate(AppSection.monitoring),
      ),
      AppSpacing.gapXl,
      SectionHeader(
        title: 'Latest Session',
        actionLabel: 'All sessions',
        actionKey: const Key('home_all_sessions_link'),
        onAction: _latestSession == null
            ? null
            : () => _navigate(AppSection.sessions),
      ),
      _LatestSessionSection(
        loading: _loadingSession,
        session: _latestSession,
        onViewSession: _openLatest,
      ),
      if (!_loadingSession && _sessions.isNotEmpty) ...[
        AppSpacing.gapXl,
        const SectionHeader(
          title: 'Usage overview',
          subtitle: 'Recorded sessions from the last 7 days',
        ),
        _UsageOverviewCard(sessions: _sessions),
      ],
      AppSpacing.gapXl,
      const SectionHeader(title: 'Research'),
      _ResearchQuickAccess(
        onSessions: () => _navigate(AppSection.sessions),
        onAnalytics: () => _navigate(AppSection.analytics),
        onRecommendations: () => _navigate(AppSection.recommendations),
        latestSession: _latestSession,
      ),
      AppSpacing.gapXl,
      const ResearchNotice(),
    ],
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Section widgets
// ─────────────────────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.displayName});
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const IconBadge(
              icon: Icons.back_hand_outlined,
              filled: true,
              size: 40,
              iconSize: 22,
            ),
            AppSpacing.gapSm,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.appName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                  ),
                  Text(AppStrings.tagline, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
        AppSpacing.gapLg,
        Text('Hello, $displayName', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 4),
        Text(
          'Here is an overview of your thumb monitoring.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _DeviceStatusCard extends StatelessWidget {
  const _DeviceStatusCard({
    required this.connectionState,
    required this.onConnect,
  });
  final BleConnectionState connectionState;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isConnected = connectionState == BleConnectionState.connected;

    return AppCard(
      key: const Key('home_device_card'),
      child: Row(
        children: [
          IconBadge(
            icon: isConnected ? Icons.bluetooth_connected : Icons.bluetooth,
            tone: isConnected ? AppTone.success : AppTone.neutral,
          ),
          AppSpacing.gapSm,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ThumbTrace Glove', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                StatusPill(
                  label: connectionState.label,
                  tone: connectionState.tone,
                  showDot: true,
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            key: const Key('home_device_button'),
            onPressed: onConnect,
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
            child: Text(isConnected ? 'View' : 'Connect'),
          ),
        ],
      ),
    );
  }
}

/// Current monitoring state plus the primary "start" action.
class _MonitoringStatusCard extends StatelessWidget {
  const _MonitoringStatusCard({
    required this.controller,
    required this.onOpenMonitor,
  });

  final MonitoringController? controller;
  final VoidCallback onOpenMonitor;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) return _build(context, null);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _build(context, c),
    );
  }

  Widget _build(BuildContext context, MonitoringController? c) {
    final theme = Theme.of(context);
    final running = c != null && c.status != MonitoringStatus.stopped;
    final paused = c?.isPaused ?? false;
    final simulated = c?.usesSimulatedData ?? true;
    // The hero gradient is dark purple in both themes, so text is white.
    const onPrimary = Colors.white;

    final title = !running
        ? 'Start Monitoring'
        : paused
            ? 'Monitoring paused'
            : 'Monitoring in progress';
    final subtitle = !running
        ? 'Begin a new monitoring session'
        : '${formatClock(c.elapsedDuration)} active · '
            '${c.movementCount} movement event'
            '${c.movementCount == 1 ? '' : 's'}';

    return Container(
      key: const Key('home_monitoring_card'),
      decoration: BoxDecoration(
        borderRadius: AppRadius.card,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: theme.brightness == Brightness.dark
              ? const [Color(0xFF4B3FB0), Color(0xFF332A80)]
              : const [AppColors.primary, Color(0xFF5546C8)],
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withAlpha(60),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: AppRadius.card,
          onTap: onOpenMonitor,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _HeroPill(
                      icon: running
                          ? (paused ? Icons.pause : Icons.fiber_manual_record)
                          : Icons.radio_button_unchecked,
                      label: running ? (paused ? 'Paused' : 'Recording') : 'Idle',
                    ),
                    const SizedBox(width: 8),
                    _HeroPill(
                      icon: simulated ? Icons.science_outlined : Icons.sensors,
                      label: simulated ? 'Simulated data' : 'Glove data',
                    ),
                  ],
                ),
                AppSpacing.gapMd,
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: onPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: onPrimary.withAlpha(220),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        running ? Icons.arrow_forward_rounded : Icons.play_arrow_rounded,
                        color: AppColors.primary,
                        size: 30,
                      ),
                    ),
                  ],
                ),
                if (simulated) ...[
                  AppSpacing.gapSm,
                  Text(
                    'Readings will be simulated by the app, not measured by the glove.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: onPrimary.withAlpha(210),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroPill extends StatelessWidget {
  const _HeroPill({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white.withAlpha(38),
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: Colors.white),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Colors.white,
          ),
        ),
      ],
    ),
  );
}

class _LatestSessionSection extends StatelessWidget {
  const _LatestSessionSection({
    required this.loading,
    required this.session,
    required this.onViewSession,
  });
  final bool loading;
  final MonitoringSession? session;
  final ValueChanged<MonitoringSession> onViewSession;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (loading) {
      return const AppCard(
        padding: EdgeInsets.all(AppSpacing.lg),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    final s = session;
    if (s == null) {
      return AppCard(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.xl,
        ),
        child: Column(
          children: [
            const IconBadge(icon: Icons.history_outlined, size: 52),
            AppSpacing.gapSm,
            Text(
              'No monitoring sessions yet',
              style: theme.textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Connect your ThumbTrace device and start\nyour first monitoring session.',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return _SessionSummaryCard(session: s, onView: () => onViewSession(s));
  }
}

class _SessionSummaryCard extends StatelessWidget {
  const _SessionSummaryCard({required this.session, required this.onView});
  final MonitoringSession session;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = session.startTime.toLocal();
    final date = '${formatDate(start)}  ${formatTime(start)}';
    final minutes = session.activeDuration.inMilliseconds / 60000;
    final perMinute = minutes > 0 ? session.movementCount / minutes : null;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.event_outlined, size: 16,
                  color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(child: Text(date, style: theme.textTheme.bodySmall)),
              SourceBadge(isSimulated: session.isSimulated),
            ],
          ),
          AppSpacing.gapSm,
          Row(
            children: [
              Expanded(
                child: MetricTile(
                  label: 'Duration',
                  value: formatClock(session.activeDuration),
                  icon: Icons.timer_outlined,
                ),
              ),
              AppSpacing.gapXs,
              Expanded(
                child: MetricTile(
                  label: 'Movements',
                  value: '${session.movementCount}',
                  icon: Icons.repeat_rounded,
                  tone: AppTone.accent,
                ),
              ),
              AppSpacing.gapXs,
              Expanded(
                child: MetricTile(
                  label: 'Per minute',
                  value: perMinute == null ? '—' : perMinute.toStringAsFixed(1),
                  icon: Icons.speed_outlined,
                  tone: AppTone.warning,
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              key: const Key('home_view_session_button'),
              onPressed: onView,
              child: const Text('View Session'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Totals over the last 7 days, computed from the stored sessions only.
class _UsageOverviewCard extends StatelessWidget {
  const _UsageOverviewCard({required this.sessions});
  final List<MonitoringSession> sessions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final recent =
        sessions.where((s) => s.startTime.isAfter(cutoff)).toList();
    final active = recent.fold<Duration>(
      Duration.zero,
      (sum, s) => sum + s.activeDuration,
    );
    final movements = recent.fold<int>(0, (sum, s) => sum + s.movementCount);
    final demo = recent.where((s) => s.isSimulated).length;
    final glove = recent.length - demo;

    // Sessions per day for the last 7 days (oldest first).
    final today = DateTime.now();
    final days = List.generate(7, (i) {
      final day = DateTime(today.year, today.month, today.day)
          .subtract(Duration(days: 6 - i));
      return recent.where((s) {
        final t = s.startTime.toLocal();
        return t.year == day.year && t.month == day.month && t.day == day.day;
      }).length;
    });
    final maxDay = days.fold<int>(0, (m, v) => v > m ? v : m);

    return AppCard(
      key: const Key('home_usage_overview'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: MetricTile(
                  label: 'Sessions',
                  value: '${recent.length}',
                  icon: Icons.history_rounded,
                ),
              ),
              AppSpacing.gapXs,
              Expanded(
                child: MetricTile(
                  label: 'Active time',
                  value: formatDurationShort(active),
                  icon: Icons.timer_outlined,
                  tone: AppTone.accent,
                ),
              ),
              AppSpacing.gapXs,
              Expanded(
                child: MetricTile(
                  label: 'Movements',
                  value: '$movements',
                  icon: Icons.repeat_rounded,
                  tone: AppTone.warning,
                ),
              ),
            ],
          ),
          AppSpacing.gapMd,
          SizedBox(
            height: 56,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++) ...[
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          height: maxDay == 0
                              ? 4
                              : 4 + 30 * (days[i] / maxDay),
                          decoration: BoxDecoration(
                            color: days[i] == 0
                                ? theme.colorScheme.surfaceContainerHighest
                                : theme.colorScheme.primary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _weekday(today.subtract(Duration(days: 6 - i))),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (i < 6) const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          AppSpacing.gapSm,
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (glove > 0)
                StatusPill(
                  label: '$glove glove session${glove == 1 ? '' : 's'}',
                  tone: AppTone.accent,
                  icon: Icons.sensors,
                ),
              if (demo > 0)
                StatusPill(
                  label: '$demo demo session${demo == 1 ? '' : 's'} (simulated)',
                  tone: AppTone.warning,
                  icon: Icons.science_outlined,
                ),
              if (recent.isEmpty)
                Text(
                  'No sessions recorded in the last 7 days.',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _weekday(DateTime d) =>
      const ['M', 'T', 'W', 'T', 'F', 'S', 'S'][d.weekday - 1];
}

class _ResearchQuickAccess extends StatelessWidget {
  const _ResearchQuickAccess({
    required this.onSessions,
    required this.onAnalytics,
    required this.onRecommendations,
    required this.latestSession,
  });
  final VoidCallback onSessions;
  final VoidCallback onAnalytics;
  final VoidCallback onRecommendations;
  final MonitoringSession? latestSession;

  @override
  Widget build(BuildContext context) {
    final latest = latestSession;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _QuickCard(
                key: const Key('home_quick_sessions'),
                icon: Icons.history_rounded,
                label: 'Sessions',
                caption: 'History & sync',
                onTap: onSessions,
              ),
            ),
            AppSpacing.gapSm,
            Expanded(
              child: _QuickCard(
                key: const Key('home_quick_analytics'),
                icon: Icons.insights_rounded,
                label: 'Analytics',
                caption: 'Trends & exposure',
                tone: AppTone.accent,
                onTap: onAnalytics,
              ),
            ),
          ],
        ),
        AppSpacing.gapSm,
        _QuickCard(
          key: const Key('home_quick_recommendations'),
          icon: Icons.lightbulb_outline,
          label: 'Recommendations',
          caption: latest == null
              ? 'Research-based suggestions after your first session'
              : 'Research-based suggestions for your session on '
                  '${formatDate(latest.startTime.toLocal())}',
          tone: AppTone.warning,
          onTap: onRecommendations,
        ),
      ],
    );
  }
}

class _QuickCard extends StatelessWidget {
  const _QuickCard({
    required this.icon,
    required this.label,
    required this.caption,
    required this.onTap,
    this.tone = AppTone.primary,
    super.key,
  });
  final IconData icon;
  final String label;
  final String caption;
  final VoidCallback onTap;
  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          IconBadge(icon: icon, tone: tone, size: 38),
          AppSpacing.gapSm,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.titleSmall),
                Text(
                  caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: 20,
              color: theme.colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}
