import 'package:flutter/foundation.dart';
import '../data/offline_location_db.dart';

class VirtualLocationOverride {
  final double lat;
  final double lng;
  final String label;
  final DateTime activatedAt;

  const VirtualLocationOverride({
    required this.lat,
    required this.lng,
    required this.label,
    required this.activatedAt,
  });

  factory VirtualLocationOverride.fromMap(Map<String, dynamic> map) {
    return VirtualLocationOverride(
      lat: (map['lat'] as num).toDouble(),
      lng: (map['lng'] as num).toDouble(),
      label: (map['label'] as String? ?? 'Custom Spot').trim(),
      activatedAt: DateTime.tryParse((map['activated_at'] ?? '').toString()) ??
          DateTime.now().toUtc(),
    );
  }
}

/// Persists the Easter-egg promo-code virtual location override for the current user.
/// Affects only this user's own shared location until they explicitly tap "Over".
class VirtualLocationService {
  VirtualLocationService._();

  static final VirtualLocationService instance = VirtualLocationService._();

  /// ValueNotifier so Home Hub / Map screens react immediately when turned on or off.
  final ValueNotifier<VirtualLocationOverride?> activeOverrideNotifier =
      ValueNotifier<VirtualLocationOverride?>(null);

  // Deterministic FNV-1a 64-bit hash of normalized promo code
  static int _computeCodeHash(String normalized) {
    var hash = 0xcbf29ce484222325;
    for (final unit in normalized.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash;
  }

  /// Normalizes user input (case-insensitive, ignores spaces/hyphens) and verifies it.
  static bool isValidPromoCode(String input) {
    final normalized = input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_]+'), '');
    if (normalized.isEmpty) return false;
    return _computeCodeHash(normalized) == _expectedPromoDigest;
  }

  static final int _expectedPromoDigest = _computeCodeHash('nearoghost');

  Future<VirtualLocationOverride?> loadActiveOverride() async {
    final row = await OfflineLocationDb.instance.getVirtualLocationOverride();
    final parsed = row != null ? VirtualLocationOverride.fromMap(row) : null;
    activeOverrideNotifier.value = parsed;
    return parsed;
  }

  Future<VirtualLocationOverride> setOverride({
    required double lat,
    required double lng,
    required String label,
  }) async {
    await OfflineLocationDb.instance.saveVirtualLocationOverride(
      lat: lat,
      lng: lng,
      label: label,
    );
    final override = VirtualLocationOverride(
      lat: lat,
      lng: lng,
      label: label.trim().isEmpty ? 'Pinned Location' : label.trim(),
      activatedAt: DateTime.now().toUtc(),
    );
    activeOverrideNotifier.value = override;
    return override;
  }

  Future<void> clearOverride() async {
    await OfflineLocationDb.instance.clearVirtualLocationOverride();
    activeOverrideNotifier.value = null;
  }
}
