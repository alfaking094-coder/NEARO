import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/app_config.dart';

class SupabaseService {
  SupabaseService._();

  static bool _isInitialized = false;

  /// True once Supabase.initialize succeeds with valid project credentials.
  static bool get isInitialized => _isInitialized && AppConfig.hasSupabaseConfig;

  /// Safe nullable client accessor so the app does not crash before Phase 4 credentials.
  static SupabaseClient? get clientOrNull =>
      _isInitialized ? Supabase.instance.client : null;

  static SupabaseClient get client {
    if (!_isInitialized) {
      throw StateError(
        'Supabase is not configured yet. Provide Mumbai SUPABASE_URL and '
        'SUPABASE_ANON_KEY via --dart-define-from-file=.env.',
      );
    }
    return Supabase.instance.client;
  }

  static GoTrueClient get auth => client.auth;
  static User? get currentUser => _isInitialized ? client.auth.currentUser : null;
  static String? get currentUserId => currentUser?.id;
  static bool get isAuthenticated => currentUser != null;

  /// Initializes Supabase with automatic offline session persistence when configured.
  /// If Mumbai project credentials have not been injected yet, skips safely so local
  /// UI, MapLibre controls, and offline features remain testable.
  static Future<void> initialize() async {
    if (!AppConfig.hasSupabaseConfig) {
      _isInitialized = false;
      debugPrint(
        'Supabase credentials not configured yet (awaiting Mumbai SUPABASE_URL & '
        'SUPABASE_ANON_KEY). Running in offline/unconfigured mode.',
      );
      return;
    }

    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl.trim(),
        publishableKey: AppConfig.supabaseAnonKey.trim(),
        debug: kDebugMode,
      );
      _isInitialized = true;
    } catch (e) {
      _isInitialized = false;
      debugPrint('Supabase initialization warning: $e');
    }
  }
}
