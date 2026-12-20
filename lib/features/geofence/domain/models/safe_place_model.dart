import 'dart:math' as math;

class SafePlaceModel {
  final String id;
  final String familyId;
  final String name;
  final String icon;
  final double latitude;
  final double longitude;
  final double radiusMeters;
  final String? createdBy;
  final DateTime createdAt;

  const SafePlaceModel({
    required this.id,
    required this.familyId,
    required this.name,
    this.icon = 'home',
    required this.latitude,
    required this.longitude,
    this.radiusMeters = 150.0,
    this.createdBy,
    required this.createdAt,
  });

  factory SafePlaceModel.fromJson(Map<String, dynamic> json) {
    return SafePlaceModel(
      id: json['id'] as String,
      familyId: json['family_id'] as String,
      name: json['name'] as String,
      icon: (json['icon'] as String?) ?? 'home',
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      radiusMeters: (json['radius_meters'] as num?)?.toDouble() ?? 150.0,
      createdBy: json['created_by'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'family_id': familyId,
      'name': name,
      'icon': icon,
      'latitude': latitude,
      'longitude': longitude,
      'radius_meters': radiusMeters,
      if (createdBy != null) 'created_by': createdBy,
    };
  }

  /// Calculates Haversine distance in meters to a given coordinate
  double distanceTo(double targetLat, double targetLng) {
    const earthRadius = 6371000.0; // in meters
    final dLat = (targetLat - latitude) * (math.pi / 180.0);
    final dLon = (targetLng - longitude) * (math.pi / 180.0);

    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(latitude * (math.pi / 180.0)) *
            math.cos(targetLat * (math.pi / 180.0)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);

    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadius * c;
  }

  /// Determines if a coordinate is inside this safe place geofence
  bool contains(double targetLat, double targetLng) {
    return distanceTo(targetLat, targetLng) <= radiusMeters;
  }
}

