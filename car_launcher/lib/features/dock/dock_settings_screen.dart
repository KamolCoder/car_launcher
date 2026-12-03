import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import 'dock_config.dart';

/// Settings → «Кнопки слева»: reorder, remove and add dock buttons (built-in or any installed app).
class DockSettingsScreen extends StatelessWidget {
  const DockSettingsScreen({super.key});

  static Widget _icon(String id, {double size = 26}) {
    final app = AppDockItem.parse(id);
    if (app != null) return AppIcon(app.package, size: size);
    return Icon(builtinDockItem(id)?.icon ?? Icons.apps_rounded, size: size, color: AppColors.accent);
  }

  Future<void> _addApp(BuildContext context, List<String> items) async {
    final picked = await showDialog<AppDockItem>(context: context, builder: (_) => const _AppPicker());
    if (picked == null) return;
    final exists = items.any((id) => AppDockItem.parse(id)?.package == picked.package);
    if (!exists) await DockConfig.instance.set([...items, picked.id]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        title: const Text('Кнопки слева', style: TextStyle(fontSize: 22)),
        actions: [
          ListenableBuilder(
            listenable: DockConfig.instance,
            builder: (context, _) => TextButton.icon(
              onPressed: DockConfig.instance.isDefault ? null : DockConfig.instance.reset,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('По умолчанию', style: TextStyle(fontSize: 15)),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListenableBuilder(
        listenable: DockConfig.instance,
        builder: (context, _) {
          final items = DockConfig.instance.items;
          final available = builtinDockItems.where((b) => !items.contains(b.id)).toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('В ДОКЕ', style: AppText.label),
              const SizedBox(height: 8),
              Panel(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    const _FixedRow(icon: Icons.home_rounded, label: 'Главная', note: 'всегда первая'),
                    const Divider(height: 1, color: AppColors.glassBorder),
                    if (items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Пусто — добавьте кнопки ниже',
                            style: TextStyle(fontSize: 15, color: AppColors.textSecondary)),
                      ),
                    ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      onReorder: (from, to) {
                        final list = [...items];
                        if (to > from) to -= 1;
                        list.insert(to, list.removeAt(from));
                        DockConfig.instance.set(list);
                      },
                      children: [
                        for (var i = 0; i < items.length; i++)
                          ListTile(
                            key: ValueKey(items[i]),
                            contentPadding: const EdgeInsets.only(left: 16, right: 4),
                            leading: _icon(items[i]),
                            title: Text(dockItemLabel(items[i]), style: const TextStyle(fontSize: 17)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Убрать',
                                  icon: const Icon(Icons.remove_circle_outline_rounded, color: AppColors.error),
                                  onPressed: () => DockConfig.instance.set([...items]..removeAt(i)),
                                ),
                                ReorderableDragStartListener(
                                  index: i,
                                  child: const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: Icon(Icons.drag_handle_rounded, color: AppColors.textSecondary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const Divider(height: 1, color: AppColors.glassBorder),
                    const _FixedRow(icon: Icons.settings_rounded, label: 'Настройки', note: 'всегда последняя'),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Порядок меняется перетаскиванием за ≡. Убранные страницы открываются свайпом по главному экрану или голосом.',
                style: TextStyle(fontSize: 13, color: AppColors.textTertiary),
              ),
              const SizedBox(height: 20),
              const Text('ДОБАВИТЬ', style: AppText.label),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final b in available)
                    ActionChip(
                      avatar: Icon(b.icon, size: 20, color: AppColors.accent),
                      label: Text(b.label, style: const TextStyle(fontSize: 15)),
                      onPressed: () => DockConfig.instance.set([...items, b.id]),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 20, color: AppColors.accent),
                    label: const Text('Приложение…', style: TextStyle(fontSize: 15)),
                    onPressed: () => _addApp(context, items),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _FixedRow extends StatelessWidget {
  const _FixedRow({required this.icon, required this.label, required this.note});

  final IconData icon;
  final String label;
  final String note;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, size: 26, color: AppColors.textTertiary),
      title: Text(label, style: const TextStyle(fontSize: 17, color: AppColors.textSecondary)),
      trailing: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(note, style: const TextStyle(fontSize: 13, color: AppColors.textTertiary)),
            const SizedBox(width: 8),
            const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.textTertiary),
          ],
        ),
      ),
    );
  }
}

/// List of installed apps with search; returns the picked app.
class _AppPicker extends StatefulWidget {
  const _AppPicker();

  @override
  State<_AppPicker> createState() => _AppPickerState();
}

class _AppPickerState extends State<_AppPicker> {
  late final Future<List<({String package, String label})>> _apps = NativeBridge.installedApps();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: const Text('Выберите приложение', style: TextStyle(fontSize: 20)),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 520,
        height: size.height * 0.6,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Поиск',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder<List<({String package, String label})>>(
                future: _apps,
                builder: (context, snap) {
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final apps = snap.data!
                      .where((a) => _query.isEmpty || a.label.toLowerCase().contains(_query))
                      .toList();
                  if (apps.isEmpty) {
                    return const Center(
                      child: Text('Ничего не найдено', style: TextStyle(color: AppColors.textSecondary)),
                    );
                  }
                  return ListView.builder(
                    itemCount: apps.length,
                    itemBuilder: (context, i) => ListTile(
                      leading: AppIcon(apps[i].package, size: 36),
                      title: Text(apps[i].label, style: const TextStyle(fontSize: 16)),
                      onTap: () => Navigator.of(context).pop(AppDockItem(apps[i].package, apps[i].label)),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
      ],
    );
  }
}
