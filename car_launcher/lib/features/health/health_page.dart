import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/arc_gauge.dart';
import '../../core/widgets/panel.dart';
import '../../core/widgets/two_columns.dart';
import 'dtc_codes.dart';
import 'health_rules.dart';

/// "Состояние авто": health index, live readings vs norms, trouble codes, trends.
class HealthPage extends ConsumerStatefulWidget {
  const HealthPage({super.key});

  @override
  ConsumerState<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends ConsumerState<HealthPage> {
  int _tab = 0;

  static const _titles = ['ПАРАМЕТРЫ', 'ТРЕНДЫ', 'КОДЫ ОШИБОК'];

  @override
  Widget build(BuildContext context) {
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final report = evaluateHealth(obd);

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final Widget body = switch (_tab) {
          0 => _ReadingsList(report: report, wide: wide),
          1 => const _Trends(),
          _ => _DtcPanel(dtc: obd.dtc, connected: obd.connected),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _IndexStrip(report: report, health: obd.health, dtc: obd.dtc, onDtcTap: () => setState(() => _tab = 2)),
            const SizedBox(height: 12),
            Expanded(
              child: Panel(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(_titles[_tab], style: AppText.label),
                        const Spacer(),
                        SegmentedButton<int>(
                          showSelectedIcon: false,
                          style: const ButtonStyle(visualDensity: VisualDensity.compact),
                          segments: const [
                            ButtonSegment(value: 0, label: Text('Сейчас', style: TextStyle(fontSize: 16))),
                            ButtonSegment(value: 1, label: Text('Тренды', style: TextStyle(fontSize: 16))),
                            ButtonSegment(value: 2, label: Text('Ошибки', style: TextStyle(fontSize: 16))),
                          ],
                          selected: {_tab},
                          onSelectionChanged: (s) => setState(() => _tab = s.first),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(child: body),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ------------------------------------------------------------------ index

/// Thin strip: small index ring · grade and note · trouble-code chip (opens the "Ошибки" tab).
class _IndexStrip extends StatelessWidget {
  const _IndexStrip({required this.report, required this.health, required this.dtc, required this.onDtcTap});

  final HealthReport report;
  final HealthData health;
  final DtcState dtc;
  final VoidCallback onDtcTap;

  @override
  Widget build(BuildContext context) {
    final color = report.index == null ? AppColors.textTertiary : healthColor(report.status);
    final note = !report.connected
        ? 'Подключите OBD-адаптер'
        : report.idleReady
            ? (report.problems.isEmpty ? 'Замечаний нет' : 'Замечаний: ${report.problems.length}')
            : 'Для полной оценки прогрейте мотор и постойте на холостом ~1 мин';

    return Panel(
      glow: report.status == HealthStatus.bad ? AppColors.error : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: SizedBox(
        height: 60,
        child: Row(
          children: [
            SizedBox.square(
              dimension: 60,
              child: ArcGauge(
                fraction: (report.index ?? 0) / 100,
                color: color,
                strokeFactor: 0.09,
                child: Center(
                  child: Text(
                    report.index?.toString() ?? '—',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: color, fontFeatures: AppText.tabular),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('СОСТОЯНИЕ АВТО', style: AppText.label),
                      const SizedBox(width: 10),
                      Text(report.grade, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _BaselineButton(health: health, enabled: report.connected),
            if (report.connected) ...[
              const SizedBox(width: 12),
              _DtcChip(dtc: dtc, onTap: onDtcTap),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Remember as normal": collects the next 10 warm-idle minutes as the personal norm.
/// Best right after a service, when the car is known to be healthy.
class _BaselineButton extends StatelessWidget {
  const _BaselineButton({required this.health, required this.enabled});

  final HealthData health;
  final bool enabled;

  static String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<void> _confirm(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Запомнить норму'),
        content: const Text(
          'Следующие 10 минут прогретого холостого хода станут вашей личной нормой: обороты, MAP, '
          'коррекции, нагрузка, угол зажигания. Делайте это, когда машина исправна — например, сразу после ТО.\n\n'
          'Потом приложение покажет, если параметры начнут уходить от неё.',
          style: TextStyle(fontSize: 18, height: 1.35),
        ),
        actions: [
          if (health.baseline.isNotEmpty)
            TextButton(
              onPressed: () async {
                await LogApi.baselineClear();
                if (context.mounted) Navigator.of(context).pop(false);
              },
              child: const Text('Сбросить', style: TextStyle(color: AppColors.error)),
            ),
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Начать')),
        ],
      ),
    );
    if (ok == true) await LogApi.baselineStart();
  }

  @override
  Widget build(BuildContext context) {
    final progress = health.baselineProgress;
    final at = health.baselineAt;
    final text = progress != null
        ? 'Запоминаю норму: $progress / ${HealthData.baselineSamples} мин ХХ'
        : at != null
            ? 'Ваша норма от ${_date(at)}'
            : 'Запомнить норму';
    return TextButton.icon(
      onPressed: enabled || at != null ? () => _confirm(context) : null,
      icon: Icon(progress != null ? Icons.hourglass_top_rounded : Icons.bookmark_add_rounded, size: 20),
      label: Text(text, style: const TextStyle(fontSize: 16)),
    );
  }
}

class _DtcChip extends StatelessWidget {
  const _DtcChip({required this.dtc, required this.onTap});

  final DtcState dtc;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final stored = dtc.stored;
    final pending = (dtc.pending ?? const <String>[]).where((c) => !(stored ?? const []).contains(c)).length;
    final (IconData icon, Color color, String text) = stored == null
        ? (Icons.hourglass_empty_rounded, AppColors.textTertiary, 'Читаю коды…')
        : stored.isNotEmpty
            ? (Icons.warning_rounded, AppColors.error, 'Ошибки: ${stored.length}')
            : pending > 0
                ? (Icons.info_rounded, AppColors.warning, 'Ожидающие: $pending')
                : (Icons.verified_rounded, AppColors.ok, 'Ошибок нет');
    return Material(
      color: color.withValues(alpha: 0.12),
      shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.5))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 8),
              Text(text, style: TextStyle(fontSize: 15, color: color, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ readings

class _ReadingsList extends StatelessWidget {
  const _ReadingsList({required this.report, required this.wide});

  final HealthReport report;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    if (!report.connected) {
      return const _Empty('Нет связи с ЭБУ.\nПодключите ELM327 и включите зажигание.');
    }
    // Problems first, then the rest in the original order
    final items = [...report.problems, ...report.items.where((i) => !report.problems.contains(i))];
    if (!wide) {
      return ListView.separated(
        itemCount: items.length,
        separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.glassBorder),
        itemBuilder: (context, i) => _ReadingTile(item: items[i]),
      );
    }
    return ListView(
      children: [
        TwoColumns(
          wide: true,
          gap: 28,
          runGap: 0,
          children: [
            for (final item in items)
              DecoratedBox(
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.glassBorder))),
                child: _ReadingTile(item: item),
              ),
          ],
        ),
      ],
    );
  }
}

class _ReadingTile extends StatelessWidget {
  const _ReadingTile({required this.item});

  final HealthItem item;

  @override
  Widget build(BuildContext context) {
    final color = healthColor(item.status);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 12,
                height: 12,
                margin: const EdgeInsets.only(top: 8, right: 14),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  boxShadow: [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 8)],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: const TextStyle(fontSize: 18, color: AppColors.textPrimary)),
                    if (item.hint != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          item.hint!,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.3,
                            color: item.status == HealthStatus.ok ? AppColors.textSecondary : color,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    item.value,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w500,
                      fontFeatures: AppText.tabular,
                      color: item.status == HealthStatus.ok || item.status == HealthStatus.unknown
                          ? AppColors.textPrimary
                          : color,
                    ),
                  ),
                  Text('норма ${item.norm}', style: const TextStyle(fontSize: 14, color: AppColors.textTertiary)),
                ],
              ),
            ],
          ),
          if (item.bar?.value != null)
            Padding(
              padding: const EdgeInsets.only(left: 26, top: 8),
              child: SizedBox(height: 14, child: CustomPaint(painter: _NormBarPainter(item.bar!))),
            ),
        ],
      ),
    );
  }
}

/// Track with amber and green zones and a marker at the value.
class _NormBarPainter extends CustomPainter {
  _NormBarPainter(this.bar);

  final HealthBar bar;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double v) => ((v - bar.min) / (bar.max - bar.min)).clamp(0.0, 1.0) * size.width;
    final cy = size.height / 2;
    const h = 6.0;
    RRect zone(double a, double b) =>
        RRect.fromLTRBR(x(a), cy - h / 2, x(b), cy + h / 2, const Radius.circular(h / 2));

    canvas
      ..drawRRect(zone(bar.min, bar.max), Paint()..color = AppColors.error.withValues(alpha: 0.28))
      ..drawRRect(zone(bar.warnLo, bar.warnHi), Paint()..color = AppColors.warning.withValues(alpha: 0.45))
      ..drawRRect(zone(bar.okLo, bar.okHi), Paint()..color = AppColors.ok.withValues(alpha: 0.7));

    final v = bar.value!;
    final c = healthColor(bar.status(v));
    final p = Offset(x(v), cy);
    canvas
      ..drawCircle(p, 8, Paint()..color = c.withValues(alpha: 0.5)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4))
      ..drawCircle(p, 6, Paint()..color = Colors.white)
      ..drawCircle(p, 3.5, Paint()..color = c);
  }

  @override
  bool shouldRepaint(_NormBarPainter old) => old.bar.value != bar.value;
}

