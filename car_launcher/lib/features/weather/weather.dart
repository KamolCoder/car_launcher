import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/theme.dart';

import 'weather_icon.dart';

class HourForecast {
  const HourForecast({required this.time, required this.temp, required this.code, required this.isDay});

  final DateTime time;
  final double temp;
  final int code;
  final bool isDay;
}

class Weather {
  const Weather({
    required this.temp,
    required this.feelsLike,
    required this.code,
    required this.isDay,
    required this.windMs,
    required this.humidity,
    required this.todayMax,
    required this.todayMin,
    required this.hours,
    required this.fetchedAt,
  });

  final double temp;
  final double feelsLike;

  /// WMO weather code.
  final int code;
  final bool isDay;
  final double windMs;
  final int humidity;
  final double todayMax;
  final double todayMin;

  /// Next hours, starting from the next full hour.
  final List<HourForecast> hours;
  final DateTime fetchedAt;

  /// Open-Meteo response (timezone=auto -> times are local, no offset).
  factory Weather.fromJson(Map<String, dynamic> j, DateTime now) {
    final current = j['current'] as Map<String, dynamic>;
    final daily = j['daily'] as Map<String, dynamic>;
    final hourly = j['hourly'] as Map<String, dynamic>;

    final times = (hourly['time'] as List).cast<String>();
    final temps = (hourly['temperature_2m'] as List).cast<num>();
    final codes = (hourly['weather_code'] as List).cast<num>();
    final days = (hourly['is_day'] as List).cast<num>();

    final hours = <HourForecast>[];
    for (var i = 0; i < times.length && hours.length < 6; i++) {
      final t = DateTime.parse(times[i]);
      if (!t.isAfter(now)) continue;
      hours.add(HourForecast(
        time: t,
        temp: temps[i].toDouble(),
        code: codes[i].toInt(),
        isDay: days[i] == 1,
      ));
    }

    return Weather(
      temp: (current['temperature_2m'] as num).toDouble(),
      feelsLike: (current['apparent_temperature'] as num).toDouble(),
      code: (current['weather_code'] as num).toInt(),
      isDay: current['is_day'] == 1,
      windMs: (current['wind_speed_10m'] as num).toDouble(),
      humidity: (current['relative_humidity_2m'] as num).toInt(),
      todayMax: ((daily['temperature_2m_max'] as List).first as num).toDouble(),
      todayMin: ((daily['temperature_2m_min'] as List).first as num).toDouble(),
      hours: hours,
      fetchedAt: now,
    );
  }
}

/// Open-Meteo: free, no API key.
class WeatherService {
  WeatherService._();

  /// Fallback when GPS is unavailable: Tashkent.
  static const _fallbackLat = 41.3111;
  static const _fallbackLon = 69.2797;

  static Future<(double, double)> _location() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) return (last.latitude, last.longitude);
        final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
        ).timeout(const Duration(seconds: 15));
        return (p.latitude, p.longitude);
      }
    } catch (_) {
      // fall through to the default city
    }
    return (_fallbackLat, _fallbackLon);
  }

  static Future<Weather> fetch() async {
    final (lat, lon) = await _location();
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': lat.toStringAsFixed(3),
      'longitude': lon.toStringAsFixed(3),
      'current': 'temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m',
      'hourly': 'temperature_2m,weather_code,is_day',
      'daily': 'temperature_2m_max,temperature_2m_min',
      'timezone': 'auto',
      'forecast_days': '2',
      'wind_speed_unit': 'ms',
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      final body = await response.transform(utf8.decoder).join();
      return Weather.fromJson(jsonDecode(body) as Map<String, dynamic>, DateTime.now());
    } finally {
      client.close(force: true);
    }
  }
}

/// Refreshes every 20 min; on error retries in 2 min and keeps showing the last good value.
final weatherProvider = StreamProvider<Weather?>((ref) {
  const refresh = Duration(minutes: 20);
  const retry = Duration(minutes: 2);

  final controller = StreamController<Weather?>();
  Weather? last;
  Timer? timer;
  var disposed = false;

  Future<void> load() async {
    Duration next = refresh;
    try {
      last = await WeatherService.fetch();
    } catch (_) {
      next = retry;
    }
    if (disposed) return;
    controller.add(last);
    timer = Timer(next, load);
  }

  load();
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
    controller.close();
  });
  return controller.stream;
});

