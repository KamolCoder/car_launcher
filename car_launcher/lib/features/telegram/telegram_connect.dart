import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';
import '../health/health_rules.dart';
import 'telegram_api.dart';
import 'telegram_report.dart';

/// QR pairing: the tablet shows t.me/<bot>?start=<code>, the owner scans it with a phone and taps
/// Start; the dialog polls the Worker and closes itself once the chat is linked. Returns true if linked.
Future<bool> showTelegramConnect(BuildContext context) async =>
    await showDialog<bool>(context: context, builder: (_) => const _ConnectDialog()) ?? false;

/// "Отправить в Telegram": pairs first if needed, then sends the report and shows the result.
Future<void> sendHealthToTelegram(BuildContext context, ObdState obd, HealthReport report) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text, {bool error = false}) => messenger.showSnackBar(SnackBar(
        content: Text(text, style: const TextStyle(fontSize: 17)),
        backgroundColor: error ? AppColors.error : AppColors.surfaceHigh,
        behavior: SnackBarBehavior.floating,
      ));

  if ((await LogApi.settings()).tgName == null) {
    if (!context.mounted || !await showTelegramConnect(context)) return;
  }
  try {
    await TelegramApi.send(buildHealthReport(obd, report));
    say('Отчёт отправлен в Telegram');
  } on TelegramException catch (e) {
    say(e.message, error: true);
  }
}

/// Paper-plane button for the health strip.
class TelegramSendButton extends StatefulWidget {
  const TelegramSendButton({super.key, required this.obd, required this.report});

  final ObdState obd;
  final HealthReport report;

  @override
  State<TelegramSendButton> createState() => _TelegramSendButtonState();
}

class _TelegramSendButtonState extends State<TelegramSendButton> {
  bool _busy = false;

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      await sendHealthToTelegram(context, widget.obd, widget.report);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: 'Отправить в Telegram',
      onPressed: _busy ? null : _send,
      icon: _busy
          ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
          : const Icon(Icons.send_rounded, size: 24),
    );
  }
}

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog();

  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog> {
  static const _pollEvery = Duration(seconds: 2);

  TelegramPairing? _pairing;
  String? _error;
  TelegramStatus? _linked;
  Timer? _poll;
  Timer? _tick;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _start();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _poll?.cancel();
    setState(() {
      _pairing = null;
      _error = null;
    });
    try {
      final p = await TelegramApi.pair();
      if (!mounted) return;
      setState(() => _pairing = p);
      _poll = Timer.periodic(_pollEvery, (_) => _check());
    } on TelegramException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _check() async {
    final p = _pairing;
    if (_checking || p == null || DateTime.now().isAfter(p.expiresAt)) return;
    _checking = true;
    try {
      final s = await TelegramApi.status();
      if (!mounted || !s.linked) return;
      _poll?.cancel();
      setState(() => _linked = s);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (mounted) Navigator.of(context).pop(true);
    } on TelegramException {
      // Network blip: keep polling.
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _pairing;
    final left = p?.expiresAt.difference(DateTime.now());
    final expired = left != null && left.isNegative;

    final Widget body;
    if (_linked != null) {
      body = _Message(
        icon: const Icon(Icons.check_circle_rounded, color: AppColors.ok, size: 72),
        text: 'Подключено: ${_linked!.name ?? 'Telegram'}',
      );
    } else if (_error != null) {
      body = _Message(
        icon: const Icon(Icons.cloud_off_rounded, color: AppColors.error, size: 64),
        text: _error!,
      );
    } else if (p == null) {
      body = const SizedBox(height: 280, child: Center(child: CircularProgressIndicator()));
    } else {
      body = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
            child: Opacity(
              opacity: expired ? 0.15 : 1,
              child: QrImageView(data: p.link, size: 260, padding: EdgeInsets.zero, backgroundColor: Colors.white),
            ),
          ),
          const SizedBox(width: 28),
          SizedBox(
            width: 330,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _Step(1, 'Откройте камеру на телефоне и наведите на QR-код'),
                const _Step(2, 'Откроется Telegram — нажмите «Старт»'),
                const _Step(3, 'Готово: отчёты будут приходить в этот чат'),
                const SizedBox(height: 14),
                Text(
                  expired ? 'Код истёк' : 'Код ${p.code} · ещё ${left!.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                  style: TextStyle(fontSize: 15, color: expired ? AppColors.warning : AppColors.textTertiary),
                ),
                if (!expired)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        SizedBox(width: 10),
                        Text('Жду подтверждения…', style: TextStyle(fontSize: 15, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.send_rounded, color: AppColors.accent),
          SizedBox(width: 12),
          Text('Подключить Telegram', style: TextStyle(fontSize: 22)),
        ],
      ),
      content: body,
      actions: [
        if (_linked == null) TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Отмена')),
        if (_linked == null && (_error != null || expired))
          FilledButton(onPressed: _start, child: Text(expired ? 'Новый код' : 'Повторить')),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.n, this.text);

  final int n;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: AppColors.accent.withValues(alpha: 0.18),
            child: Text('$n', style: const TextStyle(fontSize: 14, color: AppColors.accent, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 17, height: 1.3))),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final Widget icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 420,
      height: 220,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20)),
        ],
      ),
    );
  }
}
