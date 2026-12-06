import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/native_bridge.dart';
import '../../../core/providers.dart';
import '../../../core/theme.dart';
import '../../music/music_panel.dart';
import '../../music/round_button.dart';
import '../../obd/gear.dart';
import '../../weather/weather.dart';
import '../eco_bar.dart';
import '../home_cards.dart';
import '../quick_strip.dart';
import '../status_bar.dart';
import 'sport_gauge.dart';

/// "Sport" home theme: info screen with tabs on the left (music / trip / car / warnings),
/// big tachometer with a needle on the right (speed, gear, ECO, ODO in the center).
class SportHome extends ConsumerWidget {
  const SportHome({super.key, required this.compact, required this.gap});

  final bool compact;
  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gauge = const _GaugeArea();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatusBar(compact: compact),
        SizedBox(height: gap),
        QuickStrip(compact: compact, gap: gap),
        Expanded(
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 5, child: gauge),
                    SizedBox(height: gap),
                    const Expanded(flex: 4, child: InfoScreen()),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Expanded(flex: 8, child: InfoScreen()),
                    SizedBox(width: gap),
                    Expanded(flex: 12, child: gauge),
                  ],
                ),
        ),
      ],
    );
  }
}

// ================================================================== gauge

class _GaugeArea extends ConsumerWidget {
  const _GaugeArea();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final speed = ref.watch(currentSpeedProvider);
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final values = obd.connected ? obd.values : const <String, double>{};
    final rpm = values['rpm'];
    final gear = currentGear(values);
    final eco = obd.connected ? obd.eco : null;
    final odo = obd.log.odometer;
    final radar = ref.watch(radarProvider).when(data: (r) => r.next, loading: () => null, error: (_, __) => null);

    return Stack(
      children: [
        Center(
          child: SportGauge(
            rpm: rpm,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedNumber(
                  value: speed.kmh,
                  // Red while a camera is close and the speed is above its limit
                  style: TextStyle(
                    fontSize: 120,
                    fontWeight: FontWeight.w400,
                    color: radar != null && radar.alert && radar.over ? AppColors.error : Colors.white,
                    height: 1,
                  ),
                ),
                Text(speed.fromGps ? 'км/ч · GPS' : 'км/ч',
                    style: const TextStyle(fontSize: 22, color: Color(0xFFB8C0CC))),
                const SizedBox(height: 10),
                Container(
                  width: 240,
                  height: 2,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: [Color(0x00FFFFFF), Color(0xCCFFFFFF), Color(0x00FFFFFF)]),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      rpm == null ? '–' : (gear == null ? 'N' : '$gear'),
                      style: const TextStyle(fontSize: 88, fontWeight: FontWeight.w600, color: Colors.white, height: 1.05),
                    ),
                    if (shouldUpshift(values, gear))
                      const Icon(Icons.keyboard_double_arrow_up_rounded, size: 44, color: AppColors.ok),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(height: 30, child: eco != null && eco.score >= 70 ? const _EcoBadge() : null),
                const SizedBox(height: 10),
                // Camera ahead takes the ODO line (fixed height: the speed does not jump when it appears)
                SizedBox(
                  height: 44,
                  child: Center(
                    child: radar != null
                        ? RadarChip(radar: radar)
                        : Text(
                            odo == null ? 'ODO —' : 'ODO  ${formatKm(odo)} km',
                            style: const TextStyle(fontSize: 24, color: Colors.white, fontFeatures: AppText.tabular),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EcoBadge extends StatelessWidget {
  const _EcoBadge();

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: const Color(0xFF6BD13A), borderRadius: BorderRadius.circular(3)),
            child: const Text('ECO',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0B1A05), letterSpacing: 1)),
          ),
          const SizedBox(width: 6),
          const Text('MODE',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF6BD13A), letterSpacing: 1)),
        ],
      );
}

// ================================================================== info screen

/// Selected tab, kept across rebuilds and theme switches.
final _infoTab = ValueNotifier<int>(0);

/// Direction of the last tab change: 1 = next (content comes from below), -1 = previous.
int _infoDir = 1;

void _selectTab(int i) {
  if (i == _infoTab.value || i < 0 || i >= InfoScreen.tabCount) return;
  HapticFeedback.selectionClick();
  _infoDir = i > _infoTab.value ? 1 : -1;
  _infoTab.value = i;
}

/// Left "cluster screen": coolant + outside temp on top, icon tabs, content, fuel gauge at the bottom.
class InfoScreen extends ConsumerWidget {
  const InfoScreen({super.key});

