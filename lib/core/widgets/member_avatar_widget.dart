import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Shared avatar renderer supporting:
/// - `data:image/...;base64,...` embedded thumbnails (synced cleanly via Supabase `profiles.avatar_url`)
/// - `http(s)://...` remote image URLs
/// - `preset:<iconName>:<hexColor>` quick avatar styles
/// - Clean single-letter initial fallback
class MemberAvatarWidget extends StatelessWidget {
  final String displayName;
  final String? avatarUrl;
  final double size;
  final Color borderColor;
  final Color backgroundColor;
  final double fontSize;
  final double borderWidth;

  const MemberAvatarWidget({
    super.key,
    required this.displayName,
    this.avatarUrl,
    this.size = 44,
    this.borderColor = AppTheme.copper,
    this.backgroundColor = AppTheme.surfaceElevated,
    this.fontSize = 16,
    this.borderWidth = 0,
  });

  static final Map<String, Uint8List> _decodedCache = {};

  static Uint8List? decodeDataUri(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (!trimmed.startsWith('data:image')) return null;
    final cached = _decodedCache[trimmed];
    if (cached != null) return cached;

    final commaIdx = trimmed.indexOf(',');
    if (commaIdx == -1 || commaIdx >= trimmed.length - 1) return null;
    try {
      final bytes = base64Decode(trimmed.substring(commaIdx + 1));
      if (_decodedCache.length > 32) {
        _decodedCache.remove(_decodedCache.keys.first);
      }
      _decodedCache[trimmed] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static ({IconData icon, Color color})? parsePreset(String? raw) {
    if (raw == null || !raw.startsWith('preset:')) return null;
    final parts = raw.split(':');
    if (parts.length < 3) return null;
    final icon = switch (parts[1]) {
      'shield' => Icons.shield_rounded,
      'star' => Icons.star_rounded,
      'bolt' => Icons.bolt_rounded,
      'favorite' => Icons.favorite_rounded,
      'explore' => Icons.explore_rounded,
      'home' => Icons.home_rounded,
      _ => Icons.person_rounded,
    };
    final hex = parts[2].replaceAll('#', '');
    final value = int.tryParse(hex, radix: 16);
    final color = value != null
        ? Color(hex.length <= 6 ? (0xFF000000 | value) : value)
        : AppTheme.copper;
    return (icon: icon, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final initial =
        displayName.trim().isNotEmpty ? displayName.trim()[0].toUpperCase() : 'M';
    final dataBytes = decodeDataUri(avatarUrl);
    final preset = parsePreset(avatarUrl);
    final isHttp = avatarUrl != null &&
        (avatarUrl!.startsWith('http://') || avatarUrl!.startsWith('https://'));

    Widget content;
    if (dataBytes != null) {
      content = Image.memory(
        dataBytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _initialFallback(initial),
      );
    } else if (isHttp) {
      content = Image.network(
        avatarUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _initialFallback(initial),
      );
    } else if (preset != null) {
      content = Container(
        width: size,
        height: size,
        color: preset.color.withValues(alpha: 0.24),
        child: Center(
          child: Icon(preset.icon, color: preset.color, size: size * 0.54),
        ),
      );
    } else {
      content = _initialFallback(initial);
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor,
        shape: BoxShape.circle,
        border: borderWidth > 0
            ? Border.all(color: borderColor, width: borderWidth)
            : null,
      ),
      child: ClipOval(child: content),
    );
  }

  Widget _initialFallback(String initial) {
    return Container(
      color: backgroundColor,
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            color: AppTheme.textPrimary,
            fontWeight: FontWeight.bold,
            fontSize: fontSize,
          ),
        ),
      ),
    );
  }
}
