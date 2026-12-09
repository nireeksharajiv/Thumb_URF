import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumb_biomech_monitor_glove/core/models/monitoring_session.dart';
import 'package:thumb_biomech_monitor_glove/core/services/session_repository.dart';
import 'package:thumb_biomech_monitor_glove/core/theme/app_theme.dart';
import 'package:thumb_biomech_monitor_glove/core/widgets/app_ui.dart';
import 'package:thumb_biomech_monitor_glove/features/analytics/presentation/widgets/session_comparison_card.dart';
import 'package:thumb_biomech_monitor_glove/features/home/presentation/home_page.dart';
import 'package:thumb_biomech_monitor_glove/features/settings/application/settings_service.dart';
import 'package:thumb_biomech_monitor_glove/features/settings/presentation/settings_page.dart';

MonitoringSession _session(
  String id, {
  required DateTime start,
  Duration length = const Duration(minutes: 2),
  int movements = 6,
  SessionDataSource source = SessionDataSource.demo,
}) =>
    MonitoringSession(
      id: id,
      startTime: start,
      endTime: start.add(length),
      movementCount: movements,
      averageIpAngle: 20,
      maximumIpAngle: 40,
      averageMcpAngle: 15,
      maximumMcpAngle: 30,
      averageForce: 1.5,
      peakForce: 3.2,
      averageAngularVelocity: 12,
      averageMotionMagnitude: 0.3,
      dataSource: source,
    );

double _luminance(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Widget _app(Widget child, {ThemeData? theme}) => MaterialApp(
      theme: theme ?? AppTheme.light,
      home: Scaffold(body: child),
    );

void main() {
  group('Theme foundation', () {
    test('uses the approved Purple/Indigo palette', () {
      expect(AppColors.primary, const Color(0xFF6A5AE0));
      expect(AppColors.primaryLight, const Color(0xFFE8E6FF));
      expect(AppColors.accent, const Color(0xFF14B8A6));
      expect(AppColors.success, const Color(0xFF22C55E));
      expect(AppColors.warning, const Color(0xFFF59E0B));
      expect(AppColors.error, const Color(0xFFEF4444));
      expect(AppColors.surface, const Color(0xFFF8F9FC));

      expect(AppTheme.light.colorScheme.primary, AppColors.primary);
      expect(AppTheme.light.scaffoldBackgroundColor, AppColors.surface);
      expect(AppTheme.light.extension<AppStatusColors>(), isNotNull);
      expect(AppTheme.dark.extension<AppStatusColors>(), isNotNull);
    });

    test('status text shades meet WCAG AA (4.5:1) on their backgrounds', () {
      for (final theme in [AppStatusColors.light, AppStatusColors.dark]) {
        for (final tone in AppTone.values) {
          final c = theme.of(tone);
          expect(_contrast(c.foreground, c.background), greaterThanOrEqualTo(4.5),
              reason: '$tone foreground on its background');
        }
      }
      // Light text shades are also readable directly on white.
      for (final c in [
        AppColors.primaryText,
        AppColors.accentText,
        AppColors.successText,
        AppColors.warningText,
        AppColors.errorText,
      ]) {
        expect(_contrast(c, Colors.white), greaterThanOrEqualTo(4.5));
      }
    });

    test('bright accent colours are not used as small text on white', () {
      // Documents why the …Text shades exist: the raw brand colours fail AA.
      expect(_contrast(AppColors.accent, Colors.white), lessThan(4.5));
      expect(_contrast(AppColors.warning, Colors.white), lessThan(4.5));
    });
  });

  group('Shared components', () {
    testWidgets('SourceBadge distinguishes Demo and Glove', (tester) async {
      await tester.pumpWidget(_app(const Column(children: [
        SourceBadge(isSimulated: true),
        SourceBadge(isSimulated: false),
      ])));
      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('Glove'), findsOneWidget);
      expect(find.byIcon(Icons.science_outlined), findsOneWidget);
      expect(find.byIcon(Icons.sensors), findsOneWidget);
    });

    testWidgets('components render in the dark theme', (tester) async {
      await tester.pumpWidget(_app(
        const Column(children: [
          StatusPill(label: 'Synced', tone: AppTone.success, showDot: true),
          MetricTile(label: 'Movements', value: '12'),
          ToneBanner(message: 'Notice', title: 'Title', tone: AppTone.warning),
        ]),
        theme: AppTheme.dark,
      ));
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('Title'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Session comparison', () {
    final t0 = DateTime(2026, 11, 1, 9); // local, so the bar label is 01/11 in any time zone
    final sessions = [
      _session('a', start: t0, source: SessionDataSource.hardware),
      _session('b', start: t0.add(const Duration(days: 1))),
      // Zero active time: frequency is unavailable, never shown as 0.
      _session('c', start: t0.add(const Duration(days: 2)),
          length: Duration.zero, movements: 0),
    ];

    testWidgets('labels demo and glove sessions and reports selection',
        (tester) async {
      String? selected;
      await tester.pumpWidget(_app(SingleChildScrollView(
        child: SessionComparisonCard(
          sessions: sessions,
          selectedSessionId: 'c',
          onSelected: (id) => selected = id,
        ),
      )));

      expect(find.text('Glove session'), findsOneWidget);
      expect(find.text('Demo session (simulated data)'), findsOneWidget);
      expect(find.textContaining('—'), findsOneWidget,
          reason: 'unavailable frequency is labelled, not zero');

      await tester.tap(find.bySemanticsLabel(RegExp('Session 01/11')));
      expect(selected, 'a');
    });

    testWidgets('switching metric shows the stored peak force', (tester) async {
      await tester.pumpWidget(_app(SingleChildScrollView(
        child: SessionComparisonCard(
          sessions: sessions,
          selectedSessionId: 'b',
        ),
      )));
      await tester.tap(find.byKey(const Key('comparison_metric_peakForce')));
      await tester.pump();
      expect(find.textContaining('3.20 N'), findsOneWidget);
    });
  });

  group('Home', () {
    testWidgets('shows a usage overview that separates demo and glove sessions',
        (tester) async {
      final now = DateTime.now().toUtc();
      final repo = SessionRepository()
        ..add(_session('g', start: now.subtract(const Duration(hours: 2)),
            source: SessionDataSource.hardware))
        ..add(_session('d', start: now.subtract(const Duration(hours: 1))));

      await tester.pumpWidget(_app(HomePage(repository: repo)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final overview = find.byKey(const Key('home_usage_overview'));
      await tester.ensureVisible(overview);
      expect(overview, findsOneWidget);
      expect(find.text('1 glove session'), findsOneWidget);
      expect(find.text('1 demo session (simulated)'), findsOneWidget);
      // Latest session is the demo one and is badged as such.
      expect(find.text('Demo'), findsOneWidget);
    });
  });

  group('Settings', () {
    testWidgets('links to the glove connection page', (tester) async {
      final settings = SettingsService(isInitialized: true);
      var opened = 0;
      await tester.pumpWidget(_app(SettingsPage(
        settingsService: settings,
        onOpenDevice: () => opened++,
      )));
      await tester.pump();

      final button = find.byKey(const Key('settings_open_device_button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      expect(opened, 1);

      await tester.pumpWidget(const SizedBox());
      settings.dispose();
    });
  });
}
