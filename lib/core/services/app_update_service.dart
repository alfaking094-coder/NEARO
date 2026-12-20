import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import 'supabase_service.dart';

class AppReleaseInfo {
  final String version;
  final int buildNumber;
  final String apkUrl;
  final String releaseNotes;
  final bool isMandatory;
  final DateTime? createdAt;

  const AppReleaseInfo({
    required this.version,
    required this.buildNumber,
    required this.apkUrl,
    this.releaseNotes = '',
    this.isMandatory = false,
    this.createdAt,
  });

  bool isNewerThan(int currentBuild) => buildNumber > currentBuild;

  factory AppReleaseInfo.fromJson(Map<String, dynamic> json) {
    return AppReleaseInfo(
      version: (json['version'] ?? '').toString().trim(),
      buildNumber: (json['build_number'] as num?)?.toInt() ?? 0,
      apkUrl: (json['apk_url'] ?? '').toString().trim(),
      releaseNotes: (json['release_notes'] ?? '').toString().trim(),
      isMandatory: (json['is_mandatory'] as bool?) ?? false,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
    );
  }
}

/// Checks `public.app_releases` on Supabase for newer APK patches, streams the
/// APK directly with live progress, and triggers Android's native installer.
class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();
  static const MethodChannel _channel = MethodChannel('com.nearo.app_69/updater');

  bool _promptedThisSession = false;

  Future<int> getCurrentBuildNumber() async {
    try {
      final code = await _channel.invokeMethod<int>('getCurrentBuildNumber');
      if (code != null && code > 0) return code;
    } catch (_) {}
    return AppConfig.appBuildNumber;
  }

  /// Returns an [AppReleaseInfo] if a newer build exists on Supabase, else null.
  Future<AppReleaseInfo?> checkForUpdate({bool respectSessionOnce = false}) async {
    if (respectSessionOnce && _promptedThisSession) return null;
    if (!AppConfig.hasSupabaseConfig || !SupabaseService.isInitialized) {
      return null;
    }

    try {
      final row = await SupabaseService.client
          .from('app_releases')
          .select()
          .order('build_number', ascending: false)
          .limit(1)
          .maybeSingle();

      if (row == null) return null;
      final latest = AppReleaseInfo.fromJson(Map<String, dynamic>.from(row));
      if (latest.apkUrl.isEmpty || latest.buildNumber <= 0) return null;

      final currentBuild = await getCurrentBuildNumber();
      if (!latest.isNewerThan(currentBuild)) return null;

      if (respectSessionOnce) _promptedThisSession = true;
      return latest;
    } catch (e) {
      // Table may not exist until migration_update.sql is re-run; fail silently.
      debugPrint('Update check skipped: $e');
      return null;
    }
  }

  Future<String> downloadApk(
    AppReleaseInfo release, {
    required void Function(double progress, int receivedBytes, int totalBytes)
        onProgress,
  }) async {
    final uri = Uri.tryParse(release.apkUrl);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw Exception('Invalid APK download URL.');
    }

    final cacheDirPath = await _channel.invokeMethod<String>('getCacheDirPath');
    if (cacheDirPath == null || cacheDirPath.isEmpty) {
      throw Exception('Could not access temporary download folder.');
    }

    final safeVersion = release.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final filePath = '$cacheDirPath/nearo_v$safeVersion.apk';
    final targetFile = File(filePath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }

    final client = http.Client();
    IOSink? sink;
    try {
      final req = http.Request('GET', uri);
      final streamed = await client.send(req).timeout(const Duration(seconds: 30));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        throw Exception('Download failed (HTTP ${streamed.statusCode}).');
      }

      final total = streamed.contentLength ?? 0;
      var received = 0;
      sink = targetFile.openWrite();

      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        final pct = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
        onProgress(pct, received, total);
      }

      await sink.flush();
      await sink.close();
      sink = null;
      return filePath;
    } catch (e) {
      await sink?.close();
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      rethrow;
    } finally {
      client.close();
    }
  }

  Future<void> installApk(String filePath) async {
    await _channel.invokeMethod<bool>('installApk', {'filePath': filePath});
  }
}
