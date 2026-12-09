import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Semantic tones used by pills, banners and indicators.
enum AppTone { neutral, primary, accent, success, warning, error }

/// Foreground / background / border triple for one [AppTone].
@immutable
class ToneColors {
  const ToneColors({
    required this.foreground,
    required this.background,
    required this.border,
    required this.indicator,
  });

  /// Text and icon colour. Always readable on [background].
  final Color foreground;
  final Color background;
  final Color border;

  /// Saturated brand colour for dots, bars and progress fills.
  final Color indicator;
}

/// Theme extension giving every screen the same status colours, with text
/// shades chosen for contrast in both light and dark themes.
@immutable
class AppStatusColors extends ThemeExtension<AppStatusColors> {
  const AppStatusColors({required this.tones});

  final Map<AppTone, ToneColors> tones;

  ToneColors of(AppTone tone) => tones[tone]!;

  static AppStatusColors resolve(BuildContext context) =>
      Theme.of(context).extension<AppStatusColors>() ?? light;

  static const light = AppStatusColors(tones: {
    AppTone.neutral: ToneColors(
      foreground: AppColors.textSecondary,
      background: Color(0xFFF1F2F7),
      border: AppColors.border,
      indicator: Color(0xFF9CA0B5),
    ),
    AppTone.primary: ToneColors(
      foreground: AppColors.primaryText,
      background: AppColors.primaryLight,
      border: Color(0xFFCFCAFB),
      indicator: AppColors.primary,
    ),
    AppTone.accent: ToneColors(
      foreground: AppColors.accentText,
      background: AppColors.accentLight,
      border: Color(0xFFB4E9E2),
      indicator: AppColors.accent,
    ),
    AppTone.success: ToneColors(
      foreground: AppColors.successText,
      background: AppColors.successLight,
      border: Color(0xFFBBEBCB),
      indicator: AppColors.success,
    ),
    AppTone.warning: ToneColors(
      foreground: AppColors.warningText,
      background: AppColors.warningLight,
      border: Color(0xFFF8D9A0),
      indicator: AppColors.warning,
    ),
    AppTone.error: ToneColors(
      foreground: AppColors.errorText,
      background: AppColors.errorLight,
      border: Color(0xFFF7C4C4),
      indicator: AppColors.error,
    ),
  });

  static const dark = AppStatusColors(tones: {
    AppTone.neutral: ToneColors(
      foreground: AppColors.darkTextSecondary,
      background: Color(0xFF262940),
      border: AppColors.darkBorder,
      indicator: Color(0xFF7C80A0),
    ),
    AppTone.primary: ToneColors(
      foreground: AppColors.darkPrimary,
      background: AppColors.darkPrimaryContainer,
      border: Color(0xFF453C99),
      indicator: AppColors.darkPrimary,
    ),
    AppTone.accent: ToneColors(
      foreground: AppColors.darkAccentText,
      background: Color(0xFF123B38),
      border: Color(0xFF1D5C56),
      indicator: AppColors.accent,
    ),
    AppTone.success: ToneColors(
      foreground: AppColors.darkSuccessText,
      background: Color(0xFF15361F),
      border: Color(0xFF225C33),
      indicator: AppColors.success,
    ),
    AppTone.warning: ToneColors(
      foreground: AppColors.darkWarningText,
      background: Color(0xFF3D2E0D),
      border: Color(0xFF6B5014),
      indicator: AppColors.warning,
    ),
    AppTone.error: ToneColors(
      foreground: AppColors.darkErrorText,
      background: Color(0xFF3F1A1A),
      border: Color(0xFF6E2A2A),
      indicator: AppColors.error,
    ),
  });

  @override
  AppStatusColors copyWith({Map<AppTone, ToneColors>? tones}) =>
      AppStatusColors(tones: tones ?? this.tones);

  @override
  AppStatusColors lerp(ThemeExtension<AppStatusColors>? other, double t) {
    if (other is! AppStatusColors) return this;
    return t < 0.5 ? this : other;
  }
}

/// Convenience accessor: `context.tone(AppTone.success)`.
extension AppToneContext on BuildContext {
  ToneColors tone(AppTone tone) => AppStatusColors.resolve(this).of(tone);
}
