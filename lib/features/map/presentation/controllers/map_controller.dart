import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../geofence/domain/models/safe_place_model.dart';
import '../../../geofence/services/safe_places_service.dart';
import '../../../tracking/services/device_status_service.dart';
import '../../../tracking/services/virtual_location_service.dart';
import '../../data/geo_geometry_helper.dart';
import '../../data/mappls_service.dart';
import '../../data/realtime_subscription_service.dart';
import '../../domain/models/member_map_state.dart';

final mapplsServiceProvider = Provider<MapplsService>((ref) {
  final service = MapplsService();
  ref.onDispose(service.clearCaches);
  return service;
});

class FamilyMapState {
  final List<MemberMapState> members;
  final List<SafePlaceModel> safePlaces;
  final RealtimeConnectionStatus connectionStatus;
  final bool isLoading;
  final bool isRouting;
  final String? selectedMemberId;
  final MapplsRouteResult? activeRoute;
  final String? activeRouteTargetName;
  final MapplsPlaceResult? searchedPlace;
  final String? errorMessage;
  final String? transientNotice;

  const FamilyMapState({
    required this.members,
    this.safePlaces = const [],
    required this.connectionStatus,
    this.isLoading = false,
    this.isRouting = false,
    this.selectedMemberId,
    this.activeRoute,
    this.activeRouteTargetName,
    this.searchedPlace,
    this.errorMessage,
    this.transientNotice,
  });

  MemberMapState? get selectedMember {
    if (selectedMemberId == null) return null;
    for (final m in members) {
      if (m.userId == selectedMemberId) return m;
    }
    return null;
  }

  FamilyMapState copyWith({
    List<MemberMapState>? members,
    List<SafePlaceModel>? safePlaces,
    RealtimeConnectionStatus? connectionStatus,
    bool? isLoading,
    bool? isRouting,
    String? selectedMemberId,
    bool clearSelectedMember = false,
    MapplsRouteResult? activeRoute,
    bool clearActiveRoute = false,
    String? activeRouteTargetName,
    MapplsPlaceResult? searchedPlace,
    bool clearSearchedPlace = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    String? transientNotice,
    bool clearTransientNotice = false,
  }) {
    return FamilyMapState(
      members: members ?? this.members,
      safePlaces: safePlaces ?? this.safePlaces,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      isLoading: isLoading ?? this.isLoading,
      isRouting: isRouting ?? this.isRouting,
      selectedMemberId: clearSelectedMember
          ? null
          : (selectedMemberId ?? this.selectedMemberId),
      activeRoute:
          clearActiveRoute ? null : (activeRoute ?? this.activeRoute),
      activeRouteTargetName: clearActiveRoute
          ? null
          : (activeRouteTargetName ?? this.activeRouteTargetName),
      searchedPlace:
          clearSearchedPlace ? null : (searchedPlace ?? this.searchedPlace),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      transientNotice: clearTransientNotice
          ? null
          : (transientNotice ?? this.transientNotice),
    );
  }
}

final familyMapControllerProvider =
    StateNotifierProvider<FamilyMapController, FamilyMapState>((ref) {
  return FamilyMapController(ref);
});

class FamilyMapController extends StateNotifier<FamilyMapState> {
  final Ref _ref;
  final RealtimeSubscriptionService _realtimeService =
      RealtimeSubscriptionService();
  final SafePlacesService _safePlacesService = SafePlacesService();
  StreamSubscription<RealtimeConnectionStatus>? _statusSub;
  Timer? _foregroundSyncTimer;
  DateTime _lastRouteRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastLocationUploadAt = DateTime.fromMillisecondsSinceEpoch(0);

  FamilyMapController(this._ref)
      : super(const FamilyMapState(
          members: [],
          safePlaces: [],
          connectionStatus: RealtimeConnectionStatus.offline,
          isLoading: true,
        )) {
    unawaited(_init());
  }

  MapplsService get _mappls => _ref.read(mapplsServiceProvider);

