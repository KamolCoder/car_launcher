import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../telegram/telegram_api.dart';

/// Car battery critical with the engine off (BatteryGuard.kt level >= 2): red edges + a card
/// "start the engine". Level 1 is only the amber chip in the status bar.
/// Each rise to level 2 / 3 also goes to Telegram (the driver may have left the car with ACC on).
class AccuOverlay extends ConsumerStatefulWidget {
  const AccuOverlay({super.key});

  @override
  ConsumerState<AccuOverlay> createState() => _AccuOverlayState();
}

class _AccuOverlayState extends ConsumerState<AccuOverlay> {
  /// Level the driver closed the card at; a higher level shows it again.
  int _dismissed = 0;

  static AccuAlert _accu(AsyncValue<CarStatus> v) => v.when(
        data: (s) => s.accu,
        loading: () => AccuAlert.none,
        error: (_, __) => AccuAlert.none,
      );

  Future<void> _notify(AccuAlert a) async {
    // The split-screen copy runs the same widget: only the main launcher sends
    try {
      if (await NativeBridge.isDashboard()) return;
    } catch (_) {
      return;
    }
    final volt = a.voltage == null ? '' : ' ${a.voltage!.toStringAsFixed(1)} В.';
    final text = a.level >= 3
        ? '🔴 <b>АКБ разряжена</b>:$volt Двигатель не заведён, музыка остановлена. Заведите двигатель.'
        : '🟠 <b>АКБ садится</b>:$volt Зажигание включено, двигатель не заведён'
            '${a.minutes == null ? '' : ', до критического уровня ~${a.minutes} мин'}.';
    try {
      await TelegramApi.send(text);
    } catch (_) {
      // Not linked or offline: the alarm on the screen is enough
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<CarStatus>>(carStatusProvider, (prev, next) {
      final before = prev == null ? 0 : _accu(prev).level;
      final now = _accu(next);
      if (now.level >= 2 && now.level > before) _notify(now);
      if (now.level < _dismissed) setState(() => _dismissed = now.level);
    });

    final accu = _accu(ref.watch(carStatusProvider));
    final show = accu.level >= 2 && accu.level > _dismissed;

    return IgnorePointer(
      ignoring: !show,
      child: AnimatedOpacity(
        opacity: show ? 1 : 0,
        duration: const Duration(milliseconds: 300),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const IgnorePointer(child: _RedEdges()),
            Align(
              alignment: const Alignment(0, -0.6),
              child: _Card(accu: accu, onClose: () => setState(() => _dismissed = accu.level)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.accu, required this.onClose});

  final AccuAlert accu;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final volt = accu.voltage;
    final minutes = accu.minutes;
    final cutoff = accu.level >= 3;
    return Container(
      constraints: const BoxConstraints(maxWidth: 560),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.fromLTRB(28, 24, 20, 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.error, width: 2),
        boxShadow: [BoxShadow(color: AppColors.error.withValues(alpha: 0.4), blurRadius: 32)],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.car_repair_rounded, size: 56, color: AppColors.error),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  cutoff ? 'АКБ разряжена' : 'АКБ садится',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 6),
                if (volt != null)
                  Text(
                    '${volt.toStringAsFixed(1)} В',
                    style: const TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w300,
                      color: AppColors.error,
                      fontFeatures: AppText.tabular,
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  cutoff
                      ? 'Музыка остановлена. Заведите двигатель, иначе стартер может не провернуть.'
                      : 'Заведите двигатель${minutes == null ? '' : ' — до критического уровня ~$minutes мин'}.',
                  style: const TextStyle(fontSize: 18, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onClose,
            tooltip: 'Скрыть',
            iconSize: 32,
            icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _RedEdges extends StatelessWidget {
  const _RedEdges();

  @override
  Widget build(BuildContext context) {
    Widget edge(Alignment from, Alignment to, {double? width, double? height}) => Align(
          alignment: from,
          child: SizedBox(
            width: width ?? double.infinity,
            height: height ?? double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: from,
                  end: to,
                  colors: [AppColors.error.withValues(alpha: 0.55), AppColors.error.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        edge(Alignment.topCenter, Alignment.bottomCenter, height: 70),
        edge(Alignment.bottomCenter, Alignment.topCenter, height: 70),
        edge(Alignment.centerLeft, Alignment.centerRight, width: 70),
        edge(Alignment.centerRight, Alignment.centerLeft, width: 70),
      ],
    );
  }
}
