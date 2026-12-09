import 'package:flutter/material.dart';

/// The approved ThumbTrace Purple/Indigo palette.
///
/// Bright brand colours ([accent], [success], [warning], [error]) are meant
/// for fills, icons, borders and indicators. For small text on light
/// backgrounds use the matching `…Text` shade, which meets WCAG AA contrast
/// (at least 4.5:1) on white and on [surface].
abstract final class AppColors {
  // ── Approved brand palette ────────────────────────────────────────────────
  static const primary = Color(0xFF6A5AE0);
  static const primaryLight = Color(0xFFE8E6FF);
  static const accent = Color(0xFF14B8A6);
  static const success = Color(0xFF22C55E);
  static const warning = Color(0xFFF59E0B);
  static const error = Color(0xFFEF4444);
  static const surface = Color(0xFFF8F9FC);

  // ── Accessible text shades (light backgrounds) ────────────────────────────
  /// Primary text on [primaryLight] or white (≈ 7:1 on white).
  static const primaryText = Color(0xFF4636B8);
  static const accentText = Color(0xFF0F766E);
  static const successText = Color(0xFF15803D);
  static const warningText = Color(0xFFB45309);
  static const errorText = Color(0xFFB91C1C);

  // ── Tinted backgrounds (light) ────────────────────────────────────────────
  static const accentLight = Color(0xFFE6F7F5);
  static const successLight = Color(0xFFEAF8EF);
  static const warningLight = Color(0xFFFFF6E5);
  static const errorLight = Color(0xFFFDECEC);

  // ── Neutrals (light) ──────────────────────────────────────────────────────
  static const card = Colors.white;
  static const border = Color(0xFFE6E8F0);
  static const textPrimary = Color(0xFF1B1D2A);
  static const textSecondary = Color(0xFF5B6075);
  static const textMuted = Color(0xFF6B7085);

  // ── Dark theme ────────────────────────────────────────────────────────────
  static const darkBackground = Color(0xFF111220);
  static const darkSurface = Color(0xFF181A2B);
  static const darkCard = Color(0xFF1E2034);
  static const darkBorder = Color(0xFF2E3150);
  static const darkPrimary = Color(0xFFA99FFF);
  static const darkPrimaryContainer = Color(0xFF2F2770);
  static const darkTextPrimary = Color(0xFFECEDF7);
  static const darkTextSecondary = Color(0xFFB4B7CC);

  /// Text shades for status colours on dark backgrounds.
  static const darkAccentText = Color(0xFF5EEAD4);
  static const darkSuccessText = Color(0xFF86EFAC);
  static const darkWarningText = Color(0xFFFCD34D);
  static const darkErrorText = Color(0xFFFCA5A5);
}