  Future<void> _init() async {
    _statusSub = _realtimeService.statusStream.listen((status) {
      if (mounted) {
        state = state.copyWith(connectionStatus: status);
      }
    });

    _ref.listen(currentUserProvider, (previous, next) {
      if (next == null || (previous != null && previous.id != next.id)) {
        resetState();
      }
      if (next != null && previous?.id != next.id) {
        unawaited(refreshFamilyData());
      }
    });

    _realtimeService.onLocationChanged = _handleRealtimeLocationUpdate;
    _realtimeService.onDeviceStatusChanged = _handleRealtimeDeviceStatusUpdate;
    _realtimeService.onProfileChanged = _handleRealtimeProfileUpdate;

    await refreshFamilyData();
  }

  /// Clears all cached member positions, routes, search results, and realtime
  /// listeners (critical when signing out, deleting profile, or changing account).
  void resetState() {
    _foregroundSyncTimer?.cancel();
    _foregroundSyncTimer = null;
    _lastLocationUploadAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastRouteRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
    _mappls.clearCaches();
    _realtimeService.dispose();
    unawaited(VirtualLocationService.instance.clearOverride());
    if (mounted) {
      state = const FamilyMapState(
        members: [],
        safePlaces: [],
        connectionStatus: RealtimeConnectionStatus.offline,
        isLoading: false,
      );
    }
  }

