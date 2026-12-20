import 'profile_model.dart';

class FamilyModel {
  final String id;
  final String name;
  final String inviteCode;
  final DateTime createdAt;
  final String? createdBy;

  const FamilyModel({
    required this.id,
    required this.name,
    required this.inviteCode,
    required this.createdAt,
    this.createdBy,
  });

  factory FamilyModel.fromJson(Map<String, dynamic> json) {
    return FamilyModel(
      id: json['id'] as String,
      name: json['name'] as String,
      inviteCode: json['invite_code'] as String,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      createdBy: json['created_by'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'invite_code': inviteCode,
      'created_at': createdAt.toUtc().toIso8601String(),
      'created_by': createdBy,
    };
  }
}

class FamilyMemberModel {
  final String familyId;
  final String userId;
  final String role; // 'admin' | 'member'
  final String? nickname;
  final String? adminPrivateAlias; // Visible ONLY to the admin who created it
  final int nameChangeRequests;
  final String? nameRequestReason;
  final DateTime? lastNameRequestAt;
  final String? forcedNameReason;
  final DateTime? forcedNameUpdatedAt;
  final DateTime? forcedNameAcknowledgedAt;
  final DateTime joinedAt;
  final ProfileModel? profile;

  const FamilyMemberModel({
    required this.familyId,
    required this.userId,
    required this.role,
    this.nickname,
    this.adminPrivateAlias,
    this.nameChangeRequests = 0,
    this.nameRequestReason,
    this.lastNameRequestAt,
    this.forcedNameReason,
    this.forcedNameUpdatedAt,
    this.forcedNameAcknowledgedAt,
    required this.joinedAt,
    this.profile,
  });

  bool get isAdmin => role == 'admin';
  bool get isCoAdmin => role == 'co_admin';
  bool get canManageMembers => isAdmin || isCoAdmin;
  bool get canAdminForceRename => nameChangeRequests >= 3;

  bool get hasPendingNameChangeRequest =>
      nameChangeRequests > 0 &&
      nameChangeRequests < 3 &&
      lastNameRequestAt != null &&
      (forcedNameAcknowledgedAt == null ||
          lastNameRequestAt!.isAfter(forcedNameAcknowledgedAt!));

  bool get hasUnacknowledgedForcedRename =>
      forcedNameUpdatedAt != null &&
      forcedNameReason != null &&
      forcedNameReason!.trim().isNotEmpty &&
      (forcedNameAcknowledgedAt == null ||
          forcedNameUpdatedAt!.isAfter(forcedNameAcknowledgedAt!));

  bool get hasPrivateAlias =>
      adminPrivateAlias != null && adminPrivateAlias!.trim().isNotEmpty;

  /// Name displayed in group (Admin's private alias if viewer is Admin, else custom nickname or global name)
  String effectiveDisplayName({required bool viewerIsAdmin}) {
    if (viewerIsAdmin && hasPrivateAlias) {
      return adminPrivateAlias!.trim();
    }
    return displayName;
  }

  /// The name displayed in the group (custom nickname if set, else real profile name)
  String get displayName => (nickname != null && nickname!.trim().isNotEmpty)
      ? nickname!.trim()
      : (profile?.name ?? 'Member');

  /// The registered real name from user profile
  String get realName => profile?.name ?? 'Member';

  /// Whether user has a custom nickname different from their real name
  bool get hasCustomNickname =>
      nickname != null && nickname!.trim().isNotEmpty && nickname!.trim() != realName;

  factory FamilyMemberModel.fromJson(Map<String, dynamic> json) {
    DateTime? parseOptDate(String key) {
      final raw = json[key] as String?;
      return raw != null ? DateTime.tryParse(raw) : null;
    }

    return FamilyMemberModel(
      familyId: json['family_id'] as String,
      userId: json['user_id'] as String,
      role: (json['role'] as String?) ?? 'member',
      nickname: json['nickname'] as String?,
      adminPrivateAlias: json['admin_private_alias'] as String?,
      nameChangeRequests: ((json['name_change_requests'] as num?)?.toInt() ?? 0).clamp(0, 3),
      nameRequestReason: json['name_request_reason'] as String?,
      lastNameRequestAt: parseOptDate('last_name_request_at'),
      forcedNameReason: json['forced_name_reason'] as String?,
      forcedNameUpdatedAt: parseOptDate('forced_name_updated_at'),
      forcedNameAcknowledgedAt: parseOptDate('forced_name_acknowledged_at'),
      joinedAt: json['joined_at'] != null
          ? DateTime.parse(json['joined_at'] as String)
          : DateTime.now(),
      profile: json['profiles'] != null
          ? ProfileModel.fromJson(json['profiles'] as Map<String, dynamic>)
          : null,
    );
  }
}

/// Returns the first peer member in the same room already using [candidateName]
/// (case-insensitive trimmed comparison), excluding [excludeUserId].
FamilyMemberModel? findDuplicateNameMember(
  List<FamilyMemberModel> members, {
  required String candidateName,
  required String excludeUserId,
}) {
  final normalized = candidateName.trim().toLowerCase();
  if (normalized.isEmpty) return null;
  for (final member in members) {
    if (member.userId == excludeUserId) continue;
    if (member.displayName.trim().toLowerCase() == normalized) {
      return member;
    }
  }
  return null;
}

