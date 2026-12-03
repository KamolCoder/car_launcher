import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';

/// Vertical icon dock on the left. Top items switch launcher pages, the rest open apps.
class SideDock extends StatelessWidget {
  const SideDock({
    super.key,
    required this.page,
    required this.onPage,
    required this.onSettings,
    this.dashboard = false,
  });

  /// Current PageView page (0 = home, 1 = car, 2 = instruments, 3 = car health, 4 = journal).
  final int page;
  final ValueChanged<int> onPage;
  final VoidCallback onSettings;

  /// Running in DashboardActivity (split screen): "full screen" instead of apps that would cover it.
  final bool dashboard;

  static const width = 96.0;

  Future<void> _openNavigator(BuildContext context) async {
    final ok = await NativeBridge.openSplit(AppConfig.yandexNavigator);
    if (!ok && context.mounted) _notInstalled(context, 'Яндекс Навигатор');
  }

  Future<void> _launch(BuildContext context, String packageName, String label) async {
    final ok = await NativeBridge.launchApp(packageName);
    if (!ok && context.mounted) _notInstalled(context, label);
  }

  void _notInstalled(BuildContext context, String label) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label не установлено', style: const TextStyle(fontSize: 20))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final apps = <_DockItem>[
      _DockItem(Icons.navigation_rounded, 'Навигатор', () => _openNavigator(context)),
      if (dashboard)
        const _DockItem(Icons.fullscreen_rounded, 'Полный экран', NativeBridge.exitSplit)
      else ...[
        _DockItem(Icons.map_rounded, 'Карты', () => _launch(context, AppConfig.yandexMaps, 'Яндекс Карты')),
        _DockItem(
          Icons.music_note_rounded,
          'Музыка',
          () => _launch(context, AppConfig.yandexMusic, 'Яндекс Музыка'),
        ),
      ],
      _DockItem(Icons.smart_display_rounded, 'YouTube', () => _launch(context, AppConfig.youtube, 'YouTube')),
    ];

    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: AppColors.glassBorder),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.glassHighlight, AppColors.glass],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Shrink buttons on short screens (split screen in portrait etc.)
          final itemCount = 5 + apps.length + 2;
          final size = ((box.maxHeight - 40) / itemCount).clamp(52.0, 72.0);
          return Column(
            children: [
              _DockButton(
                item: _DockItem(Icons.home_rounded, 'Главная', () => onPage(0)),
                active: page == 0,
                size: size,
              ),
              _DockButton(
                item: _DockItem(Icons.directions_car_rounded, 'Авто', () => onPage(1)),
                active: page == 1,
                size: size,
              ),
              _DockButton(
                item: _DockItem(Icons.speed_rounded, 'Приборы', () => onPage(2)),
                active: page == 2,
                size: size,
              ),
              _DockButton(
                item: _DockItem(Icons.monitor_heart_rounded, 'Состояние', () => onPage(3)),
                active: page == 3,
                size: size,
              ),
              _DockButton(
                item: _DockItem(Icons.insights_rounded, 'Журнал', () => onPage(4)),
                active: page == 4,
                size: size,
              ),
              const _DockDivider(),
              for (final item in apps) _DockButton(item: item, size: size),
              const Spacer(),
              _DockButton(item: const _DockItem(Icons.mic_rounded, 'Голос', NativeBridge.startVoice), size: size),
              _DockButton(item: _DockItem(Icons.settings_rounded, 'Настройки', onSettings), size: size),
            ],
          );
        },
      ),
    );
  }
}

class _DockItem {
  const _DockItem(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

class _DockDivider extends StatelessWidget {
  const _DockDivider();

  @override
  Widget build(BuildContext context) => Container(
        width: 32,
        height: 1,
        margin: const EdgeInsets.symmetric(vertical: 10),
        color: AppColors.glassBorder,
      );
}

class _DockButton extends StatelessWidget {
  const _DockButton({required this.item, required this.size, this.active = false});

  final _DockItem item;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Tooltip(
        message: item.label,
        child: Semantics(
          button: true,
          label: item.label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.lightImpact();
              item.onTap();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(size * 0.32),
                color: active ? AppColors.accent.withValues(alpha: 0.16) : Colors.transparent,
                boxShadow: [
                  if (active) BoxShadow(color: AppColors.accent.withValues(alpha: 0.25), blurRadius: 20),
                ],
              ),
              child: Icon(
                item.icon,
                size: size * 0.48,
                color: active ? AppColors.accent : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
