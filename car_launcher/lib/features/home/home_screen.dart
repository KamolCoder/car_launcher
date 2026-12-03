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
import 'home_cards.dart';
import 'overspeed_overlay.dart';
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
      if (_pages.hasClients) _goToPage(page.clamp(0, 4));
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
    _goToPage(4);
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
                                      compact ? _compactHome(gap) : _wideHome(gap),
                                      _titled(compact, gap, _carPage(compact, gap)),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          StatusBar(compact: compact),
                                          SizedBox(height: gap),
                                          Expanded(child: ObdDashboard(compact: compact)),
                                        ],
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

  /// Full screen: big music | big speed + driving style.
  Widget _wideHome(double gap) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StatusBar(),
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
              ],
            ),
          ),
        ],
      );

  /// Split screen: music on top, speed + driving style below.
  Widget _compactHome(double gap) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StatusBar(compact: true),
          SizedBox(height: gap),
          const Expanded(flex: 3, child: MusicPanel(compact: true)),
          SizedBox(height: gap),
          const Expanded(flex: 2, child: SpeedCard()),
          SizedBox(height: gap),
          const EcoBar(),
        ],
      );

  /// "Авто": car with key readings on top; weather and logbook cards below.
  Widget _carPage(bool compact, double gap) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Expanded(flex: 5, child: Panel(padding: EdgeInsets.all(20), child: CarStage())),
          SizedBox(height: gap),
          Expanded(
            flex: 2,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 2, child: Panel(padding: const EdgeInsets.all(20), child: WeatherPanel(compact: compact))),
                SizedBox(width: gap),
                Expanded(child: TodayCard(onTap: () => _openJournal(JournalTabs.mileage))),
                SizedBox(width: gap),
                Expanded(child: RefuelCard(onTap: () => _openJournal(JournalTabs.fuel))),
                if (!compact) ...[
                  SizedBox(width: gap),
                  Expanded(child: OilCard(onTap: () => _openJournal(JournalTabs.service))),
                ],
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
