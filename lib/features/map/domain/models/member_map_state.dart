class MemberMapState {
  final String userId;
  final String name; // Real name from profiles
  final String? nickname; // Group nickname (custom name)
  final String? adminPrivateAlias; // Visible ONLY to the Admin who set it
  final String phoneModel;
  final String role; // 'admin' | 'member'
  final String? avatarUrl;
  final String statusLabel;
  final double? lat;
  final double? lng;
  final double speed;
  final double heading;
  final double accuracy;
  final DateTime? locationUpdatedAt;
  final int batteryLevel;
  final bool isCharging;
  final String networkStatus;
  final bool sharingPaused;
  final double? distanceFromMe; // In meters
  final bool isSelf;
  final String? safePlaceName; // e.g. "Home", "School" if inside geofence
  final String? resolvedAddress; // Cached reverse-geocoded street/area from Mappls
  final bool isStationary; // Stationary for extended period

  const MemberMapState({
    required this.userId,
    required this.name,
    this.nickname,
    this.adminPrivateAlias,
    required this.phoneModel,
    required this.role,
    this.avatarUrl,
    required this.statusLabel,
    this.lat,
    this.lng,
    this.speed = 0.0,
    this.heading = 0.0,
    this.accuracy = 0.0,
    this.locationUpdatedAt,
    this.batteryLevel = 100,
    this.isCharging = false,
    this.networkStatus = 'online',
    this.sharingPaused = false,
    this.distanceFromMe,
    this.isSelf = false,
    this.safePlaceName,
    this.resolvedAddress,
    this.isStationary = false,
  });

  /// Name displayed in group (private admin alias if set for this admin, else nickname/name)
  String get displayName =>
      (adminPrivateAlias != null && adminPrivateAlias!.trim().isNotEmpty)
          ? adminPrivateAlias!.trim()
          : ((nickname != null && nickname!.trim().isNotEmpty)
              ? nickname!.trim()
              : name);

  String get realName => name;

  bool get hasCustomNickname =>
      nickname != null && nickname!.trim().isNotEmpty && nickname!.trim() != name;

  bool get hasLocation => lat != null && lng != null;

  /// Low battery alert condition (< 15%)
  bool get isLowBattery => batteryLevel < 15 && !isCharging;

  /// Realtime movement speed in km/h
  double get speedKmH => (speed > 0 ? speed * 3.6 : 0.0);

  /// Automatically detected motion activity (Walking, On Bike, In Car, Stationary)
  String get motionMode {
    if (sharingPaused || !hasLocation) return 'Stationary';
    final kmh = speedKmH;
    if (kmh < 2.5) {
      return 'Stationary';
    } else if (kmh < 15.0) {
      return 'Walking';
    } else if (kmh < 35.0) {
      return 'On Bike';
    } else {
      return 'In Car';
    }
  }

  /// Motion activity emoji icon
  String get motionIcon {
    switch (motionMode) {
      case 'Walking':
        return '🚶';
      case 'On Bike':
        return '🚲';
      case 'In Car':
        return '🚗';
      case 'Stationary':
      default:
        return '🛑';
    }
  }

  /// Formatted motion string with speed (e.g. "🚗 In Car (52 km/h)")
  String get formattedMotionWithSpeed {
    final mode = motionMode;
    if (mode == 'Stationary') {
      return isStationary ? 'Stationary (4h+)' : 'Stationary';
    }
    return '$motionIcon $mode (${speedKmH.toStringAsFixed(0)} km/h)';
  }

  /// Effective status taking into account Geofence Safe Zones and Realtime Motion
  String get effectiveStatus {
    if (safePlaceName != null && safePlaceName!.isNotEmpty) {
      final mode = motionMode;
      if (mode != 'Stationary') {
        return 'At $safePlaceName • $formattedMotionWithSpeed';
      }
      return 'At $safePlaceName';
    }
    final mode = motionMode;
    if (mode != 'Stationary') {
      return formattedMotionWithSpeed;
    }
    if (isStationary) {
      return 'Stationary';
    }
    return statusLabel;
  }

  String get formattedDistance {
    if (isSelf) return 'At your location';
    if (distanceFromMe == null) return 'Distance unknown';
    if (distanceFromMe! < 50) return 'Nearby (same place)';
    if (distanceFromMe! < 1000) {
      return '${distanceFromMe!.round()} m away';
    }
    final km = (distanceFromMe! / 1000).toStringAsFixed(1);
    return '$km km away';
  }

  String get relativeLastSeen {
    if (locationUpdatedAt == null) return 'Never updated';
    final diff = DateTime.now().difference(locationUpdatedAt!);
    if (diff.inSeconds < 10) return 'Active now';
    if (diff.inSeconds < 60) return '${diff.inSeconds}s ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  /// Readable location summary prioritizing named safe zone, then Mappls address.
  String? get locationSummary {
    if (safePlaceName != null && safePlaceName!.isNotEmpty) {
      return 'Inside Safe Zone: $safePlaceName';
    }
    if (resolvedAddress != null && resolvedAddress!.trim().isNotEmpty) {
      return resolvedAddress!.trim();
    }
    return null;
  }

  MemberMapState copyWith({
    String? name,
    String? nickname,
    String? adminPrivateAlias,
    String? phoneModel,
    String? role,
    String? avatarUrl,
    String? statusLabel,
    double? lat,
    double? lng,
    double? speed,
    double? heading,
    double? accuracy,
    DateTime? locationUpdatedAt,
    int? batteryLevel,
    bool? isCharging,
    String? networkStatus,
    bool? sharingPaused,
    double? distanceFromMe,
    bool? isSelf,
    String? safePlaceName,
    bool clearSafePlaceName = false,
    String? resolvedAddress,
    bool clearResolvedAddress = false,
    bool? isStationary,
  }) {
    return MemberMapState(
      userId: userId,
      name: name ?? this.name,
      nickname: nickname ?? this.nickname,
      adminPrivateAlias: adminPrivateAlias ?? this.adminPrivateAlias,
      phoneModel: phoneModel ?? this.phoneModel,
      role: role ?? this.role,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      statusLabel: statusLabel ?? this.statusLabel,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      speed: speed ?? this.speed,
      heading: heading ?? this.heading,
      accuracy: accuracy ?? this.accuracy,
      locationUpdatedAt: locationUpdatedAt ?? this.locationUpdatedAt,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      isCharging: isCharging ?? this.isCharging,
      networkStatus: networkStatus ?? this.networkStatus,
      sharingPaused: sharingPaused ?? this.sharingPaused,
      distanceFromMe: distanceFromMe ?? this.distanceFromMe,
      isSelf: isSelf ?? this.isSelf,
      safePlaceName:
          clearSafePlaceName ? null : (safePlaceName ?? this.safePlaceName),
      resolvedAddress:
          clearResolvedAddress ? null : (resolvedAddress ?? this.resolvedAddress),
      isStationary: isStationary ?? this.isStationary,
    );
  }
}
