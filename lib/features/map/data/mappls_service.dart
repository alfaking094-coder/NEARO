import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:mappls_gl/mappls_gl.dart';
import '../../../core/config/app_config.dart';
import 'geo_geometry_helper.dart';

/// Travel modes mapped to Mappls Directions API and OSRM fallback profiles.
enum MapplsRouteMode {
  drive('driving', 'Drive', DirectionCriteria.PROFILE_DRIVING, 'driving'),
  walk('walking', 'Walk', DirectionCriteria.PROFILE_WALKING, 'foot'),
  bicycle('biking', 'Cycle', DirectionCriteria.PROFILE_BIKING, 'bike');

  final String apiValue;
  final String label;
  final String directionProfile;
  final String osrmProfile;

  const MapplsRouteMode(
    this.apiValue,
    this.label,
    this.directionProfile,
    this.osrmProfile,
  );

  static MapplsRouteMode fromMotionMode(String motionMode) {
    switch (motionMode.trim().toLowerCase()) {
      case 'walking':
        return MapplsRouteMode.walk;
      case 'on bike':
      case 'cycling':
      case 'biking':
        return MapplsRouteMode.bicycle;
      default:
        return MapplsRouteMode.drive;
    }
  }
}

/// Visual theme modes available inside MapplsMap (Light and Dark only).
enum AppMapStyleMode {
  dark('Dark'),
  light('Light');

  final String label;
  const AppMapStyleMode(this.label);
}

class MapplsPlaceResult {
  final String placeId;
  final String? mapplsPin;
  final String title;
  final String subtitle;
  final String formatted;
  final double? lat;
  final double? lon;
  final String category;
  final double? distanceMeters;

  const MapplsPlaceResult({
    required this.placeId,
    this.mapplsPin,
    required this.title,
    required this.subtitle,
    required this.formatted,
    this.lat,
    this.lon,
    this.category = '',
    this.distanceMeters,
  });

  bool get hasCoordinates => lat != null && lon != null;

  String? get distanceLabel {
    final d = distanceMeters;
    if (d == null || d < 0) return null;
    if (d < 1000) return '${d.round()} m away';
    if (d < 100000) return '${(d / 1000).toStringAsFixed(1)} km away';
    return '${(d / 1000).round()} km away';
  }

  MapplsPlaceResult copyWith({
    String? placeId,
    String? mapplsPin,
    String? title,
    String? subtitle,
    String? formatted,
    double? lat,
    double? lon,
    String? category,
    double? distanceMeters,
  }) {
    return MapplsPlaceResult(
      placeId: placeId ?? this.placeId,
      mapplsPin: mapplsPin ?? this.mapplsPin,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      formatted: formatted ?? this.formatted,
      lat: lat ?? this.lat,
      lon: lon ?? this.lon,
      category: category ?? this.category,
      distanceMeters: distanceMeters ?? this.distanceMeters,
    );
  }

  static final RegExp _coordOnlyRegex = RegExp(
    r'^\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*$',
  );

