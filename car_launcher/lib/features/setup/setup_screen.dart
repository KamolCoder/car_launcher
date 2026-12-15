import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../events/event_log_screen.dart';
import '../home/sport/sport_home.dart';
import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import '../../core/widgets/two_columns.dart';
import '../obd/obd_screen.dart';
import '../dock/dock_settings_screen.dart';
import '../telegram/telegram_api.dart';
import '../telegram/telegram_connect.dart';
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
    final permissions = s == null
        ? const <_Permission>[]
        : [
            _Permission('Доступ к уведомлениям', 'Трек, обложка и управление Яндекс Музыкой', s.notifications,
                NativeBridge.openNotificationAccessSettings),
            _Permission('Поверх других приложений', 'Автозапуск лаунчера и музыки при включении зажигания', s.overlay,
                NativeBridge.openOverlaySettings),
            _Permission('Геолокация', 'Скорость по GPS', s.location, _fixLocation),
            _Permission('Лаунчер по умолчанию', 'Кнопка «Домой» и загрузка планшета открывают Incar',
                s.defaultLauncher, NativeBridge.openHomeSettings),
            _Permission('Батарея: без ограничений',
                'Иначе Samsung может выгрузить фоновый сервис. Батарея → «Не ограничено»', s.battery,
                NativeBridge.openAppSettings),
            _Permission('Выключение экрана',
                'При выключении зажигания: закрыть навигатор/музыку и сразу погасить экран', s.deviceAdmin,
                NativeBridge.requestDeviceAdmin),
          ];
    final missing = permissions.where((p) => !p.ok).toList();
    final granted = permissions.where((p) => p.ok).toList();

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        title: const Text('Настройки', style: TextStyle(fontSize: 22)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: Center(
              child: Text(AppConfig.buildLabel, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
            ),
          ),
        ],
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, box) {
                final tiles = <Widget>[
                  for (final p in missing) _PermissionTile(p),
                  const _ObdTile(),
                  const _ThemeTile(),
                  const _HomeStripTile(),
                  _SettingsTile(
                    icon: const Icon(Icons.directions_car_filled_rounded, color: AppColors.accent, size: 26),
                    title: 'Автомобиль',
                    subtitle: 'Одометр, шины, цена бензина, лимиты скорости, калибровка расхода',
                    trailing: _TileButton(
                      'Открыть',
                      () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const CarSettingsScreen()),
                      ),
                    ),
                  ),
                  _SettingsTile(
                    icon: const Icon(Icons.view_sidebar_rounded, color: AppColors.accent, size: 26),
                    title: 'Кнопки слева',
                    subtitle: 'Добавить, убрать и переставить кнопки дока, в том числе любые приложения',
                    trailing: _TileButton(
                      'Открыть',
                      () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const DockSettingsScreen()),
                      ),
                    ),
                  ),
                  if (granted.isNotEmpty) _GrantedTile(granted),
                  const _VoiceTile(),
                  const _RadarTile(),
                  const _TelegramTile(),
                  _SettingsTile(
                    icon: const Icon(Icons.receipt_long_rounded, color: AppColors.accent, size: 26),
                    title: 'Журнал событий',
                    subtitle: 'Обрывы OBD, перезапуски сервиса, сбои, тревоги АКБ — что реально ломается',
                    trailing: _TileButton(
                      'Открыть',
                      () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const EventLogScreen()),
                      ),
                    ),
                  ),
                  const _AndroidHints(),
                ];
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [TwoColumns(wide: box.maxWidth >= 900, children: tiles)],
                );
              },
            ),
    );
  }
}

class _Permission {
  const _Permission(this.title, this.subtitle, this.ok, this.onFix);

  final String title;
  final String subtitle;
  final bool ok;
  final VoidCallback onFix;
}

/// Compact settings row: icon · title/subtitle · trailing control.
class _SettingsTile extends StatelessWidget {
  const _SettingsTile({required this.icon, required this.title, required this.subtitle, this.trailing});

