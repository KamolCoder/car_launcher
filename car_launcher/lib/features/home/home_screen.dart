import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/app_background.dart';
import '../../core/widgets/panel.dart';
import '../car/car_alert.dart';
import '../dock/dock.dart';
import '../dock/dock_config.dart';
import '../health/health_page.dart';
import '../journal/journal_page.dart';
import '../music/music_panel.dart';
import '../obd/obd_dashboard.dart';
import '../setup/setup_screen.dart';
import '../weather/weather.dart';
import 'eco_bar.dart';
import 'fuel_column.dart';
import 'home_cards.dart';
import 'accu_overlay.dart';
import 'overspeed_overlay.dart';
import 'sport/sport_home.dart';
import 'status_bar.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with WidgetsBindingObserver {
  /// Below this width (dp) the split-screen layout is used.
  static const _compactWidth = 900.0;

  bool _setupOk = true;
  final _pages = PageController();
  int _page = 0;
  StreamSubscription<int>? _voicePages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkSetup();
    DockConfig.instance.load();
    _voicePages = NativeBridge.voicePages().listen((page) {
      if (_pages.hasClients) _goToPage(page.clamp(0, 3));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voicePages?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _checkSetup();
    }
  }

  Future<void> _checkSetup() async {
    final results = await Future.wait([
      NativeBridge.hasNotificationAccess(),
      NativeBridge.hasOverlayPermission(),
    ]);
    if (mounted) setState(() => _setupOk = results.every((ok) => ok));
  }

  Future<void> _openSetup() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SetupScreen()));
    await _checkSetup();
  }

  void _openJournal(int tab) {
    journalTab.value = tab;
    _goToPage(3);
  }

  void _goToPage(int page) => _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );

  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(isDashboardProvider).when(
          data: (v) => v,
          loading: () => false,
          error: (_, __) => false,
        );
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );

    // Launcher: back button must not close it
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: AppBackground(
          glowColor: alertColor(carAlert(obd)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < _compactWidth;
                    final gap = compact ? 14.0 : 20.0;
                    return Padding(
                      padding: EdgeInsets.all(gap),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SideDock(page: _page, onPage: _goToPage, onSettings: _openSetup, dashboard: dashboard),
                          SizedBox(width: gap),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (!_setupOk) ...[
                                  _SetupBanner(onTap: _openSetup),
                                  SizedBox(height: gap),
                                ],
                                // Swipe left: home -> instruments (OBD)
                                Expanded(
                                  child: PageView(
                                    controller: _pages,
                                    onPageChanged: (i) => setState(() => _page = i),
                                    children: [
                                      _home(compact, gap),
                                      _titled(
                                        compact,
                                        gap,
                                        ObdDashboard(compact: compact, bottom: _carCards(compact, gap)),
                                      ),
                                      _titled(compact, gap, const HealthPage()),
                                      const JournalPage(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              // Red glow when speeding (any page)
              const OverspeedOverlay(),
              // Car battery draining with the engine off (on top: the driver must see it)
              const AccuOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  /// Page with the status bar on top.
  Widget _titled(bool compact, double gap, Widget child) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatusBar(compact: compact),
          SizedBox(height: gap),
          Expanded(child: child),
        ],
      );

  /// Home page in the theme chosen in the settings.
  Widget _home(bool compact, double gap) {
    final theme = ref.watch(carSettingsProvider).when(
          data: (s) => s.homeTheme,
          loading: () => HomeTheme.classic,
          error: (_, __) => HomeTheme.classic,
        );
    if (theme == HomeTheme.sport) return SportHome(compact: compact, gap: gap);
    return compact ? _compactHome(gap) : _wideHome(gap);
  }

  /// Full screen: big music | big speed + driving style | narrow fuel gauge.
  Widget _wideHome(double gap) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StatusBar(quickStrip: true),
          SizedBox(height: gap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Expanded(flex: 11, child: MusicPanel()),
                SizedBox(width: gap),
                Expanded(
                  flex: 9,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Expanded(child: SpeedCard()),
                      SizedBox(height: gap),
                      const EcoBar(),
                    ],
                  ),
                ),
                SizedBox(width: gap),
                FuelColumn(onTap: () => _openJournal(JournalTabs.fuel)),
              ],
            ),
          ),
        ],
      );

  /// Split screen: music on top, speed + driving style below; narrow fuel gauge on the right.
  Widget _compactHome(double gap) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StatusBar(compact: true, quickStrip: true),
          SizedBox(height: gap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Expanded(flex: 3, child: MusicPanel(compact: true)),
                      SizedBox(height: gap),
                      const Expanded(flex: 2, child: SpeedCard()),
                      SizedBox(height: gap),
                      const EcoBar(),
                    ],
                  ),
                ),
                SizedBox(width: gap),
                FuelColumn(compact: true, onTap: () => _openJournal(JournalTabs.fuel)),
              ],
            ),
          ),
        ],
      );

  /// "Авто" page bottom row: small car | weather | today | since refuel | oil + odometer.
  /// Split screen keeps only the logbook cards (weather is in the status bar anyway).
  Widget _carCards(bool compact, double gap) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact) ...[
            Expanded(flex: 4, child: CarMiniCard(onTap: () => _goToPage(2))),
            SizedBox(width: gap),
            Expanded(flex: 4, child: Panel(padding: const EdgeInsets.all(16), child: WeatherPanel(compact: true))),
            SizedBox(width: gap),
          ],
          Expanded(flex: 3, child: TodayCard(onTap: () => _openJournal(JournalTabs.mileage))),
          SizedBox(width: gap),
          Expanded(flex: 3, child: RefuelCard(onTap: () => _openJournal(JournalTabs.fuel))),
          SizedBox(width: gap),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: OilLine(onTap: () => _openJournal(JournalTabs.service))),
                SizedBox(height: gap / 2),
                Expanded(child: OdometerLine(onTap: () => _openJournal(JournalTabs.mileage))),
              ],
            ),
          ),
        ],
      );
}

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.warning,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.black, size: 32),
              SizedBox(width: 16),
              Expanded(
                child: Text(
                  'Не все разрешения выданы — автозапуск и управление музыкой могут не работать',
                  style: TextStyle(color: Colors.black, fontSize: 22, fontWeight: FontWeight.w600),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: Colors.black, size: 36),
            ],
          ),
        ),
      ),
    );
  }
}
