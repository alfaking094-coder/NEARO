import 'dart:math' as math;

/// Immutable latitude/longitude pair used for pure geometry calculations.
class GeoPointLatLon {
  final double lat;
  final double lon;

  const GeoPointLatLon({
    required this.lat,
    required this.lon,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GeoPointLatLon && other.lat == lat && other.lon == lon;
  }

  @override
  int get hashCode => Object.hash(lat, lon);
}

class GeoBoundingBox {
  final double south;
  final double west;
  final double north;
  final double east;

  const GeoBoundingBox({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });
}

class GeoGeometryHelper {
  GeoGeometryHelper._();

  static const double _earthRadiusMeters = 6371000.0;

  /// Pure-Dart Haversine distance in meters between two WGS84 coordinates.
  static double haversineDistanceMeters({
    required double lat1,
    required double lon1,
    required double lat2,
    required double lon2,
  }) {
    final dLat = _toRadians(lat2 - lat1);
    final dLon = _toRadians(lon2 - lon1);
    final rLat1 = _toRadians(lat1);
    final rLat2 = _toRadians(lat2);

    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rLat1) *
            math.cos(rLat2) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return _earthRadiusMeters * c;
  }

  /// Generates a closed circular polygon ring whose radius is in real physical meters.
  /// Useful for Mappls GeoJSON / Fill polygon overlays so GPS accuracy circles and
  /// geofence safe zones scale accurately across all map zoom levels.
  static List<GeoPointLatLon> circlePolygonRing({
    required double centerLat,
    required double centerLon,
    required double radiusMeters,
    int steps = 48,
  }) {
    final safeSteps = steps.clamp(12, 128);
    final safeRadius = radiusMeters <= 0 ? 10.0 : radiusMeters;

    final angularDistance = safeRadius / _earthRadiusMeters;
    final latRad = _toRadians(centerLat);
    final lonRad = _toRadians(centerLon);

    final points = <GeoPointLatLon>[];
    for (int i = 0; i < safeSteps; i++) {
      final bearing = (2 * math.pi * i) / safeSteps;
      final destLat = math.asin(
        math.sin(latRad) * math.cos(angularDistance) +
            math.cos(latRad) * math.sin(angularDistance) * math.cos(bearing),
      );
      final destLon = lonRad +
          math.atan2(
            math.sin(bearing) * math.sin(angularDistance) * math.cos(latRad),
            math.cos(angularDistance) - math.sin(latRad) * math.sin(destLat),
          );

      points.add(
        GeoPointLatLon(
          lat: _toDegrees(destLat),
          lon: _normalizeLon(_toDegrees(destLon)),
        ),
      );
    }

    if (points.isNotEmpty) {
      points.add(points.first); // Close exterior ring per GeoJSON / Polygon spec
    }
    return points;
  }

  /// Calculates bounding box enclosing all given coordinates with small margin padding.
  static GeoBoundingBox? calculateBoundingBox(
    Iterable<GeoPointLatLon> coords, {
    double singlePointPaddingDeg = 0.0022,
    double multiPointPaddingDeg = 0.002,
  }) {
    final list = coords.toList(growable: false);
    if (list.isEmpty) return null;

    if (list.length == 1) {
      final p = list.first;
      return GeoBoundingBox(
        south: (p.lat - singlePointPaddingDeg).clamp(-85.0, 85.0),
        west: _normalizeLon(p.lon - singlePointPaddingDeg),
        north: (p.lat + singlePointPaddingDeg).clamp(-85.0, 85.0),
        east: _normalizeLon(p.lon + singlePointPaddingDeg),
      );
    }

    double south = list.first.lat;
    double north = list.first.lat;
    double west = list.first.lon;
    double east = list.first.lon;

    for (final p in list) {
      if (p.lat < south) south = p.lat;
      if (p.lat > north) north = p.lat;
      if (p.lon < west) west = p.lon;
      if (p.lon > east) east = p.lon;
    }

    return GeoBoundingBox(
      south: (south - multiPointPaddingDeg).clamp(-85.0, 85.0),
      west: _normalizeLon(west - multiPointPaddingDeg),
      north: (north + multiPointPaddingDeg).clamp(-85.0, 85.0),
      east: _normalizeLon(east + multiPointPaddingDeg),
    );
  }

  static double _toRadians(double degrees) => degrees * (math.pi / 180.0);
  static double _toDegrees(double radians) => radians * (180.0 / math.pi);

  static double _normalizeLon(double lon) {
    var normalized = lon;
    while (normalized > 180.0) {
      normalized -= 360.0;
    }
    while (normalized < -180.0) {
      normalized += 360.0;
    }
    return normalized;
  }
}