  static const lcdBlue = Color(0xFF2F7BFF);
  static int get tabCount => _tabs.length;
  static const _tabs = [
    Icons.music_note_rounded,
    Icons.route_rounded,
    Icons.directions_car_filled_rounded,
    Icons.warning_amber_rounded,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final obd = ref.watch(obdStateProvider).when(
          data: (v) => v,
          loading: () => ObdState.unknown,
          error: (_, __) => ObdState.unknown,
        );
    final weather = ref.watch(weatherProvider).when(data: (w) => w, loading: () => null, error: (_, __) => null);
    final coolant = obd.connected ? obd.values['coolant'] : null;
    final warnings = (obd.dtc.stored?.length ?? 0) + (obd.dtc.pending?.length ?? 0);

    // Low panel (split screen): coolant row hidden (it is in the status bar), smaller tabs and gaps
    return LayoutBuilder(builder: (context, box) {
    final dense = box.maxHeight < 330;
    final gapV = dense ? 8.0 : 12.0;
    return Container(
      padding: dense ? const EdgeInsets.fromLTRB(16, 10, 16, 10) : const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0x33FFFFFF)),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0E1420), Color(0xFF070A10)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!dense) ...[
          Row(
            children: [
              Expanded(child: _CoolantGauge(coolant)),
              const SizedBox(width: 20),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('СНАРУЖИ', style: TextStyle(fontSize: 12, color: Color(0xFF9AA1AC), letterSpacing: 1.2)),
                  Text(weather == null ? '—' : formatTemp(weather.temp),
                      style: const TextStyle(fontSize: 26, color: Colors.white, fontFeatures: AppText.tabular)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ],
          ValueListenableBuilder<int>(
            valueListenable: _infoTab,
            builder: (context, tab, _) => Row(
              children: [
                for (var i = 0; i < _tabs.length; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _selectTab(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        height: dense ? 40 : 48,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: tab == i ? lcdBlue.withValues(alpha: 0.85) : const Color(0x14FFFFFF),
                          border: Border.all(color: tab == i ? const Color(0xFF8DB6FF) : const Color(0x22FFFFFF)),
                        ),
                        child: Icon(
                          _tabs[i],
                          size: 26,
                          color: i == 3 && warnings > 0 ? AppColors.warning : Colors.white.withValues(alpha: tab == i ? 1 : 0.7),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: gapV),
          // Vertical swipe: up = next tab, down = previous (horizontal swipe turns launcher pages)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -250) _selectTab(_infoTab.value + 1);
                if (v > 250) _selectTab(_infoTab.value - 1);
              },
              child: ValueListenableBuilder<int>(
              valueListenable: _infoTab,
              builder: (context, tab, _) => AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (current, previous) => Stack(children: [...previous, if (current != null) current]),
                transitionBuilder: (child, anim) {
                  final incoming = child.key == ValueKey(tab);
                  final from = Offset(0, (incoming ? _infoDir : -_infoDir) * 0.35);
                  return ClipRect(
                    child: SlideTransition(
                      position: Tween(begin: from, end: Offset.zero).animate(anim),
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey(tab),
                  child: switch (tab) {
                    0 => const _MusicTab(),
                    1 => _TripTab(obd: obd),
                    2 => _CarTab(obd: obd),
                    _ => _WarningsTab(obd: obd),
                  },
                ),
              ),
            ),
            ),
          ),
          SizedBox(height: gapV),
          _FuelGauge(obd: obd),
        ],
      ),
    );
    });
  }
}

/// C ▮▮▮▮▮▯▯ H: 8 segments from 50 to 115 °C; amber from 101, red from 105.
class _CoolantGauge extends StatelessWidget {
  const _CoolantGauge(this.t);

  final double? t;

  @override
  Widget build(BuildContext context) {
    const segs = 8;
    final lit = t == null ? 0 : (((t! - 50) / (115 - 50)) * segs).ceil().clamp(1, segs);
    final color = t == null
        ? AppColors.textTertiary
        : t! >= 105
            ? AppColors.error
            : t! >= 101
                ? AppColors.warning
                : t! < 70
                    ? AppColors.cold
                    : Colors.white;
    return Row(
      children: [
        const Text('C', style: TextStyle(fontSize: 16, color: Color(0xFF9AA1AC))),
        const SizedBox(width: 6),
        for (var i = 0; i < segs; i++)
          Expanded(
            child: Container(
              height: 12,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              color: i < lit ? (i >= segs - 2 ? AppColors.error : color) : const Color(0x22FFFFFF),
            ),
          ),
        const SizedBox(width: 6),
        const Text('H', style: TextStyle(fontSize: 16, color: Color(0xFF9AA1AC))),
        const SizedBox(width: 10),
        Icon(Icons.thermostat_rounded, size: 20, color: color),
        Text(t == null ? '—' : '${t!.round()}°',
            style: TextStyle(fontSize: 18, color: color, fontWeight: FontWeight.w600, fontFeatures: AppText.tabular)),
      ],
    );
  }
}

