import 'package:flutter/material.dart';

import '../../../core/models/monitoring_session.dart';
import '../../../core/models/sensor_reading.dart';
import '../../../core/services/local_monitoring_session_repository.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/widgets/data_source_notice.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/research_notice.dart';
import '../../../core/widgets/session_selector.dart';
import '../application/analytics_service.dart';
import '../application/biomechanical_analysis_service.dart';
import '../application/research_exposure_index_service.dart';
import '../domain/models/biomechanical_analysis.dart';
import '../domain/models/research_exposure_index.dart';
import '../domain/models/session_analytics.dart';
import '../../settings/application/settings_service.dart';
import 'widgets/analytics_empty_state.dart';
import 'widgets/analytics_overview_card.dart';
import 'widgets/biomech_time_series_chart.dart';
import 'widgets/biomechanical_exposure_card.dart';
import 'widgets/force_motion_card.dart';
import 'widgets/joint_metrics_card.dart';
import 'widgets/research_exposure_index_card.dart';
import 'widgets/session_comparison_card.dart';

/// Primary Analytics & Research Telemetry dashboard.
///
/// Displays calculated research-grade biomechanical metrics and raw time-series
/// visualizations for recorded monitoring sessions using [AnalyticsService] and
/// [BiomechanicalAnalysisService].
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    this.repository,
    this.analyticsService,
    this.biomechanicalAnalysisService,
    this.settingsService,
    this.initialSessionId,
    this.onStartMonitoring,
    this.onOpenRecommendations,
    super.key,
  });

  final MonitoringSessionRepository? repository;

  /// Session to select first, e.g. when opened from session details.
  final String? initialSessionId;

  /// Navigates to the Monitor tab (used by the empty state).
  final VoidCallback? onStartMonitoring;

  /// Opens Recommendations for the given session.
  final ValueChanged<String>? onOpenRecommendations;
  final AnalyticsService? analyticsService;
  final BiomechanicalAnalysisService? biomechanicalAnalysisService;
  final SettingsService? settingsService;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  late final AnalyticsService _analyticsService;
  late final BiomechanicalAnalysisService _biomechService;

  List<MonitoringSession> _sessions = [];
  String? _selectedSessionId;
  SessionAnalytics? _currentAnalytics;
  BiomechanicalAnalysis? _currentBiomechanicalAnalysis;
  ResearchExposureIndex? _currentExposureIndex;
  List<SensorReading> _currentReadings = [];
  bool _isLoading = true;
  String? _sessionsError;
  bool _isLoadingAnalytics = false;
  String? _analyticsError;

  @override
  void initState() {
    super.initState();
    _selectedSessionId = widget.initialSessionId;
    final repo =
        widget.repository ?? const EmptyMonitoringSessionRepository();
    _analyticsService = widget.analyticsService ?? AnalyticsService(repo);
    _biomechService = widget.biomechanicalAnalysisService ??
        BiomechanicalAnalysisService(repo);

    _syncFromLocalCache();
    widget.repository?.addListener(_onRepositoryChanged);
    widget.settingsService?.addListener(_onSettingsChanged);
    _loadSessionsAsync();
  }

  @override
  void didUpdateWidget(AnalyticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository?.removeListener(_onRepositoryChanged);
      widget.repository?.addListener(_onRepositoryChanged);
      _syncFromLocalCache();
      _loadSessionsAsync();
    }
    if (oldWidget.settingsService != widget.settingsService) {
      oldWidget.settingsService?.removeListener(_onSettingsChanged);
      widget.settingsService?.addListener(_onSettingsChanged);
      _onSettingsChanged();
    }
  }

  @override
  void dispose() {
    widget.repository?.removeListener(_onRepositoryChanged);
    widget.settingsService?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (_selectedSessionId != null) {
      _loadAnalyticsForSession(_selectedSessionId!);
    }
  }

  void _syncFromLocalCache() {
    final repo = widget.repository;
    if (repo is LocalMonitoringSessionRepository) {
      _sessions = repo.sessions.reversed.toList();
      if (_sessions.isNotEmpty &&
          (_selectedSessionId == null ||
              !_sessions.any((s) => s.id == _selectedSessionId))) {
        _selectedSessionId = _sessions.first.id;
      }
      _isLoading = false;
    }
  }

  void _onRepositoryChanged() {
    _loadSessionsAsync();
  }

  Future<void> _loadSessionsAsync() async {
    final repo = widget.repository;
    if (repo == null) {
      if (mounted) {
        setState(() {
          _sessions = [];
          _isLoading = false;
        });
      }
      return;
    }

    try {
      final fetched = await repo.getSessions();
      if (!mounted) return;

      setState(() {
        _sessions = fetched;
        _isLoading = false;
        _sessionsError = null;
        if (_sessions.isNotEmpty) {
          // Keep current selection if still valid, otherwise pick newest
          if (_selectedSessionId == null ||
              !_sessions.any((s) => s.id == _selectedSessionId)) {
            _selectedSessionId = _sessions.first.id;
          }
        } else {
          _selectedSessionId = null;
          _currentAnalytics = null;
          _currentBiomechanicalAnalysis = null;
          _currentExposureIndex = null;
          _currentReadings = [];
        }
      });

      if (_selectedSessionId != null) {
        await _loadAnalyticsForSession(_selectedSessionId!);
      }
    } catch (e) {
      debugPrint('AnalyticsPage: failed to load sessions: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _sessionsError = 'Unable to load sessions. $e';
        });
      }
    }
  }

  Future<void> _retrySessions() async {
    setState(() {
      _isLoading = true;
      _sessionsError = null;
    });
    await _loadSessionsAsync();
  }

  Future<void> _loadAnalyticsForSession(String sessionId) async {
    final repo = widget.repository;
    if (repo == null) return;

    if (mounted) {
      setState(() {
        _isLoadingAnalytics = true;
        _analyticsError = null;
      });
    }
    try {
      final settings = widget.settingsService?.settings;
      final biomechConfig = settings != null
          ? BiomechanicalAnalysisConfig(
              forceThreshold: settings.forceThreshold,
              angularVelocityThreshold: settings.angularVelocityThreshold,
            )
          : const BiomechanicalAnalysisConfig();
      final exposureConfig = settings != null
          ? ResearchExposureIndexConfig(
              refMovementsPerMinute: settings.refMovementsPerMinute,
            )
          : null;

      final analytics = await _analyticsService.computeSessionAnalytics(sessionId);
      final biomech = await _biomechService.analyzeSession(sessionId, config: biomechConfig);
      final readings = await repo.getSensorReadings(sessionId);
      final exposureIndex = ResearchExposureIndexService.calculate(biomech, config: exposureConfig);

      if (mounted && _selectedSessionId == sessionId) {
        setState(() {
          _currentAnalytics = analytics;
          _currentBiomechanicalAnalysis = biomech;
          _currentExposureIndex = exposureIndex;
          _currentReadings = readings;
          _isLoadingAnalytics = false;
        });
      }
    } catch (e) {
      debugPrint('AnalyticsPage: failed to compute analytics: $e');
      if (mounted && _selectedSessionId == sessionId) {
        setState(() {
          _isLoadingAnalytics = false;
          _analyticsError = 'Analytics could not be computed for this session. $e';
        });
      }
    }
  }

  void _onSelectSession(String? newId) {
    if (newId == null || newId == _selectedSessionId) return;
    setState(() {
      _selectedSessionId = newId;
      // Never show the previous session's figures under a new selection.
      _currentAnalytics = null;
      _currentBiomechanicalAnalysis = null;
      _currentExposureIndex = null;
      _currentReadings = [];
    });
    _loadAnalyticsForSession(newId);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _sessions.isEmpty) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_sessionsError != null && _sessions.isEmpty) {
      return Scaffold(
        body: EmptyStateView(
          heading: 'Analytics',
          subheading: 'Biomechanical telemetry & research data',
          icon: Icons.cloud_off_outlined,
          title: 'Sessions could not be loaded',
          message: _sessionsError!,
          isError: true,
          actionLabel: 'Retry',
          actionIcon: Icons.refresh,
          actionKey: const Key('analytics_retry_button'),
          onAction: _retrySessions,
        ),
      );
    }

    if (widget.repository == null || _sessions.isEmpty) {
      return Scaffold(
        body: AnalyticsEmptyState(onStartMonitoring: widget.onStartMonitoring),
      );
    }

    final selectedSession = _sessions.firstWhere(
      (s) => s.id == _selectedSessionId,
      orElse: () => _sessions.first,
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _loadSessionsAsync,
          child: SingleChildScrollView(
            key: const PageStorageKey<String>('analytics_scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: AppSpacing.pagePadding,
            child: Center(
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const PageHeader(
                      title: 'Analytics',
                      subtitle: 'Biomechanical research telemetry & kinematics',
                    ),

                    // Session Selector
                    SessionSelector(
                      sessions: _sessions,
                      selectedSessionId: selectedSession.id,
                      onSelected: _onSelectSession,
                    ),
                    AppSpacing.gapSm,
                    DataSourceNotice(
                      key: const Key('analytics_data_source_notice'),
                      session: selectedSession,
                      subject: 'analytics',
                    ),
                    AppSpacing.gapMd,

                    if (_sessionsError != null) ...[
                      InlineErrorBanner(
                        message: 'Showing saved sessions. $_sessionsError',
                        onRetry: _retrySessions,
                      ),
                      AppSpacing.gapMd,
                    ],

                    if (_analyticsError != null)
                      InlineErrorBanner(
                        key: const Key('analytics_error_banner'),
                        message: _analyticsError!,
                        onRetry: () =>
                            _loadAnalyticsForSession(selectedSession.id),
                      )
                    else if (_currentAnalytics != null) ...[
                      // 1. Usage overview
                      const SectionHeader(title: 'Usage overview'),
                      AnalyticsOverviewCard(analytics: _currentAnalytics!),

                      // 2. Session comparison (stored session values only)
                      if (_sessions.length > 1) ...[
                        AppSpacing.gapLg,
                        const SectionHeader(
                          title: 'Session comparison',
                          subtitle: 'Recent sessions side by side · tap a bar to select it',
                        ),
                        SessionComparisonCard(
                          sessions: _sessions,
                          selectedSessionId: selectedSession.id,
                          onSelected: _onSelectSession,
                        ),
                      ],

                      // 3. IP and MCP joint angles + sensor trends
                      AppSpacing.gapLg,
                      const SectionHeader(
                        title: 'Joint angles & movement trends',
                        subtitle: 'IP / MCP kinematics and recorded sensor channels',
                      ),
                      JointMetricsCard(analytics: _currentAnalytics!),
                      AppSpacing.gapSm,
                      BiomechTimeSeriesChart(
                        key: ValueKey(
                            '${selectedSession.id}_${_currentReadings.length}'),
                        readings: _currentReadings,
                      ),

                      // 4. Force exposure
                      AppSpacing.gapLg,
                      const SectionHeader(title: 'Force & motion'),
                      ForceMotionCard(analytics: _currentAnalytics!),

                      // 5. Movement frequency & biomechanical exposure
                      if (_currentBiomechanicalAnalysis != null) ...[
                        AppSpacing.gapLg,
                        const SectionHeader(
                          title: 'Movement frequency & exposure',
                        ),
                        BiomechanicalExposureCard(
                            analysis: _currentBiomechanicalAnalysis!),
                      ],

                      // 6. Research exposure indicators
                      if (_currentExposureIndex != null) ...[
                        AppSpacing.gapLg,
                        const SectionHeader(
                          title: 'Research exposure indicators',
                          subtitle: 'Unvalidated research index · not a clinical risk score',
                        ),
                        ResearchExposureIndexCard(
                            exposureIndex: _currentExposureIndex!),
                      ],

                      // 7. Recommendations for this session
                      if (widget.onOpenRecommendations != null) ...[
                        AppSpacing.gapLg,
                        _RecommendationsEntryCard(
                          onOpen: () =>
                              widget.onOpenRecommendations!(selectedSession.id),
                        ),
                      ],
                      AppSpacing.gapLg,

                      // 8. Research / Non-Diagnostic Framing Disclaimer
                      const ResearchNotice(
                        message: 'Research Prototype: Telemetry data and kinematics metrics are computed for '
                            'biomechanical monitoring purposes only. This system does not provide medical diagnoses, '
                            'RSI evaluations, or clinical risk determinations.',
                      ),
                    ] else if (_isLoadingAnalytics || _selectedSessionId != null)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Link to the research-based suggestions for the selected session.
class _RecommendationsEntryCard extends StatelessWidget {
  const _RecommendationsEntryCard({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      key: const Key('analytics_open_recommendations_button'),
      onTap: onOpen,
      child: Row(
        children: [
          const IconBadge(icon: Icons.lightbulb_outline, tone: AppTone.warning),
          AppSpacing.gapSm,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Research recommendations', style: theme.textTheme.titleSmall),
                Text(
                  'Suggestions generated from this session’s measurements',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: theme.colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}
