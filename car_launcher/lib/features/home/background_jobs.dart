import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../telegram/telegram_api.dart';
import '../telegram/telegram_monthly.dart';

/// Invisible: work that follows the internet coming back. Only in the main launcher, not in the
/// split-screen copy (both would send the same Telegram messages).
///  - queued Telegram messages (sent while offline) go out;
///  - the monthly car report for the previous month, once, at the first chance in a new month.
class BackgroundJobs extends ConsumerStatefulWidget {
  const BackgroundJobs({super.key});

  @override
  ConsumerState<BackgroundJobs> createState() => _BackgroundJobsState();
}

class _BackgroundJobsState extends ConsumerState<BackgroundJobs> {
  bool? _main;

  @override
  void initState() {
    super.initState();
    NativeBridge.isDashboard().then((d) {
      _main = !d;
      _run();
    }).catchError((_) {});
  }

  Future<void> _run() async {
    if (_main != true) return;
    await TelegramApi.flushQueue();
    await MonthlyReport.sendIfDue();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<CarStatus>>(carStatusProvider, (prev, next) {
      NetStatus status(AsyncValue<CarStatus>? v) => v == null
          ? NetStatus.unknown
          : v.when(data: (s) => s.net.status, loading: () => NetStatus.unknown, error: (_, __) => NetStatus.unknown);
      if (status(next) == NetStatus.online && status(prev) != NetStatus.online) unawaited(_run());
    });
    return const SizedBox.shrink();
  }
}
