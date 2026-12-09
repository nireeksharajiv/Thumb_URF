import 'package:flutter/material.dart';

import '../../../core/models/monitoring_session.dart';
import '../../../core/models/sensor_reading.dart';
import '../../../core/models/sync_status.dart';
import '../../../core/services/local_monitoring_session_repository.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/services/session_sync_service.dart';
import '../../../core/services/merged_session_repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../core/widgets/empty_state_view.dart';

/// Displays the history of completed monitoring sessions.
///
/// Shows a loading indicator while a remote repository is queried, an error
/// state (with Retry) when loading fails, an empty state when no sessions
/// exist, or a list of [_SessionCard] widgets (newest first).
///
/// Tapping a session opens its details, from which the user can delete it,
/// sync it, or jump to Analytics / Recommendations for that session.
class SessionsPage extends StatefulWidget {
  const SessionsPage({
    this.repository,
    this.syncService,
    this.initialSessionId,
    this.onInitialSessionHandled,
    this.onOpenAnalytics,
    this.onOpenRecommendations,
    this.onStartMonitoring,
    super.key,
  });

  final MonitoringSessionRepository? repository;
  final SessionSyncService? syncService;

  /// When set, the details of this session are opened once it is loaded.
  final String? initialSessionId;

  /// Called once [initialSessionId] has been opened (or reported missing).
  final VoidCallback? onInitialSessionHandled;

  /// Opens Analytics for the given session id.
  final ValueChanged<String>? onOpenAnalytics;

  /// Opens Recommendations for the given session id.
  final ValueChanged<String>? onOpenRecommendations;

  /// Navigates to the Monitor tab (used by the empty state).
  final VoidCallback? onStartMonitoring;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  List<MonitoringSession> _sessions = [];
  bool _isLoading = false;
  String? _loadError;
  String? _pendingSessionId;

  /// True once the first full listing has finished (successfully or not).
  /// Deep links wait for it so cloud-only sessions can be found.
  bool _initialLoadDone = false;

