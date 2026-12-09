import 'package:flutter/material.dart';

import '../core/services/auth_repository.dart';
import '../core/services/demo_sensor_service.dart';
import '../core/services/local_monitoring_session_repository.dart';
import '../core/services/merged_session_repository.dart';
import '../core/services/monitoring_session_repository.dart';
import '../core/services/session_sync_service.dart';
import '../core/services/supabase_service.dart';
import '../core/services/supabase_session_repository.dart';
import '../features/analytics/presentation/analytics_page.dart';
import '../features/device/presentation/device_page.dart';
import '../features/home/presentation/home_page.dart';
import '../features/monitoring/application/monitoring_controller.dart';
import '../features/monitoring/presentation/live_monitoring_page.dart';
import '../features/recommendations/presentation/recommendations_page.dart';
import '../features/sessions/presentation/sessions_page.dart';
import '../features/settings/application/settings_service.dart';
import '../features/settings/presentation/settings_page.dart';
import '../services/ble/ble_line_framer.dart';
import '../services/ble/ble_sensor_data_source.dart';
import '../services/ble/glove_hardware_config.dart';
import '../services/ble/thumbtrace_v1_decoder.dart';
import '../services/ble/ble_sensor_service.dart';

/// Every destination the shell can show.
///
/// The first five are the bottom-navigation tabs, in bar order. [device]
/// (glove connection) and [recommendations] are drill-in pages opened from
/// Home, Monitor, Sessions or Analytics.
enum AppSection {
  home,
  monitoring,
  sessions,
  analytics,
  settings,
  device,
  recommendations,
}

/// Root navigation shell.
///
/// Creates the [MonitoringSessionRepository] and [MonitoringController] once so that
/// a monitoring session survives navigation between tabs.
/// Automatically resolves [SupabaseMonitoringSessionRepository] when authenticated
/// or [LocalMonitoringSessionRepository] when running offline.
///
/// Primary navigation: Home · Monitor · Sessions · Analytics · Settings.
/// Device connection and Recommendations are drill-in pages: they show a
/// back button and keep the tab they were opened from highlighted.
class AppNavigationShell extends StatefulWidget {
  const AppNavigationShell({
    super.key,
    this.authRepository,
    this.onSignOut,
    this.repository,
    this.syncService,
    this.settingsService,
  });

  final AuthRepository? authRepository;
  final VoidCallback? onSignOut;
  final MonitoringSessionRepository? repository;
  final SessionSyncService? syncService;
  final SettingsService? settingsService;

  @override
  State<AppNavigationShell> createState() => _AppNavigationShellState();
}

class _AppNavigationShellState extends State<AppNavigationShell> {
  var _section = AppSection.home;

  // Shared services — outlive any individual page widget.
  late final MonitoringSessionRepository _repository;
  late final LocalMonitoringSessionRepository _localFallback;

  /// Cloud store created by this shell for signed-in users (owned here).
  SupabaseMonitoringSessionRepository? _cloudRepository;
  late final DemoSensorService _sensorService;
  late final MonitoringController _controller;
  SessionSyncService? _syncService;
  late final SettingsService _settingsService;
  bool _ownsSettings = false;
  late final BleSensorService _bleService;
  late final BleSensorDataSource _gloveSource;