  static bool isCoordinateText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return true;
    return _coordOnlyRegex.hasMatch(trimmed);
  }

  factory MapplsPlaceResult.fromELocation(ELocation loc) {
    final lat = loc.latitude ?? loc.entryLatitude;
    final lon = loc.longitude ?? loc.entryLongitude;
    final pin = loc.mapplsPin?.trim();
    final rawName = (loc.placeName ?? '').trim();
    final rawAlt = (loc.alternateName ?? '').trim();
    final rawAddr = (loc.placeAddress ?? '').trim();

    String title = rawName;
    if (title.isEmpty || isCoordinateText(title)) {
      title = rawAlt.isNotEmpty && !isCoordinateText(rawAlt)
          ? rawAlt
          : (rawAddr.isNotEmpty ? rawAddr.split(',').first.trim() : 'Named Place');
    }

    final formatted = rawAddr.isNotEmpty
        ? (rawAddr.toLowerCase().contains(title.toLowerCase())
            ? rawAddr
            : '$title, $rawAddr')
        : title;

    final subtitle = rawAddr.isNotEmpty
        ? rawAddr
        : (pin != null && pin.isNotEmpty ? 'Mappls Pin: $pin' : '');

    return MapplsPlaceResult(
      placeId: pin != null && pin.isNotEmpty
          ? pin
          : '${title.toLowerCase()}_${lat ?? 0}_${lon ?? 0}',
      mapplsPin: pin?.isNotEmpty == true ? pin : null,
      title: title,
      subtitle: subtitle,
      formatted: formatted,
      lat: lat,
      lon: lon,
      category: (loc.type ?? loc.resultType ?? '').trim(),
      distanceMeters: loc.distance,
    );
  }

  factory MapplsPlaceResult.fromReverseGeocodePlace(
    ReverseGeocodePlace place, {
    required double lat,
    required double lon,
  }) {
    final poi = (place.poi ?? '').trim();
    final house = (place.houseName ?? '').trim();
    final street = (place.street ?? '').trim();
    final subLocality = (place.subLocality ?? '').trim();
    final locality = (place.locality ?? '').trim();
    final city = (place.city ?? '').trim();
    final full = (place.formattedAddress ?? '').trim();

    String pickNonCoord(Iterable<String> values) {
      for (final v in values) {
        if (v.isNotEmpty && !isCoordinateText(v)) return v;
      }
      return '';
    }

    var title = pickNonCoord([poi, house, street, subLocality, locality, city]);
    if (title.isEmpty && full.isNotEmpty) {
      for (final part in full.split(',')) {
        final clean = part.trim();
        if (clean.isNotEmpty && !isCoordinateText(clean)) {
          title = clean;
          break;
        }
      }
    }
    if (title.isEmpty) title = 'Nearby Location';

    final subtitleParts = [street, subLocality, locality, city]
        .where((e) => e.isNotEmpty && e.toLowerCase() != title.toLowerCase())
        .toList(growable: false);
    final subtitle = subtitleParts.isNotEmpty ? subtitleParts.join(', ') : full;

    return MapplsPlaceResult(
      placeId: place.mapplsPin?.trim().isNotEmpty == true
          ? place.mapplsPin!.trim()
          : '${lat.toStringAsFixed(5)}_${lon.toStringAsFixed(5)}',
      mapplsPin: place.mapplsPin?.trim(),
      title: title,
      subtitle: subtitle,
      formatted: full.isNotEmpty ? full : title,
      lat: place.latitude ?? lat,
      lon: place.longitude ?? lon,
      category: poi.isNotEmpty ? 'poi' : 'address',
    );
  }
}

class MapplsRouteResult {
  final MapplsRouteMode mode;
  final List<GeoPointLatLon> points;
  final double distanceMeters;
  final double durationSeconds;
  final String? summary;

  const MapplsRouteResult({
    required this.mode,
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    this.summary,
  });

  String get formattedDistance {
    if (distanceMeters >= 1000) {
      return '${(distanceMeters / 1000).toStringAsFixed(1)} km';
    }
    return '${distanceMeters.round()} m';
  }

  String get formattedDuration {
    final totalMinutes = (durationSeconds / 60).round();
    if (totalMinutes < 1) return '<1 min';
    if (totalMinutes < 60) return '$totalMinutes min';
    final hours = totalMinutes ~/ 60;
    final mins = totalMinutes % 60;
    return mins == 0 ? '${hours}h' : '${hours}h ${mins}m';
  }