  @override
  void initState() {
    super.initState();
    _pendingSessionId = widget.initialSessionId;
    _syncFromLocalCache();
    widget.repository?.addListener(_onRepositoryChanged);
    widget.syncService?.addListener(_onSyncChanged);
    // Show on-device sessions immediately; only spin when there is nothing
    // to show while the (remote) listing loads.
    _isLoading =
        widget.repository != null &&
        widget.repository is! LocalMonitoringSessionRepository &&
        _sessions.isEmpty;
    _loadSessionsAsync();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryOpenPending());
  }

  @override
  void didUpdateWidget(SessionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository?.removeListener(_onRepositoryChanged);
      widget.repository?.addListener(_onRepositoryChanged);
      _syncFromLocalCache();
      _loadSessionsAsync();
    }
    if (oldWidget.syncService != widget.syncService) {
      oldWidget.syncService?.removeListener(_onSyncChanged);
      widget.syncService?.addListener(_onSyncChanged);
    }
    if (widget.initialSessionId != null &&
        widget.initialSessionId != oldWidget.initialSessionId) {
      _pendingSessionId = widget.initialSessionId;
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryOpenPending());
    }
  }

  @override
  void dispose() {
    widget.repository?.removeListener(_onRepositoryChanged);
    widget.syncService?.removeListener(_onSyncChanged);
    super.dispose();
  }

  void _onSyncChanged() {
    if (mounted) setState(() {});
  }

  void _syncFromLocalCache() {
    final repo = widget.repository;
    if (repo is LocalMonitoringSessionRepository) {
      _sessions = repo.sessions.reversed.toList();
    } else if (repo is MergedSessionRepository) {
      _sessions = repo.local.sessions.reversed.toList();
    }
  }

  /// Whether [sessionId] has a copy on this device (and can therefore be
  /// uploaded). Repositories without a cloud side are always on-device.
  bool _isOnDevice(String sessionId) {
    final repo = widget.repository;
    return repo is MergedSessionRepository ? repo.isOnDevice(sessionId) : true;
  }

  /// Whether the cloud copy of [sessionId] is known to be missing readings.
  bool _isCloudIncomplete(String sessionId) {
    final repo = widget.repository;
    return repo is MergedSessionRepository &&
        repo.incompleteCloudSessionIds.contains(sessionId);
  }

  void _onRepositoryChanged() {
    final repo = widget.repository;
    if (repo is LocalMonitoringSessionRepository) {
      setState(() {
        _sessions = repo.sessions.reversed.toList();
      });
    } else {
      _loadSessionsAsync();
    }
  }

  Future<void> _loadSessionsAsync() async {
    final repo = widget.repository;
    if (repo == null) {
      _initialLoadDone = true;
      return;
    }
    try {
      final fetched = await repo.getSessions();
      if (!mounted) return;
      String? cloudError;
      if (repo is MergedSessionRepository) {
        if (repo.lastCloudError != null) {
          cloudError =
              'Cloud sessions could not be loaded; showing sessions stored on this device. ${repo.lastCloudError}';
        } else {
          // Sessions listed by the cloud are synced, wherever they came from,
          // unless their readings upload is known to be incomplete.
          widget.syncService?.markPresentInCloud(repo.verifiedCloudSessionIds);
        }
      }
      setState(() {
        _sessions = fetched;
        _loadError = cloudError;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('SessionsPage: failed to load sessions: $e');
      if (!mounted) return;
      setState(() {
        _loadError = 'Unable to load sessions. $e';
        _isLoading = false;
      });
    }
    _initialLoadDone = true;
    _tryOpenPending();
  }

  Future<void> _retryLoad() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    await _loadSessionsAsync();
  }

  /// Opens the session requested via [SessionsPage.initialSessionId] once the
  /// session list is available.
  void _tryOpenPending() {
    final id = _pendingSessionId;
    if (id == null || !mounted || _isLoading || !_initialLoadDone) return;
    _pendingSessionId = null;
    widget.onInitialSessionHandled?.call();
    final match = _sessions.where((s) => s.id == id);
    if (match.isNotEmpty) {
      _openSessionDetails(match.first);
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'That session could not be found. It may have been deleted.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _openSessionDetails(MonitoringSession session) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _SessionDetailsSheet(
        session: session,
        repository: widget.repository,
        syncService: widget.syncService,
        isOnDevice: _isOnDevice(session.id),
        onDeleted: () => Navigator.of(ctx).pop(),
        onOpenAnalytics: widget.onOpenAnalytics == null
            ? null
            : () {
                Navigator.of(ctx).pop();
                widget.onOpenAnalytics!(session.id);
              },
        onOpenRecommendations: widget.onOpenRecommendations == null
            ? null
            : () {
                Navigator.of(ctx).pop();
                widget.onOpenRecommendations!(session.id);
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _sessions.isEmpty) {
      return const SafeArea(
        child: Padding(
          padding: AppSpacing.pagePadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: 'Sessions',
                subtitle: 'Biomechanical monitoring session history',
              ),
              Expanded(
                child: Center(
                  child: CircularProgressIndicator(key: Key('sessions_loading')),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_loadError != null && _sessions.isEmpty) {
      return EmptyStateView(
        heading: 'Sessions',
        subheading: 'Biomechanical monitoring session history',
        icon: Icons.cloud_off_outlined,
        title: 'Sessions could not be loaded',
        message: _loadError!,
        isError: true,
        actionLabel: 'Retry',
        actionIcon: Icons.refresh,
        actionKey: const Key('sessions_retry_button'),
        onAction: _retryLoad,
      );
    }

    if (_sessions.isEmpty) {
      return EmptyStateView(
        heading: 'Sessions',
        subheading: 'Biomechanical monitoring session history',
        icon: Icons.timer_outlined,
        title: 'No completed sessions yet',
        message: 'Start a monitoring session on the Monitor tab.\nCompleted sessions will appear here.',
        actionLabel: 'Start Monitoring',
        actionIcon: Icons.play_arrow,
        actionKey: const Key('sessions_start_monitoring_button'),
        onAction: widget.onStartMonitoring,
      );
    }

    return _SessionList(
      sessions: _sessions,
      syncService: widget.syncService,
      loadError: _loadError,
      onRetry: _retryLoad,
      onSessionTap: _openSessionDetails,
      isOnDevice: _isOnDevice,
      isCloudIncomplete: _isCloudIncomplete,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Private widgets
// ─────────────────────────────────────────────────────────────────────────────

class _SessionList extends StatelessWidget {
  const _SessionList({
    required this.sessions,
    this.syncService,
    this.loadError,
    this.onRetry,
    required this.onSessionTap,
    required this.isOnDevice,
    this.isCloudIncomplete,
  });

  final List<MonitoringSession> sessions;
  final SessionSyncService? syncService;
  final String? loadError;
  final VoidCallback? onRetry;
  final ValueChanged<MonitoringSession> onSessionTap;
  final bool Function(String sessionId) isOnDevice;
  final bool Function(String sessionId)? isCloudIncomplete;

  @override
  Widget build(BuildContext context) {
    final demo = sessions.where((s) => s.isSimulated).length;
    final glove = sessions.length - demo;
    final active = sessions.fold<Duration>(
      Duration.zero,
      (sum, s) => sum + s.activeDuration,
    );
    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
          child: CustomScrollView(
            key: const PageStorageKey<String>('sessions_scroll'),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.page, AppSpacing.md, AppSpacing.page, 0),
                sliver: SliverToBoxAdapter(
                  child: PageHeader(
                    title: 'Sessions',
                    subtitle:
                        'Biomechanical monitoring session history · ${sessions.length} record${sessions.length == 1 ? '' : 's'}',
                    trailing: syncService != null && syncService!.canSync
                        ? _SyncAllButton(syncService: syncService!)
                        : null,
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.page, 0, AppSpacing.page, AppSpacing.md),
                sliver: SliverToBoxAdapter(
                  child: Wrap(
                    key: const Key('sessions_summary'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      StatusPill(
                        label: '${formatDurationShort(active)} active in total',
                        tone: AppTone.primary,
                        icon: Icons.timer_outlined,
                      ),
                      if (glove > 0)
                        StatusPill(
                          label: '$glove glove',
                          tone: AppTone.accent,
                          icon: Icons.sensors,
                        ),
                      if (demo > 0)
                        StatusPill(
                          label: '$demo demo (simulated)',
                          tone: AppTone.warning,
                          icon: Icons.science_outlined,
                        ),
                    ],
                  ),
                ),
              ),
              if (loadError != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.page, 0, AppSpacing.page, AppSpacing.sm),
                  sliver: SliverToBoxAdapter(
                    child: InlineErrorBanner(
                      message: 'Showing saved sessions. $loadError',
                      onRetry: onRetry,
                    ),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.page, 0, AppSpacing.page, AppSpacing.xl),
                sliver: SliverList.separated(
                  itemCount: sessions.length,
                  separatorBuilder: (_, _) => AppSpacing.gapSm,
                  itemBuilder: (context, index) => _SessionCard(
                    session: sessions[index],
                    syncService: syncService,
                    isOnDevice: isOnDevice(sessions[index].id),
                    cloudIncomplete:
                        isCloudIncomplete?.call(sessions[index].id) ?? false,
                    onTap: () => onSessionTap(sessions[index]),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Sync All" header action. Shows a spinner and ignores taps while a batch
/// is running, then reports the real outcome.
class _SyncAllButton extends StatelessWidget {
  const _SyncAllButton({required this.syncService});

  final SessionSyncService syncService;

  Future<void> _syncAll(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;
    final result = await syncService.syncAll();
    if (result.alreadyRunning) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.isSuccess ? null : errorColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = syncService.isSyncingAll;
    return TextButton.icon(
      key: const Key('sync_all_button'),
      icon: busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                key: Key('sync_all_progress'),
                strokeWidth: 2,
              ),
            )
          : const Icon(Icons.sync, size: 18),
      label: Text(busy ? 'Syncing...' : 'Sync All'),
      onPressed: busy ? null : () => _syncAll(context),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.session,
    this.syncService,
    this.isOnDevice = true,
    this.cloudIncomplete = false,
    this.onTap,
  });

  final MonitoringSession session;
  final SessionSyncService? syncService;
  final bool isOnDevice;
  final bool cloudIncomplete;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = session.startTime.toLocal();
    final dateLabel = formatDate(start);
    final timeLabel = formatTime(start);

    // Active monitoring time: pauses are excluded (Milestone 5.0).
    final dur = session.activeDuration;
    final durLabel = formatClock(dur);

    final durMinutes = dur.inSeconds > 0 ? dur.inSeconds / 60.0 : 0.0;
    final freqLabel = durMinutes > 0
        ? (session.movementCount / durMinutes).toStringAsFixed(1)
        : '—';

    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row: date/time + chevron.
          Row(
            children: [
              IconBadge(
                icon: session.isSimulated
                    ? Icons.science_outlined
                    : Icons.sensors,
                tone: session.isSimulated ? AppTone.warning : AppTone.accent,
                size: 40,
              ),
              AppSpacing.gapSm,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dateLabel, style: theme.textTheme.titleSmall),
                    Text(
                      'Started $timeLabel',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 22,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
          AppSpacing.gapSm,
          // Status row: label, data source and cloud sync state.
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const StatusPill(
                label: 'Completed session',
                tone: AppTone.primary,
              ),
              _SourceChip(session: session),
              if (syncService != null)
                _SyncBadge(
                  syncService: syncService,
                  sessionId: session.id,
                  isOnDevice: isOnDevice,
                  cloudIncomplete: cloudIncomplete,
                ),
            ],
          ),
          AppSpacing.gapSm,
          Row(
            children: [
              Expanded(
                child: MetricTile(label: 'Duration', value: durLabel),
              ),
              AppSpacing.gapXs,
              Expanded(
                child: MetricTile(
                  label: 'Movements',
                  value: '${session.movementCount}',
                  tone: AppTone.accent,
                ),
              ),
              AppSpacing.gapXs,
              Expanded(
                child: MetricTile(
                  label: 'Frequency',
                  value: freqLabel,
                  unit: freqLabel == '—' ? null : '/min',
                  tone: AppTone.warning,
                ),
              ),
            ],
          ),
          AppSpacing.gapSm,
          // Secondary statistics in two columns.
          _StatGrid(
            stats: [
              _Stat(
                'Avg force',
                '${session.averageForce.toStringAsFixed(2)} N',
              ),
              _Stat(
                'Peak force',
                '${session.peakForce.toStringAsFixed(2)} N',
              ),
              _Stat(
                'Avg IP angle',
                '${session.averageIpAngle.toStringAsFixed(1)}°',
              ),
              _Stat(
                'Max IP angle',
                '${session.maximumIpAngle.toStringAsFixed(1)}°',
              ),
              _Stat(
                'Avg MCP angle',
                '${session.averageMcpAngle.toStringAsFixed(1)}°',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Small chip identifying the session's data source, so a Demo Mode
/// (simulated) session is never mistaken for a glove recording.
class _SourceChip extends StatelessWidget {
  const _SourceChip({required this.session});

  final MonitoringSession session;

  @override
  Widget build(BuildContext context) => SourceBadge(
    key: Key('session_source_${session.id}'),
    isSimulated: session.isSimulated,
  );
}

/// Status badge showing current cloud synchronization state.
class _SyncBadge extends StatelessWidget {
  const _SyncBadge({
    required this.syncService,
    required this.sessionId,
    this.isOnDevice = true,
    this.cloudIncomplete = false,
  });

  final SessionSyncService? syncService;
  final String sessionId;

  /// True when the cloud copy is missing readings (unfinished upload).
  final bool cloudIncomplete;

  /// False for sessions that exist only in the cloud.
  final bool isOnDevice;

  @override
  Widget build(BuildContext context) {
    if (syncService == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: syncService!,
      builder: (context, _) {
        final state = syncService!.getSyncState(sessionId);
        final AppTone tone;
        final IconData icon;
        final String label;

        switch (state) {
          case SyncState.synced when cloudIncomplete:
          case SyncState.localOnly when cloudIncomplete:
            tone = AppTone.error;
            icon = Icons.cloud_off_outlined;
            label = isOnDevice ? 'Upload incomplete' : 'Cloud data incomplete';
            break;
          case SyncState.synced:
            tone = AppTone.success;
            icon = isOnDevice ? Icons.cloud_done_outlined : Icons.cloud_queue;
            label = isOnDevice ? 'Synced' : 'Cloud only';
            break;
          case SyncState.syncing:
            tone = AppTone.primary;
            icon = Icons.cloud_upload_outlined;
            label = 'Syncing...';
            break;
          case SyncState.syncFailed:
            tone = AppTone.error;
            icon = Icons.cloud_off_outlined;
            label = 'Sync failed';
            break;
          case SyncState.localOnly:
            // Signed-in users can upload it: it is waiting to sync. Demo
            // users cannot: it simply lives on this device.
            final pending = syncService!.canSync;
            tone = pending ? AppTone.warning : AppTone.neutral;
            icon = pending ? Icons.cloud_upload_outlined : Icons.cloud_outlined;
            label = pending ? 'Pending sync' : 'Local only';
            break;
        }

        final c = context.tone(tone);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: c.background,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: state == SyncState.syncing
                    ? SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(c.foreground),
                        ),
                      )
                    : Icon(icon, size: 14, color: c.foreground),
              ),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: c.foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Detailed bottom sheet showing full session metrics and sensor reading samples.
class _SessionDetailsSheet extends StatefulWidget {
  const _SessionDetailsSheet({
    required this.session,
    this.repository,
    this.syncService,
    this.onDeleted,
    this.onOpenAnalytics,
    this.onOpenRecommendations,
    this.isOnDevice = true,
  });

  final MonitoringSession session;
  final MonitoringSessionRepository? repository;
  final SessionSyncService? syncService;

  /// False when the session exists only in the cloud (nothing to upload).
  final bool isOnDevice;
  final VoidCallback? onDeleted;
  final VoidCallback? onOpenAnalytics;
  final VoidCallback? onOpenRecommendations;

  @override
  State<_SessionDetailsSheet> createState() => _SessionDetailsSheetState();
}

class _SessionDetailsSheetState extends State<_SessionDetailsSheet> {
  bool _isSyncing = false;
  bool _isDeleting = false;
  late final Future<List<SensorReading>>? _readingsFuture = widget.repository
      ?.getSensorReadings(widget.session.id);

  Future<void> _confirmAndDelete() async {
    final repository = widget.repository;
    if (repository == null || _isDeleting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Delete Session?'),
        content: const Text(
          'Are you sure you want to delete this monitoring session and all its stored readings?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_delete_session_button'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.errorText,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // Capture before awaiting: the sheet may be closed afterwards.
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;
    setState(() => _isDeleting = true);
    try {
      await repository.deleteSession(widget.session.id);
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Session deleted.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onDeleted?.call();
    } catch (e) {
      debugPrint('SessionsPage: delete failed: $e');
      if (mounted) setState(() => _isDeleting = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not delete session: $e'),
          backgroundColor: errorColor,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleSync() async {
    final service = widget.syncService;
    if (service == null) return;

    setState(() => _isSyncing = true);
    final syncInfo = await service.syncSession(widget.session.id);
    if (!mounted) return;
    setState(() => _isSyncing = false);

    final success = syncInfo.state == SyncState.synced;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Session synchronized with cloud database.'
              : 'Sync failed: ${syncInfo.errorMessage ?? "Unknown error"}',
        ),
        backgroundColor: success ? AppColors.successText : AppColors.errorText,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.session;
    final start = session.startTime.toLocal();
    final end = session.endTime.toLocal();
    final dur = session.duration;
    final errorTone = context.tone(AppTone.error);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scrollController) => SingleChildScrollView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.page, 0, AppSpacing.page, AppSpacing.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconBadge(
                  icon: session.isSimulated
                      ? Icons.science_outlined
                      : Icons.sensors,
                  tone: session.isSimulated ? AppTone.warning : AppTone.accent,
                ),
                AppSpacing.gapSm,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Session Summary', style: theme.textTheme.titleLarge),
                      Text(
                        '${formatDate(start)} · ${formatTime(start)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (widget.repository != null)
                  _isDeleting
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              key: Key('delete_session_progress'),
                              strokeWidth: 2,
                            ),
                          ),
                        )
                      : IconButton(
                          key: const Key('delete_session_button'),
                          icon: Icon(
                            Icons.delete_outline,
                            color: errorTone.foreground,
                          ),
                          tooltip: 'Delete session',
                          onPressed: _confirmAndDelete,
                        ),
              ],
            ),
            AppSpacing.gapSm,
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                SourceBadge(isSimulated: session.isSimulated),
                if (session.isSimulated)
                  const StatusPill(
                    label: 'Simulated readings, not glove measurements',
                    tone: AppTone.warning,
                  ),
              ],
            ),
            AppSpacing.gapXs,
            Text(
              'Session ID: ${session.id}',
              style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
            AppSpacing.gapMd,
            Row(
              children: [
                Expanded(
                  child: MetricTile(
                    label: 'Active time',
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
                    label: 'Peak force',
                    value: session.peakForce.toStringAsFixed(2),
                    unit: 'N',
                    icon: Icons.touch_app_outlined,
                    tone: AppTone.warning,
                  ),
                ),
              ],
            ),
            AppSpacing.gapMd,
            _DetailSection(
              title: 'Timing',
              children: [
                _DetailRow('Started', formatFullDateTime(start)),
                _DetailRow('Ended', formatFullDateTime(end)),
                _DetailRow(
                  'Duration',
                  '${dur.inMinutes}m ${dur.inSeconds % 60}s (${dur.inSeconds} seconds)',
                ),
                if (session.pausesRecorded) ...[
                  _DetailRow(
                    'Active Duration',
                    formatDurationShort(session.activeDuration),
                  ),
                  _DetailRow(
                    'Paused',
                    formatDurationShort(session.totalPausedDuration),
                  ),
                ],
                _DetailRow(
                  'Total Movements',
                  session.movementCount.toString(),
                ),
                _DetailRow(
                  'Movement Frequency',
                  dur.inSeconds > 0
                      ? '${(session.movementCount / (dur.inSeconds / 60.0)).toStringAsFixed(1)} movements/min'
                      : '—',
                ),
              ],
            ),
            AppSpacing.gapSm,
            _DetailSection(
              title: 'Biomechanical Metrics',
              children: [
                _DetailRow(
                  'Avg IP Angle',
                  '${session.averageIpAngle.toStringAsFixed(1)}°',
                ),
                _DetailRow(
                  'Max IP Angle',
                  '${session.maximumIpAngle.toStringAsFixed(1)}°',
                ),
                _DetailRow(
                  'Avg MCP Angle',
                  '${session.averageMcpAngle.toStringAsFixed(1)}°',
                ),
                _DetailRow(
                  'Max MCP Angle',
                  '${session.maximumMcpAngle.toStringAsFixed(1)}°',
                ),
                _DetailRow(
                  'Average Force',
                  '${session.averageForce.toStringAsFixed(2)} N',
                ),
                _DetailRow(
                  'Peak Force',
                  '${session.peakForce.toStringAsFixed(2)} N',
                ),
                _DetailRow(
                  'Avg Angular Velocity',
                  '${session.averageAngularVelocity.toStringAsFixed(1)} °/s',
                ),
                _DetailRow(
                  'Avg Motion Magnitude',
                  session.averageMotionMagnitude.toStringAsFixed(2),
                ),
                if (widget.repository != null)
                  FutureBuilder<List<SensorReading>>(
                    future: _readingsFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                              SizedBox(width: 8),
                              Text('Checking recorded sensor readings...'),
                            ],
                          ),
                        );
                      }
                      if (snapshot.hasError) {
                        return const _DetailRow(
                          'Stored Sensor Readings',
                          'Unavailable',
                        );
                      }
                      final count = snapshot.data?.length ?? 0;
                      return _DetailRow(
                        'Stored Sensor Readings',
                        '$count samples recorded',
                      );
                    },
                  ),
              ],
            ),
            if (widget.onOpenAnalytics != null ||
                widget.onOpenRecommendations != null) ...[
              AppSpacing.gapMd,
              Row(
                children: [
                  if (widget.onOpenAnalytics != null)
                    Expanded(
                      child: FilledButton.tonalIcon(
                        key: const Key('session_open_analytics_button'),
                        onPressed: widget.onOpenAnalytics,
                        icon: const Icon(Icons.insights_outlined, size: 18),
                        label: const Text('View Analytics'),
                      ),
                    ),
                  if (widget.onOpenAnalytics != null &&
                      widget.onOpenRecommendations != null)
                    AppSpacing.gapXs,
                  if (widget.onOpenRecommendations != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('session_open_recommendations_button'),
                        onPressed: widget.onOpenRecommendations,
                        icon: const Icon(Icons.lightbulb_outline, size: 18),
                        label: const Text(
                          'View Recommendations',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            AppSpacing.gapMd,
            _DetailSection(
              title: 'Cloud Synchronization',
              children: [
                if (widget.syncService != null &&
                    widget.syncService!.canSync) ...[
                  ListenableBuilder(
                    listenable: widget.syncService!,
                    builder: (context, _) {
                      final syncInfo =
                          widget.syncService!.getSyncInfo(session.id);
                      final state = syncInfo?.state ?? SyncState.localOnly;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Cloud Status',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              _SyncBadge(
                                syncService: widget.syncService,
                                sessionId: session.id,
                                isOnDevice: widget.isOnDevice,
                              ),
                            ],
                          ),
                          if (syncInfo?.syncedAt != null) ...[
                            const SizedBox(height: 4),
                            _DetailRow(
                              'Last Synced',
                              formatFullDateTime(syncInfo!.syncedAt!.toLocal()),
                            ),
                          ],
                          if (state == SyncState.syncFailed &&
                              syncInfo?.errorMessage != null) ...[
                            const SizedBox(height: 6),
                            ToneBanner(
                              message: syncInfo!.errorMessage!,
                              tone: AppTone.error,
                              icon: Icons.error_outline,
                            ),
                          ],
                          if (!widget.isOnDevice) ...[
                            const SizedBox(height: 6),
                            Text(
                              'Stored in your cloud account only. This device has no copy to upload.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ] else ...[
                            AppSpacing.gapSm,
                            FilledButton.icon(
                              key: const Key('sync_session_button'),
                              onPressed: _isSyncing ? null : _handleSync,
                              icon: _isSyncing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.cloud_upload_outlined),
                              label: Text(
                                _isSyncing
                                    ? 'Synchronizing...'
                                    : (state == SyncState.synced
                                          ? 'Re-sync to Cloud'
                                          : (state == SyncState.syncFailed
                                                ? 'Retry Cloud Sync'
                                                : 'Sync to Cloud')),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ] else if (widget.syncService != null) ...[
                  const _DetailRow('Cloud Status', 'Local only'),
                  Text(
                    'Sign in to sync sessions to the cloud.',
                    style: theme.textTheme.bodySmall,
                  ),
                ] else ...[
                  const _DetailRow('Cloud Status', 'Local persistence (Offline)'),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Titled group of detail rows inside the session sheet.
class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        ...children,
      ],
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            )),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// A two-column grid of labelled statistics.
class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.stats});
  final List<_Stat> stats;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context);
      final width = (constraints.maxWidth - AppSpacing.md) / 2;
      return Wrap(
        spacing: AppSpacing.md,
        runSpacing: 6,
        children: stats
            .map(
              (s) => SizedBox(
                width: width,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.label,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(s.value, style: theme.textTheme.labelMedium),
                  ],
                ),
              ),
            )
            .toList(),
      );
    },
  );
}

class _Stat {
  const _Stat(this.label, this.value);
  final String label;
  final String value;
}
