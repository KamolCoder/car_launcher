import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import '../obd/obd_screen.dart';
import 'car_settings_screen.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupStatus {
  const _SetupStatus({
    required this.notifications,
    required this.overlay,
    required this.location,
    required this.defaultLauncher,
    required this.battery,
    required this.deviceAdmin,
  });

  final bool notifications;
  final bool overlay;
  final bool location;
  final bool defaultLauncher;
  final bool battery;
  final bool deviceAdmin;
}

class _SetupScreenState extends ConsumerState<SetupScreen> with WidgetsBindingObserver {
  _SetupStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // User returns from system settings -> re-check
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final r = await Future.wait([
      NativeBridge.hasNotificationAccess(),
      NativeBridge.hasOverlayPermission(),
      _hasLocation(),
      NativeBridge.isDefaultLauncher(),
      NativeBridge.isIgnoringBatteryOptimizations(),
      NativeBridge.isDeviceAdmin(),
    ]);
    if (!mounted) return;
    setState(() => _status = _SetupStatus(
          notifications: r[0],
          overlay: r[1],
          location: r[2],
          defaultLauncher: r[3],
          battery: r[4],
          deviceAdmin: r[5],
        ));
  }

  static Future<bool> _hasLocation() async {
    final p = await Geolocator.checkPermission();
    return p == LocationPermission.always || p == LocationPermission.whileInUse;
  }

  Future<void> _fixLocation() async {
    final p = await Geolocator.requestPermission();
    if (p == LocationPermission.deniedForever) await Geolocator.openAppSettings();
    ref.invalidate(speedProvider);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        title: const Text('Настройки', style: TextStyle(fontSize: 30)),
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                _SetupTile(
                  title: 'Доступ к уведомлениям',
                  subtitle: 'Трек, обложка и управление Яндекс Музыкой',
                  ok: s.notifications,
                  onFix: NativeBridge.openNotificationAccessSettings,
                ),
                _SetupTile(
                  title: 'Поверх других приложений',
                  subtitle: 'Автозапуск лаунчера и музыки при включении зажигания',
                  ok: s.overlay,
                  onFix: NativeBridge.openOverlaySettings,
                ),
                _SetupTile(
                  title: 'Геолокация',
                  subtitle: 'Скорость по GPS',
                  ok: s.location,
                  onFix: _fixLocation,
                ),
                _SetupTile(
                  title: 'Лаунчер по умолчанию',
                  subtitle: 'Кнопка «Домой» и загрузка планшета открывают Car Launcher',
                  ok: s.defaultLauncher,
                  onFix: NativeBridge.openHomeSettings,
                ),
                _SetupTile(
                  title: 'Батарея: без ограничений',
                  subtitle: 'Иначе Samsung может выгрузить фоновый сервис. Батарея → «Не ограничено»',
                  ok: s.battery,
                  onFix: NativeBridge.openAppSettings,
                ),
                _SetupTile(
                  title: 'Выключение экрана',
                  subtitle: 'При выключении зажигания: закрыть навигатор/музыку и сразу погасить экран',
                  ok: s.deviceAdmin,
                  onFix: NativeBridge.requestDeviceAdmin,
                ),
                const _ObdTile(),
                const _VoiceTile(),
                _NavTile(
                  icon: Icons.directions_car_filled_rounded,
                  title: 'Автомобиль',
                  subtitle: 'Одометр, шины R13/R14, лимиты скорости, калибровка расхода',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const CarSettingsScreen()),
                  ),
                ),
                const SizedBox(height: 12),
                const Panel(
                  child: Text(
                    'Также в настройках Android:\n'
                    '• Экран блокировки → «Нет» или «Провести» (иначе экран не разблокируется сам)\n'
                    '• Тайм-аут экрана → 30 сек–1 мин (экран гаснет после выключения зажигания)',
                    style: TextStyle(fontSize: 20, height: 1.5, color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(icon, color: AppColors.accent, size: 40),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: const TextStyle(fontSize: 18, color: AppColors.textSecondary)),
                ],
              ),
            ),
            FilledButton(
              onPressed: onTap,
              style: FilledButton.styleFrom(minimumSize: const Size(180, 64)),
              child: const Text('Открыть', style: TextStyle(fontSize: 22)),
            ),
          ],
        ),
      ),
    );
  }
}

class _ObdTile extends ConsumerWidget {
  const _ObdTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final details = [s.deviceName ?? 'ELM327 по Bluetooth', obdStatusText(s)].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(Icons.directions_car_rounded, color: obdStatusColor(s), size: 40),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('OBD-адаптер', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(details, style: const TextStyle(fontSize: 18, color: AppColors.textSecondary)),
                ],
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ObdScreen()),
              ),
              style: FilledButton.styleFrom(minimumSize: const Size(180, 64)),
              child: const Text('Открыть', style: TextStyle(fontSize: 22)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetupTile extends StatelessWidget {
  const _SetupTile({
    required this.title,
    required this.subtitle,
    required this.ok,
    required this.onFix,
  });

  final String title;
  final String subtitle;
  final bool ok;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.error_rounded,
              color: ok ? AppColors.ok : AppColors.error,
              size: 40,
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: const TextStyle(fontSize: 18, color: AppColors.textSecondary)),
                ],
              ),
            ),
            if (!ok)
              FilledButton(
                onPressed: onFix,
                style: FilledButton.styleFrom(minimumSize: const Size(180, 64)),
                child: const Text('Настроить', style: TextStyle(fontSize: 22)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Voice commands: floating mic over other apps + offline recognition hint.
class _VoiceTile extends StatefulWidget {
  const _VoiceTile();

  @override
  State<_VoiceTile> createState() => _VoiceTileState();
}

class _VoiceTileState extends State<_VoiceTile> {
  bool? _floating;

  @override
  void initState() {
    super.initState();
    NativeBridge.voiceFloating().then((v) {
      if (mounted) setState(() => _floating = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.mic_rounded, size: 32, color: AppColors.accent),
                const SizedBox(width: 16),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Голосовые команды', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
                      SizedBox(height: 4),
                      Text(
                        'Плавающая кнопка микрофона поверх YouTube, Навигатора и других приложений',
                        style: TextStyle(fontSize: 16, color: AppColors.textSecondary, height: 1.3),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _floating ?? false,
                  onChanged: _floating == null
                      ? null
                      : (v) {
                          setState(() => _floating = v);
                          NativeBridge.setVoiceFloating(v);
                        },
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Команды: «следующий трек», «назад», «пауза», «играй», «включи ютуб», «навигатор», '
              '«приборы», «состояние», «сколько до ТО», «какой расход», «температура», «запас хода», «ошибки».\n'
              'Для работы без интернета: приложение Google → Настройки → Голос → '
              'Распознавание речи офлайн → скачать «Русский».',
              style: TextStyle(fontSize: 16, color: AppColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: NativeBridge.startVoice,
                icon: const Icon(Icons.mic_none_rounded),
                label: const Text('Проверить', style: TextStyle(fontSize: 18)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