  final Widget icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.3)),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// Home page theme: Классика (music + round gauge) / Спорт (info screen + tachometer with a needle).
class _ThemeTile extends ConsumerWidget {
  const _ThemeTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = ref.watch(carSettingsProvider).when(
          data: (s) => s.homeTheme,
          loading: () => HomeTheme.classic,
          error: (_, __) => HomeTheme.classic,
        );
    return _SettingsTile(
      icon: const Icon(Icons.palette_rounded, color: AppColors.accent, size: 26),
      title: 'Тема главного экрана',
      subtitle: theme == HomeTheme.sport
          ? 'Спорт: экран со вкладками и тахометр со стрелкой'
          : 'Классика: музыка и круглый спидометр',
      trailing: SegmentedButton<String>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: HomeTheme.classic, label: Text('Классика', style: TextStyle(fontSize: 16))),
          ButtonSegment(value: HomeTheme.sport, label: Text('Спорт', style: TextStyle(fontSize: 16))),
        ],
        selected: {theme},
        onSelectionChanged: (v) async {
          await LogApi.setSetting('homeTheme', v.first);
          ref.invalidate(carSettingsProvider);
        },
      ),
    );
  }
}

/// Home quick strip: next prayer, nearest mosque, fuel station when the tank is low.
class _HomeStripTile extends ConsumerWidget {
  const _HomeStripTile();

  static const _fuelSteps = [10, 15, 20, 25, 30];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(carSettingsProvider).when(data: (v) => v, loading: () => null, error: (_, __) => null);
    Future<void> set(String key, Object value) async {
      await LogApi.setSetting(key, value);
      ref.invalidate(carSettingsProvider);
    }

    Widget row(IconData icon, String title, String subtitle, bool value, String key) => Row(
          children: [
            Icon(icon, size: 26, color: AppColors.accent),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.3)),
                ],
              ),
            ),
            Switch(value: value, onChanged: s == null ? null : (v) => set(key, v)),
          ],
        );

    final pct = s?.fuelLowPct ?? 20;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('ГЛАВНЫЙ ЭКРАН', style: AppText.label),
          const SizedBox(height: 10),
          row(Icons.access_time_filled_rounded, 'Время намаза', 'Ближайший намаз и сколько осталось. Нажатие — все времена на сегодня',
              s?.prayerShow ?? true, 'prayerShow'),
          const Divider(height: 20, color: AppColors.glassBorder),
          row(Icons.mosque_rounded, 'Мечеть', 'Расстояние по прямой до ближайшей, нажатие — поиск мечетей в Яндекс Навигаторе',
              s?.mosqueShow ?? true, 'mosqueShow'),
          const Divider(height: 20, color: AppColors.glassBorder),
          row(Icons.local_gas_station_rounded, 'Заправка при низком уровне топлива',
              'Кнопка ближайшей АЗС (бензин, газовые пропускаются) появляется, когда в баке меньше порога',
              s?.fuelShow ?? true, 'fuelShow'),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Порог: $pct % ≈ ${(pct / 100 * 35).toStringAsFixed(0)} л из 35',
                  style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
                ),
              ),
              SegmentedButton<int>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final v in _fuelSteps) ButtonSegment(value: v, label: Text('$v %', style: const TextStyle(fontSize: 14))),
                ],
                selected: {_fuelSteps.contains(pct) ? pct : 20},
                onSelectionChanged: s == null || !s.fuelShow ? null : (v) => set('fuelLowPct', v.first),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Мечети и заправки — из OpenStreetMap: список в радиусе 15 км скачивается один раз и хранится на планшете, '
            'обновляется после 10 км от места загрузки или раз в неделю. Без интернета работает по сохранённому. '
            'Уровень топлива — с OBD, без него — оценка по журналу заправок.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _TileButton extends StatelessWidget {
  const _TileButton(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 18),
      ),
      child: Text(label, style: const TextStyle(fontSize: 16)),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile(this.p);

  final _Permission p;

  @override
  Widget build(BuildContext context) {
    return _SettingsTile(
      icon: const Icon(Icons.error_rounded, color: AppColors.error, size: 26),
      title: p.title,
      subtitle: p.subtitle,
      trailing: _TileButton('Настроить', p.onFix),
    );
  }
}

