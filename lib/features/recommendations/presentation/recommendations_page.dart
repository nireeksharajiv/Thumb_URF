import 'package:flutter/material.dart';

import '../../../core/models/monitoring_session.dart';
import '../../../core/services/local_monitoring_session_repository.dart';
import '../../../core/services/monitoring_session_repository.dart';
import '../../../core/widgets/data_source_notice.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_ui.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/research_notice.dart';
import '../../../core/widgets/session_selector.dart';
import '../../analytics/application/biomechanical_analysis_service.dart';
import '../../analytics/domain/models/biomechanical_analysis.dart';
import '../../settings/application/settings_service.dart';
import '../application/recommendation_service.dart';
import '../domain/models/research_recommendation.dart';

/// Interactive research-oriented recommendations dashboard.
///
/// Generates deterministic ergonomic observations and session pacing suggestions
/// from measured biomechanical telemetry using [RecommendationService].
///
/// **Non-Diagnostic Notice**:
/// Recommendations are engineering observations and ergonomic suggestions based on
/// observed telemetry. They do NOT provide clinical diagnoses or medical advice.
class RecommendationsPage extends StatefulWidget {
  const RecommendationsPage({
    this.repository,
    this.recommendationService,
    this.biomechanicalAnalysisService,
    this.settingsService,
    this.initialSessionId,
    this.onStartMonitoring,
    super.key,
  });

  final MonitoringSessionRepository? repository;

  /// Session to select first, e.g. when opened from session details.
  final String? initialSessionId;

  /// Navigates to the Monitor tab (used by the empty state).
  final VoidCallback? onStartMonitoring;
  final RecommendationService? recommendationService;
  final BiomechanicalAnalysisService? biomechanicalAnalysisService;
  final SettingsService? settingsService;

  @override
  State<RecommendationsPage> createState() => _RecommendationsPageState();
}

class _RecommendationsPageState extends State<RecommendationsPage> {
  late final RecommendationService _recommendationService;
  late final BiomechanicalAnalysisService _biomechService;

  List<MonitoringSession> _sessions = [];
  String? _selectedSessionId;
  List<ResearchRecommendation> _recommendations = [];
  bool _isLoading = true;
  String? _sessionsError;
  bool _isLoadingRecommendations = false;
  bool _hasLoadedRecommendations = false;
  String? _recommendationsError;

  @override
  void initState() {
    super.initState();
    _selectedSessionId = widget.initialSessionId;
    _recommendationService = widget.recommendationService ?? const RecommendationService();
    _biomechService = widget.biomechanicalAnalysisService ??
        BiomechanicalAnalysisService(
          widget.repository ?? const EmptyMonitoringSessionRepository(),
        );

    _syncFromLocalCache();
    widget.repository?.addListener(_onRepositoryChanged);
    widget.settingsService?.addListener(_onSettingsChanged);
    _loadSessionsAsync();
  }

