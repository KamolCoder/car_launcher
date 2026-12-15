import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';

/// Pairing code shown as a QR on the tablet.
class TelegramPairing {
  const TelegramPairing({required this.code, required this.link, required this.expiresAt});

  final String code;

  /// t.me/<bot>?start=<code>
  final String link;
  final DateTime expiresAt;
}

class TelegramStatus {
  const TelegramStatus({required this.linked, this.name});

  static const none = TelegramStatus(linked: false);

  final bool linked;

  /// "@user" or the Telegram first/last name.
  final String? name;
}

class TelegramException implements Exception {
  const TelegramException(this.message, {this.retry = false});

  final String message;

  /// Network trouble or rate limit: worth sending again later (see [TelegramApi.sendOrQueue]).
  final bool retry;

  @override
  String toString() => message;
}

/// Client of the Incar Telegram Worker (server/telegram). The bot token stays on the server;
/// the tablet keeps only its device token (SharedPreferences via TripRecorder settings).
class TelegramApi {
  TelegramApi._();

  static Future<String?> _token() async => (await LogApi.settings()).tgToken;

  /// New 10-minute code. Reuses the stored device token, so re-pairing moves the tablet to another chat.
  static Future<TelegramPairing> pair() async {
    final (code, body) = await _call('POST', '/api/pair', token: await _token());
    if (code != 200) throw TelegramException(_error(body));
    await LogApi.setSetting('tgToken', body['token'] as String);
    return TelegramPairing(
      code: body['code'] as String,
      link: body['link'] as String,
      expiresAt: DateTime.now().add(Duration(seconds: (body['expiresIn'] as num).toInt())),
    );
  }

  /// Linked chat as the server sees it; also refreshes the stored name.
  static Future<TelegramStatus> status() async {
    final token = await _token();
    if (token == null) return TelegramStatus.none;
    final (code, body) = await _call('GET', '/api/status', token: token);
    if (code == 401) {
      await _forget();
      return TelegramStatus.none;
    }
    if (code != 200) throw TelegramException(_error(body));
    final s = TelegramStatus(linked: body['linked'] as bool? ?? false, name: body['name'] as String?);
    await LogApi.setSetting('tgName', s.linked ? (s.name ?? 'Telegram') : null);
    return s;
  }

  /// Sends a Telegram-HTML message to the linked chat.
  static Future<void> send(String html) async {
    final token = await _token();
    if (token == null) throw const TelegramException('Telegram не подключён');
    final (code, body) = await _call('POST', '/api/report', token: token, body: {'text': html});
    if (code == 200) return;
    if (code == 401 || (code == 409 && body['error'] == 'blocked')) await _forget();
    if (code == 409) await LogApi.setSetting('tgName', null);
    throw TelegramException(_error(body), retry: code == 429 || code >= 500);
  }

  static const _queueMax = 30;
  static const _queueMaxAge = Duration(days: 3);
  static bool _flushing = false;

  /// Like [send], but offline the message waits in a queue (SharedPreferences) and goes out on the
  /// next [flushQueue] (the internet came back). Returns true when sent now. Never throws.
  static Future<bool> sendOrQueue(String html) async {
    try {
      await _flushQueueOnce();
      await send(html);
      return true;
    } on TelegramException catch (e) {
      if (e.retry) await _enqueue(html);
      return false;
    } catch (_) {
      await _enqueue(html);
      return false;
    }
  }

  /// Sends the waiting messages in order; stops at the first network failure. Never throws.
  static Future<void> flushQueue() async {
    try {
      await _flushQueueOnce();
    } catch (_) {
      // Next time
    }
  }

  static Future<void> _flushQueueOnce() async {
    if (_flushing) return;
    _flushing = true;
    try {
      var queue = await _loadQueue();
      while (queue.isNotEmpty) {
        final item = queue.first;
        final ts = DateTime.fromMillisecondsSinceEpoch((item['ts'] as num?)?.toInt() ?? 0);
        final age = DateTime.now().difference(ts);
        if (age <= _queueMaxAge) {
          try {
            // The time it was written, so a late message is not mistaken for a fresh one
            await send('${item['text']}\n\n<i>⏱ ${_hm(ts)} — отправлено с задержкой (не было интернета)</i>');
          } on TelegramException catch (e) {
            if (e.retry) return; // still offline: keep the rest
            // Not linked / blocked: the message can never go out, drop it
          }
        }
        queue = queue.sublist(1);
        await _saveQueue(queue);
      }
    } finally {
      _flushing = false;
    }
  }

  static String _hm(DateTime t) =>
      '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static Future<int> queueLength() async => (await _loadQueue()).length;

  static Future<List<Map<String, dynamic>>> _loadQueue() async {
    final raw = (await LogApi.settings()).tgQueue;
    if (raw == null || raw.isEmpty) return [];
    try {
      return [for (final e in jsonDecode(raw) as List) (e as Map).cast<String, dynamic>()];
    } on FormatException {
      return [];
    }
  }

  static Future<void> _saveQueue(List<Map<String, dynamic>> queue) =>
      LogApi.setSetting('tgQueue', queue.isEmpty ? null : jsonEncode(queue));

  static Future<void> _enqueue(String html) async {
    if (await _token() == null) return;
    final queue = await _loadQueue();
    queue.add({'ts': DateTime.now().millisecondsSinceEpoch, 'text': html});
    final trimmed = queue.length > _queueMax ? queue.sublist(queue.length - _queueMax) : queue;
    await _saveQueue(trimmed);
    await LogApi.logEvent('telegram', 'Нет интернета — сообщение в очереди (${trimmed.length})');
  }

  static Future<void> unlink() async {
    final token = await _token();
    if (token != null) {
      try {
        await _call('POST', '/api/unlink', token: token);
      } on TelegramException {
        // Offline: forget locally anyway; the server drops the device on the next /stop or never hears from it.
      }
    }
    await _forget();
  }

  static Future<void> _forget() async {
    await LogApi.setSetting('tgToken', null);
    await LogApi.setSetting('tgName', null);
  }

  static String _error(Map<String, dynamic> body) => switch (body['error']) {
        'not_linked' => 'Telegram не подключён',
        'blocked' => 'Бот заблокирован в Telegram — подключите заново',
        'unknown_device' => 'Планшет отключён в Telegram — подключите заново',
        'too_often' => 'Слишком часто, повторите через ${body['retryIn'] ?? 20} с',
        'telegram' => 'Telegram не принял сообщение',
        _ => 'Ошибка сервера',
      };

  static Future<(int, Map<String, dynamic>)> _call(
    String method,
    String path, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl(method, Uri.parse('${AppConfig.telegramApi}$path'));
      request.headers.set(HttpHeaders.userAgentHeader, 'incar/1.0');
      if (token != null) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(const Duration(seconds: 20));
      final text = await response.transform(utf8.decoder).join();
      Map<String, dynamic> data;
      try {
        data = (jsonDecode(text) as Map).cast<String, dynamic>();
      } on FormatException {
        data = const {};
      }
      return (response.statusCode, data);
    } on SocketException {
      throw const TelegramException('Нет интернета', retry: true);
    } on TimeoutException {
      throw const TelegramException('Сервер не отвечает', retry: true);
    } on HandshakeException {
      throw const TelegramException('Нет защищённого соединения с сервером', retry: true);
    } finally {
      client.close(force: true);
    }
  }
}