  Future<void> refreshFamilyData() async {
    state = state.copyWith(
      isLoading: true,
      clearErrorMessage: true,
    );

    if (!AppConfig.hasSupabaseConfig || !SupabaseService.isInitialized) {
      state = state.copyWith(
        members: const [],
        safePlaces: const [],
        connectionStatus: RealtimeConnectionStatus.offline,
        isLoading: false,
      );
      return;
    }

    try {
      final family = await _ref.read(currentFamilyProvider.future);
      if (family == null) {
        state = state.copyWith(isLoading: false);
        return;
      }

      final rawMembersFuture = _ref.read(familyMembersProvider.future);
      final safePlacesFuture = _safePlacesService.getSafePlaces(family.id);
      final locationFuture = SupabaseService.client.from('latest_location').select();
      final statusFuture = SupabaseService.client.from('device_status').select();

      final rawMembers = await rawMembersFuture;
      final safePlaces = await safePlacesFuture;
      final locationData = await locationFuture;
      final statusData = await statusFuture;
      final currentUid = SupabaseService.currentUserId;
      unawaited(DeviceStatusService.instance.startMonitoring());
      final liveTelemetry = await DeviceStatusService.instance.syncNowOnce();

      final locationMap = <String, Map<String, dynamic>>{};
      for (final row in locationData) {
        locationMap[row['user_id'] as String] = row;
      }

      final deviceMap = <String, Map<String, dynamic>>{};
      for (final row in statusData) {
        deviceMap[row['user_id'] as String] = row;
      }

      double? myLat;
      double? myLng;
      if (currentUid != null && locationMap.containsKey(currentUid)) {
        myLat = (locationMap[currentUid]!['lat'] as num?)?.toDouble();
        myLng = (locationMap[currentUid]!['lng'] as num?)?.toDouble();
      }

      final memberStates = <MemberMapState>[];
      for (final m in rawMembers) {
        final uid = m.userId;
        final profile = m.profile;
        final loc = locationMap[uid];
        final dev = deviceMap[uid];
        final isSelf = uid == currentUid;

        final double? lat = (loc?['lat'] as num?)?.toDouble();
        final double? lng = (loc?['lng'] as num?)?.toDouble();

        double? distance;
        if (myLat != null && myLng != null && lat != null && lng != null) {
          distance = Geolocator.distanceBetween(myLat, myLng, lat, lng);
        }

        // Preserve Haversine safe-zone resolution via SafePlacesService
        String? enclosedPlaceName;
        if (lat != null && lng != null) {
          enclosedPlaceName = SafePlacesService.findEnclosingPlace(
            safePlaces,
            lat,
            lng,
          )?.name;
        }

        final cachedAddress = _mappls.getCachedAddressForMember(uid);

        memberStates.add(
          MemberMapState(
            userId: uid,
            name: profile?.name ?? (isSelf ? 'You' : 'Member'),
            nickname: m.nickname,
            adminPrivateAlias: m.adminPrivateAlias,
            phoneModel: profile?.phoneModel ?? 'Android',
            role: m.role,
            avatarUrl: profile?.avatarUrl,
            statusLabel: profile?.statusLabel ?? 'Available',
            lat: lat,
            lng: lng,
            speed: (loc?['speed'] as num?)?.toDouble() ?? 0.0,
            heading: (loc?['heading'] as num?)?.toDouble() ?? 0.0,
            accuracy: (loc?['accuracy'] as num?)?.toDouble() ?? 0.0,
            locationUpdatedAt: loc?['updated_at'] != null
                ? DateTime.parse(loc!['updated_at'] as String)
                : null,
            batteryLevel: isSelf
                ? liveTelemetry.batteryLevel
                : ((dev?['battery_level'] as num?)?.toInt() ?? 100),
            isCharging: isSelf
                ? liveTelemetry.isCharging
                : ((dev?['is_charging'] as bool?) ?? false),
            networkStatus: (dev?['network_status'] as String?) ?? 'online',
            sharingPaused: (dev?['sharing_paused'] as bool?) ?? false,
            distanceFromMe: distance,
            isSelf: isSelf,
            safePlaceName: enclosedPlaceName,
            resolvedAddress: cachedAddress,
          ),
        );
      }

      state = state.copyWith(
        members: memberStates,
        safePlaces: safePlaces,
        isLoading: false,
      );

      await _realtimeService.subscribeToFamilyChannel(family.id);
      unawaited(publishCurrentDeviceLocation(requestPermission: false));
      _ensureForegroundPeriodicTimer();
    } catch (e) {
      debugPrint('Error loading initial family map data: $e');
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString(),
      );
    }
  }

  void _handleRealtimeLocationUpdate(Map<String, dynamic> record) {
    final uid = record['user_id'] as String?;
    if (uid == null) return;

    final updatedMembers = [...state.members];
    final index = updatedMembers.indexWhere((m) => m.userId == uid);
    if (index == -1) return;

    final current = updatedMembers[index];
    final newLat = (record['lat'] as num?)?.toDouble() ?? current.lat;
    final newLng = (record['lng'] as num?)?.toDouble() ?? current.lng;

    final selfMember = updatedMembers.firstWhere(
      (m) => m.isSelf,
      orElse: () => current,
    );
    double? newDistance = current.distanceFromMe;
    if (selfMember.hasLocation && newLat != null && newLng != null) {
      newDistance = Geolocator.distanceBetween(
        selfMember.lat!,
        selfMember.lng!,
        newLat,
        newLng,
      );
    }

    // Re-evaluate enclosing Haversine Safe Zone on realtime movement
    String? enclosedPlaceName;
    if (newLat != null && newLng != null) {
      enclosedPlaceName = SafePlacesService.findEnclosingPlace(
        state.safePlaces,
        newLat,
        newLng,
      )?.name;
    }

    updatedMembers[index] = current.copyWith(
      lat: newLat,
      lng: newLng,
      speed: (record['speed'] as num?)?.toDouble() ?? current.speed,
      heading: (record['heading'] as num?)?.toDouble() ?? current.heading,
      accuracy: (record['accuracy'] as num?)?.toDouble() ?? current.accuracy,
      locationUpdatedAt: record['updated_at'] != null
          ? DateTime.parse(record['updated_at'] as String)
          : DateTime.now(),
      distanceFromMe: newDistance,
      safePlaceName: enclosedPlaceName,
      clearSafePlaceName: enclosedPlaceName == null,
    );

    state = state.copyWith(members: updatedMembers);

    // If this member is currently selected and moved >100m outside a SafeZone, lazily refresh address
    if (state.selectedMemberId == uid &&
        enclosedPlaceName == null &&
        newLat != null &&
        newLng != null) {
      unawaited(refreshMemberAddress(uid));
    }
  }

  void _handleRealtimeDeviceStatusUpdate(Map<String, dynamic> record) {
    final uid = record['user_id'] as String?;
    if (uid == null) return;

    final updatedMembers = [...state.members];
    final index = updatedMembers.indexWhere((m) => m.userId == uid);
    if (index == -1) return;

    final current = updatedMembers[index];
    updatedMembers[index] = current.copyWith(
      batteryLevel:
          (record['battery_level'] as num?)?.toInt() ?? current.batteryLevel,
      isCharging: (record['is_charging'] as bool?) ?? current.isCharging,
      networkStatus:
          (record['network_status'] as String?) ?? current.networkStatus,
      sharingPaused:
          (record['sharing_paused'] as bool?) ?? current.sharingPaused,
    );

    state = state.copyWith(members: updatedMembers);
  }

  void _handleRealtimeProfileUpdate(Map<String, dynamic> record) {
    final uid = record['id'] as String?;
    if (uid == null) return;

    final updatedMembers = [...state.members];
    final index = updatedMembers.indexWhere((m) => m.userId == uid);
    if (index == -1) return;

    final current = updatedMembers[index];
    updatedMembers[index] = current.copyWith(
      name: (record['name'] as String?) ?? current.name,
      phoneModel: (record['phone_model'] as String?) ?? current.phoneModel,
      statusLabel: (record['status_label'] as String?) ?? current.statusLabel,
      avatarUrl: record['avatar_url'] as String?,
    );

    state = state.copyWith(members: updatedMembers);
  }

  /// Selects a member marker / card and lazily resolves their readable address if configured.
  Future<void> selectMember(String? userId) async {
    if (userId == null) {
      state = state.copyWith(clearSelectedMember: true);
      return;
    }

    state = state.copyWith(
      selectedMemberId: userId,
      clearTransientNotice: true,
    );
    await refreshMemberAddress(userId);
  }

  /// Throttled, cached Mappls reverse geocoding for a single member.
  Future<void> refreshMemberAddress(
    String userId, {
    bool force = false,
  }) async {
    final idx = state.members.indexWhere((m) => m.userId == userId);
    if (idx == -1) return;
    final member = state.members[idx];
    if (!member.hasLocation) return;

    if (!_mappls.shouldRefreshReverseGeocode(
      memberKey: member.userId,
      lat: member.lat!,
      lon: member.lng!,
      force: force,
    )) {
      return;
    }

    try {
      final place = await _mappls.reverseGeocode(
        lat: member.lat!,
        lon: member.lng!,
        memberCacheKey: member.userId,
        force: force,
      );
      if (place == null || !mounted) return;

      final latestMembers = [...state.members];
      final currentIdx = latestMembers.indexWhere((m) => m.userId == userId);
      if (currentIdx == -1) return;
      latestMembers[currentIdx] = latestMembers[currentIdx].copyWith(
        resolvedAddress: place.formatted,
      );
      state = state.copyWith(members: latestMembers);
    } catch (e) {
      debugPrint('Mappls reverse geocode skipped/failed: $e');
    }
  }

  /// Calculates an on-demand Mappls route between the user's current position
  /// and a selected family member or searched destination.
  Future<void> calculateRouteToTarget({
    required double destLat,
    required double destLon,
    required String targetName,
    MapplsRouteMode mode = MapplsRouteMode.drive,
  }) async {
    final now = DateTime.now();
    if (state.isRouting ||
        now.difference(_lastRouteRequestAt) < const Duration(seconds: 2)) {
      return;
    }
    _lastRouteRequestAt = now;

    state = state.copyWith(isRouting: true, clearTransientNotice: true);

    try {
      final origin = await _resolveOriginPoint();
      if (origin == null) {
        state = state.copyWith(
          isRouting: false,
          transientNotice: 'Enable GPS to compute directions from your location.',
        );
        return;
      }

      final route = await _mappls.calculateRoute(
        startLat: origin.lat,
        startLon: origin.lon,
        endLat: destLat,
        endLon: destLon,
        mode: mode,
      );

      if (!mounted) return;
      state = state.copyWith(
        isRouting: false,
        activeRoute: route,
        activeRouteTargetName: targetName,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isRouting: false,
        transientNotice: 'Could not compute Mappls route: $e',
      );
    }
  }

  Future<GeoPointLatLon?> _resolveOriginPoint() async {
    for (final member in state.members) {
      if (member.isSelf && member.hasLocation) {
        return GeoPointLatLon(lat: member.lat!, lon: member.lng!);
      }
    }
    try {
      final pos = await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            desiredAccuracy: LocationAccuracy.medium,
            timeLimit: const Duration(seconds: 4),
          );
      return GeoPointLatLon(lat: pos.latitude, lon: pos.longitude);
    } catch (_) {
      return null;
    }
  }

  void clearActiveRoute() {
    state = state.copyWith(clearActiveRoute: true);
  }

  void setSearchedPlace(MapplsPlaceResult? place) {
    if (place == null) {
      state = state.copyWith(clearSearchedPlace: true);
    } else {
      state = state.copyWith(searchedPlace: place, clearTransientNotice: true);
    }
  }

  void clearTransientNotice() {
    state = state.copyWith(clearTransientNotice: true);
  }

  /// Detects current device GPS coordinates (optionally requesting permission),
  /// updates the self member pin immediately, and uploads `latest_location` to Supabase.
  Future<GeoPointLatLon?> publishCurrentDeviceLocation({
    bool requestPermission = false,
  }) async {
    try {
      final virtual = await VirtualLocationService.instance.loadActiveOverride();
      if (virtual != null) {
        final fakePos = Position(
          latitude: virtual.lat,
          longitude: virtual.lng,
          timestamp: DateTime.now(),
          accuracy: 8.0,
          altitude: 0.0,
          altitudeAccuracy: 0.0,
          heading: 0.0,
          headingAccuracy: 0.0,
          speed: 0.0,
          speedAccuracy: 0.0,
        );
        _applySelfPositionLocally(fakePos);
        await _uploadSelfPosition(fakePos, force: true);
        _ensureForegroundPeriodicTimer();
        return GeoPointLatLon(lat: virtual.lat, lon: virtual.lng);
      }

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && requestPermission) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      Position? pos = await Geolocator.getLastKnownPosition();
      if (pos != null) {
        _applySelfPositionLocally(pos);
      }

      try {
        pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 6),
        );
      } catch (_) {
        // Keep lastKnown fallback if live fix timed out indoors
      }

      if (pos == null) return null;
      _applySelfPositionLocally(pos);
      await _uploadSelfPosition(pos, force: true);
      _ensureForegroundPeriodicTimer();
      return GeoPointLatLon(lat: pos.latitude, lon: pos.longitude);
    } catch (e) {
      debugPrint('Failed to detect device GPS location: $e');
      return null;
    }
  }

  /// Pauses/resumes foreground periodic GPS checks cleanly so Android never holds
  /// a continuous active GPS stream in the background.
  void setAppForegroundActive(bool active) {
    if (!active) {
      _foregroundSyncTimer?.cancel();
      _foregroundSyncTimer = null;
    } else {
      _ensureForegroundPeriodicTimer();
    }
  }

  void _ensureForegroundPeriodicTimer() {
    if (_foregroundSyncTimer != null) return;
    _foregroundSyncTimer = Timer.periodic(const Duration(seconds: 90), (_) async {
      if (!mounted) return;
      try {
        final virtual = await VirtualLocationService.instance.loadActiveOverride();
        if (virtual != null) {
          final fakePos = Position(
            latitude: virtual.lat,
            longitude: virtual.lng,
            timestamp: DateTime.now(),
            accuracy: 8.0,
            altitude: 0.0,
            altitudeAccuracy: 0.0,
            heading: 0.0,
            headingAccuracy: 0.0,
            speed: 0.0,
            speedAccuracy: 0.0,
          );
          if (mounted) {
            _applySelfPositionLocally(fakePos);
            await _uploadSelfPosition(fakePos);
          }
          return;
        }
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) return;
        final permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          return;
        }
        final pos = await Geolocator.getLastKnownPosition() ??
            await Geolocator.getCurrentPosition(
              desiredAccuracy: LocationAccuracy.medium,
              timeLimit: const Duration(seconds: 5),
            );
        if (mounted) {
          _applySelfPositionLocally(pos);
          await _uploadSelfPosition(pos);
        }
      } catch (e) {
        debugPrint('Periodic foreground GPS check skipped: $e');
      }
    });
  }

  void _applySelfPositionLocally(Position pos) {
    if (!mounted) return;
    final currentUid = SupabaseService.currentUserId;
    if (currentUid == null) return;

    final idx = state.members.indexWhere(
      (m) => m.isSelf || m.userId == currentUid,
    );
    if (idx == -1) return;

    final updated = [...state.members];
    final selfMember = updated[idx];
    final safeSpeed = pos.speed < 0 ? 0.0 : pos.speed;
    final safeHeading = pos.heading < 0 ? 0.0 : pos.heading;
    final enclosedPlace = SafePlacesService.findEnclosingPlace(
      state.safePlaces,
      pos.latitude,
      pos.longitude,
    )?.name;

    updated[idx] = selfMember.copyWith(
      lat: pos.latitude,
      lng: pos.longitude,
      speed: safeSpeed,
      heading: safeHeading,
      accuracy: pos.accuracy,
      locationUpdatedAt: DateTime.now(),
      safePlaceName: enclosedPlace,
      clearSafePlaceName: enclosedPlace == null,
    );

    // Recompute distances for other members relative to self
    for (int i = 0; i < updated.length; i++) {
      if (i == idx) continue;
      final other = updated[i];
      if (other.hasLocation) {
        final dist = Geolocator.distanceBetween(
          pos.latitude,
          pos.longitude,
          other.lat!,
          other.lng!,
        );
        updated[i] = other.copyWith(distanceFromMe: dist);
      }
    }

    state = state.copyWith(members: updated);
    if (enclosedPlace == null) {
      unawaited(refreshMemberAddress(currentUid));
    }
  }

  Future<void> _uploadSelfPosition(Position pos, {bool force = false}) async {
    if (!AppConfig.hasSupabaseConfig || !SupabaseService.isInitialized) return;
    final uid = SupabaseService.currentUserId;
    if (uid == null) return;

    final now = DateTime.now();
    if (!force && now.difference(_lastLocationUploadAt).inSeconds < 5) {
      return;
    }
    _lastLocationUploadAt = now;

    try {
      await SupabaseService.client.from('latest_location').upsert({
        'user_id': uid,
        'lat': pos.latitude,
        'lng': pos.longitude,
        'speed': pos.speed < 0 ? 0.0 : pos.speed,
        'heading': pos.heading < 0 ? 0.0 : pos.heading,
        'accuracy': pos.accuracy,
        'updated_at': now.toUtc().toIso8601String(),
      });
      final telemetry = await DeviceStatusService.instance.syncNowOnce();
      if (mounted) {
        final idx = state.members.indexWhere(
          (m) => m.isSelf || m.userId == uid,
        );
        if (idx != -1) {
          final updated = [...state.members];
          updated[idx] = updated[idx].copyWith(
            batteryLevel: telemetry.batteryLevel,
            isCharging: telemetry.isCharging,
          );
          state = state.copyWith(members: updated);
        }
      }
    } catch (e) {
      debugPrint('Could not upload latest_location: $e');
    }
  }

  /// Calculates bounding box enclosing all family members with live coordinates.
  GeoBoundingBox? calculateFamilyBounds() {
    final activeCoords = state.members
        .where((m) => m.hasLocation)
        .map((m) => GeoPointLatLon(lat: m.lat!, lon: m.lng!))
        .toList(growable: false);

    return GeoGeometryHelper.calculateBoundingBox(activeCoords);
  }

  @override
  void dispose() {
    _foregroundSyncTimer?.cancel();
    _statusSub?.cancel();
    _realtimeService.dispose();
    super.dispose();
  }
}
