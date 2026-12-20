class SosAlertModel {
  final String id;
  final String userId;
  final String familyId;
  final double lat;
  final double lng;
  final bool active;
  final DateTime createdAt;
  final DateTime? resolvedAt;
  final String? senderName;

  const SosAlertModel({
    required this.id,
    required this.userId,
    required this.familyId,
    required this.lat,
    required this.lng,
    required this.active,
    required this.createdAt,
    this.resolvedAt,
    this.senderName,
  });

  factory SosAlertModel.fromJson(Map<String, dynamic> json, {String? senderName}) {
    return SosAlertModel(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      familyId: json['family_id'] as String,
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      active: (json['active'] as bool?) ?? true,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      resolvedAt: json['resolved_at'] != null
          ? DateTime.parse(json['resolved_at'] as String)
          : null,
      senderName: senderName ?? json['sender_name'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'family_id': familyId,
      'lat': lat,
      'lng': lng,
      'active': active,
      'created_at': createdAt.toUtc().toIso8601String(),
      'resolved_at': resolvedAt?.toUtc().toIso8601String(),
    };
  }

  SosAlertModel copyWith({
    bool? active,
    DateTime? resolvedAt,
    String? senderName,
  }) {
    return SosAlertModel(
      id: id,
      userId: userId,
      familyId: familyId,
      lat: lat,
      lng: lng,
      active: active ?? this.active,
      createdAt: createdAt,
      resolvedAt: resolvedAt ?? this.resolvedAt,
      senderName: senderName ?? this.senderName,
    );
  }
}