/// WMO code -> (description, icon, color).
(String, IconData, Color) weatherLook(int code, bool isDay) {
  const sun = Color(0xFFFFC94D);
  const cloud = Color(0xFFB0B5BE);
  const rain = AppColors.cold;
  const snow = Color(0xFFE6F0FF);

  return switch (code) {
    0 => isDay ? ('Ясно', Icons.wb_sunny_rounded, sun) : ('Ясно', Icons.nightlight_round, cloud),
    1 => isDay
        ? ('Преимущественно ясно', Icons.wb_sunny_rounded, sun)
        : ('Преимущественно ясно', Icons.nightlight_round, cloud),
    2 => ('Переменная облачность', Icons.cloud_queue_rounded, cloud),
    3 => ('Пасмурно', Icons.cloud_rounded, cloud),
    45 || 48 => ('Туман', Icons.dehaze_rounded, cloud),
    51 || 53 || 55 || 56 || 57 => ('Морось', Icons.grain_rounded, rain),
    61 || 63 || 80 || 81 => ('Дождь', Icons.water_drop_rounded, rain),
    65 || 82 => ('Ливень', Icons.water_drop_rounded, rain),
    66 || 67 => ('Ледяной дождь', Icons.ac_unit_rounded, rain),
    71 || 73 || 77 || 85 => ('Снег', Icons.ac_unit_rounded, snow),
    75 || 86 => ('Снегопад', Icons.ac_unit_rounded, snow),
    95 || 96 || 99 => ('Гроза', Icons.flash_on_rounded, sun),
    _ => ('—', Icons.cloud_rounded, cloud),
  };
}

String formatTemp(double t) {
  final r = t.round();
  return r > 0 ? '+$r°' : '$r°';
}

class WeatherPanel extends ConsumerWidget {
  const WeatherPanel({super.key, this.compact = false});

  /// Split screen: no hourly row.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final weather = ref.watch(weatherProvider).when(
          data: (w) => w,
          loading: () => null,
          error: (_, __) => null,
        );
    if (weather == null) {
      return const Center(
        child: Icon(Icons.cloud_sync_rounded, size: 48, color: AppColors.textTertiary),
      );
    }

    final (description, _, _) = weatherLook(weather.code, weather.isDay);

    final current = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        WeatherIcon(code: weather.code, isDay: weather.isDay, size: 72),
        const SizedBox(width: 18),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(formatTemp(weather.temp), style: AppText.display.copyWith(fontSize: 60)),
            const SizedBox(height: 8),
            Text(description, style: const TextStyle(fontSize: 18, color: AppColors.textPrimary)),
            const SizedBox(height: 4),
            Text(
              '↑${formatTemp(weather.todayMax)}  ↓${formatTemp(weather.todayMin)}  ·  ${weather.windMs.round()} м/с',
              style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, fontFeatures: AppText.tabular),
            ),
          ],
        ),
      ],
    );

    // Horizontal card: current conditions | next hours
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: current),
        ),
        if (!compact && weather.hours.isNotEmpty) ...[
          Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 20), color: AppColors.glassBorder),
          Expanded(
            flex: 6,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  for (final h in weather.hours.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: _HourCell(hour: h),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _HourCell extends StatelessWidget {
  const _HourCell({required this.hour});

  final HourForecast hour;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          hour.time.hour.toString().padLeft(2, '0'),
          style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, fontFeatures: AppText.tabular),
        ),
        const SizedBox(height: 6),
        WeatherIcon(code: hour.code, isDay: hour.isDay, size: 34),
        const SizedBox(height: 6),
        Text(
          formatTemp(hour.temp),
          style: const TextStyle(fontSize: 18, color: AppColors.textPrimary, fontFeatures: AppText.tabular),
        ),
      ],
    );
  }
}
