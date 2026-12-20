class LocationPoint {
  final int? id;
  final String userId;
  final double lat;
  final double lng;
  final double speed;
  final double heading;
  final double accuracy;
  final DateTime recordedAt;
  final bool isHistory;

  const LocationPoint({
    this.id,
    required this.userId,
    required this.lat,
    required this.lng,
    required this.speed,
    required this.heading,
    required this.accuracy,
    required this.recordedAt,
    this.isHistory = false,
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'user_id': userId,
      'lat': lat,
      'lng': lng,
      'speed': speed,
      'heading': heading,
      'accuracy': accuracy,
      'recorded_at': recordedAt.toUtc().toIso8601String(),
      'is_history': isHistory ? 1 : 0,
    };
  }

  factory LocationPoint.fromMap(Map<String, dynamic> map) {
    return LocationPoint(
      id: map['id'] as int?,
      userId: map['user_id'] as String,
      lat: (map['lat'] as num).toDouble(),
      lng: (map['lng'] as num).toDouble(),
      speed: (map['speed'] as num).toDouble(),
      heading: (map['heading'] as num).toDouble(),
      accuracy: (map['accuracy'] as num).toDouble(),
      recordedAt: DateTime.parse(map['recorded_at'] as String),
      isHistory: (map['is_history'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toSupabaseLatest() {
    return {
      'user_id': userId,
      'lat': lat,
      'lng': lng,
      'speed': speed,
      'heading': heading,
      'accuracy': accuracy,
      'updated_at': recordedAt.toUtc().toIso8601String(),
    };
  }

  Map<String, dynamic> toSupabaseHistory() {
    return {
      'user_id': userId,
      'lat': lat,
      'lng': lng,
      'speed': speed,
      'accuracy': accuracy,
      'recorded_at': recordedAt.toUtc().toIso8601String(),
    };
  }
}

