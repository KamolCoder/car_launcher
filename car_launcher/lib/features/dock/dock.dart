import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';
import 'dock_config.dart';

/// Vertical icon dock on the left: «Главная», the user's items (Settings → Кнопки слева), «Настройки».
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

  void _tap(BuildContext context, String id) {
    final app = AppDockItem.parse(id);
    if (app != null) {
      _launch(context, app.package, app.label);
      return;
    }
    final builtin = builtinDockItem(id);
    if (builtin?.page != null) {
      onPage(builtin!.page!);
      return;
    }
    switch (id) {
      case 'navigator':
        _openNavigator(context);
      case 'music':
        _launch(context, AppConfig.yandexMusic, 'Яндекс Музыка');
      case 'youtube':
        _launch(context, AppConfig.youtube, 'YouTube');
      case 'voice':
        NativeBridge.startVoice();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DockConfig.instance,
      builder: (context, _) {
        final ids = DockConfig.instance.items;
        final items = <_DockItem>[
          for (final id in ids)
            // Split screen: Music would cover the dashboard, so it turns into «Полный экран».
            if (dashboard && id == 'music')
              const _DockItem(label: 'Полный экран', icon: Icons.fullscreen_rounded, onTap: NativeBridge.exitSplit)
            else
              _DockItem(
                label: dockItemLabel(id),
                icon: builtinDockItem(id)?.icon,
                package: AppDockItem.parse(id)?.package,
                page: builtinDockItem(id)?.page,
                onTap: () => _tap(context, id),
              ),
          if (dashboard && !ids.contains('music'))
            const _DockItem(label: 'Полный экран', icon: Icons.fullscreen_rounded, onTap: NativeBridge.exitSplit),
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
              // Home + items + settings; buttons shrink on short screens, the middle scrolls if still too many.
              final count = items.length + 2;
              final size = ((box.maxHeight - 40) / count).clamp(52.0, 72.0);
              return Column(
                children: [
                  _DockButton(
                    item: _DockItem(label: 'Главная', icon: Icons.home_rounded, onTap: () => onPage(0)),
                    active: page == 0,
                    size: size,
                  ),
                  const _DockDivider(),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          for (final item in items)
                            _DockButton(item: item, size: size, active: item.page != null && item.page == page),
                        ],
                      ),
                    ),
                  ),
                  _DockButton(
                    item: _DockItem(label: 'Настройки', icon: Icons.settings_rounded, onTap: onSettings),
                    size: size,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _DockItem {
  const _DockItem({required this.label, required this.onTap, this.icon, this.package, this.page});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// Installed app: its own icon is shown instead of [icon].
  final String? package;

  /// Launcher page this button opens (highlighted while it is shown).
  final int? page;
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
              child: Center(
                child: item.package != null
                    ? AppIcon(item.package!, size: size * 0.6)
                    : Icon(
                        item.icon ?? Icons.apps_rounded,
                        size: size * 0.48,
                        color: active ? AppColors.accent : AppColors.textSecondary,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
