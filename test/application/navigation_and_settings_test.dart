import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumb_biomech_monitor_glove/application/thumb_biomech_app.dart';
import 'package:thumb_biomech_monitor_glove/features/settings/application/settings_service.dart';

void main() {
  late SettingsService settingsService;

  setUp(() {
    // In-memory instance: no disk persistence during tests.
    settingsService = SettingsService(isInitialized: true);
  });

  tearDown(() => settingsService.dispose());

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ThumbBiomechApp(initialDemoMode: true, settingsService: settingsService),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  int selectedTab(WidgetTester tester) =>
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  /// Taps a bottom-navigation destination by its label.
  Future<void> tapTab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    ));
    await settle(tester);
  }

  group('Five-tab navigation', () {
    testWidgets('bottom bar has Home, Monitor, Sessions, Analytics, Settings',
        (tester) async {
      await pumpApp(tester);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(
        bar.destinations
            .map((d) => (d as NavigationDestination).label)
            .toList(),
        ['Home', 'Monitor', 'Sessions', 'Analytics', 'Settings'],
      );
      // Device connection is not a bottom-navigation destination.
      expect(
        find.descendant(
            of: find.byType(NavigationBar), matching: find.text('Connect')),
        findsNothing,
      );
    });

    testWidgets('primary tabs never show the secondary back button', (tester) async {
      await pumpApp(tester);
      for (final (label, index) in [
        ('Monitor', 1),
        ('Sessions', 2),
        ('Analytics', 3),
        ('Settings', 4),
        ('Home', 0),
      ]) {
        await tapTab(tester, label);
        expect(selectedTab(tester), index);
        expect(find.byKey(const Key('secondary_back_button')), findsNothing);
      }
    });

    testWidgets('Home quick links select the Sessions and Analytics tabs',
        (tester) async {
      await pumpApp(tester);

      await tapKey(tester, 'home_quick_sessions');
      expect(selectedTab(tester), 2);
      expect(find.byKey(const Key('secondary_back_button')), findsNothing);
      expect(find.text('No completed sessions yet'), findsOneWidget);

      await tapTab(tester, 'Home');
      await tapKey(tester, 'home_quick_analytics');
      expect(selectedTab(tester), 3);
      expect(find.byKey(const Key('secondary_back_button')), findsNothing);
      expect(find.text('No Analytics Available'), findsOneWidget);
    });
  });

  group('Drill-in navigation', () {
    testWidgets('drill-in pages show a back button and keep Home highlighted',
        (tester) async {
      await pumpApp(tester);
      expect(find.byKey(const Key('secondary_back_button')), findsNothing);

      for (final key in ['home_quick_recommendations', 'home_device_button']) {
        await tapKey(tester, key);

        expect(find.byKey(const Key('secondary_back_button')), findsOneWidget,
            reason: '$key should open a page with back navigation');
        expect(selectedTab(tester), 0,
            reason: '$key was opened from Home, so Home stays highlighted');

        await tester.tap(find.byKey(const Key('secondary_back_button')));
        await settle(tester);

        expect(find.textContaining('Hello,'), findsOneWidget);
        expect(find.byKey(const Key('secondary_back_button')), findsNothing);
        expect(selectedTab(tester), 0);
      }
    });

    testWidgets('device connection opened from Monitor returns to Monitor',
        (tester) async {
      await pumpApp(tester);
      await tapTab(tester, 'Monitor');
      await tapKey(tester, 'monitor_open_device_button');

      expect(find.byKey(const Key('secondary_back_button')), findsOneWidget);
      expect(selectedTab(tester), 1);
      expect(find.text('Not connected'), findsOneWidget);

      await tester.tap(find.byKey(const Key('secondary_back_button')));
      await settle(tester);
      expect(find.text('Live Monitoring'), findsOneWidget);
      expect(selectedTab(tester), 1);
    });

    testWidgets('system back on a drill-in page returns to Home instead of exiting',
        (tester) async {
      await pumpApp(tester);
      await tapKey(tester, 'home_quick_recommendations');
      expect(find.byKey(const Key('secondary_back_button')), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settle(tester);

      expect(find.textContaining('Hello,'), findsOneWidget);
      expect(selectedTab(tester), 0);
    });

    testWidgets('system back on a non-Home primary tab returns to Home', (tester) async {
      await pumpApp(tester);

      await tapTab(tester, 'Monitor');
      expect(selectedTab(tester), 1);

      await tester.binding.handlePopRoute();
      await settle(tester);

      expect(find.textContaining('Hello,'), findsOneWidget);
      expect(selectedTab(tester), 0);
    });
  });

  group('Shared SettingsService', () {
    testWidgets('theme selected in Settings is applied to MaterialApp', (tester) async {
      await pumpApp(tester);
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system,
      );

      await tester.tap(find.text('Settings'));
      await settle(tester);

      final darkSegment = find.text('Dark');
      await tester.ensureVisible(darkSegment);
      await tester.tap(darkSegment);
      await settle(tester);

      // The app-level instance received the change (single shared service)…
      expect(settingsService.settings.themeMode, ThemeMode.dark);
      // …and MaterialApp rebuilt with it.
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
    });

    testWidgets('Settings page reflects changes made to the app-level service',
        (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Settings'));
      await settle(tester);

      await settingsService.updateForceThreshold(7.5);
      await settle(tester);

      expect(find.text('7.5 N'), findsOneWidget);
    });
  });
}