  @override
  void didUpdateWidget(RecommendationsPage oldWidget) {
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
      _loadRecommendationsForSession(_selectedSessionId!);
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
          if (_selectedSessionId == null ||
              !_sessions.any((s) => s.id == _selectedSessionId)) {
            _selectedSessionId = _sessions.first.id;
          }
        } else {
          _selectedSessionId = null;
          _recommendations = [];
        }
      });

      if (_selectedSessionId != null) {
        await _loadRecommendationsForSession(_selectedSessionId!);
      }
    } catch (e) {
      debugPrint('RecommendationsPage: failed to load sessions: $e');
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

  Future<void> _loadRecommendationsForSession(String sessionId) async {
    if (mounted) {
      setState(() {
        _isLoadingRecommendations = true;
        _recommendationsError = null;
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
      final recConfig = settings != null
          ? RecommendationConfig(
              refMovementsPerMinute: settings.refMovementsPerMinute,
            )
          : null;

      final analysis = await _biomechService.analyzeSession(sessionId, config: biomechConfig);
      final recs = _recommendationService.generateRecommendations(analysis, config: recConfig);

      if (mounted && _selectedSessionId == sessionId) {
        setState(() {
          _recommendations = recs;
          _isLoadingRecommendations = false;
          _hasLoadedRecommendations = true;
        });
      }
    } catch (e) {
      debugPrint('RecommendationsPage: failed to generate recommendations: $e');
      if (mounted && _selectedSessionId == sessionId) {
        setState(() {
          _recommendations = [];
          _isLoadingRecommendations = false;
          _recommendationsError =
              'Recommendations could not be generated for this session. $e';
        });
      }
    }
  }

  void _onSelectSession(String? newId) {
    if (newId == null || newId == _selectedSessionId) return;
    setState(() {
      _selectedSessionId = newId;
      // Never show the previous session's recommendations under a new selection.
      _recommendations = [];
      _hasLoadedRecommendations = false;
    });
    _loadRecommendationsForSession(newId);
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
          heading: 'Recommendations',
          subheading: 'Research-oriented ergonomic observations & pacing suggestions',
          icon: Icons.cloud_off_outlined,
          title: 'Sessions could not be loaded',
          message: _sessionsError!,
          isError: true,
          actionLabel: 'Retry',
          actionIcon: Icons.refresh,
          actionKey: const Key('recommendations_retry_button'),
          onAction: _retrySessions,
        ),
      );
    }

    if (widget.repository == null || _sessions.isEmpty) {
      return Scaffold(
        body: EmptyStateView(
          heading: 'Recommendations',
          subheading: 'Research-oriented ergonomic observations & pacing suggestions',
          icon: Icons.lightbulb_outline,
          title: 'No Recommendations Available',
          message:
              'Record a monitoring session on the Monitor tab to view research-grade biomechanical observations and ergonomic suggestions.',
          actionLabel: 'Start Monitoring',
          actionIcon: Icons.play_arrow,
          actionKey: const Key('recommendations_start_monitoring_button'),
          onAction: widget.onStartMonitoring,
        ),
      );
    }

    final selectedSession = _sessions.firstWhere(
      (s) => s.id == _selectedSessionId,
      orElse: () => _sessions.first,
    );

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadSessionsAsync,
          child: SingleChildScrollView(
            key: const PageStorageKey<String>('recommendations_scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: AppSpacing.pagePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Header
                const PageHeader(
                  title: 'Recommendations',
                  subtitle:
                      'Research-oriented ergonomic observations & pacing suggestions',
                ),

                // 2. Non-Diagnostic Research Disclaimer
                const ResearchNotice(
                  message:
                      'Research-oriented recommendations based on observed biomechanical telemetry. '
                      'These are not medical advice, diagnosis, or clinical recommendations.',
                ),
                const SizedBox(height: 16),

                // 3. Session Selector
                SessionSelector(
                  sessions: _sessions,
                  selectedSessionId: selectedSession.id,
                  onSelected: _onSelectSession,
                ),
                const SizedBox(height: 12),
                DataSourceNotice(
                  key: const Key('recommendations_data_source_notice'),
                  session: selectedSession,
                  subject: 'recommendations',
                ),
                const SizedBox(height: 18),

                if (_sessionsError != null) ...[
                  InlineErrorBanner(
                    message: 'Showing saved sessions. $_sessionsError',
                    onRetry: _retrySessions,
                  ),
                  const SizedBox(height: 12),
                ],

                // 4. Recommendation Count & Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'RESEARCH RECOMMENDATIONS',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.1,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                    StatusPill(
                      label: '${_recommendations.length} Available',
                      tone: AppTone.primary,
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // 5. Recommendations List or Empty State
                if (_recommendationsError != null)
                  InlineErrorBanner(
                    key: const Key('recommendations_error_banner'),
                    message: _recommendationsError!,
                    onRetry: () =>
                        _loadRecommendationsForSession(selectedSession.id),
                  )
                else if (_isLoadingRecommendations || !_hasLoadedRecommendations)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_recommendations.isEmpty)
                  _EmptySessionRecommendationsBox()
                else
                  ..._recommendations.map(
                    (rec) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _RecommendationCard(recommendation: rec),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.recommendation});

  final ResearchRecommendation recommendation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (tone, priorityLabel) = switch (recommendation.priority) {
      RecommendationPriority.elevated => (AppTone.error, 'Elevated Priority'),
      RecommendationPriority.moderate => (AppTone.warning, 'Moderate Attention'),
      RecommendationPriority.informational => (AppTone.accent, 'Informational'),
    };

    final categoryIcon = switch (recommendation.category) {
      RecommendationCategory.movement => Icons.repeat_outlined,
      RecommendationCategory.jointMotion => Icons.timeline_outlined,
      RecommendationCategory.force => Icons.touch_app_outlined,
      RecommendationCategory.motionIntensity => Icons.speed_outlined,
      RecommendationCategory.general => Icons.tune_outlined,
    };
    final muted = theme.colorScheme.onSurfaceVariant;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Category & Priority Badges Row
          Row(
            children: [
              IconBadge(icon: categoryIcon, size: 32, tone: AppTone.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  recommendation.category.displayName,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              StatusPill(label: priorityLabel, tone: tone, showDot: true),
            ],
          ),
          AppSpacing.gapSm,

          // Title
          Text(recommendation.title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),

          // Description / Ergonomic Pacing Suggestion
          Text(
            recommendation.description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              height: 1.45,
            ),
          ),
          AppSpacing.gapSm,

          // Telemetry Driver Box
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainer,
              borderRadius: AppRadius.medium,
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.analytics_outlined, size: 15, color: muted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        recommendation.evidence,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
                if (recommendation.metricValue != null &&
                    recommendation.referenceValue != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Observed: ${recommendation.metricValue!.toStringAsFixed(1)} ${recommendation.unit ?? ""}',
                        style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
                      ),
                      Text(
                        'Reference: ${recommendation.referenceValue!.toStringAsFixed(1)} ${recommendation.unit ?? ""}',
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptySessionRecommendationsBox extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        children: [
          const IconBadge(icon: Icons.check_circle_outline, tone: AppTone.neutral),
          AppSpacing.gapSm,
          Text(
            'No research recommendations are available for this session yet.',
            style: theme.textTheme.titleSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'This session contains no recorded sensor samples or active movements.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