/// All granted permissions folded into one row; tap to expand.
class _GrantedTile extends StatefulWidget {
  const _GrantedTile(this.items);

  final List<_Permission> items;

  @override
  State<_GrantedTile> createState() => _GrantedTileState();
}

class _GrantedTileState extends State<_GrantedTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final all = widget.items.length == 6;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _open = !_open),
      child: Panel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: AppColors.ok, size: 26),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    all ? 'Все разрешения выданы' : 'Выдано разрешений: ${widget.items.length} из 6',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.textSecondary),
              ],
            ),
            if (_open)
              for (final p in widget.items)
                Padding(
                  padding: const EdgeInsets.only(left: 40, top: 8),
                  child: Text('✓ ${p.title}', style: const TextStyle(fontSize: 15, color: AppColors.textSecondary)),
                ),
          ],
        ),
      ),
    );
  }
}

class _AndroidHints extends StatelessWidget {
  const _AndroidHints();

  @override
  Widget build(BuildContext context) {
    return const Panel(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(
        'Также в настройках Android:\n'
        '• Экран блокировки → «Нет» или «Провести» (иначе экран не разблокируется сам)\n'
        '• Тайм-аут экрана → 30 сек–1 мин (экран гаснет после выключения зажигания)',
        style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textSecondary),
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
    return _SettingsTile(
      icon: Icon(Icons.directions_car_rounded, color: obdStatusColor(s), size: 26),
      title: 'OBD-адаптер',
      subtitle: [s.deviceName ?? 'ELM327 по Bluetooth', obdStatusText(s)].join(' · '),
      trailing: _TileButton(
        'Открыть',
        () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ObdScreen())),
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
  Map<String, dynamic> _wake = const {};
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    NativeBridge.voiceFloating().then((v) {
      if (mounted) setState(() => _floating = v);
    });
    _refreshWake();
    // Download progress / listening state change in the background: poll while the tile is visible.
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refreshWake());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refreshWake() async {
    final w = await NativeBridge.wakeState();
    if (mounted) setState(() => _wake = w);
  }

  Future<void> _editPhrase() async {
    final phrase = await showDialog<String>(
      context: context,
      builder: (_) => _WakePhraseDialog(initial: (_wake['label'] as String?) ?? 'Привет, машина'),
    );
    if (phrase == null || !mounted) return;
    final r = await NativeBridge.setWakePhrase(phrase);
    if (!mounted) return;
    final missing = ((r['missing'] as List?) ?? const []).cast<Object?>().join(', ');
    final String text;
    if (r['ok'] != true) {
      text = 'Модель не знает слово «$missing» — выберите другое';
    } else if (r['checked'] != true) {
      text = 'Сохранено: «${r['label']}». Проверка словаря будет доступна после скачивания модели';
    } else {
      text = 'Сохранено: «${r['label']}»';
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text, style: const TextStyle(fontSize: 16))),
    );
    await _refreshWake();
  }

  String get _wakeStatus {
    final enabled = _wake['enabled'] == true;
    switch (_wake['model']) {
      case 'downloading':
        return 'Скачиваю русскую модель… ${_wake['progress'] ?? 0} %';
      case 'error':
        return 'Не удалось скачать модель: ${_wake['error'] ?? ''}';
      case 'ready':
        if (!enabled) return 'Модель скачана. Включите, чтобы запускать голос без кнопки';
        if (_wake['mic'] != true) return 'Нет доступа к микрофону';
        return _wake['listening'] == true
            ? 'Слушаю. Скажите «${_wake['label'] ?? 'Привет, машина'}», затем команду'
            : 'Включено. Слушает при включённом зажигании';
      default:
        return 'Работает без интернета. При включении скачается модель ~45 МБ (один раз, лучше по Wi-Fi)';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.mic_rounded, size: 26, color: AppColors.accent),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Голосовые команды', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    SizedBox(height: 2),
                    Text(
                      'Плавающая кнопка микрофона поверх других приложений',
                      style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.3),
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
          const Divider(height: 20, color: AppColors.glassBorder),
          Row(
            children: [
              Icon(
                Icons.record_voice_over_rounded,
                size: 26,
                color: _wake['listening'] == true ? AppColors.ok : AppColors.accent,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Слово-активатор «${_wake['label'] ?? 'Привет, машина'}»',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _wakeStatus,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.3,
                        color: _wake['model'] == 'error' ? AppColors.error : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _wake.isEmpty ? null : _editPhrase,
                child: const Text('Изменить', style: TextStyle(fontSize: 15)),
              ),
              if (_wake['model'] == 'error')
                TextButton(
                  onPressed: () async {
                    await NativeBridge.downloadWakeModel();
                    await _refreshWake();
                  },
                  child: const Text('Повторить', style: TextStyle(fontSize: 15)),
                ),
              Switch(
                value: _wake['enabled'] == true,
                onChanged: _wake.isEmpty
                    ? null
                    : (v) async {
                        await NativeBridge.setWakeEnabled(v);
                        await _refreshWake();
                      },
              ),
            ],
          ),
          if (_wake['model'] == 'downloading')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(value: ((_wake['progress'] as num?) ?? 0) / 100),
            ),
          const SizedBox(height: 8),
          const Text(
            'Команды: «следующий трек», «назад», «пауза», «играй», «включи ютуб», «навигатор», «мечеть», '
            '«приборы», «состояние», «сколько до ТО», «какой расход», «температура», «запас хода», «ошибки».\n'
            'Без интернета: приложение Google → Настройки → Голос → '
            'Распознавание речи офлайн → скачать «Русский».',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: NativeBridge.startVoice,
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
              icon: const Icon(Icons.mic_none_rounded, size: 20),
              label: const Text('Проверить', style: TextStyle(fontSize: 15)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wake phrase input with hints; returns the entered text.
class _WakePhraseDialog extends StatefulWidget {
  const _WakePhraseDialog({required this.initial});

  final String initial;

  @override
  State<_WakePhraseDialog> createState() => _WakePhraseDialogState();
}

class _WakePhraseDialogState extends State<_WakePhraseDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  static const _suggestions = ['Привет, машина', 'Слушай, машина', 'Окей, машина', 'Привет, спарк', 'Эй, водитель'];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = _controller.text.trim().split(RegExp(r'[\s,]+')).where((w) => w.isNotEmpty).length;
    return AlertDialog(
      title: const Text('Слово-активатор', style: TextStyle(fontSize: 20)),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              style: const TextStyle(fontSize: 18),
              decoration: const InputDecoration(hintText: 'Например: Привет, спарк'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (v) => Navigator.of(context).pop(v),
            ),
            const SizedBox(height: 8),
            Text(
              words == 1
                  ? 'Одно слово срабатывает случайно в разговоре и от музыки — лучше 2–3 слова'
                  : 'Лучше 2–3 обычных слова. Редкие слова и имена модель может не знать — это проверится при сохранении',
              style: TextStyle(fontSize: 13, color: words == 1 ? AppColors.warning : AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in _suggestions)
                  ActionChip(
                    label: Text(s, style: const TextStyle(fontSize: 14)),
                    onPressed: () => setState(() => _controller.text = s),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Отмена')),
        FilledButton(
          onPressed: _controller.text.trim().isEmpty ? null : () => Navigator.of(context).pop(_controller.text),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

/// Radar warnings: on/off, plain cameras mode, database info.
class _RadarTile extends StatefulWidget {
  const _RadarTile();

  @override
  State<_RadarTile> createState() => _RadarTileState();
}

class _RadarTileState extends State<_RadarTile> {
  RadarState? _s;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await NativeBridge.radarState();
    if (mounted) setState(() => _s = s);
  }

  Future<void> _set(String key, Object value) async {
    await NativeBridge.setRadarSetting(key, value);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.speed_rounded, size: 26, color: AppColors.accent),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Радары и камеры', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      s == null || s.count == 0
                          ? 'Предупреждение при приближении к камере'
                          : '${s.count} точек по Узбекистану · работает без интернета',
                      style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.3),
                    ),
                  ],
                ),
              ),
              Switch(
                value: s?.enabled ?? true,
                onChanged: s == null ? null : (v) => _set('enabled', v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Обычные камеры (светофор, полосы)',
                  style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                ),
              ),
              SegmentedButton<int>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: 0, label: Text('Выкл', style: TextStyle(fontSize: 14))),
                  ButtonSegment(value: 1, label: Text('Значок', style: TextStyle(fontSize: 14))),
                  ButtonSegment(value: 2, label: Text('Звук', style: TextStyle(fontSize: 14))),
                ],
                selected: {s?.cameras ?? 1},
                onSelectionChanged: s == null || !s.enabled ? null : (v) => _set('cameras', v.first),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Радары: плашка за 400 м в городе и 700 м на трассе. В пределах лимита — тишина, выше лимита — тихий стук, '
            'чаще по мере приближения, пока скорость не снизится. '
            'Лимит — из данных камеры, иначе ваш лимит Город/Трасса из настроек «Автомобиль».\n'
            'Данные: МВД РУз (перечень камер), MapAtlas Camera Index (CC BY 4.0).',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
          ),
        ],
      ),
    );
  }
}