/// E ▮▮▮▮▯▯ F + liters and range (OBD fuel level or logbook estimate).
class _FuelGauge extends ConsumerWidget {
  const _FuelGauge({required this.obd});

  final ObdState obd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(liveLogProvider);
    final fuel = fuelLeft(obd.connected ? obd.values : const {}, log);
    final pct = fuel.pct;
    final l100 = obd.connected ? obd.eco?.l100 : null;
    final liters = fuel.liters;
    final range = liters != null && l100 != null && l100 > 1 ? liters / l100 * 100 : log.range;
    final low = pct != null && pct < 15;
    final color = low ? AppColors.warning : Colors.white;
    return Row(
      children: [
        Icon(Icons.local_gas_station_rounded, size: 22, color: low ? AppColors.warning : const Color(0xFF9AA1AC)),
        const SizedBox(width: 8),
        const Text('E', style: TextStyle(fontSize: 16, color: Color(0xFF9AA1AC))),
        const SizedBox(width: 6),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              minHeight: 8,
              value: pct == null ? 0 : (pct / 100).clamp(0.0, 1.0),
              backgroundColor: const Color(0x22FFFFFF),
              color: low ? AppColors.warning : Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 6),
        const Text('F', style: TextStyle(fontSize: 16, color: Color(0xFF9AA1AC))),
        const SizedBox(width: 14),
        Text(
          [
            if (liters != null) '${liters.round()} л',
            if (range != null) '~${range.round()} км',
          ].join(' · ').ifEmpty('—'),
          style: TextStyle(fontSize: 18, color: color, fontFeatures: AppText.tabular),
        ),
      ],
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

// ------------------------------------------------------------------ tabs

class _MusicTab extends ConsumerWidget {
  const _MusicTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = ref.watch(mediaStateProvider).when(data: (s) => s, loading: () => null, error: (_, __) => null);
    final playing = media?.playing ?? false;
    final has = media?.hasSession ?? false;
    final Uint8List? art = media?.art;

    void playPause() {
      HapticFeedback.mediumImpact();
      if (has) {
        NativeBridge.toggle();
      } else {
        NativeBridge.startYandex();
      }
    }

    // Sizes fit both the height given and the width: prev + play + next = big · (1 + 2 · 0.78) + gaps
    Widget controls(double maxBig) => LayoutBuilder(builder: (context, box) {
          final big = maxBig.clamp(40.0, box.maxWidth / 2.9);
          return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            RoundButton(icon: Icons.skip_previous_rounded, size: big * 0.78, onTap: NativeBridge.previous),
            RoundButton(
              icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: big,
              filled: true,
              onTap: playPause,
            ),
            RoundButton(icon: Icons.skip_next_rounded, size: big * 0.78, onTap: NativeBridge.next),
          ],
        );
        });
    final title = media?.title ?? (has ? '—' : 'Нажмите ▶ — Яндекс Музыка');
    final artist = media?.artist ?? '';

    return LayoutBuilder(builder: (context, box) {
      // Low screen (split screen): small one-line track info + big buttons
      if (box.maxHeight < 170) {
        final big = box.maxHeight.clamp(48.0, 84.0);
        return Row(
          children: [
            Expanded(
              flex: 2,
              // Swipe left / right: next / previous track
              child: SwipeTrack(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    [title, artist].where((e) => e.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, color: Colors.white),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(flex: 3, child: controls(big)),
          ],
        );
      }
      // Compact track line on top, the rest goes to the buttons
      final big = (box.maxHeight - 80 - 12).clamp(56.0, 120.0);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Swipe left / right: next / previous track
          SizedBox(
            height: 80,
            child: SwipeTrack(
              child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: [InfoScreen.lcdBlue.withValues(alpha: 0.55), InfoScreen.lcdBlue.withValues(alpha: 0.18)],
              ),
              border: Border.all(color: const Color(0x558DB6FF)),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox.square(
                    dimension: 60,
                    child: art != null
                        ? Image.memory(art, fit: BoxFit.cover, gaplessPlayback: true)
                        : const ColoredBox(
                            color: Color(0x33FFFFFF),
                            child: Icon(Icons.music_note_rounded, size: 30, color: Colors.white),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, color: Colors.white, fontWeight: FontWeight.w600)),
                      if (artist.isNotEmpty)
                        Text(artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, color: Color(0xFFD0DCF2))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ),
          ),
          const SizedBox(height: 12),
          Expanded(child: Center(child: controls(big))),
        ],
      );
    });
  }
}

/// Label · value rows, LCD style.
class _Rows extends StatelessWidget {
  const _Rows(this.rows);

