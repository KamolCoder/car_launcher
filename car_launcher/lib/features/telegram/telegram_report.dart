import '../../core/platform/native_bridge.dart';
import '../health/dtc_codes.dart';
import '../health/health_rules.dart';

/// Diagnostic report as Telegram HTML (only <b>, <i>, <code> are used; text is escaped).
///
/// 🚗 Incar · диагностика
/// 08.12.2026 14:05 · пробег 123 456 км
/// Индекс 82/100 — Норма
/// ❗ Ошибки · стоп-кадр · ⚠️ замечания (worst first) · ✅ в норме
String buildHealthReport(ObdState obd, HealthReport report, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final b = StringBuffer();
  final odo = obd.log.odometer;

  b.writeln('🚗 <b>Incar · диагностика</b>');
  b.writeln('${_date(t)} ${_two(t.hour)}:${_two(t.minute)}${odo == null ? '' : ' · пробег ${_thousands(odo)} км'}');

  if (!report.connected) {
    b.writeln();
    b.writeln('⚪️ OBD-адаптер не подключён — показаны последние известные данные.');
  }

  b.writeln();
  b.writeln(report.index == null
      ? '<b>Индекс: нет данных</b>'
      : '${_dot(report.status)} <b>Индекс ${report.index}/100 — ${_e(report.grade)}</b>');
  if (report.connected && !report.idleReady) {
    b.writeln('<i>Неполная оценка: мотор не прогрет или не было минуты холостого хода.</i>');
  }

  // Trouble codes
  final dtc = obd.dtc;
  final stored = dtc.stored ?? const <String>[];
  final pending = (dtc.pending ?? const <String>[]).where((c) => !stored.contains(c)).toList();
  b.writeln();
  if (dtc.stored == null) {
    b.writeln('Коды ошибок ещё не прочитаны.');
  } else if (stored.isEmpty && pending.isEmpty) {
    b.writeln('✅ Ошибок в памяти ЭБУ нет');
  } else {
    if (stored.isNotEmpty) {
      b.writeln('❗ <b>Ошибки (${stored.length})</b>');
      for (final c in stored) {
        b.writeln('<code>$c</code> — ${_e(dtcDescription(c))}');
      }
    }
    if (pending.isNotEmpty) {
      if (stored.isNotEmpty) b.writeln();
      b.writeln('⏳ <b>Ожидающие (${pending.length})</b>');
      for (final c in pending) {
        b.writeln('<code>$c</code> — ${_e(dtcDescription(c))}');
      }
    }
    final freeze = freezeFrameRows(dtc.freeze);
    if (freeze.isNotEmpty) {
      b.writeln();
      b.writeln('📸 <b>Стоп-кадр${dtc.freezeDtc == null ? '' : ' ${_e(dtc.freezeDtc!)}'}</b>');
      b.writeln(_e(freeze.map((r) => '${r.$1} ${r.$2}').join(' · ')));
    }
  }

  // Readings out of norm
  final problems = report.problems;
  if (problems.isNotEmpty) {
    b.writeln();
    b.writeln('⚠️ <b>Замечания (${problems.length})</b>');
    for (final i in problems) {
      b.write('${_dot(i.status)} ${_e(i.title)}: <b>${_e(i.value)}</b>');
      if (i.norm.isNotEmpty) b.write(' <i>(норма ${_e(i.norm)})</i>');
      b.writeln();
      if (i.hint != null && i.hint!.isNotEmpty) b.writeln('   ${_e(i.hint!)}');
    }
  }

  final ok = report.items.where((i) => i.status == HealthStatus.ok).toList();
  if (ok.isNotEmpty) {
    b.writeln();
    b.writeln('✅ <b>В норме</b>');
    b.writeln(_e(ok.map((i) => '${i.title} ${i.value}').join(' · ')));
  }

  return b.toString().trimRight();
}

String _dot(HealthStatus s) => switch (s) {
      HealthStatus.ok => '🟢',
      HealthStatus.warn => '🟡',
      HealthStatus.bad => '🔴',
      HealthStatus.unknown => '⚪️',
    };

String _e(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

String _two(int v) => v.toString().padLeft(2, '0');

String _date(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year}';

/// 123456.7 -> "123 456"
String _thousands(double v) {
  final s = v.round().toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(' ');
    out.write(s[i]);
  }
  return out.toString();
}
