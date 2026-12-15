import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';

/// What went wrong in the car (EventLog.kt): OBD drops, service restarts, crashes, battery alarms.
class EventLogScreen extends StatefulWidget {
  const EventLogScreen({super.key});

  @override
  State<EventLogScreen> createState() => _EventLogScreenState();
}

class _EventLogScreenState extends State<EventLogScreen> {
  late Future<List<EventEntry>> _events = LogApi.events();

  static const _tags = <String, (String, IconData, Color)>{
    'obd': ('OBD', Icons.bluetooth_disabled_rounded, AppColors.warning),
    'service': ('Сервис', Icons.restart_alt_rounded, AppColors.warning),
    'crash': ('Сбой', Icons.bug_report_rounded, AppColors.error),
    'battery': ('АКБ', Icons.battery_alert_rounded, AppColors.error),
    'telegram': ('Telegram', Icons.send_rounded, AppColors.textSecondary),
    'app': ('Приложение', Icons.error_outline_rounded, AppColors.warning),
  };

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистить журнал?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Очистить')),
        ],
      ),
    );
    if (ok != true) return;
    await LogApi.clearEvents();
    setState(() => _events = LogApi.events());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        title: const Text('Журнал событий', style: TextStyle(fontSize: 22)),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: () => setState(() => _events = LogApi.events()),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(tooltip: 'Очистить', onPressed: _clear, icon: const Icon(Icons.delete_outline_rounded)),
        ],
      ),
      body: FutureBuilder<List<EventEntry>>(
        future: _events,
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) {
            return const Center(
              child: Text('Событий нет — всё работало без сбоев',
                  style: TextStyle(fontSize: 18, color: AppColors.textSecondary)),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: list.length,
            separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.glassBorder),
            itemBuilder: (context, i) {
              final e = list[i];
              final (label, icon, color) = _tags[e.tag] ?? (e.tag, Icons.info_outline_rounded, AppColors.textSecondary);
              return ListTile(
                leading: Icon(icon, color: color, size: 26),
                title: Text(e.message, style: const TextStyle(fontSize: 17)),
                subtitle: Text(
                  '$label · ${_date(e.ts)}${e.count > 1 ? ' · ×${e.count}' : ''}',
                  style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
                ),
              );
            },
          );
        },
      ),
    );
  }

  static String _date(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
  }
}