  @override
  void initState() {
    super.initState();
    final local = LocalMonitoringSessionRepository();
    _localFallback = local;
    local.init();

    if (widget.repository != null) {
      _repository = widget.repository!;
    } else {
      final isAuth = widget.authRepository?.isAuthenticated ?? false;
      final isConfigured = SupabaseService.instance.isInitialized;
      if (isAuth && isConfigured) {
        final cloud = SupabaseMonitoringSessionRepository(
          client: SupabaseService.instance.clientOrNull,
          authRepository: widget.authRepository,
          localFallback: local,
        );
        _cloudRepository = cloud;
        // Pages see on-device and cloud sessions together.
        _repository = MergedSessionRepository(local: local, cloud: cloud);
      } else {
        _repository = local;
      }
    }

    if (widget.syncService != null) {
      _syncService = widget.syncService;
    } else {
      final cloudRepo = _cloudRepository ??
          SupabaseMonitoringSessionRepository(
              client: SupabaseService.instance.clientOrNull,
              authRepository: widget.authRepository,
              localFallback: _localFallback,
            );
      _syncService = SessionSyncService(
        localRepository: _localFallback,
        cloudRepository: cloudRepo,
        authRepository: widget.authRepository,
      );
    }

    if (widget.settingsService != null) {
      _settingsService = widget.settingsService!;
    } else {
      // Fallback for isolated use (e.g. tests). In the app, ThumbBiomechApp
      // supplies its shared instance via AuthGate.
      _settingsService = SettingsService(isInitialized: true);
      _ownsSettings = true;
    }

    _sensorService = DemoSensorService();
    _bleService = BleSensorService();
    // Hardware Mode source: protocol v1 (docs/ble_protocol/BLE_PROTOCOL_V1.md)
    // with newline framing. Readings are rejected until the glove reports
    // valid calibration and the MPU6050 flexion axis is configured.
    _gloveSource = BleSensorDataSource(
      bleService: _bleService,
      decoder: ThumbTraceV1Decoder(flexionAxis: kThumbFlexionGyroAxis),
      framer: BleLineFramer(),
    );
    _controller = MonitoringController(
      _sensorService,
      repository: _repository,
      fallbackRepository: _localFallback,
      settingsService: _settingsService,
      syncService: _syncService,
      authRepository: widget.authRepository,
      gloveSource: _gloveSource,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _gloveSource.dispose();
    _sensorService.dispose();
    _bleService.dispose();
    if (widget.syncService == null) {
      _syncService?.dispose();
    }
    _cloudRepository?.dispose();
    if (_repository is ChangeNotifier) {
      (_repository as ChangeNotifier).dispose();
    }
    if (_ownsSettings) {
      _settingsService.dispose();
    }
    super.dispose();
  }

  /// Bottom-navigation tabs, in bar order.
  static const _tabs = [
    AppSection.home,
    AppSection.monitoring,
    AppSection.sessions,
    AppSection.analytics,
    AppSection.settings,
  ];

  static bool _isTab(AppSection section) => _tabs.contains(section);

  /// Sections the user drilled in from, oldest first. Empty when the
  /// current section was reached directly from the bottom bar, so e.g.
  /// Home → session details → Analytics → back returns to Sessions, then
  /// Home.
  final List<AppSection> _history = [];

  /// Restores each tab's scroll position when the user comes back to it.
  final _pageStorage = PageStorageBucket();

  /// Session whose details Sessions should open on arrival.
  String? _pendingSessionId;

  /// Session Analytics / Recommendations should select on arrival.
  String? _focusSessionId;

  bool get _showsBackButton => _history.isNotEmpty;

  /// The highlighted tab: the current section if it is a tab, otherwise
  /// the tab the drill-in was opened from.
  int get _selectedTab {
    if (_isTab(_section)) return _tabs.indexOf(_section);
    for (final previous in _history.reversed) {
      if (_isTab(previous)) return _tabs.indexOf(previous);
    }
    return 0;
  }

  /// Bottom-bar selection: a fresh visit with no drill-in history.
  void _selectTab(AppSection section) => setState(() {
    _history.clear();
    _pendingSessionId = null;
    _focusSessionId = null;
    _section = section;
  });

  /// Opens [section] on top of the current one, with a back button.
  void _push(AppSection section) => setState(() {
    if (section == _section) return;
    _history
      ..remove(section)
      ..add(_section);
    _section = section;
  });

  /// Navigation requested by a page (e.g. Home quick links): tabs are
  /// selected directly, drill-in pages are pushed.
  void _selectSection(AppSection section) =>
      _isTab(section) ? _selectTab(section) : _push(section);

  void _openSession(String sessionId) {
    _pendingSessionId = sessionId;
    _push(AppSection.sessions);
  }

  void _openAnalytics(String sessionId) {
    _focusSessionId = sessionId;
    _push(AppSection.analytics);
  }

  void _openRecommendations(String sessionId) {
    _focusSessionId = sessionId;
    _push(AppSection.recommendations);
  }

  void _openDevice() => _push(AppSection.device);

  void _startMonitoring() => _selectTab(AppSection.monitoring);

  /// Back behaviour: a drill-in returns to where it was opened from; any
  /// other tab returns to Home.
  void _navigateBack() {
    if (_history.isNotEmpty) {
      setState(() => _section = _history.removeLast());
      return;
    }
    _selectTab(AppSection.home);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _section == AppSection.home && _history.isEmpty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _navigateBack();
    },
    child: _buildScaffold(context),
  );

  Widget _buildScaffold(BuildContext context) => Scaffold(
    appBar: _showsBackButton
        ? AppBar(
            toolbarHeight: 52,
            leading: BackButton(
              key: const Key('secondary_back_button'),
              onPressed: _navigateBack,
            ),
          )
        : null,
    body: PageStorage(
      bucket: _pageStorage,
      child: KeyedSubtree(
        key: ValueKey(_section),
        child: _buildSection(),
      ),
    ),
    bottomNavigationBar: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: NavigationBar(
        key: const Key('app_bottom_navigation'),
        selectedIndex: _selectedTab,
        onDestinationSelected: (index) => _selectTab(_tabs[index]),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.monitor_heart_outlined),
            selectedIcon: Icon(Icons.monitor_heart),
            label: 'Monitor',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history_rounded),
            label: 'Sessions',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights_rounded),
            label: 'Analytics',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    ),
  );

  Widget _buildSection() => switch (_section) {
    AppSection.home => HomePage(
        authRepository: widget.authRepository,
        repository: _repository,
        onNavigate: _selectSection,
        onOpenSession: _openSession,
        bleService: _bleService,
        controller: _controller,
      ),
    AppSection.monitoring => LiveMonitoringPage(
        controller: _controller,
        repository: _repository,
        bleService: _bleService,
        onViewSession: _openSession,
        onOpenDevice: _openDevice,
      ),
    AppSection.device => DevicePage(
        bleService: _bleService,
        hardwareSource: _gloveSource,
      ),
    AppSection.sessions => SessionsPage(
        repository: _repository,
        syncService: _syncService,
        initialSessionId: _pendingSessionId,
        // Consumed once; no rebuild needed.
        onInitialSessionHandled: () => _pendingSessionId = null,
        onOpenAnalytics: _openAnalytics,
        onOpenRecommendations: _openRecommendations,
        onStartMonitoring: _startMonitoring,
      ),
    AppSection.analytics => AnalyticsPage(
        repository: _repository,
        settingsService: _settingsService,
        initialSessionId: _focusSessionId,
        onStartMonitoring: _startMonitoring,
        onOpenRecommendations: _openRecommendations,
      ),
    AppSection.recommendations => RecommendationsPage(
        repository: _repository,
        settingsService: _settingsService,
        initialSessionId: _focusSessionId,
        onStartMonitoring: _startMonitoring,
      ),
    AppSection.settings => SettingsPage(
        authRepository: widget.authRepository,
        onSignOut: widget.onSignOut,
        settingsService: _settingsService,
        repository: _repository,
        syncService: _syncService,
        usesSimulatedData: _controller.usesSimulatedData,
        bleService: _bleService,
        onOpenDevice: _openDevice,
      ),
  };
}
