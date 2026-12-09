import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Reusable building blocks for the ThumbTrace interface.
///
/// Every screen composes these so cards, headers, pills, banners and metric
/// tiles look the same everywhere.

/// Scrollable page body: safe area, consistent gutters and a maximum
/// content width so layouts stay readable on large phones and tablets.
class AppPageScroll extends StatelessWidget {
  const AppPageScroll({
    required this.children,
    this.padding = AppSpacing.pagePadding,
    this.storageKey,
    this.controller,
    super.key,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  /// Restores the scroll offset when the user returns to the tab.
  final String? storageKey;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: SingleChildScrollView(
      key: storageKey == null ? null : PageStorageKey<String>(storageKey!),
      controller: controller,
      padding: padding,
      child: Center(
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}

/// Large page title with an optional subtitle and trailing widget.
class PageHeader extends StatelessWidget {
  const PageHeader({
    required this.title,
    this.subtitle,
    this.trailing,
    this.leading,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (leading != null) ...[leading!, AppSpacing.gapSm],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.headlineMedium),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  )),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[AppSpacing.gapSm, trailing!],
        ],
      ),
    );
  }
}

/// Section title with an optional text action on the right.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.padding = const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.sm),
    super.key,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                )),
                if (subtitle != null)
                  Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              key: actionKey,
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

/// Standard rounded card with border, subtle shadow and consistent padding.
class AppCard extends StatelessWidget {
  const AppCard({
    required this.child,
    this.padding = AppSpacing.cardPadding,
    this.onTap,
    this.color,
    this.borderColor,
    this.margin = EdgeInsets.zero,
    this.elevated = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;
  final EdgeInsetsGeometry margin;

  /// Adds a soft drop shadow for emphasis (hero cards).
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardTheme = theme.cardTheme;
    final side = (cardTheme.shape is RoundedRectangleBorder)
        ? (cardTheme.shape! as RoundedRectangleBorder).side
        : BorderSide(color: theme.colorScheme.outlineVariant);
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AppRadius.card,
          boxShadow: elevated || theme.brightness == Brightness.light
              ? [
                  BoxShadow(
                    color: const Color(0xFF1E1B4B)
                        .withAlpha(elevated ? 22 : 8),
                    blurRadius: elevated ? 24 : 12,
                    offset: Offset(0, elevated ? 8 : 3),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: color ?? cardTheme.color ?? theme.colorScheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.card,
            side: borderColor == null ? side : BorderSide(color: borderColor!),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Rounded square holding an icon, tinted by [tone].
class IconBadge extends StatelessWidget {
  const IconBadge({
    required this.icon,
    this.tone = AppTone.primary,
    this.size = 44,
    this.iconSize,
    this.filled = false,
    super.key,
  });

  final IconData icon;
  final AppTone tone;
  final double size;
  final double? iconSize;

  /// Solid brand fill with a white icon (for primary actions).
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = context.tone(tone);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: filled ? c.indicator : c.background,
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(
        icon,
        size: iconSize ?? size * 0.5,
        color: filled ? Colors.white : c.foreground,
      ),
    );
  }
}

/// Small rounded label used for statuses ("Recording", "Demo", "Synced").
class StatusPill extends StatelessWidget {
  const StatusPill({
    required this.label,
    this.tone = AppTone.neutral,
    this.icon,
    this.showDot = false,
    this.textKey,
    super.key,
  });

  final String label;
  final AppTone tone;
  final IconData? icon;
  final bool showDot;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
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
          if (showDot) ...[
            StatusDot(color: c.indicator, size: 7),
            const SizedBox(width: 6),
          ],
          if (icon != null) ...[
            Icon(icon, size: 14, color: c.foreground),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              key: textKey,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: c.foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot({required this.color, this.size = 8, super.key});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// Compact value tile: big number, unit and a label underneath.
class MetricTile extends StatelessWidget {
  const MetricTile({
    required this.label,
    required this.value,
    this.unit,
    this.icon,
    this.tone = AppTone.primary,
    this.caption,
    this.valueKey,
    super.key,
  });

  final String label;
  final String value;
  final String? unit;
  final IconData? icon;
  final AppTone tone;
  final String? caption;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.tone(tone);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: AppRadius.large,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: c.foreground),
            const SizedBox(height: 6),
          ],
          Text.rich(
            TextSpan(children: [
              TextSpan(text: value),
              if (unit != null)
                TextSpan(
                  text: ' $unit',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ]),
            key: valueKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          if (caption != null)
            Text(caption!, style: theme.textTheme.bodySmall?.copyWith(
              color: c.foreground,
              fontWeight: FontWeight.w600,
            )),
        ],
      ),
    );
  }
}

/// Tinted notice banner (info, demo, warning, error).
class ToneBanner extends StatelessWidget {
  const ToneBanner({
    required this.message,
    this.title,
    this.tone = AppTone.primary,
    this.icon = Icons.info_outline,
    this.titleKey,
    this.trailing,
    this.children = const [],
    super.key,
  });

  final String? title;
  final String message;
  final AppTone tone;
  final IconData icon;
  final Key? titleKey;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.tone(tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm + 2),
      decoration: BoxDecoration(
        color: c.background,
        borderRadius: AppRadius.large,
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.foreground),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    key: titleKey,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: c.foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.foreground,
                  ),
                ),
                ...children,
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Demo / Glove provenance badge. Demo is amber, Glove is teal, so the two
/// are distinguishable without relying on the label alone.
class SourceBadge extends StatelessWidget {
  const SourceBadge({required this.isSimulated, this.textKey, super.key});

  final bool isSimulated;
  final Key? textKey;

  @override
  Widget build(BuildContext context) => StatusPill(
    label: isSimulated ? 'Demo' : 'Glove',
    tone: isSimulated ? AppTone.warning : AppTone.accent,
    icon: isSimulated ? Icons.science_outlined : Icons.sensors,
    textKey: textKey,
  );
}

/// Label / value row used inside cards.
class InfoRow extends StatelessWidget {
  const InfoRow({required this.label, required this.value, this.valueKey, super.key});

  final String label;
  final String value;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            )),
          ),
          Text(value, key: valueKey, style: theme.textTheme.labelLarge),
        ],
      ),
    );
  }
}
