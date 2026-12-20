class ProfileModel {
  final String id;
  final String name;
  final String phoneModel;
  final String? avatarUrl;
  final String statusLabel;
  final DateTime updatedAt;

  const ProfileModel({
    required this.id,
    required this.name,
    required this.phoneModel,
    this.avatarUrl,
    required this.statusLabel,
    required this.updatedAt,
  });

  factory ProfileModel.fromJson(Map<String, dynamic> json) {
    return ProfileModel(
      id: json['id'] as String,
      name: (json['name'] as String?)?.trim() ?? 'Family Member',
      phoneModel: (json['phone_model'] as String?) ?? 'Android',
      avatarUrl: json['avatar_url'] as String?,
      statusLabel: (json['status_label'] as String?) ?? 'Available',
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'] as String)
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'phone_model': phoneModel,
      'avatar_url': avatarUrl,
      'status_label': statusLabel,
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  ProfileModel copyWith({
    String? name,
    String? phoneModel,
    String? avatarUrl,
    String? statusLabel,
    DateTime? updatedAt,
  }) {
    return ProfileModel(
      id: id,
      name: name ?? this.name,
      phoneModel: phoneModel ?? this.phoneModel,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      statusLabel: statusLabel ?? this.statusLabel,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

