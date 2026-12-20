class AppConfig {
  AppConfig._();

  /// Loaded via --dart-define=SUPABASE_URL=https://... or --dart-define-from-file=.env
  /// Point to your Mumbai, India Supabase project URL.
  /// NEVER place the service_role key here. Only anon/publishable key.
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );

  /// Loaded via --dart-define=SUPABASE_ANON_KEY=... or --dart-define-from-file=.env
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  /// Check if valid Mumbai Supabase public credentials have been injected.
  static bool get hasSupabaseConfig {
    final trimmedUrl = supabaseUrl.trim();
    final trimmedKey = supabaseAnonKey.trim();
    if (trimmedUrl.isEmpty || trimmedKey.isEmpty) return false;
    final uri = Uri.tryParse(trimmedUrl);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  /// Backward-compatible alias indicating whether Supabase credentials exist.
  static bool get isConfigured => hasSupabaseConfig;

  /// Mappls SDK is bundled via `app1797660348506i681106416.a.olf` + `.a.conf`
  /// and native Android Manifest metadata.
  static bool get isFullyConfigured => hasSupabaseConfig;

  static const String appName = 'Nearo';
  static const String appVersion = '1.95';
  static const int appBuildNumber = 15;
  static const int maxFamilyMembers = 7;
}