// ------------------------------------------------------------------ trouble codes

class _DtcPanel extends StatelessWidget {
  const _DtcPanel({required this.dtc, required this.connected});

  final DtcState dtc;
  final bool connected;

  Future<void> _clear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Сбросить ошибки?', style: TextStyle(fontSize: 24)),
        content: const SizedBox(
          width: 480,
          child: Text(
            'Коды будут стёрты, Check Engine погаснет.\n\n'
            '• Машина должна стоять; лучше заглушить мотор, зажигание оставить.\n'
            '• Если причина не устранена — ошибка вернётся.\n'
            '• ЭБУ также сбросит обучение (коррекции топлива, ХХ) — первые поездки мотор может работать чуть иначе.',
            style: TextStyle(fontSize: 18, height: 1.4),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена', style: TextStyle(fontSize: 20))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Сбросить', style: TextStyle(fontSize: 20)),
          ),
        ],
      ),
    );
    if (ok == true) await NativeBridge.obdClearDtc();
  }

  @override
  Widget build(BuildContext context) {
    final stored = dtc.stored ?? const <String>[];
    final pending = (dtc.pending ?? const <String>[]).where((c) => !stored.contains(c)).toList();
    final any = stored.isNotEmpty || pending.isNotEmpty;

    final Widget body;
    if (!connected) {
      body = const _Empty('Нет связи с ЭБУ');
    } else if (dtc.stored == null) {
      body = const _Empty('Читаю коды ошибок…');
    } else if (!any) {
      body = const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.verified_rounded, color: AppColors.ok, size: 56),
            SizedBox(height: 10),
            Text('Ошибок нет', style: TextStyle(fontSize: 22, color: AppColors.textPrimary)),
          ],
        ),
      );
    } else {
      body = ListView(
        children: [
          for (final c in stored) _DtcTile(code: c, pending: false),
          for (final c in pending) _DtcTile(code: c, pending: true),
          if (dtc.freeze.isNotEmpty) _FreezeFrame(dtc: dtc),
        ],
      );
    }

    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                dtc.readAt == null
                    ? 'Коды из памяти ЭБУ (режимы 03 и 07)'
                    : 'Прочитано в ${dtc.readAt!.hour.toString().padLeft(2, '0')}:${dtc.readAt!.minute.toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 14, color: AppColors.textTertiary),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Прочитать заново',
                onPressed: connected ? NativeBridge.obdReadDtc : null,
                icon: const Icon(Icons.refresh_rounded, size: 28),
              ),
            ],
          ),
          Expanded(child: body),
          if (dtc.message != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(dtc.message!, style: const TextStyle(fontSize: 15, color: AppColors.accent)),
            ),
          if (any)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: OutlinedButton.icon(
                onPressed: () => _clear(context),
                icon: const Icon(Icons.delete_sweep_rounded),
                label: const Text('Сбросить ошибки', style: TextStyle(fontSize: 18)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.error,
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
        ],
      );
  }
}

