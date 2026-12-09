import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumb_biomech_monitor_glove/application/thumb_biomech_app.dart';

void main() {
  /// Helper: pump the widget tree after creating it.
  ///
  /// Uses pump+Duration instead of pumpAndSettle to avoid timeouts caused by
  /// the async [HomePage._loadLatestSession] SharedPreferences I/O cycle.
  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('home page shows ThumbTrace brand and research quick-access', (tester) async {
    await tester.pumpWidget(const ThumbBiomechApp(initialDemoMode: true));
    await pumpApp(tester);

    // Brand heading visible on Home.
    expect(find.text('ThumbTrace'), findsWidgets);
    // Tagline visible.
    expect(find.text('Biomechanical Thumb Monitoring'), findsWidgets);
    // Greeting shown — plain Text widget contains 'Hello,'.
    expect(find.textContaining('Hello,'), findsOneWidget);
    // Research notice visible.
    expect(
      find.text(
        'Research prototype for biomechanical monitoring. Not a diagnostic tool.',
      ),
      findsOneWidget,
    );
  });

  Future<void> tapTab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('reaches every primary navigation section', (tester) async {
    await tester.pumpWidget(const ThumbBiomechApp(initialDemoMode: true));
    await pumpApp(tester);

    // ── Monitor ──────────────────────────────────────────────────────────────
    await tapTab(tester, 'Monitor');
    expect(find.text('Live Monitoring'), findsOneWidget);

    // ── Sessions ─────────────────────────────────────────────────────────────
    await tapTab(tester, 'Sessions');
    expect(find.text('No completed sessions yet'), findsOneWidget);

    // ── Analytics ────────────────────────────────────────────────────────────
    await tapTab(tester, 'Analytics');
    expect(find.text('No Analytics Available'), findsOneWidget);

    // ── Settings ─────────────────────────────────────────────────────────────
    await tapTab(tester, 'Settings');
    expect(find.text('Monitoring preferences'), findsOneWidget);

    // ── Home ─────────────────────────────────────────────────────────────────
    await tapTab(tester, 'Home');
    expect(find.textContaining('Hello,'), findsOneWidget);
  });

  testWidgets('device connection and research pages reachable from Home', (tester) async {
    await tester.pumpWidget(const ThumbBiomechApp(initialDemoMode: true));
    await pumpApp(tester);

    Future<void> tapKey(String key) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Device connection (no longer a bottom-navigation tab).
    await tapKey('home_device_button');
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.byKey(const Key('secondary_back_button')), findsOneWidget);

    await tapTab(tester, 'Home');
    await tapKey('home_quick_sessions');
    expect(find.text('No completed sessions yet'), findsOneWidget);

    await tapTab(tester, 'Home');
    await tapKey('home_quick_analytics');
    expect(find.text('No Analytics Available'), findsOneWidget);

    await tapTab(tester, 'Home');
    await tapKey('home_quick_recommendations');
    expect(find.text('No Recommendations Available'), findsOneWidget);
  });
}
