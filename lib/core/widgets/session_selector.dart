import 'package:flutter/material.dart';

import '../models/monitoring_session.dart';
import '../utils/formatters.dart';

/// Drop-down used by Analytics and Recommendations to pick a session.
class SessionSelector extends StatelessWidget {
  const SessionSelector({
    required this.sessions,
    required this.selectedSessionId,
    required this.onSelected,
    super.key,
  });

  final List<MonitoringSession> sessions;
  final String selectedSessionId;
  final ValueChanged<String?> onSelected;

  /// Label shown for a session in the drop-down.
  static String labelFor(MonitoringSession session) =>
      '${formatShortDateTime(session.startTime.toLocal())} '
      '(${formatDurationShort(session.duration)} · ${session.movementCount} mov)';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: theme.cardTheme.color ?? cs.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(Icons.event_note_outlined, size: 20, color: cs.primary),
          const SizedBox(width: 12),
          Text(
            'Session:',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: const Key('session_selector_dropdown'),
                value: selectedSessionId,
                isExpanded: true,
                icon: const Icon(Icons.arrow_drop_down),
                items: [
                  for (final session in sessions)
                    DropdownMenuItem<String>(
                      value: session.id,
                      child: Text(
                        labelFor(session),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: onSelected,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