/// Conditions stored by the ECU at the moment the code was set (mode 02, frame 0).
class _FreezeFrame extends StatelessWidget {
  const _FreezeFrame({required this.dtc});

  final DtcState dtc;

  static String _fuelSys(double v) => switch (v.toInt()) {
        1 => 'прогрев',
        2 => 'замкнутый',
        4 => 'разгон/торм.',
        8 => 'отказ',
        16 => 'сбой датчика',
        _ => '${v.toInt()}',
      };

  @override
  Widget build(BuildContext context) {
    final f = dtc.freeze;
    String? n(String key, String unit, [int digits = 0]) =>
        f[key] == null ? null : '${f[key]!.toStringAsFixed(digits)}$unit';
    String? signed(String key) => f[key] == null ? null : '${f[key]! > 0 ? '+' : ''}${f[key]!.toStringAsFixed(1)} %';
    final rows = <(String, String?)>[
      ('Обороты', n('rpm', ' об/мин')),
      ('Скорость', n('speed', ' км/ч')),
      ('ОЖ', n('coolant', ' °C')),
      ('Нагрузка', n('load', ' %')),
      ('MAP', n('map', ' кПа')),
      ('Дроссель', n('throttle', ' %')),
      ('Воздух', n('iat', ' °C')),
      ('Угол зажигания', n('timing', '°', 1)),
      ('STFT', signed('stft')),
      ('LTFT', signed('ltft')),
      ('Контур', f['fuelSys'] == null ? null : _fuelSys(f['fuelSys']!)),
    ].where((r) => r.$2 != null).toList();

    return Container(
      margin: const EdgeInsets.only(top: 10, right: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: AppColors.glass,
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            dtc.freezeDtc == null ? 'СТОП-КАДР' : 'СТОП-КАДР · ${dtc.freezeDtc}',
            style: AppText.label.copyWith(fontSize: 13),
          ),
          const SizedBox(height: 2),
          const Text(
            'Условия в момент появления ошибки',
            style: TextStyle(fontSize: 13, color: AppColors.textTertiary),
          ),
          const SizedBox(height: 8),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(child: Text(label, style: const TextStyle(fontSize: 15, color: AppColors.textSecondary))),
                  Text(value!, style: const TextStyle(fontSize: 15, color: AppColors.textPrimary, fontFeatures: AppText.tabular)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DtcTile extends StatelessWidget {
  const _DtcTile({required this.code, required this.pending});

  final String code;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final color = pending ? AppColors.warning : AppColors.error;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: color.withValues(alpha: 0.6)),
            ),
            child: Text(
              code,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color, fontFeatures: AppText.tabular),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dtcDescription(code), style: const TextStyle(fontSize: 16, height: 1.3, color: AppColors.textPrimary)),
                if (pending)
                  const Text('ожидающая', style: TextStyle(fontSize: 13, color: AppColors.warning)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ trends

class _Trends extends StatefulWidget {
  const _Trends();

  @override
  State<_Trends> createState() => _TrendsState();
}

class _TrendsState extends State<_Trends> {
  late final Future<List<HealthDay>> _future = LogApi.healthHistory(90);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<HealthDay>>(
      future: _future,
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final days = snap.data!;
        if (days.length < 2) {
          return const _Empty(
            'Тренды появятся через несколько дней поездок.\n'
            'Раз в день на прогретом холостом ходу сохраняются коррекции, обороты, MAP и зарядка.',
          );
        }
        final drift = _ltftDrift(days);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (drift != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'LTFT за месяц ушёл на ${drift > 0 ? '+' : ''}${drift.toStringAsFixed(1)} % — '
                  '${drift > 0 ? 'смесь беднеет: начинающийся подсос воздуха, бензонасос, фильтр' : 'смесь богатеет: форсунки, лямбда-зонд'}',
                  style: const TextStyle(fontSize: 16, color: AppColors.warning),
                ),
              ),
            Expanded(
              child: GridView.count(
                crossAxisCount: 2,
                childAspectRatio: 2.2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                children: [
                  _TrendCard(title: 'LTFT, %', days: days, keyName: 'ltft', bar: ltftBar, digits: 1),
                  _TrendCard(title: 'Обороты ХХ', days: days, keyName: 'idle_rpm', bar: idleRpmBar),
                  _TrendCard(title: 'MAP на ХХ, кПа', days: days, keyName: 'map', bar: idleMapBar),
                  _TrendCard(title: 'Зарядка, В', days: days, keyName: 'volt', bar: chargingBar, digits: 2),
                  _TrendCard(title: 'STFT, %', days: days, keyName: 'stft', bar: stftBar, digits: 1),
                  _TrendCard(
                    title: 'Прогрев, мин',
                    days: days,
                    keyName: 'warmup',
                    bar: const HealthBar(min: 0, max: 30, okLo: 0, okHi: 12, warnLo: 0, warnHi: 20),
                    digits: 1,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Mean LTFT of the last 7 readings minus the first 7 within 30 days; null if < 10 readings or |drift| <= 5.
  static double? _ltftDrift(List<HealthDay> days) {
    final from = DateTime.now().subtract(const Duration(days: 30));
    final values = [
      for (final d in days)
        if (d.day.isAfter(from) && d.values['ltft'] != null) d.values['ltft']!,
    ];
    if (values.length < 10) return null;
    double mean(Iterable<double> xs) => xs.reduce((a, b) => a + b) / xs.length;
    final drift = mean(values.skip(values.length - 7)) - mean(values.take(7));
    return drift.abs() > 5 ? drift : null;
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({
    required this.title,
    required this.days,
    required this.keyName,
    required this.bar,
    this.digits = 0,
  });

  final String title;
  final List<HealthDay> days;
  final String keyName;
  final HealthBar bar;
  final int digits;

  @override
  Widget build(BuildContext context) {
    final points = [
      for (final d in days)
        if (d.values[keyName] != null) (d.day, d.values[keyName]!),
    ];
    final last = points.isEmpty ? null : points.last.$2;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: AppColors.glass,
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(title, style: const TextStyle(fontSize: 16, color: AppColors.textSecondary)),
              const Spacer(),
              Text(
                last == null ? '—' : last.toStringAsFixed(digits),
                style: TextStyle(
                  fontSize: 22,
                  fontFeatures: AppText.tabular,
                  color: last == null ? AppColors.textTertiary : healthColor(bar.status(last)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: points.length < 2
                ? const Center(child: Text('мало данных', style: TextStyle(fontSize: 15, color: AppColors.textTertiary)))
                : CustomPaint(painter: _TrendPainter(points, bar), size: Size.infinite),
          ),
        ],
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.points, this.bar);

  final List<(DateTime, double)> points;
  final HealthBar bar;

  @override
  void paint(Canvas canvas, Size size) {
    final values = points.map((p) => p.$2);
    // Y range: the norm zone plus the data, a little padding
    final lo = math.min(bar.okLo, values.reduce(math.min));
    final hi = math.max(bar.okHi, values.reduce(math.max));
    final pad = (hi - lo) * 0.15 + 0.01;
    final yMin = lo - pad;
    final yMax = hi + pad;
    final t0 = points.first.$1.millisecondsSinceEpoch.toDouble();
    final t1 = math.max(points.last.$1.millisecondsSinceEpoch.toDouble(), t0 + 1);
    Offset at((DateTime, double) p) => Offset(
          (p.$1.millisecondsSinceEpoch - t0) / (t1 - t0) * size.width,
          size.height - (p.$2 - yMin) / (yMax - yMin) * size.height,
        );
    double y(double v) => size.height - (v - yMin) / (yMax - yMin) * size.height;

    canvas.drawRect(
      Rect.fromLTRB(0, y(bar.okHi), size.width, y(bar.okLo)),
      Paint()..color = AppColors.ok.withValues(alpha: 0.10),
    );

    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..color = AppColors.accent,
    );
    for (final p in points) {
      canvas.drawCircle(at(p), 3, Paint()..color = healthColor(bar.status(p.$2)));
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.points != points;
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, color: AppColors.textSecondary, height: 1.4),
        ),
      );
}
