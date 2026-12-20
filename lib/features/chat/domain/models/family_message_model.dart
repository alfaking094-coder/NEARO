/// Ephemeral family group message that expires 24 hours after creation.
class FamilyMessageModel {
  final String id;
  final String familyId;
  final String userId;
  final String senderName;
  final String message;
  final DateTime createdAt;
  final DateTime expiresAt;

  const FamilyMessageModel({
    required this.id,
    required this.familyId,
    required this.userId,
    required this.senderName,
    required this.message,
    required this.createdAt,
    required this.expiresAt,
  });

  bool isExpiredAt(DateTime now) => !expiresAt.isAfter(now);

  String remainingLabel([DateTime? now]) {
    final diff = expiresAt.difference(now ?? DateTime.now().toUtc());
    if (diff.isNegative || diff.inMinutes <= 0) return 'Expiring';
    if (diff.inHours >= 1) return '${diff.inHours}h left';
    return '${diff.inMinutes}m left';
  }

  factory FamilyMessageModel.fromJson(Map<String, dynamic> json) {
    final created = json['created_at'] != null
        ? DateTime.parse(json['created_at'] as String).toUtc()
        : DateTime.now().toUtc();
    final expires = json['expires_at'] != null
        ? DateTime.parse(json['expires_at'] as String).toUtc()
        : created.add(const Duration(hours: 2));

    return FamilyMessageModel(
      id: json['id'] as String,
      familyId: json['family_id'] as String,
      userId: json['user_id'] as String,
      senderName: ((json['sender_name'] as String?) ?? 'Member').trim(),
      message: (json['message'] as String?) ?? '',
      createdAt: created,
      expiresAt: expires,
    );
  }
}