/// Telegram bridge: QR pairing with the shared Incar bot, linked chat, unlink.
class _TelegramTile extends StatefulWidget {
  const _TelegramTile();

  @override
  State<_TelegramTile> createState() => _TelegramTileState();
}

class _TelegramTileState extends State<_TelegramTile> {
  String? _name;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _refresh(server: true);
  }

  Future<void> _refresh({bool server = false}) async {
    final name = (await LogApi.settings()).tgName;
    if (!mounted) return;
    setState(() {
      _name = name;
      _loaded = true;
    });
    if (!server || name == null) return;
    try {
      final s = await TelegramApi.status();
      if (mounted) setState(() => _name = s.linked ? (s.name ?? 'Telegram') : null);
    } on TelegramException {
      // Offline: keep the stored name.
    }
  }

  Future<void> _connect() async {
    await showTelegramConnect(context);
    await _refresh();
  }

  Future<void> _unlink() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отключить Telegram?'),
        content: Text('Отчёты перестанут приходить в ${_name ?? 'чат'}.', style: const TextStyle(fontSize: 18)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Отключить'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await TelegramApi.unlink();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final linked = _name != null;
    return _SettingsTile(
      icon: Icon(Icons.send_rounded, color: linked ? AppColors.ok : AppColors.accent, size: 26),
      title: 'Telegram',
      subtitle: !_loaded
          ? 'Отчёты диагностики в Telegram'
          : linked
              ? 'Подключено: $_name · отчёт — кнопка ✈ на странице «Состояние»'
              : 'Отчёты диагностики в Telegram. Telegram на планшете не нужен — QR-код сканируется телефоном',
      trailing: !_loaded
          ? null
          : linked
              ? OutlinedButton(
                  onPressed: _unlink,
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.error, minimumSize: const Size(0, 40)),
                  child: const Text('Отключить', style: TextStyle(fontSize: 16)),
                )
              : _TileButton('Подключить', _connect),
    );
  }
}
