import 'package:flutter/material.dart';

import '../../../../core/widgets/empty_state_view.dart';

/// Clean research-focused empty state shown when no sessions have been recorded.
class AnalyticsEmptyState extends StatelessWidget {
  const AnalyticsEmptyState({this.onStartMonitoring, super.key});

  /// Navigates to the Monitor tab when provided.
  final VoidCallback? onStartMonitoring;

  @override
  Widget build(BuildContext context) => EmptyStateView(
        heading: 'Analytics',
        subheading: 'Biomechanical telemetry & research data',
        icon: Icons.insights_outlined,
        title: 'No Analytics Available',
        message: 'Record a biomechanical monitoring session on the Monitor tab.\n'
            'Completed telemetry and time-series charts will appear here.',
        actionLabel: 'Start Monitoring',
        actionIcon: Icons.play_arrow,
        actionKey: const Key('analytics_start_monitoring_button'),
        onAction: onStartMonitoring,
      );
}
