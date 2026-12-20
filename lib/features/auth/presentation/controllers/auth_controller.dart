import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/config/app_config.dart';
import '../../../map/presentation/controllers/map_controller.dart';
import '../../data/auth_repository.dart';
import '../../domain/models/family_model.dart';
import '../../domain/models/profile_model.dart';

/// Allows inspecting `/map` and offline-capable screens while Mumbai backend
/// credentials are still pending (has no effect once Supabase IS configured).
final offlinePreviewModeProvider = StateProvider<bool>((ref) => false);

// Repository Provider
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository();
});

// Auth State Changes Stream Provider (Tracks session persistence)
final authStateChangesProvider = StreamProvider<AuthState>((ref) {
  if (!AppConfig.hasSupabaseConfig) {
    return const Stream.empty();
  }
  final repo = ref.watch(authRepositoryProvider);
  return repo.authStateChanges;
});

// Current User Provider
final currentUserProvider = Provider<User?>((ref) {
  // Trigger update whenever auth state changes
  ref.watch(authStateChangesProvider);
  return ref.watch(authRepositoryProvider).currentUser;
});

// Current User Profile Provider
final currentUserProfileProvider = FutureProvider<ProfileModel?>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return null;
  final repo = ref.watch(authRepositoryProvider);
  return repo.getProfile(user.id);
});

// Current User Family Provider
final currentFamilyProvider = FutureProvider<FamilyModel?>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) return null;
  final repo = ref.watch(authRepositoryProvider);
  return repo.getMyFamily();
});

// Family Members Provider (Up to 4 members)
final familyMembersProvider = FutureProvider<List<FamilyMemberModel>>((ref) async {
  final familyAsync = ref.watch(currentFamilyProvider);
  final family = familyAsync.value;
  if (family == null) return [];
  final repo = ref.watch(authRepositoryProvider);
  return repo.getFamilyMembers(family.id);
});

// Auth Action Controller for In-Flight Mutation States (loading, error, success)
final authActionControllerProvider =
    StateNotifierProvider<AuthActionNotifier, AsyncValue<String?>>((ref) {
  return AuthActionNotifier(ref.watch(authRepositoryProvider), ref);
});

class AuthActionNotifier extends StateNotifier<AsyncValue<String?>> {
  final AuthRepository _repository;
  final Ref _ref;

  AuthActionNotifier(this._repository, this._ref)
      : super(const AsyncValue.data(null));

  Future<bool> signIn(String email, String password) async {
    state = const AsyncValue.loading();
    try {
      await _repository.signIn(email: email, password: password);
      _invalidateAll();
      state = const AsyncValue.data('Signed in successfully');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> signUp({
    required String email,
    required String password,
    required String name,
    required String phoneModel,
  }) async {
    state = const AsyncValue.loading();
    try {
      await _repository.signUp(
        email: email,
        password: password,
        name: name,
        phoneModel: phoneModel,
      );
      _invalidateAll();
      state = const AsyncValue.data('Account created successfully');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<void> signOut() async {
    state = const AsyncValue.loading();
    try {
      await _repository.signOut();
      _invalidateAll();
      state = const AsyncValue.data('Signed out');
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
    }
  }

  Future<bool> updateProfile({
    required String name,
    required String phoneModel,
    String? statusLabel,
    String? avatarUrl,
    bool clearAvatar = false,
  }) async {
    state = const AsyncValue.loading();
    try {
      await _repository.updateProfile(
        name: name,
        phoneModel: phoneModel,
        statusLabel: statusLabel,
        avatarUrl: avatarUrl,
        clearAvatar: clearAvatar,
      );
      _ref.invalidate(currentUserProfileProvider);
      _ref.invalidate(familyMembersProvider);
      state = const AsyncValue.data('Profile updated');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> createFamily(String familyName) async {
    state = const AsyncValue.loading();
    try {
      final result = await _repository.createFamily(familyName);
      _ref.invalidate(currentFamilyProvider);
      _ref.invalidate(familyMembersProvider);
      state = AsyncValue.data(result['message'] as String? ?? 'Family created');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> joinFamily(String inviteCode) async {
    state = const AsyncValue.loading();
    try {
      final result = await _repository.joinFamily(inviteCode);
      _ref.invalidate(currentFamilyProvider);
      _ref.invalidate(familyMembersProvider);
      state = AsyncValue.data(result['message'] as String? ?? 'Joined family');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> deleteFamilyGroup(String familyId) async {
    state = const AsyncValue.loading();
    try {
      await _repository.deleteFamilyGroup(familyId);
      _invalidateAll();
      state = const AsyncValue.data('Family group deleted');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> deleteMyProfile() async {
    state = const AsyncValue.loading();
    try {
      await _repository.deleteMyProfile();
      _invalidateAll();
      state = const AsyncValue.data('Profile deleted');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> changePassword(String newPassword) async {
    state = const AsyncValue.loading();
    try {
      await _repository.changePassword(newPassword);
      state = const AsyncValue.data('Password updated successfully');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> sendPasswordResetOtp(String email) async {
    state = const AsyncValue.loading();
    try {
      await _repository.sendPasswordResetOtp(email);
      state = const AsyncValue.data('Reset OTP sent to your email');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  Future<bool> verifyPasswordResetOtpAndSetPassword({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    state = const AsyncValue.loading();
    try {
      await _repository.verifyPasswordResetOtpAndSetPassword(
        email: email,
        token: token,
        newPassword: newPassword,
      );
      _invalidateAll();
      state = const AsyncValue.data('Password reset successfully');
      return true;
    } catch (e, st) {
      state = AsyncValue.error(_formatError(e), st);
      return false;
    }
  }

  void _invalidateAll() {
    _ref.read(familyMapControllerProvider.notifier).resetState();
    _ref.invalidate(currentUserProfileProvider);
    _ref.invalidate(currentFamilyProvider);
    _ref.invalidate(familyMembersProvider);
  }

  String _formatError(Object error) {
    if (error is AuthException) {
      return error.message;
    } else if (error is PostgrestException) {
      return error.message;
    }
    return error.toString().replaceAll('Exception: ', '');
  }
}

