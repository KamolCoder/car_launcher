import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';

const _tabular = [FontFeature.tabularFigures()];

/// SAE J1979 mode 01 PID names (for the "supported PIDs" list).
const _pidNames = <int, String>{
  0x01: 'Статус MIL / ошибки',
  0x03: 'Статус топливной системы',
  0x04: 'Нагрузка двигателя',
  0x05: 'Температура ОЖ',
  0x06: 'Коррекция топлива кратк. (банк 1)',
  0x07: 'Коррекция топлива долг. (банк 1)',
  0x0A: 'Давление топлива',
  0x0B: 'Давление во впуске (MAP)',
  0x0C: 'Обороты',
  0x0D: 'Скорость',
  0x0E: 'Угол опережения зажигания',
  0x0F: 'Температура воздуха на впуске',
  0x10: 'Расход воздуха (MAF)',
  0x11: 'Положение дросселя',
  0x13: 'Кислородные датчики (наличие)',
  0x14: 'Лямбда-зонд 1',
  0x15: 'Лямбда-зонд 2',
  0x1C: 'Стандарт OBD',
  0x1F: 'Время с запуска двигателя',
  0x21: 'Пробег с горящим Check Engine',
  0x2C: 'Управление EGR',
  0x2E: 'Продувка адсорбера',
  0x2F: 'Уровень топлива',
  0x30: 'Прогревов после сброса ошибок',
  0x31: 'Пробег после сброса ошибок',
  0x33: 'Атмосферное давление',
  0x3C: 'Температура катализатора',
  0x41: 'Статус мониторов (цикл)',
  0x42: 'Напряжение ЭБУ',
  0x43: 'Абсолютная нагрузка',
  0x44: 'Заданная лямбда',
  0x45: 'Относительное положение дросселя',
  0x46: 'Температура окружающего воздуха',
  0x47: 'Положение дросселя B',
  0x49: 'Педаль газа D',
  0x4A: 'Педаль газа E',
  0x4C: 'Заданный дроссель',
  0x4D: 'Время с горящим Check Engine',
  0x4E: 'Время после сброса ошибок',
  0x51: 'Тип топлива',
  0x5C: 'Температура масла',
  0x5E: 'Расход топлива',
};

/// value key -> (label, unit, decimals)
const _valueSpecs = <String, (String, String, int)>{
  'rpm': ('Обороты', 'об/мин', 0),
  'speed': ('Скорость', 'км/ч', 0),
  'coolant': ('ОЖ', '°C', 0),
  'voltage': ('Напряжение', 'В', 1),
  'map': ('MAP', 'кПа', 0),
  'maf': ('MAF', 'г/с', 2),
  'iat': ('Воздух на впуске', '°C', 0),
  'throttle': ('Дроссель', '%', 0),
  'load': ('Нагрузка', '%', 0),
  'timing': ('УОЗ', '°', 1),
  'fuel': ('Топливо', '%', 0),
};

String obdStatusText(ObdState s) => switch (s.status) {
      ObdStatus.idle => 'Не подключён',
      ObdStatus.noPermission => 'Нет разрешения Bluetooth',
      ObdStatus.noDevice => 'Адаптер не выбран',
      ObdStatus.connecting => 'Подключение…',
      ObdStatus.initializing => 'Связь с ЭБУ…',
      ObdStatus.connected => 'Подключён',
      ObdStatus.voltageOnly => 'ЭБУ спит — только напряжение АКБ',
      ObdStatus.error => 'Ошибка',
    };

Color obdStatusColor(ObdState s) => switch (s.status) {
      ObdStatus.connected => AppColors.ok,
      ObdStatus.voltageOnly => AppColors.warning,
      ObdStatus.connecting || ObdStatus.initializing => AppColors.accent,
      ObdStatus.error || ObdStatus.noPermission => AppColors.error,
      _ => AppColors.textSecondary,
    };

class ObdScreen extends ConsumerWidget {
  const ObdScreen({super.key});

