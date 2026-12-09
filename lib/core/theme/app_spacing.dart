import 'package:flutter/widgets.dart';

/// Spacing scale (4-pt grid) used for padding and gaps across the app.
abstract final class AppSpacing {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 24.0;
  static const xxl = 32.0;

  /// Horizontal page gutter.
  static const page = 20.0;

  /// Default page padding for scrollable screens.
  static const pagePadding = EdgeInsets.fromLTRB(page, md, page, xl);

  /// Inner padding of a standard card.
  static const cardPadding = EdgeInsets.all(md);

  /// Max content width so tablets and large phones keep readable lines.
  static const maxContentWidth = 720.0;

  static const gapXxs = SizedBox(height: xxs, width: xxs);
  static const gapXs = SizedBox(height: xs, width: xs);
  static const gapSm = SizedBox(height: sm, width: sm);
  static const gapMd = SizedBox(height: md, width: md);
  static const gapLg = SizedBox(height: lg, width: lg);
  static const gapXl = SizedBox(height: xl, width: xl);
}

/// Corner radii.
abstract final class AppRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const pill = 999.0;

  static final small = BorderRadius.circular(sm);
  static final medium = BorderRadius.circular(md);
  static final large = BorderRadius.circular(lg);
  static final card = BorderRadius.circular(xl);
}
