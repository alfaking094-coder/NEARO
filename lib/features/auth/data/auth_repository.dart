import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';
import '../../map/presentation/widgets/mappls_marker_bitmap_builder.dart';
import '../../tracking/data/offline_location_db.dart';
import '../../tracking/services/tracking_service.dart';
import '../domain/models/family_model.dart';
import '../domain/models/profile_model.dart';

class AuthRepository {
  final SupabaseClient? _clientOverride;

  AuthRepository({SupabaseClient? client})
      : _clientOverride = client ?? SupabaseService.clientOrNull;

  SupabaseClient? get _maybeClient => _clientOverride ?? SupabaseService.clientOrNull;

  SupabaseClient get _client {
    final c = _maybeClient;
    if (c == null) {
      throw StateError(
        'Mumbai Supabase backend is not configured yet. Add SUPABASE_URL and '
        'SUPABASE_ANON_KEY before signing in.',
      );
    }
    return c;
  }

  Stream<AuthState> get authStateChanges =>
      _maybeClient?.auth.onAuthStateChange ?? const Stream.empty();

  User? get currentUser => _maybeClient?.auth.currentUser;

  /// Sign Up with Email and Password + initial metadata
  Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String name,
    required String phoneModel,
  }) async {
    try {
      final response = await _client.auth.signUp(
        email: email.trim(),
        password: password,
        data: {
          'name': name.trim(),
          'phone_model': phoneModel.trim(),
        },
      );

      // Only upsert profile immediately when an active session was issued.
      if (response.session != null && response.user != null) {
        await updateProfile(
          name: name.trim(),
          phoneModel: phoneModel.trim(),
          statusLabel: 'Available',
        );
      }

      return response;
    } on AuthException catch (e) {
      debugPrint('Sign up error: ${e.message}');
      rethrow;
    }
  }

  /// Sign In with Email & Password
  Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    try {
      return await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
    } on AuthException catch (e) {
      debugPrint('Sign in error: ${e.message}');
      rethrow;
    }
  }

  /// Sign Out and clear local caches / background tracking state
  Future<void> signOut() async {
    await _clearLocalUserDeviceState();
    await _client.auth.signOut();
  }

  /// Fetch user profile by ID
  Future<ProfileModel?> getProfile(String userId) async {
    try {
      final data = await _client
          .from('profiles')
          .select()
          .eq('id', userId)
          .maybeSingle();

      if (data == null) return null;
      return ProfileModel.fromJson(data);
    } catch (e) {
      debugPrint('Error getting profile: $e');
      return null;
    }
  }

  /// Update user profile details
  Future<ProfileModel> updateProfile({
    required String name,
    required String phoneModel,
    String? statusLabel,
    String? avatarUrl,
    bool clearAvatar = false,
  }) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw Exception('User not authenticated');

    final payload = <String, dynamic>{
      'id': uid,
      'name': name.trim(),
      'phone_model': phoneModel.trim(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (statusLabel != null) payload['status_label'] = statusLabel;
    if (clearAvatar) {
      payload['avatar_url'] = null;
    } else if (avatarUrl != null) {
      payload['avatar_url'] = avatarUrl;
    }

    final data = await _client
        .from('profiles')
        .upsert(payload)
        .select()
        .single();

    return ProfileModel.fromJson(data);
  }

  /// Create a new family via atomic RPC
  Future<Map<String, dynamic>> createFamily(String familyName) async {
    final response = await _client.rpc<dynamic>('create_family', params: {
      'family_name': familyName.trim(),
    });
    return Map<String, dynamic>.from(response as Map);
  }

  /// Join a family via atomic RPC (Strictly enforces max 7 members)
  Future<Map<String, dynamic>> joinFamily(String inviteCode) async {
    final response = await _client.rpc<dynamic>('join_family', params: {
      'invite_code_input': inviteCode.trim().toUpperCase(),
    });
    return Map<String, dynamic>.from(response as Map);
  }

  /// Fetch current user's family
  Future<FamilyModel?> getMyFamily() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return null;

    try {
      final membership = await _client
          .from('family_members')
          .select('family_id')
          .eq('user_id', uid)
          .maybeSingle();

      if (membership == null) return null;

      final familyId = membership['family_id'] as String;
      final familyData = await _client
          .from('families')
          .select()
          .eq('id', familyId)
          .maybeSingle();

      if (familyData == null) return null;
      return FamilyModel.fromJson(familyData);
    } catch (e) {
      debugPrint('Error fetching current family: $e');
      return null;
    }
  }

  /// Fetch all members in a family with profile info, moderation state, and
  /// optional private admin aliases visible strictly to the current admin.
  Future<List<FamilyMemberModel>> getFamilyMembers(String familyId) async {
    try {
      dynamic rows;
      try {
        rows = await _client
            .from('family_members')
            .select(
              'family_id, user_id, role, nickname, '
              'name_change_requests, name_request_reason, last_name_request_at, '
              'forced_name_reason, forced_name_updated_at, forced_name_acknowledged_at, joined_at',
            )
            .eq('family_id', familyId)
            .order('joined_at', ascending: true);
      } catch (_) {
        // Fallback when v1.40 SQL migration has not been applied yet
        rows = await _client
            .from('family_members')
            .select('family_id, user_id, role, nickname, joined_at')
            .eq('family_id', familyId)
            .order('joined_at', ascending: true);
      }

      final memberRows = (rows as List<dynamic>)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      if (memberRows.isEmpty) return [];

      final userIds = memberRows
          .map((row) => row['user_id'] as String?)
          .whereType<String>()
          .toSet()
          .toList();

      final profileById = <String, Map<String, dynamic>>{};
      if (userIds.isNotEmpty) {
        try {
          final profilesData = await _client
              .from('profiles')
              .select()
              .inFilter('id', userIds);
          for (final raw in profilesData as List<dynamic>) {
            final map = Map<String, dynamic>.from(raw as Map);
            final id = map['id'] as String?;
            if (id != null) {
              profileById[id] = map;
            }
          }
        } catch (profileErr) {
          debugPrint('Warning fetching member profiles: $profileErr');
        }
      }

      // Fetch Admin's private aliases (RLS returns rows ONLY for auth.uid() == admin_user_id)
      final aliasByTargetId = <String, String>{};
      final currentUid = _client.auth.currentUser?.id;
      if (currentUid != null) {
        try {
          final aliases = await _client
              .from('admin_member_aliases')
              .select('target_user_id, private_alias')
              .eq('family_id', familyId)
              .eq('admin_user_id', currentUid);
          for (final raw in aliases as List<dynamic>) {
            final map = Map<String, dynamic>.from(raw as Map);
            final targetId = map['target_user_id'] as String?;
            final alias = map['private_alias'] as String?;
            if (targetId != null && alias != null && alias.trim().isNotEmpty) {
              aliasByTargetId[targetId] = alias.trim();
            }
          }
        } catch (_) {
          // Table optional until v1.40 SQL migration runs
        }
      }

      return memberRows.map((row) {
        final uid = row['user_id'] as String;
        final merged = <String, dynamic>{
          ...row,
          if (profileById.containsKey(uid)) 'profiles': profileById[uid],
          if (aliasByTargetId.containsKey(uid))
            'admin_private_alias': aliasByTargetId[uid],
        };
        return FamilyMemberModel.fromJson(merged);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching family members: $e');
      return [];
    }
  }

  /// Update user's custom group nickname
  Future<void> updateMemberNickname({
    required String familyId,
    required String nickname,
  }) async {
    await _client.rpc<dynamic>('update_member_nickname', params: {
      'target_family_id': familyId,
      'new_nickname': nickname.trim(),
    });
  }

  /// Leave family RPC
  Future<void> leaveFamily() async {
    await _client.rpc<dynamic>('leave_family');
  }

  /// Remove a member from the family room (Admin and Co-Admin only)
  Future<void> removeFamilyMember(String targetUserId) async {
    await _client.rpc<dynamic>('remove_family_member', params: {
      'target_user_id': targetUserId,
    });
  }

  /// Assign Co-Admin role or demote back to member (Admin only)
  Future<void> setMemberRole({
    required String targetUserId,
    required String newRole,
  }) async {
    await _client.rpc<dynamic>('set_member_role', params: {
      'target_user_id': targetUserId,
      'new_role': newRole,
    });
  }

  /// Set a private alias visible ONLY to the family Admin (empty string clears it).
  Future<void> setAdminPrivateAlias({
    required String familyId,
    required String targetUserId,
    required String alias,
  }) async {
    await _client.rpc<dynamic>('set_admin_private_alias', params: {
      'target_family_id': familyId,
      'target_user_id': targetUserId,
      'alias': alias.trim(),
    });
  }

  /// Send a name-change request to a member (1..3 before forced global rename unlocks).
  Future<int> requestMemberNameChange({
    required String familyId,
    required String targetUserId,
    required String reason,
  }) async {
    final res = await _client.rpc<dynamic>('request_member_name_change', params: {
      'target_family_id': familyId,
      'target_user_id': targetUserId,
      'reason': reason.trim(),
    });
    if (res is Map<String, dynamic> && res['request_count'] is num) {
      return (res['request_count'] as num).toInt().clamp(0, 3);
    }
    return 1;
  }

  /// Force-rename a member across the entire group (enforced >= 3 requests in DB).
  Future<void> adminForceMemberName({
    required String familyId,
    required String targetUserId,
    required String newName,
    required String reason,
  }) async {
    await _client.rpc<dynamic>('admin_force_member_name', params: {
      'target_family_id': familyId,
      'target_user_id': targetUserId,
      'new_name': newName.trim(),
      'reason': reason.trim(),
    });
  }

  /// Marks an admin name-change warning or forced rename notice as seen by the target user.
  Future<void> acknowledgeNameModeration({
    required String familyId,
  }) async {
    await _client.rpc<dynamic>('acknowledge_name_moderation', params: {
      'target_family_id': familyId,
    });
  }

  /// Checks whether another member in [familyId] already uses [candidateName].
  Future<FamilyMemberModel?> findNameConflictInFamily({
    required String familyId,
    required String candidateName,
    required String excludeUserId,
  }) async {
    final members = await getFamilyMembers(familyId);
    return findDuplicateNameMember(
      members,
      candidateName: candidateName,
      excludeUserId: excludeUserId,
    );
  }

  /// Deletes the entire family group (Admin only).
  Future<void> deleteFamilyGroup(String familyId) async {
    await _client.rpc<dynamic>('delete_family_group', params: {
      'target_family_id': familyId,
    });
  }

  /// Deletes the authenticated user's profile, room membership, and all cached device data.
  Future<void> deleteMyProfile() async {
    await _client.rpc<dynamic>('delete_my_profile');
    await _clearLocalUserDeviceState();
    try {
      await _client.auth.signOut();
    } catch (_) {}
  }

  Future<void> _clearLocalUserDeviceState() async {
    try {
      await TrackingService.instance.stopTracking();
    } catch (_) {}
    try {
      await OfflineLocationDb.instance.clearAll();
    } catch (_) {}
    try {
      MapplsMarkerBitmapBuilder.clearCache();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
  }

  /// Updates password for the currently signed-in user.
  Future<void> changePassword(String newPassword) async {
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }

  /// Sends a password reset OTP email via Supabase Auth.
  Future<void> sendPasswordResetOtp(String email) async {
    await _client.auth.resetPasswordForEmail(email.trim());
  }

  /// Verifies the email recovery OTP code and updates the user's password.
  Future<void> verifyPasswordResetOtpAndSetPassword({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    await _client.auth.verifyOTP(
      email: email.trim(),
      token: token.trim(),
      type: OtpType.recovery,
    );
    await _client.auth.updateUser(UserAttributes(password: newPassword));
  }
}