  Future<void> _pickDevice(BuildContext context) async {
    final devices = await NativeBridge.obdPairedDevices();
    devices.sort((a, b) {
      if (a.looksLikeObd != b.looksLikeObd) return a.looksLikeObd ? -1 : 1;
      return a.name.compareTo(b.name);
    });
    if (!context.mounted) return;

    final picked = await showDialog<BtDevice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Спаренные устройства', style: TextStyle(fontSize: 26)),
        content: SizedBox(
          width: 520,
          child: devices.isEmpty
              ? const Text(
                  'Нет спаренных устройств.\nСначала спарьте адаптер в настройках Bluetooth (PIN 1234 или 0000).',
                  style: TextStyle(fontSize: 20, height: 1.4),
                )
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final d in devices)
                      ListTile(
                        leading: Icon(
                          d.looksLikeObd ? Icons.directions_car_rounded : Icons.bluetooth_rounded,
                          color: d.looksLikeObd ? AppColors.accent : AppColors.textSecondary,
                          size: 32,
                        ),
                        title: Text(d.name, style: const TextStyle(fontSize: 22)),
                        subtitle: Text(d.address, style: const TextStyle(fontSize: 16)),
                        onTap: () => Navigator.of(context).pop(d),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              NativeBridge.openBluetoothSettings();
            },
            child: const Text('Настройки Bluetooth', style: TextStyle(fontSize: 20)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Отмена', style: TextStyle(fontSize: 20)),
          ),
        ],
      ),
    );
    if (picked != null) await NativeBridge.obdSelectDevice(picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final busy = s.status == ObdStatus.connecting || s.status == ObdStatus.initializing;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 80,
        title: const Text('OBD-адаптер', style: TextStyle(fontSize: 30)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!s.hasPermission) ...[
            _ActionPanel(
              icon: Icons.bluetooth_disabled_rounded,
              iconColor: AppColors.error,
              title: 'Разрешение Bluetooth',
              subtitle: 'Нужно для подключения к ELM327',
              buttonText: 'Разрешить',
              onPressed: NativeBridge.obdRequestPermission,
            ),
            const SizedBox(height: 12),
          ],
          _ActionPanel(
            icon: Icons.bluetooth_rounded,
            iconColor: s.deviceAddress == null ? AppColors.textSecondary : AppColors.accent,
            title: s.deviceName ?? 'Адаптер не выбран',
            subtitle: s.deviceAddress ?? 'Выберите ELM327 из спаренных устройств',
            buttonText: 'Выбрать',
            onPressed: s.hasPermission ? () => _pickDevice(context) : null,
          ),
          const SizedBox(height: 12),
          Panel(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                if (busy)
                  const SizedBox(
                    width: 40,
                    height: 40,
                    child: CircularProgressIndicator(strokeWidth: 4),
                  )
                else
                  Icon(
                    s.connected ? Icons.link_rounded : Icons.link_off_rounded,
                    color: obdStatusColor(s),
                    size: 40,
                  ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        obdStatusText(s),
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: obdStatusColor(s)),
                      ),
                      for (final line in [
                        if (s.error != null) s.error!,
                        if (s.elmVersion != null) s.elmVersion!,
                        if (s.protocol != null) 'Протокол: ${s.protocol}',
                      ])
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(line, style: const TextStyle(fontSize: 18, color: AppColors.textSecondary)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (s.status == ObdStatus.idle || s.status == ObdStatus.error)
                  FilledButton(
                    onPressed: s.deviceAddress != null && s.hasPermission ? NativeBridge.obdConnect : null,
                    style: FilledButton.styleFrom(minimumSize: const Size(180, 64)),
                    child: const Text('Подключить', style: TextStyle(fontSize: 22)),
                  )
                else if (s.status != ObdStatus.noDevice && s.status != ObdStatus.noPermission)
                  OutlinedButton(
                    onPressed: NativeBridge.obdDisconnect,
                    style: OutlinedButton.styleFrom(minimumSize: const Size(180, 64)),
                    child: const Text('Отключить', style: TextStyle(fontSize: 22)),
                  ),
              ],
            ),
          ),
          if (s.values.isNotEmpty) ...[
            const _SectionTitle('Текущие значения'),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final e in _valueSpecs.entries)
                  if (s.values[e.key] != null) _ValueTile(spec: e.value, value: s.values[e.key]!),
              ],
            ),
          ],
          if (s.supportedPids.isNotEmpty) ...[
            _SectionTitle('Поддерживаемые PID (${s.supportedPids.length})'),
            Panel(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final pid in s.supportedPids)
                    // 0x20, 0x40... are "next range supported" markers, not data
                    if (pid % 0x20 != 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 70,
                              child: Text(
                                pid.toRadixString(16).toUpperCase().padLeft(2, '0'),
                                style: const TextStyle(
                                  fontSize: 20,
                                  color: AppColors.accent,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(_pidNames[pid] ?? '—', style: const TextStyle(fontSize: 20)),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Panel(
            child: Text(
              'Адаптер подключается сам при включении зажигания и отключается при выключении.\n'
              '«Подключить» — проверка вручную (нужно включённое зажигание автомобиля).',
              style: TextStyle(fontSize: 18, height: 1.5, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 12),
        child: Text(text, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
      );
}

class _ValueTile extends StatelessWidget {
  const _ValueTile({required this.spec, required this.value});

  final (String, String, int) spec;
  final double value;

  @override
  Widget build(BuildContext context) {
    final (label, unit, decimals) = spec;
    return SizedBox(
      width: 220,
      child: Panel(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 18, color: AppColors.textSecondary)),
            const SizedBox(height: 4),
            Text(
              '${value.toStringAsFixed(decimals)} $unit',
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, fontFeatures: _tabular),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.buttonText,
    required this.onPressed,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String buttonText;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Icon(icon, color: iconColor, size: 40),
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
            onPressed: onPressed,
            style: FilledButton.styleFrom(minimumSize: const Size(180, 64)),
            child: Text(buttonText, style: const TextStyle(fontSize: 22)),
          ),
        ],
      ),
    );
  }
}
