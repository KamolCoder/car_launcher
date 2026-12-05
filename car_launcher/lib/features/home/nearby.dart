import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// Nearest mosque / fuel station from OpenStreetMap (Overpass API, free, no key).
///
/// Traffic: one query per kind within [radiusM] of the car, repeated only after moving more than
/// [refetchAfterM] or after [refetchAfter]; between queries the nearest point is picked from the
/// cached list for the current position. Distance is a straight line (haversine):
///   a = sin²(Δφ/2) + cos φ1 · cos φ2 · sin²(Δλ/2);  d = 2R · asin(√a),  R = 6371 km
/// so by road it is usually 20-40 % more.
enum PlaceKind { mosque, fuel }

class Place {
  const Place(this.lat, this.lon, this.name);

  final double lat;
  final double lon;
  final String? name;
}

class NearestPlace {
  const NearestPlace(this.place, this.meters);

  final Place place;
  final double meters;
}

double distanceM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// "850 м", "1.2 км", "12 км".
String formatDistance(double m) {
  if (m < 1000) return '${(m / 50).round() * 50} м';
  if (m < 10000) return '${(m / 1000).toStringAsFixed(1)} км';
  return '${(m / 1000).round()} км';
}

class NearbyService {
  NearbyService._();

  static const radiusM = 5000;
  static const refetchAfterM = 1000.0;
  static const refetchAfter = Duration(minutes: 10);
  static const _endpoint = 'overpass-api.de';

  static final _cache =
      <
        PlaceKind,
        ({double lat, double lon, DateTime at, List<Place> places})
      >{};
  static final _inFlight = <PlaceKind, Future<List<Place>>>{};

  /// Gas-only stations (methane / propane) are skipped: the car runs on petrol only.
  static final _gasOnly = RegExp(
    r'метан|пропан|metan|propan|агзс|агнкс|agzs|agnks|\bcng\b|\blpg\b|(?<![а-яёa-z])газ(?![а-яё])|\bgaz\b',
    caseSensitive: false,
  );

  static String _query(PlaceKind kind, double lat, double lon) {
    final around =
        '(around:$radiusM,${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)})';
    final filter = switch (kind) {
      PlaceKind.mosque => '["amenity"="place_of_worship"]["religion"="muslim"]',
      PlaceKind.fuel => '["amenity"="fuel"]',
    };
    return '[out:json][timeout:20];(node$filter$around;way$filter$around;);out center tags 60;';
  }

  static bool _isPetrol(Map<String, dynamic> tags) {
    final octane = tags.keys.where((k) => k.startsWith('fuel:octane'));
    if (octane.any((k) => tags[k] == 'yes')) return true;
    final name = '${tags['name'] ?? ''} ${tags['brand'] ?? ''}';
    if (_gasOnly.hasMatch(name)) return false;
    final gasTagged = tags['fuel:cng'] == 'yes' || tags['fuel:lpg'] == 'yes';
    return !(gasTagged && octane.isEmpty);
  }

  static Future<List<Place>> _fetch(
    PlaceKind kind,
    double lat,
    double lon,
  ) async {
    final uri = Uri.https(_endpoint, '/api/interpreter', {
      'data': _query(kind, lat, lon),
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'car-launcher/1.0');
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final body = await response.transform(utf8.decoder).join();
      final elements =
          (jsonDecode(body) as Map<String, dynamic>)['elements'] as List? ??
          const [];
      final places = <Place>[];
      for (final e in elements.cast<Map<String, dynamic>>()) {
        final center = e['center'] as Map<String, dynamic>?;
        final pLat = (e['lat'] ?? center?['lat']) as num?;
        final pLon = (e['lon'] ?? center?['lon']) as num?;
        if (pLat == null || pLon == null) continue;
        final tags = (e['tags'] as Map?)?.cast<String, dynamic>() ?? const {};
        if (kind == PlaceKind.fuel && !_isPetrol(tags)) continue;
        final name =
            (tags['name:ru'] ?? tags['name'] ?? tags['brand']) as String?;
        places.add(Place(pLat.toDouble(), pLon.toDouble(), name));
      }
      return places;
    } finally {
      client.close(force: true);
    }
  }

  /// Nearest place of [kind] to (lat, lon); null when none within the radius or the query failed.
  static Future<NearestPlace?> nearest(
    PlaceKind kind,
    double lat,
    double lon,
  ) async {
    final c = _cache[kind];
    final fresh =
        c != null &&
        DateTime.now().difference(c.at) < refetchAfter &&
        distanceM(c.lat, c.lon, lat, lon) < refetchAfterM;
    List<Place> places;
    if (fresh) {
      places = c.places;
    } else {
      try {
        places = await (_inFlight[kind] ??= _fetch(kind, lat, lon));
        _cache[kind] = (lat: lat, lon: lon, at: DateTime.now(), places: places);
      } catch (_) {
        // Offline: keep using the last list if there is one
        if (c == null) return null;
        places = c.places;
      } finally {
        _inFlight.remove(kind);
      }
    }
    NearestPlace? best;
    for (final p in places) {
      final d = distanceM(lat, lon, p.lat, p.lon);
      if (best == null || d < best.meters) best = NearestPlace(p, d);
    }
    return best;
  }
}

/// Last known position, polled every 15 s (the speed stream keeps GPS running, so it is fresh).
/// Null without location permission or before the first fix.
final lastPositionProvider = StreamProvider<Position?>((ref) async* {
  Future<Position?> read() async {
    try {
      final p = await Geolocator.checkPermission();
      if (p != LocationPermission.always && p != LocationPermission.whileInUse) {
        return null;
      }
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }

  yield await read();
  yield* Stream.periodic(const Duration(seconds: 15)).asyncMap((_) => read());
});

/// Nearest place of a kind for the current position; recomputed with every position update.
final nearestProvider = FutureProvider.family<NearestPlace?, PlaceKind>((
  ref,
  kind,
) async {
  final pos = ref.watch(lastPositionProvider).when(data: (p) => p, loading: () => null, error: (_, __) => null);
  if (pos == null) return null;
  return NearbyService.nearest(kind, pos.latitude, pos.longitude);
});
