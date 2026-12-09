import 'package:flutter/material.dart';

import '../constants/app_strings.dart';
import '../theme/app_theme.dart';

/// The single research-prototype notice used across the app.
///
/// Pages may pass a context-specific [message] (for example the
/// recommendations wording), but the presentation is always the same.
class ResearchNotice extends StatelessWidget {
  const ResearchNotice({this.message = AppStrings.researchNotice, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.tone(AppTone.neutral);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.background,
        borderRadius: AppRadius.medium,
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.info_outline, size: 16, color: c.foreground),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.foreground,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