  final List<(String, String, Color?)> rows;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: box.maxWidth,
            child: Column(
              children: [
                for (final (label, value, color) in rows)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0x18FFFFFF)))),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(label, style: const TextStyle(fontSize: 18, color: Color(0xFF9AA1AC))),
                        ),
                        Text(value,
                            style: TextStyle(
                                fontSize: 22, color: color ?? Colors.white, fontFeatures: AppText.tabular)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _TripTab extends ConsumerWidget {
  const _TripTab({required this.obd});

  final ObdState obd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = obd.log;
    final price = ref.watch(carSettingsProvider).when(data: (s) => s.fuelPrice, loading: () => 0.0, error: (_, __) => 0.0);
    final km = log.tripKm;
    final liters = log.tripLiters;
    final secs = log.tripSeconds;
    final per100 = km != null && liters != null && km > 1 ? liters / km * 100 : null;
    final cost = liters != null && price > 0 ? liters * price : null;
    String dur(double s) {
      final m = (s / 60).round();
      return m >= 60 ? '${m ~/ 60} ч ${m % 60} мин' : '$m мин';
    }

    return _Rows([
      ('Поездка', km == null ? '—' : '${km.toStringAsFixed(1)} км', null),
      ('Мотор работал', secs == null ? '—' : dur(secs), null),
      ('Топливо', liters == null ? '—' : '${liters.toStringAsFixed(2)} л', null),
      ('Расход', per100 == null ? '—' : '${per100.toStringAsFixed(1)} л/100', null),
      ('Стоимость', cost == null ? '—' : '${formatKm(cost)} сум', null),
      ('Сегодня', log.todayKm == null ? '—' : '${log.todayKm!.toStringAsFixed(1)} км', null),
    ]);
  }
}

class _CarTab extends StatelessWidget {
  const _CarTab({required this.obd});

  final ObdState obd;

  @override
  Widget build(BuildContext context) {
    final v = obd.connected ? obd.values : const <String, double>{};
    final volt = v['voltage'];
    final oil = obd.log.oilKmLeft;
    final eco = obd.connected ? obd.eco : null;
    return _Rows([
      ('OBD', obd.connected ? 'на связи' : 'нет связи', obd.connected ? AppColors.ok : AppColors.textTertiary),
      (
        'АКБ',
        volt == null ? '—' : '${volt.toStringAsFixed(1)} В',
        volt != null && (volt < 12.0 || volt > 14.8) ? AppColors.warning : null,
      ),
      ('Воздух на впуске', v['iat'] == null ? '—' : '${v['iat']!.round()}°', null),
      ('Нагрузка', v['load'] == null ? '—' : '${v['load']!.round()} %', null),
      ('Стиль · 20 мин', eco == null ? '—' : '${EcoBar.labelFor(eco.score)} · ${eco.score.round()}',
          eco == null ? null : EcoBar.colorFor(eco.score)),
      (
        'Масло',
        oil == null ? '—' : (oil <= 0 ? 'пора менять' : 'через ${formatKm(oil)} км'),
        oil != null && oil < 500 ? AppColors.warning : null,
      ),
    ]);
  }
}

class _WarningsTab extends StatelessWidget {
  const _WarningsTab({required this.obd});

  final ObdState obd;

  @override
  Widget build(BuildContext context) {
    final stored = obd.dtc.stored ?? const [];
    final pending = obd.dtc.pending ?? const [];
    final oil = obd.log.oilKmLeft;
    final volt = obd.connected ? obd.values['voltage'] : null;
    final coolant = obd.connected ? obd.values['coolant'] : null;
    final rows = <(String, String, Color?)>[
      for (final c in stored) ('Ошибка двигателя', c, AppColors.error),
      for (final c in pending) ('Ожидающая ошибка', c, AppColors.warning),
      if (coolant != null && coolant >= 105) ('Перегрев', '${coolant.round()}°', AppColors.error),
      if (volt != null && volt < 12.0) ('Низкое напряжение', '${volt.toStringAsFixed(1)} В', AppColors.warning),
      if (oil != null && oil < 500) ('Замена масла', oil <= 0 ? 'просрочена' : 'через ${formatKm(oil)} км', AppColors.warning),
    ];
    if (rows.isEmpty) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_rounded, color: AppColors.ok, size: 30),
            const SizedBox(width: 10),
            Text(obd.dtc.readAt == null ? 'Предупреждений нет' : 'Ошибок нет',
                style: const TextStyle(fontSize: 22, color: Colors.white)),
          ],
        ),
      );
    }
    return _Rows(rows);
  }
}

/// Theme ids for the 'homeTheme' setting.
abstract final class HomeTheme {
  static const classic = 'classic';
  static const sport = 'sport';
}