  /// Decodes Google/Mappls encoded polyline string (`polyline6` = 1e6, `polyline` = 1e5).
  static List<GeoPointLatLon> decodePolyline(
    String encoded, {
    int precision = 6,
  }) {
    if (encoded.isEmpty) return const [];
    final factor = _pow10(precision);
    final points = <GeoPointLatLon>[];
    int index = 0;
    int lat = 0;
    int lng = 0;

    while (index < encoded.length) {
      int result = 0;
      int shift = 0;
      int b;
      do {
        if (index >= encoded.length) break;
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lat += dLat;

      result = 0;
      shift = 0;
      do {
        if (index >= encoded.length) break;
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lng += dLng;

      points.add(GeoPointLatLon(lat: lat / factor, lon: lng / factor));
    }

    // Safeguard: if polyline6 decoding produced out-of-range coordinates, retry precision 5.
    if (precision == 6 &&
        points.any((p) => p.lat.abs() > 90.0 || p.lon.abs() > 180.0)) {
      return decodePolyline(encoded, precision: 5);
    }
    return points;
  }

  static double _pow10(int exp) {
    double v = 1;
    for (int i = 0; i < exp; i++) {
      v *= 10;
    }
    return v;
  }
}

class MapplsApiException implements Exception {
  final String message;
  const MapplsApiException(this.message);

  @override
  String toString() => message;
}

class _TimedCacheEntry<T> {
  final T value;
  final double lat;
  final double lon;
  final DateTime cachedAt;

  const _TimedCacheEntry({
    required this.value,
    required this.lat,
    required this.lon,
    required this.cachedAt,
  });
}

typedef ReverseGeocodeFn = Future<ReverseGeocodeResponse?> Function(
    double lat, double lon);
typedef AutoSuggestFn = Future<AutoSuggestResponse?> Function(
    String query, LatLng? bias);
typedef TextSearchFn = Future<AutoSuggestResponse?> Function(
    String query, LatLng? bias);
typedef PlaceDetailFn = Future<PlaceDetailResponse?> Function(String mapplsPin);
typedef DirectionFn = Future<DirectionResponse?> Function(
  double startLat,
  double startLon,
  double endLat,
  double endLon,
  String profile,
);

/// Location service using `Mappls` SDK APIs (`AutoSuggest`, `TextSearch`,
/// `PlaceDetail`, `ReverseGeocode`, `Direction`) with automatic open OSRM +
/// Photon/Nominatim HTTP fallbacks if Mappls REST API scopes are disabled.
class MapplsService {
  static const Duration _reverseCacheTtl = Duration(minutes: 3);
  static const Duration _searchCacheTtl = Duration(minutes: 4);
  static const Duration _routeCacheTtl = Duration(seconds: 45);
  static const double _reverseMoveThresholdMeters = 60.0;
  static const Map<String, String> _osmHeaders = {
    'User-Agent': 'NearoFamilyLocator/1.95 (Android)',
    'Accept': 'application/json',
  };

  final ReverseGeocodeFn _reverseGeocodeFn;
  final AutoSuggestFn _autoSuggestFn;
  final TextSearchFn _textSearchFn;
  final PlaceDetailFn _placeDetailFn;
  final DirectionFn _directionFn;
  final http.Client _httpClient;
  final bool _ownsHttpClient;

  final Map<String, _TimedCacheEntry<MapplsPlaceResult>> _reverseCacheByMember =
      {};
  final Map<String, _TimedCacheEntry<List<MapplsPlaceResult>>> _searchCache =
      {};
  final Map<String, _TimedCacheEntry<MapplsRouteResult>> _routeCache = {};

  MapplsService({
    ReverseGeocodeFn? reverseGeocodeFn,
    AutoSuggestFn? autoSuggestFn,
    TextSearchFn? textSearchFn,
    PlaceDetailFn? placeDetailFn,
    DirectionFn? directionFn,
    http.Client? httpClient,
  })  : _reverseGeocodeFn = reverseGeocodeFn ?? _defaultReverseGeocode,
        _autoSuggestFn = autoSuggestFn ?? _defaultAutoSuggest,
        _textSearchFn = textSearchFn ?? _defaultTextSearch,
        _placeDetailFn = placeDetailFn ?? _defaultPlaceDetail,
        _directionFn = directionFn ?? _defaultDirection,
        _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null;

  static Future<ReverseGeocodeResponse?> _defaultReverseGeocode(
    double lat,
    double lon,
  ) =>
      MapplsReverseGeocode(location: LatLng(lat, lon))
          .callReverseGeocode()
          .timeout(const Duration(seconds: 6));

  static Future<AutoSuggestResponse?> _defaultAutoSuggest(
    String query,
    LatLng? bias,
  ) =>
      MapplsAutoSuggest(
        query: query,
        location: bias,
        mapCentre: bias,
        tokenizeAddress: true,
        bridge: true,
      ).callAutoSuggest().timeout(const Duration(seconds: 6));

  static Future<AutoSuggestResponse?> _defaultTextSearch(
    String query,
    LatLng? bias,
  ) =>
      MapplsTextSearch(
        query: query,
        location: bias,
      ).callTextSearch().timeout(const Duration(seconds: 6));

  static Future<PlaceDetailResponse?> _defaultPlaceDetail(String mapplsPin) =>
      MapplsPlaceDetail(mapplsPin: mapplsPin)
          .callPlaceDetail()
          .timeout(const Duration(seconds: 6));

  static Future<DirectionResponse?> _defaultDirection(
    double startLat,
    double startLon,
    double endLat,
    double endLon,
    String profile,
  ) =>
      MapplsDirection(
        origin: LatLng(startLat, startLon),
        destination: LatLng(endLat, endLon),
        profile: profile,
        resource: DirectionCriteria.RESOURCE_ROUTE,
        overview: DirectionCriteria.OVERVIEW_FULL,
        geometries: DirectionCriteria.GEOMETRY_POLYLINE6,
      ).callDirection().timeout(const Duration(seconds: 4));

  /// Clears in-memory reverse-geocode, search, and route caches.
  void clearCaches() {
    _reverseCacheByMember.clear();
    _searchCache.clear();
    _routeCache.clear();
  }

  void dispose() {
    clearCaches();
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  String? getCachedAddressForMember(String memberKey) {
    final entry = _reverseCacheByMember[memberKey];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > _reverseCacheTtl) {
      return null;
    }
    return entry.value.formatted;
  }

  bool shouldRefreshReverseGeocode({
    required String memberKey,
    required double lat,
    required double lon,
    bool force = false,
  }) {
    if (force) return true;
    final entry = _reverseCacheByMember[memberKey];
    if (entry == null) return true;
    if (DateTime.now().difference(entry.cachedAt) > _reverseCacheTtl) {
      return true;
    }
    final moved = GeoGeometryHelper.haversineDistanceMeters(
      lat1: entry.lat,
      lon1: entry.lon,
      lat2: lat,
      lon2: lon,
    );
    return moved >= _reverseMoveThresholdMeters;
  }

  Future<MapplsPlaceResult?> reverseGeocode({
    required double lat,
    required double lon,
    String? memberCacheKey,
    bool force = false,
  }) async {
    final key =
        memberCacheKey ?? '${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
    final cached = _reverseCacheByMember[key];
    if (!force &&
        cached != null &&
        DateTime.now().difference(cached.cachedAt) <= _reverseCacheTtl) {
      final moved = GeoGeometryHelper.haversineDistanceMeters(
        lat1: cached.lat,
        lon1: cached.lon,
        lat2: lat,
        lon2: lon,
      );
      if (moved < _reverseMoveThresholdMeters) {
        return cached.value;
      }
    }

    MapplsPlaceResult? result;
    try {
      final response = await _reverseGeocodeFn(lat, lon);
      final places = response?.results ?? const <ReverseGeocodePlace>[];
      if (places.isNotEmpty) {
        result = MapplsPlaceResult.fromReverseGeocodePlace(
          places.first,
          lat: lat,
          lon: lon,
        );
      }
    } catch (_) {}

    result ??= await _nominatimReverseFallback(lat: lat, lon: lon);

    if (result != null) {
      _reverseCacheByMember[key] = _TimedCacheEntry(
        value: result,
        lat: lat,
        lon: lon,
        cachedAt: DateTime.now(),
      );
    }
    return result;
  }

  Future<MapplsPlaceResult?> _nominatimReverseFallback({
    required double lat,
    required double lon,
  }) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': lat.toString(),
        'lon': lon.toString(),
        'zoom': '18',
        'addressdetails': '1',
      });
      final res = await _httpClient
          .get(uri, headers: _osmHeaders)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) return null;

      final display = (data['display_name'] as String? ?? '').trim();
      final name = (data['name'] as String? ?? '').trim();
      final addr = data['address'] is Map
          ? Map<String, dynamic>.from(data['address'] as Map)
          : const <String, dynamic>{};

      final road = (addr['road'] ?? addr['neighbourhood'] ?? addr['suburb'] ?? '').toString().trim();
      final city = (addr['city'] ?? addr['town'] ?? addr['village'] ?? addr['county'] ?? '').toString().trim();

      var title = name.isNotEmpty && !MapplsPlaceResult.isCoordinateText(name)
          ? name
          : (road.isNotEmpty ? road : city);
      if (title.isEmpty && display.isNotEmpty) {
        title = display.split(',').first.trim();
      }
      if (title.isEmpty) title = 'Nearby Location';

      final subtitle = [road, city]
          .where((e) => e.isNotEmpty && e.toLowerCase() != title.toLowerCase())
          .join(', ');

      return MapplsPlaceResult(
        placeId: 'nom_${lat.toStringAsFixed(5)}_${lon.toStringAsFixed(5)}',
        title: title,
        subtitle: subtitle,
        formatted: display.isNotEmpty ? display : title,
        lat: lat,
        lon: lon,
        category: (data['category'] ?? 'address').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Searches Mappls AutoSuggest + TextSearch first and automatically falls back
  /// to Photon / Nominatim when Mappls returns no matches or fails auth/scope.
  Future<List<MapplsPlaceResult>> searchPlaces(
    String query, {
    double? biasLat,
    double? biasLon,
    int limit = 12,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return const [];

    final cacheKey =
        '${trimmed.toLowerCase()}|${biasLat?.toStringAsFixed(2) ?? ''}|${biasLon?.toStringAsFixed(2) ?? ''}|$limit';
    final cached = _searchCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.cachedAt) <= _searchCacheTtl) {
      return cached.value;
    }

    final bias = (biasLat != null && biasLon != null)
        ? LatLng(biasLat, biasLon)
        : null;

    final futures = await Future.wait([
      Future<AutoSuggestResponse?>.sync(() => _autoSuggestFn(trimmed, bias))
          .catchError((_) => null),
      if (trimmed.length >= 3)
        Future<AutoSuggestResponse?>.sync(() => _textSearchFn(trimmed, bias))
            .catchError((_) => null)
      else
        Future<AutoSuggestResponse?>.value(null),
    ]);
    final autoRes = futures[0];
    final textRes = futures[1];

    final combined = <MapplsPlaceResult>[];

    void ingestELocations(List<ELocation>? list) {
      if (list == null) return;
      for (final loc in list) {
        final item = MapplsPlaceResult.fromELocation(loc);
        if (item.hasCoordinates ||
            (item.mapplsPin != null && item.mapplsPin!.isNotEmpty)) {
          combined.add(item);
        }
      }
    }

    ingestELocations(autoRes?.suggestedLocations);
    ingestELocations(autoRes?.userAddedLocations);
    ingestELocations(textRes?.suggestedLocations);
    ingestELocations(textRes?.userAddedLocations);

    for (final s in autoRes?.suggestedSearches ?? const <SuggestedSearch>[]) {
      final keyword = (s.keyword ?? '').trim();
      final locLabel = (s.location ?? '').trim();
      final pin = s.mapplsPin?.trim();
      if (keyword.isNotEmpty && pin != null && pin.isNotEmpty) {
        combined.add(
          MapplsPlaceResult(
            placeId: pin,
            mapplsPin: pin,
            title: keyword,
            subtitle: locLabel.isNotEmpty ? locLabel : 'Suggested place',
            formatted: locLabel.isNotEmpty ? '$keyword, $locLabel' : keyword,
            category: (s.identifier ?? 'suggestion').trim(),
          ),
        );
      }
    }

    // Fallback to nearby open Photon + Nominatim search whenever Mappls returns few/no local matches
    if (combined.length < 6) {
      final openResults = await _searchOpenPlaces(
        trimmed,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: limit,
      );
      combined.addAll(openResults);
    }

    final seen = <String>{};
    final enriched = <MapplsPlaceResult>[];
    for (final item in combined) {
      final key = (item.mapplsPin != null && item.mapplsPin!.isNotEmpty)
          ? 'pin:${item.mapplsPin}'
          : 'name:${item.title.toLowerCase()}|${item.lat?.toStringAsFixed(4) ?? ''}|${item.lon?.toStringAsFixed(4) ?? ''}';
      if (seen.add(key)) {
        double? dist = item.distanceMeters;
        if (biasLat != null && biasLon != null && item.hasCoordinates) {
          dist = GeoGeometryHelper.haversineDistanceMeters(
            lat1: biasLat,
            lon1: biasLon,
            lat2: item.lat!,
            lon2: item.lon!,
          );
        }
        enriched.add(item.copyWith(distanceMeters: dist));
      }
    }

    // Rank nearby matching names first whenever user coordinates are known
    if (biasLat != null && biasLon != null) {
      final qLower = trimmed.toLowerCase();
      enriched.sort((a, b) {
        final aMatch = a.title.toLowerCase().contains(qLower) ? 0 : 1;
        final bMatch = b.title.toLowerCase().contains(qLower) ? 0 : 1;
        final da = a.distanceMeters ?? double.infinity;
        final db = b.distanceMeters ?? double.infinity;
        final aNearby = da <= 50000 ? 0 : 1;
        final bNearby = db <= 50000 ? 0 : 1;
        if (aNearby != bNearby) return aNearby.compareTo(bNearby);
        if (aNearby == 0 && aMatch != bMatch) return aMatch.compareTo(bMatch);
        return da.compareTo(db);
      });
    }

    final deduped = enriched.take(limit.clamp(1, 20)).toList(growable: false);

    _searchCache[cacheKey] = _TimedCacheEntry(
      value: deduped,
      lat: biasLat ?? 0,
      lon: biasLon ?? 0,
      cachedAt: DateTime.now(),
    );
    return deduped;
  }

  Future<List<MapplsPlaceResult>> _searchOpenPlaces(
    String query, {
    double? biasLat,
    double? biasLon,
    int limit = 10,
  }) async {
    final results = <MapplsPlaceResult>[];

    Future<void> queryNominatim({required bool boundedLocal}) async {
      try {
        final params = <String, String>{
          'q': query,
          'format': 'jsonv2',
          'addressdetails': '1',
          'limit': '$limit',
        };
        if (biasLat != null && biasLon != null) {
          final delta = boundedLocal ? 0.45 : 2.5;
          params['viewbox'] =
              '${biasLon - delta},${biasLat + delta},${biasLon + delta},${biasLat - delta}';
          if (boundedLocal) {
            params['bounded'] = '1';
          }
        }
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', params);
        final res = await _httpClient
            .get(uri, headers: _osmHeaders)
            .timeout(const Duration(seconds: 6));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final list = jsonDecode(res.body);
          if (list is List) {
            for (final raw in list) {
              if (raw is! Map) continue;
              final lat = double.tryParse((raw['lat'] ?? '').toString());
              final lon = double.tryParse((raw['lon'] ?? '').toString());
              if (lat == null || lon == null) continue;
              final display = (raw['display_name'] ?? '').toString().trim();
              final rawName = (raw['name'] ?? '').toString().trim();
              final title = rawName.isNotEmpty
                  ? rawName
                  : (display.isNotEmpty ? display.split(',').first.trim() : query);
              results.add(
                MapplsPlaceResult(
                  placeId: 'nom_${raw['place_id'] ?? '${lat}_$lon'}',
                  title: title,
                  subtitle: display,
                  formatted: display.isNotEmpty ? display : title,
                  lat: lat,
                  lon: lon,
                  category: (raw['type'] ?? 'place').toString(),
                ),
              );
            }
          }
        }
      } catch (_) {}
    }

    Future<void> queryPhoton() async {
      try {
        final params = <String, String>{
          'q': query,
          'limit': '$limit',
          if (biasLat != null && biasLon != null) ...{
            'lat': biasLat.toString(),
            'lon': biasLon.toString(),
            'location_bias_scale': '0.9',
          },
        };
        final uri = Uri.https('photon.komoot.io', '/api/', params);
        final res = await _httpClient
            .get(uri, headers: _osmHeaders)
            .timeout(const Duration(seconds: 6));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final jsonMap = jsonDecode(res.body);
          if (jsonMap is Map && jsonMap['features'] is List) {
            for (final raw in jsonMap['features'] as List) {
              if (raw is! Map) continue;
              final geom = raw['geometry'];
              final props = raw['properties'];
              if (geom is! Map || props is! Map) continue;
              final coords = geom['coordinates'];
              if (coords is! List || coords.length < 2) continue;
              final lon = (coords[0] as num?)?.toDouble();
              final lat = (coords[1] as num?)?.toDouble();
              if (lat == null || lon == null) continue;

              final name = (props['name'] ?? props['street'] ?? props['city'] ?? '')
                  .toString()
                  .trim();
              final parts = [
                props['street'],
                props['district'] ?? props['locality'],
                props['city'] ?? props['county'],
                props['state'],
              ]
                  .map((e) => (e ?? '').toString().trim())
                  .where((e) => e.isNotEmpty)
                  .toSet()
                  .toList();
              final title = name.isNotEmpty
                  ? name
                  : (parts.isNotEmpty ? parts.first : query);
              final subtitle = parts.join(', ');
              results.add(
                MapplsPlaceResult(
                  placeId: 'ph_${lat.toStringAsFixed(5)}_${lon.toStringAsFixed(5)}_$title',
                  title: title,
                  subtitle: subtitle,
                  formatted: subtitle.isNotEmpty ? '$title, $subtitle' : title,
                  lat: lat,
                  lon: lon,
                  category: (props['osm_value'] ?? props['osm_key'] ?? 'place')
                      .toString(),
                ),
              );
            }
          }
        }
      } catch (_) {}
    }

    // Run Photon + strictly local bounded Nominatim in parallel first
    await Future.wait([
      queryPhoton(),
      if (biasLat != null && biasLon != null)
        queryNominatim(boundedLocal: true)
      else
        queryNominatim(boundedLocal: false),
    ]);

    // Only expand to wide Nominatim search if local radius returned < 3 matches
    if (results.length < 3 && biasLat != null && biasLon != null) {
      await queryNominatim(boundedLocal: false);
    }

    return results;
  }

  /// Resolves exact coordinates from `mapplsPin` using `MapplsPlaceDetail`
  /// with Photon/Nominatim name lookup fallback if detail fails.
  Future<MapplsPlaceResult> resolvePlaceCoordinates(
    MapplsPlaceResult place,
  ) async {
    if (place.hasCoordinates) return place;
    final pin = place.mapplsPin?.trim();
    if (pin != null && pin.isNotEmpty) {
      try {
        final detail = await _placeDetailFn(pin);
        final lat = detail?.latitude;
        final lon = detail?.longitude;
        if (lat != null && lon != null) {
          final resolvedAddress = (detail?.address ?? '').trim();
          final resolvedTitle = (detail?.placeName ?? '').trim();
          final title = resolvedTitle.isNotEmpty ? resolvedTitle : place.title;
          final formatted = resolvedAddress.isNotEmpty
              ? (resolvedAddress.toLowerCase().contains(title.toLowerCase())
                  ? resolvedAddress
                  : '$title, $resolvedAddress')
              : place.formatted;

          return place.copyWith(
            title: title,
            subtitle:
                resolvedAddress.isNotEmpty ? resolvedAddress : place.subtitle,
            formatted: formatted,
            lat: lat,
            lon: lon,
          );
        }
      } catch (_) {}
    }

    // Fallback to open geocoder by title/formatted query if Mappls detail returned nothing
    final fallbackQuery =
        place.formatted.isNotEmpty ? place.formatted : place.title;
    final open = await _searchOpenPlaces(fallbackQuery, limit: 1);
    if (open.isNotEmpty && open.first.hasCoordinates) {
      return place.copyWith(
        lat: open.first.lat,
        lon: open.first.lon,
        formatted: open.first.formatted,
      );
    }

    throw const MapplsApiException(
      'Could not resolve exact coordinates for this location.',
    );
  }

  /// Computes a real road/walking/cycling route via `MapplsDirection` first,
  /// seamlessly falling back to OSRM road routing when Mappls REST is unavailable.
  Future<MapplsRouteResult> calculateRoute({
    required double startLat,
    required double startLon,
    required double endLat,
    required double endLon,
    MapplsRouteMode mode = MapplsRouteMode.drive,
  }) async {
    final cacheKey =
        '${startLat.toStringAsFixed(4)},${startLon.toStringAsFixed(4)}->'
        '${endLat.toStringAsFixed(4)},${endLon.toStringAsFixed(4)}@${mode.apiValue}';
    final cached = _routeCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.cachedAt) <= _routeCacheTtl) {
      return cached.value;
    }

    MapplsRouteResult? result;
    try {
      var response = await _directionFn(
        startLat,
        startLon,
        endLat,
        endLon,
        mode.directionProfile,
      );

      var routes = response?.routes ?? const <DirectionsRoute>[];
      if (routes.isEmpty && mode != MapplsRouteMode.drive) {
        response = await _directionFn(
          startLat,
          startLon,
          endLat,
          endLon,
          DirectionCriteria.PROFILE_DRIVING,
        );
        routes = response?.routes ?? const <DirectionsRoute>[];
      }

      if (routes.isNotEmpty) {
        final best = routes.first;
        final encoded = (best.geometry ?? '').trim();
        final decoded = encoded.isNotEmpty
            ? MapplsRouteResult.decodePolyline(encoded, precision: 6)
            : <GeoPointLatLon>[
                GeoPointLatLon(lat: startLat, lon: startLon),
                GeoPointLatLon(lat: endLat, lon: endLon),
              ];
        final fallbackDist = GeoGeometryHelper.haversineDistanceMeters(
          lat1: startLat,
          lon1: startLon,
          lat2: endLat,
          lon2: endLon,
        );
        String? summary;
        if (best.legs != null && best.legs!.isNotEmpty) {
          final s = best.legs!.first.summary?.trim();
          if (s != null && s.isNotEmpty) summary = s;
        }
        result = MapplsRouteResult(
          mode: mode,
          points: decoded.length >= 2
              ? decoded
              : [
                  GeoPointLatLon(lat: startLat, lon: startLon),
                  GeoPointLatLon(lat: endLat, lon: endLon),
                ],
          distanceMeters: best.distance ?? fallbackDist,
          durationSeconds:
              best.duration ?? ((fallbackDist / 8.0).clamp(60, 86400)).toDouble(),
          summary: summary,
        );
      }
    } catch (_) {}

    // Fallback 1: OSRM road/pedestrian/cycling routing
    result ??= await _calculateOsrmFallbackRoute(
      startLat: startLat,
      startLon: startLon,
      endLat: endLat,
      endLon: endLon,
      mode: mode,
    );

    // Fallback 2: Valhalla FOSSGIS routing if OSRM is blocked on mobile carrier
    result ??= await _calculateValhallaFallbackRoute(
      startLat: startLat,
      startLon: startLon,
      endLat: endLat,
      endLon: endLon,
      mode: mode,
    );

    if (result == null) {
      throw const MapplsApiException(
        'Could not calculate route. Please verify your internet connection.',
      );
    }

    _routeCache[cacheKey] = _TimedCacheEntry(
      value: result,
      lat: endLat,
      lon: endLon,
      cachedAt: DateTime.now(),
    );
    return result;
  }

  Future<MapplsRouteResult?> _calculateOsrmFallbackRoute({
    required double startLat,
    required double startLon,
    required double endLat,
    required double endLon,
    required MapplsRouteMode mode,
  }) async {
    try {
      final path =
          '/route/v1/${mode.osrmProfile}/$startLon,$startLat;$endLon,$endLat';
      final uri = Uri.https('router.project-osrm.org', path, {
        'overview': 'full',
        'geometries': 'polyline',
      });
      final res = await _httpClient
          .get(uri, headers: _osmHeaders)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;

      final decodedJson = jsonDecode(res.body);
      if (decodedJson is! Map || decodedJson['routes'] is! List) return null;
      final routes = decodedJson['routes'] as List;
      if (routes.isEmpty) return null;
      final best = Map<String, dynamic>.from(routes.first as Map);
      final encoded = (best['geometry'] ?? '').toString().trim();
      final points = encoded.isNotEmpty
          ? MapplsRouteResult.decodePolyline(encoded, precision: 5)
          : <GeoPointLatLon>[
              GeoPointLatLon(lat: startLat, lon: startLon),
              GeoPointLatLon(lat: endLat, lon: endLon),
            ];
      if (points.length < 2) return null;

      final dist = (best['distance'] as num?)?.toDouble() ??
          GeoGeometryHelper.haversineDistanceMeters(
            lat1: startLat,
            lon1: startLon,
            lat2: endLat,
            lon2: endLon,
          );
      final dur = (best['duration'] as num?)?.toDouble() ??
          ((dist / 8.0).clamp(60, 86400)).toDouble();

      return MapplsRouteResult(
        mode: mode,
        points: points,
        distanceMeters: dist,
        durationSeconds: dur,
      );
    } catch (_) {
      return null;
    }
  }

  Future<MapplsRouteResult?> _calculateValhallaFallbackRoute({
    required double startLat,
    required double startLon,
    required double endLat,
    required double endLon,
    required MapplsRouteMode mode,
  }) async {
    try {
      final costing = switch (mode) {
        MapplsRouteMode.walk => 'pedestrian',
        MapplsRouteMode.bicycle => 'bicycle',
        MapplsRouteMode.drive => 'auto',
      };
      final payload = jsonEncode({
        'locations': [
          {'lat': startLat, 'lon': startLon},
          {'lat': endLat, 'lon': endLon},
        ],
        'costing': costing,
        'units': 'kilometers',
      });
      final uri = Uri.https('valhalla1.openstreetmap.de', '/route', {
        'json': payload,
      });
      final res = await _httpClient
          .get(uri, headers: _osmHeaders)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;

      final decodedJson = jsonDecode(res.body);
      if (decodedJson is! Map || decodedJson['trip'] is! Map) return null;
      final trip = Map<String, dynamic>.from(decodedJson['trip'] as Map);
      final legs = trip['legs'];
      if (legs is! List || legs.isEmpty) return null;

      final points = <GeoPointLatLon>[];
      for (final rawLeg in legs) {
        if (rawLeg is! Map) continue;
        final shape = (rawLeg['shape'] ?? '').toString().trim();
        if (shape.isNotEmpty) {
          points.addAll(MapplsRouteResult.decodePolyline(shape, precision: 6));
        }
      }
      if (points.length < 2) return null;

      final summary = trip['summary'] is Map
          ? Map<String, dynamic>.from(trip['summary'] as Map)
          : const <String, dynamic>{};
      final km = (summary['length'] as num?)?.toDouble();
      final sec = (summary['time'] as num?)?.toDouble();
      final fallbackDist = GeoGeometryHelper.haversineDistanceMeters(
        lat1: startLat,
        lon1: startLon,
        lat2: endLat,
        lon2: endLon,
      );
      final dist = km != null ? km * 1000.0 : fallbackDist;
      return MapplsRouteResult(
        mode: mode,
        points: points,
        distanceMeters: dist,
        durationSeconds: sec ?? ((dist / 8.0).clamp(60, 86400)).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Friendly note matching AppConfig.appName.
  static String get engineSummary =>
      '${AppConfig.appName} v${AppConfig.appVersion} (Mappls GL)';
}
