import 'package:flutter/material.dart';

import '../../../../core/models/monitoring_session.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_ui.dart';

/// Metric compared across sessions.
enum ComparisonMetric {
  frequency('Movements / min'),
  movements('Movements'),
  activeTime('Active time'),
  peakForce('Peak force');

  const ComparisonMetric(this.label);
  final String label;
}

/// Bar chart comparing recent sessions using only the values stored with
/// each session (movement count, active duration, peak force). Demo and
/// glove sessions use different colours, and the selected session is
/// outlined.
class SessionComparisonCard extends StatefulWidget {
  const SessionComparisonCard({
    required this.sessions,
    required this.selectedSessionId,
    this.onSelected,
    this.maxSessions = 8,
    super.key,
  });

  final List<MonitoringSession> sessions;
  final String selectedSessionId;
  final ValueChanged<String>? onSelected;
  final int maxSessions;

  @override
  State<SessionComparisonCard> createState() => _SessionComparisonCardState();
}

class _SessionComparisonCardState extends State<SessionComparisonCard> {
  var _metric = ComparisonMetric.frequency;

  static double? _value(MonitoringSession s, ComparisonMetric m) {
    switch (m) {
      case ComparisonMetric.frequency:
        final minutes = s.activeDuration.inMilliseconds / 60000;
        return minutes > 0 ? s.movementCount / minutes : null;
      case ComparisonMetric.movements:
        return s.movementCount.toDouble();
      case ComparisonMetric.activeTime:
        return s.activeDuration.inSeconds.toDouble();
      case ComparisonMetric.peakForce:
        return s.peakForce;
    }
  }

  static String _format(double? v, ComparisonMetric m) {
    if (v == null) return '—';
    return switch (m) {
      ComparisonMetric.frequency => '${v.toStringAsFixed(1)}/min',
      ComparisonMetric.movements => '${v.round()} mov',
      ComparisonMetric.activeTime =>
        formatDurationShort(Duration(seconds: v.round())),
      ComparisonMetric.peakForce => '${v.toStringAsFixed(2)} N',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Most recent sessions, shown oldest → newest left to right.
    final sorted = List.of(widget.sessions)
      ..sort((a, b) => b.startTime.compareTo(a.startTime));
    final shown = sorted.take(widget.maxSessions).toList().reversed.toList();
    final values = [for (final s in shown) _value(s, _metric)];
    final maxValue = values.whereType<double>().fold<double>(0, (m, v) => v > m ? v : m);
    final anyDemo = shown.any((s) => s.isSimulated);
    final anyGlove = shown.any((s) => !s.isSimulated);
    final selectedIndex =
        shown.indexWhere((s) => s.id == widget.selectedSessionId);

    return AppCard(
      key: const Key('analytics_session_comparison'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final m in ComparisonMetric.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: Key('comparison_metric_${m.name}'),
                      label: Text(m.label),
                      selected: _metric == m,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _metric = m),
                    ),
                  ),
              ],
            ),
          ),
          AppSpacing.gapMd,
          SizedBox(
            height: 170,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < shown.length; i++) ...[
                  Expanded(
                    child: _Bar(
                      session: shown[i],
                      value: values[i],
                      fraction: values[i] == null || maxValue <= 0
                          ? 0
                          : values[i]! / maxValue,
                      selected: i == selectedIndex,
                      onTap: widget.onSelected == null
                          ? null
                          : () => widget.onSelected!(shown[i].id),
                    ),
                  ),
                  if (i < shown.length - 1) const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          AppSpacing.gapSm,
          if (selectedIndex >= 0)
            Text(
              'Selected session (${formatShortDateTime(shown[selectedIndex].startTime.toLocal())}): '
              '${_format(values[selectedIndex], _metric)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (anyGlove)
                const _Legend(tone: AppTone.accent, label: 'Glove session'),
              if (anyDemo)
                const _Legend(
                  tone: AppTone.warning,
                  label: 'Demo session (simulated data)',
                ),
            ],
          ),
          if (widget.sessions.length > shown.length) ...[
            const SizedBox(height: 4),
            Text(
              'Showing the ${shown.length} most recent of '
              '${widget.sessions.length} sessions.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.session,
    required this.value,
    required this.fraction,
    required this.selected,
    this.onTap,
  });

  final MonitoringSession session;
  final double? value;
  final double fraction;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = context.tone(session.isSimulated ? AppTone.warning : AppTone.accent);
    final start = session.startTime.toLocal();
    return Semantics(
      button: onTap != null,
      label: 'Session ${formatShortDateTime(start)}',
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.small,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: FractionallySizedBox(
                heightFactor: value == null ? 0.04 : (0.04 + 0.96 * fraction),
                child: Container(
                  // Bars stay slim when only a few sessions are compared.
                  constraints: const BoxConstraints(maxWidth: 44),
                  decoration: BoxDecoration(
                    color: value == null
                        ? theme.colorScheme.surfaceContainerHighest
                        : tone.indicator.withAlpha(selected ? 255 : 150),
                    borderRadius: BorderRadius.circular(6),
                    border: selected
                        ? Border.all(color: theme.colorScheme.primary, width: 2)
                        : null,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${start.day}/${start.month}\n${formatTime(start)}',
              maxLines: 2,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.tone, required this.label});
  final AppTone tone;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: context.tone(tone).indicator,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 5),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}
