import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import '../home/home_cards.dart';
import '../journal/journal_page.dart';

/// Car parameters: odometer, tires, speed limits, fuel-rate calibration, parking battery guard.
class CarSettingsScreen extends ConsumerWidget {
  const CarSettingsScreen({super.key});

  Future<void> _set(WidgetRef ref, String key, Object value) async {
    await LogApi.setSetting(key, value);
    ref.invalidate(carSettingsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    final settings = ref.watch(carSettingsProvider);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        title: const Text('Автомобиль', style: TextStyle(fontSize: 22)),
      ),
      body: settings.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Ошибка: $e')),
        data: (s) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _Row(
              title: 'Одометр',
              subtitle: 'Введите пробег с панели приборов — дальше он считается сам',
              trailing: Text(
                log.odometer == null ? '—' : '${formatKm(log.odometer!)} км',
                style: const TextStyle(fontSize: 20, fontFeatures: AppText.tabular),
              ),
              onTap: () async {
                final km = await askNumber(context, 'Пробег по панели приборов, км', initial: log.odometer);
                if (km != null) await LogApi.setOdometer(km);
              },
            ),
            _Row(
              title: 'Шины',
              subtitle: 'ЭБУ считает скорость под штатные R13. С R14 (572.6 мм против 578.2) реальная скорость '
                  'и пробег на 1% меньше — поправка применяется к журналу',
              trailing: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 13, label: Text('155/80 R13', style: TextStyle(fontSize: 15))),
                  ButtonSegment(value: 14, label: Text('155/70 R14', style: TextStyle(fontSize: 15))),
                ],
                selected: {s.tire},
                onSelectionChanged: (v) => _set(ref, 'tire', v.first),
              ),
            ),
            _Row(
              title: 'Цена бензина',
              subtitle: 'Сум за литр. При заправке вводится только сумма — литры считаются сами. '
                  'Цена из последней заправки запоминается',
              trailing: Text(
                s.fuelPrice > 0 ? '${formatKm(s.fuelPrice)} сум/л' : '—',
                style: const TextStyle(fontSize: 20, fontFeatures: AppText.tabular),
              ),
              onTap: () async {
                final price = await askNumber(context, 'Цена бензина, сум/л', initial: s.fuelPrice > 0 ? s.fuelPrice : null);
                if (price != null && price > 0) await _set(ref, 'fuelPrice', price);
              },
            ),
            _Row(
              title: 'Лимит в городе',
              subtitle: 'Красная подсветка экрана при превышении',
              trailing: _Stepper(value: s.limitCity, step: 10, onChanged: (v) => _set(ref, 'limitCity', v)),
            ),
            _Row(
              title: 'Лимит на трассе',
              subtitle: 'Переключение Город / Трасса — на экране приборов, по знаку',
              trailing: _Stepper(value: s.limitHighway, step: 10, onChanged: (v) => _set(ref, 'limitHighway', v)),
            ),
            _Row(
              title: 'Допуск',
              subtitle: 'Подсветка включается при скорости выше лимит + допуск',
              trailing: _Stepper(value: s.tolerance, step: 1, min: 0, onChanged: (v) => _set(ref, 'tolerance', v)),
            ),
            _Row(
              title: 'Калибровка расхода (VE)',
              subtitle: 'Наполнение цилиндров для расчёта расхода через MAP. '
                  'Подсказка точного значения появится в Журнале → Заправки после двух полных баков',
              trailing: Text(s.ve.toStringAsFixed(3), style: const TextStyle(fontSize: 20, fontFeatures: AppText.tabular)),
              onTap: () async {
                final ve = await askNumber(context, 'VE (0.40–1.20)', initial: null);
                if (ve != null) await _set(ref, 've', ve);
              },
            ),
            _Row(
              title: 'Автокалибровка VE',
              subtitle: s.veLastRatio == null
                  ? 'При каждой полной заправке VE подстраивается: залито / рассчитано, со сглаживанием 30 %. '
                      'Нужны две полные заправки подряд'
                  : 'Последняя: залито / рассчитано = ${s.veLastRatio!.toStringAsFixed(3)}'
                      '${s.veAutoAt == null ? '' : ', ${s.veAutoAt!.day}.${s.veAutoAt!.month.toString().padLeft(2, '0')}'}. '
                      'VE = 0.7·VE + 0.3·VE·отношение',
              trailing: Switch(value: s.veAuto, onChanged: (v) => _set(ref, 'veAuto', v)),
            ),
            _Row(
              title: 'Поездка не прерывается при стоянке до',
              subtitle: 'Выключили зажигание у магазина или на заправке и вернулись раньше — это та же поездка '
                  '(стоянка в ней отмечается). Стояли дольше — поездка закончилась в момент выключения',
              trailing: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 15, label: Text('15 мин', style: TextStyle(fontSize: 15))),
                  ButtonSegment(value: 30, label: Text('30 мин', style: TextStyle(fontSize: 15))),
                  ButtonSegment(value: 60, label: Text('1 ч', style: TextStyle(fontSize: 15))),
                  ButtonSegment(value: 120, label: Text('2 ч', style: TextStyle(fontSize: 15))),
                ],
                selected: {s.tripMergeMin},
                onSelectionChanged: (v) => _set(ref, 'tripMergeMin', v.first),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: Text('АККУМУЛЯТОР НА СТОЯНКЕ', style: AppText.label),
            ),
            _Row(
              title: 'Предупреждать о разряде АКБ',
              subtitle: 'Мотор заглушён, магнитола играет: баннер поверх всех приложений, уведомление и голос. '
                  'Напряжение читает OBD-адаптер, даже когда ключ в положении ACC',
              trailing: Switch(value: s.batEnabled, onChanged: (v) => _set(ref, 'batEnabled', v)),
            ),
            if (s.batEnabled) ...[
              _Row(
                title: 'Предупреждение',
                subtitle: 'Медиана напряжения за окно ниже порога. 12,1 В под нагрузкой ≈ 50 % заряда',
                trailing: _VoltStepper(
                  value: s.batWarnV,
                  min: 11.5,
                  max: 12.6,
                  onChanged: (v) => _set(ref, 'batWarnV', v),
                ),
              ),
              _Row(
                title: 'Критично',
                subtitle: 'Ниже — машина может не завестись. Не выше предупреждения − 0,1 В',
                trailing: _VoltStepper(
                  value: s.batCritV,
                  min: 11.3,
                  max: s.batWarnV - 0.1,
                  onChanged: (v) => _set(ref, 'batCritV', v),
                ),
              ),
              _Row(
                title: 'Окно сглаживания',
                subtitle: 'Сколько секунд напряжение должно держаться ниже порога: басы и пуск стартером не дают '
                    'ложных тревог',
                trailing: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 30, label: Text('30 с', style: TextStyle(fontSize: 15))),
                    ButtonSegment(value: 45, label: Text('45 с', style: TextStyle(fontSize: 15))),
                    ButtonSegment(value: 60, label: Text('60 с', style: TextStyle(fontSize: 15))),
                  ],
                  selected: {s.batHoldS},
                  onSelectionChanged: (v) => _set(ref, 'batHoldS', v.first),
                ),
              ),
              _Row(
                title: 'Голосом',
                subtitle: 'Фраза поверх музыки. Выключено — короткий сигнал',
                trailing: Switch(value: s.batVoice, onChanged: (v) => _set(ref, 'batVoice', v)),
              ),
              _Row(
                title: 'Выключать музыку сама',
                subtitle: 'Если через 5 минут на критическом уровне музыка всё ещё играет',
                trailing: Switch(value: s.batAutoPause, onChanged: (v) => _set(ref, 'batAutoPause', v)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.title, required this.subtitle, required this.trailing, this.onTap});

  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: onTap,
        child: Panel(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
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
              const SizedBox(width: 16),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// ± 0.05 V, shown as "12,10 В".
class _VoltStepper extends StatelessWidget {
  const _VoltStepper({required this.value, required this.min, required this.max, required this.onChanged});

  static const step = 0.05;

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  double _round(double v) => (v * 100).round() / 100;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.outlined(
          iconSize: 22,
          onPressed: value - step >= min - 0.001 ? () => onChanged(_round(value - step)) : null,
          icon: const Icon(Icons.remove_rounded),
        ),
        SizedBox(
          width: 96,
          child: Text(
            '${value.toStringAsFixed(2).replaceAll('.', ',')} В',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontFeatures: AppText.tabular),
          ),
        ),
        IconButton.outlined(
          iconSize: 22,
          onPressed: value + step <= max + 0.001 ? () => onChanged(_round(value + step)) : null,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.step, required this.onChanged, this.min = 10});

  final int value;
  final int step;
  final int min;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.outlined(
          iconSize: 22,
          onPressed: value - step >= min ? () => onChanged(value - step) : null,
          icon: const Icon(Icons.remove_rounded),
        ),
        SizedBox(
          width: 64,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontFeatures: AppText.tabular),
          ),
        ),
        IconButton.outlined(
          iconSize: 22,
          onPressed: () => onChanged(value + step),
          icon: const Icon(Icons.add_rounded),
        ),
      ],
    );
  }
}
