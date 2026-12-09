import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'app_ui.dart';

/// Full-page placeholder used for empty, error and "not found" states.
///
/// Keeps the page heading visible so the user always knows where they are,
/// and optionally offers a single action (for example "Retry" or
/// "Start monitoring").
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    required this.icon,
    required this.title,
    required this.message,
    this.heading,
    this.subheading,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.actionKey,
    this.isError = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? heading;
  final String? subheading;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final Key? actionKey;

  /// Renders the icon in the theme's error colour.
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: AppSpacing.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (heading != null)
              Text(heading!, style: theme.textTheme.headlineMedium),
            if (subheading != null) ...[
              const SizedBox(height: 2),
              Text(subheading!, style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              )),
            ],
            const Spacer(),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconBadge(
                      icon: icon,
                      tone: isError ? AppTone.error : AppTone.primary,
                      size: 72,
                      iconSize: 34,
                    ),
                    AppSpacing.gapMd,
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (actionLabel != null && onAction != null) ...[
                      AppSpacing.gapLg,
                      FilledButton.icon(
                        key: actionKey,
                        onPressed: onAction,
                        icon: Icon(actionIcon ?? Icons.arrow_forward, size: 18),
                        label: Text(actionLabel!),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Spacer(flex: 2),
          ],
        ),
      ),
    );
  }
}

/// Inline error banner for when cached content is still shown but a refresh
/// failed.
class InlineErrorBanner extends StatelessWidget {
  const InlineErrorBanner({
    required this.message,
    this.onRetry,
    super.key,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: AppRadius.medium,
        border: Border.all(color: context.tone(AppTone.error).border),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: cs.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onErrorContainer,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              child: Text(
                'Retry',
                style: TextStyle(color: cs.onErrorContainer),
              ),
            ),
        ],
      ),
    );
  }
}
