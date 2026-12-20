import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:mappls_gl/mappls_gl.dart' as mappls;
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/services/app_update_service.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_update_dialog.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../../core/widgets/location_disabled_banner.dart';
import '../../../../core/widgets/offline_banner.dart';
import '../../../auth/domain/models/family_model.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../auth/presentation/widgets/account_and_moderation_dialogs.dart';
import '../../../chat/presentation/controllers/chat_notification_controller.dart';
import '../../../chat/presentation/widgets/family_chat_sheet.dart';
import '../../../checkin/presentation/widgets/status_checkin_selector.dart';
import '../../../sos/presentation/controllers/sos_controller.dart';
import '../../../sos/presentation/widgets/emergency_overlay.dart';
import '../../../sos/presentation/widgets/sos_panic_button.dart';
import '../../../sos/services/sos_service.dart';
import '../../../tracking/presentation/controllers/tracking_controller.dart';
import '../../data/geo_geometry_helper.dart';
import '../../data/mappls_service.dart';
import '../../data/realtime_subscription_service.dart';
import '../../domain/models/member_map_state.dart';
import '../controllers/map_controller.dart';
import '../widgets/custom_marker_generator.dart';
import '../widgets/live_status_pill.dart';
import '../widgets/mappls_marker_bitmap_builder.dart';
import '../widgets/member_bottom_sheet.dart';

class FamilyMapScreen extends ConsumerStatefulWidget {
  const FamilyMapScreen({super.key});

  @override
  ConsumerState<FamilyMapScreen> createState() => _FamilyMapScreenState();
}

class _FamilyMapScreenState extends ConsumerState<FamilyMapScreen>
    with WidgetsBindingObserver {
  mappls.MapplsMapController? _mapplsController;
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  bool _isMapReady = false;
  bool _isStyleReady = false;
  bool _isGpsEnabled = true;
  bool _isSearchExpanded = false;
  bool _isSearchingPlaces = false;
  double _sheetExtent = 0.29;
  List<MapplsPlaceResult> _searchResults = const [];
  String? _searchStatusMessage;
  Timer? _searchDebounce;
  final TextEditingController _searchController = TextEditingController();
  String? _lastPromptedReportIso;
  String? _lastPromptedDuplicateKey;
  bool _isModerationDialogOpen = false;

  // Mappls Light/Dark mode & annotation sync state
  AppMapStyleMode _mapMode = AppMapStyleMode.dark;
  int _mapRebuildCounter = 0;
  mappls.CameraPosition _savedCamera = const mappls.CameraPosition(
    target: _defaultCenter,
    zoom: 14.5,
  );
  bool _isSyncingAnnotations = false;
  bool _pendingAnnotationSync = false;
  String? _lastAnnotationSignature;
  final Set<String> _loadedImageKeys = <String>{};
  VoidCallback? _symbolTapListener;

  void _maybeTriggerMemberPrompts({
    required FamilyMemberModel? selfMember,
    required List<FamilyMemberModel> members,
    required String? familyId,
  }) {
    if (_isModerationDialogOpen || selfMember == null || familyId == null) {
      return;
    }

    if (selfMember.hasPendingNameChangeRequest &&
        selfMember.lastNameRequestAt != null) {
      final iso = selfMember.lastNameRequestAt!.toIso8601String();
      if (_lastPromptedReportIso != iso) {
        _lastPromptedReportIso = iso;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || _isModerationDialogOpen) return;
          _isModerationDialogOpen = true;
          try {
            final action = await showNameReportPopupDialog(
              context,
              reportCount: selfMember.nameChangeRequests,
              reason: selfMember.nameRequestReason ??
                  'Inappropriate display name',
            );
            if (!mounted) return;
            if (action == NameReportAction.ignore) {
              await ref
                  .read(authRepositoryProvider)
                  .acknowledgeNameModeration(familyId: selfMember.familyId);
              ref.invalidate(familyMembersProvider);
            } else if (action == NameReportAction.changeNow) {
              await showQuickNicknameChangeDialog(
                context,
                ref,
                familyId: selfMember.familyId,
                currentNickname: selfMember.nickname,
              );
            }
          } finally {
            _isModerationDialogOpen = false;
          }
        });
        return;
      }
    }

    final conflict = findDuplicateNameMember(
      members,
      candidateName: selfMember.displayName,
      excludeUserId: selfMember.userId,
    );
    if (conflict != null) {
      final dupKey = '$familyId:${selfMember.displayName.toLowerCase()}';
      if (_lastPromptedDuplicateKey != dupKey) {
        _lastPromptedDuplicateKey = dupKey;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || _isModerationDialogOpen) return;
          _isModerationDialogOpen = true;
          try {
            await showDuplicateNameOptionDialog(
              context,
              ref,
              familyId: familyId,
              conflictingName: selfMember.displayName,
              currentNickname: selfMember.nickname,
            );
          } finally {
            _isModerationDialogOpen = false;
          }
        });
      }
    }
  }

  // India / Mumbai region default camera fallback until live member GPS arrives
  static const mappls.LatLng _defaultCenter = mappls.LatLng(19.0760, 72.8777);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sheetController.addListener(_onSheetScrolled);
    unawaited(_configureMapplsDefaults());
    unawaited(_ensureNotificationPermission());
    unawaited(_initLocationAndMap());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkForAppUpdate());
    });
  }

  Future<void> _checkForAppUpdate() async {
    final release = await AppUpdateService.instance
        .checkForUpdate(respectSessionOnce: true);
    if (!mounted || release == null) return;
    await showAppUpdateDialog(context, release);
  }

  Future<void> _configureMapplsDefaults() async {
    try {
      await mappls.MapplsMapConfiguration.setShowLastSelectedStyle(false);
    } catch (_) {}
  }

  Future<void> _ensureNotificationPermission() async {
    try {
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
    } catch (_) {}
  }

  void _onSheetScrolled() {
    if (!mounted || !_sheetController.isAttached) return;
    final next = _sheetController.size.clamp(0.065, 0.72);
    if ((next - _sheetExtent).abs() >= 0.01) {
      setState(() => _sheetExtent = next);
    }
  }

  Future<void> _initLocationAndMap() async {
    await _checkGpsStatus();
    if (!mounted) return;
    final detected = await ref
        .read(familyMapControllerProvider.notifier)
        .publishCurrentDeviceLocation(requestPermission: true);
    if (!mounted) return;
    if (detected != null && _isMapReady) {
      await _fitAllMembers();
    }
  }

  Future<void> _checkGpsStatus() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (mounted && enabled != _isGpsEnabled) {
      setState(() => _isGpsEnabled = enabled);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final notifier = ref.read(familyMapControllerProvider.notifier);
    if (state == AppLifecycleState.resumed) {
      notifier.setAppForegroundActive(true);
      unawaited(_checkGpsStatus());
      unawaited(
        notifier.publishCurrentDeviceLocation(requestPermission: false),
      );
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      notifier.setAppForegroundActive(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sheetController.removeListener(_onSheetScrolled);
    _sheetController.dispose();
    if (_symbolTapListener != null && _mapplsController != null) {
      _mapplsController!.onSymbolTapped.remove(_onMapplsSymbolTapped);
    }
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onMapplsMapCreated(mappls.MapplsMapController controller) {
    _mapplsController = controller;
    _isMapReady = true;
    if (_symbolTapListener == null) {
      controller.onSymbolTapped.add(_onMapplsSymbolTapped);
      _symbolTapListener = () {};
    }
    unawaited(_fitAllMembers());
  }

  Future<void> _onMapplsStyleLoaded() async {
    final controller = _mapplsController;
    if (controller == null || !mounted) return;

    _loadedImageKeys.clear();
    _lastAnnotationSignature = null;
    _isStyleReady = true;

    try {
      await controller.setSymbolIconAllowOverlap(true);
      await controller.setSymbolIconIgnorePlacement(true);
    } catch (_) {}

    if (_mapMode == AppMapStyleMode.dark) {
      await _applyDarkVectorTheme();
    }
    _scheduleAnnotationSync(force: true);
  }

  bool _isProtectedMapLayer(String id) {
    final lower = id.toLowerCase();
    return lower.startsWith('nearo_') ||
        lower.contains('mapbox-android') ||
        lower.contains('mappls-android') ||
        lower.contains('annotation') ||
        lower.contains('location');
  }

  Future<void> _applyDarkVectorTheme() async {
    final controller = _mapplsController;
    if (controller == null || !_isStyleReady || !mounted) return;

    try {
      final layerIds = (await controller.getLayerIds()).whereType<String>().toList();
      if (layerIds.isEmpty) return;

      // 1. Add 4-quadrant world backdrop (<=180 deg per polygon) right above
      //    background/base canvas so no white background or landmass bleeds through.
      try {
        await controller.removeLayer('nearo_dark_bg_layer');
      } catch (_) {}
      try {
        await controller.removeSource('nearo_dark_bg_src');
      } catch (_) {}

      final worldPolygon = <String, dynamic>{
        'type': 'FeatureCollection',
        'features': [
          for (final b in const [
            [-179.9, -85.0, 0.0, 0.0],
            [0.0, -85.0, 179.9, 0.0],
            [-179.9, 0.0, 0.0, 85.0],
            [0.0, 0.0, 179.9, 85.0],
          ])
            {
              'type': 'Feature',
              'properties': <String, dynamic>{},
              'geometry': {
                'type': 'Polygon',
                'coordinates': [
                  [
                    [b[0], b[1]],
                    [b[2], b[1]],
                    [b[2], b[3]],
                    [b[0], b[3]],
                    [b[0], b[1]],
                  ]
                ],
              },
            },
        ],
      };

      // Hide any explicit background layer first so white never leaks behind polygons
      for (final id in layerIds) {
        final lower = id.toLowerCase();
        if (lower == 'background' || lower == 'bg' || lower.startsWith('background')) {
          try {
            await controller.setLayerVisibility(id, false);
          } catch (_) {}
        }
      }

      String? belowBackdropId;
      for (final id in layerIds) {
        final lower = id.toLowerCase();
        if (lower.contains('water') ||
            lower.contains('park') ||
            lower.contains('forest') ||
            lower.contains('green') ||
            lower.contains('road') ||
            lower.contains('highway') ||
            lower.contains('street') ||
            lower.contains('building') ||
            lower.contains('label') ||
            lower.contains('symbol') ||
            _isProtectedMapLayer(id)) {
          belowBackdropId = id;
          break;
        }
      }
      belowBackdropId ??= (layerIds.length > 1 ? layerIds[1] : null);

      try {
        await controller.addGeoJsonSource('nearo_dark_bg_src', worldPolygon);
        await controller.addFillLayer(
          'nearo_dark_bg_src',
          'nearo_dark_bg_layer',
          const mappls.FillLayerProperties(
            fillColor: '#0A0B0E',
            fillOpacity: 1.0,
          ),
          belowLayerId: belowBackdropId,
          enableInteraction: false,
        );
      } catch (e) {
        debugPrint('Dark backdrop warning: $e');
      }

      // 2. Recolor ALL non-protected base vector layers in batches
      final baseLayers = layerIds
          .where((id) =>
              id.toLowerCase() != 'background' &&
              id.toLowerCase() != 'bg' &&
              !_isProtectedMapLayer(id))
          .toList(growable: false);

      const batchSize = 16;
      for (int i = 0; i < baseLayers.length; i += batchSize) {
        if (!mounted || _mapMode != AppMapStyleMode.dark) return;
        final end = (i + batchSize < baseLayers.length)
            ? i + batchSize
            : baseLayers.length;
        final slice = baseLayers.sublist(i, end);
        await Future.wait(slice.map((id) => _recolorSingleLayerToDark(controller, id)));
      }
    } catch (e) {
      debugPrint('Dark vector theme warning: $e');
    }
  }

  Future<void> _recolorSingleLayerToDark(
    mappls.MapplsMapController controller,
    String id,
  ) async {
    final lower = id.toLowerCase();

    if (lower.contains('extrusion') || lower.contains('3d')) {
      try {
        await controller.setLayerVisibility(id, false);
      } catch (_) {}
      return;
    }

    // Never return inside a catch block! Always fall through to Fill -> Line -> Symbol -> hide
    // so layers with ambiguous names (like `road_name_line` or `land_place`) still get recolored.
    if (lower.contains('water') ||
        lower.contains('river') ||
        lower.contains('lake') ||
        lower.contains('ocean') ||
        lower.contains('canal') ||
        lower.contains('pond') ||
        lower.contains('sea')) {
      try {
        await controller.setLayerProperties(
          id,
          const mappls.FillLayerProperties(
            fillColor: '#0A1A2F',
            fillOpacity: 1.0,
            fillOutlineColor: '#102845',
          ),
        );
        return;
      } catch (_) {}
      try {
        await controller.setLayerProperties(
          id,
          const mappls.LineLayerProperties(lineColor: '#0E2440'),
        );
        return;
      } catch (_) {}
    }

    if (lower.contains('park') ||
        lower.contains('green') ||
        lower.contains('forest') ||
        lower.contains('grass') ||
        lower.contains('garden') ||
        lower.contains('wood') ||
        lower.contains('meadow')) {
      try {
        await controller.setLayerProperties(
          id,
          const mappls.FillLayerProperties(
            fillColor: '#0D1C14',
            fillOpacity: 1.0,
          ),
        );
        return;
      } catch (_) {}
    }

    if (lower.contains('building') ||
        lower.contains('built') ||
        lower.contains('block')) {
      try {
        await controller.setLayerProperties(
          id,
          const mappls.FillLayerProperties(
            fillColor: '#161A25',
            fillOpacity: 1.0,
            fillOutlineColor: '#252B3C',
          ),
        );
        return;
      } catch (_) {
        try {
          await controller.setLayerVisibility(id, false);
        } catch (_) {}
        return;
      }
    }

    if (lower.contains('motorway') ||
        lower.contains('highway') ||
        lower.contains('trunk') ||
        lower.contains('primary') ||
        lower.contains('express') ||
        lower.contains('nh_')) {
      final isCasing = lower.contains('casing') || lower.contains('outline');
      try {
        await controller.setLayerProperties(
          id,
          mappls.LineLayerProperties(
            lineColor: isCasing ? '#1A110B' : '#9E5C2E',
          ),
        );
        return;
      } catch (_) {}
    }

    if (lower.contains('road') ||
        lower.contains('street') ||
        lower.contains('secondary') ||
        lower.contains('tertiary') ||
        lower.contains('minor') ||
        lower.contains('service') ||
        lower.contains('local') ||
        lower.contains('residential') ||
        lower.contains('unclassified') ||
        lower.contains('link') ||
        lower.contains('path') ||
        lower.contains('track') ||
        lower.contains('bridge') ||
        lower.contains('tunnel') ||
        lower.contains('rail')) {
      final isCasing = lower.contains('casing') || lower.contains('outline');
      try {
        await controller.setLayerProperties(
          id,
          mappls.LineLayerProperties(
            lineColor: isCasing ? '#11141C' : '#32384A',
          ),
        );
        return;
      } catch (_) {}
    }

    // Try Symbol first only for explicit label/text/poi/shield/symbol names
    if (lower.contains('label') ||
        lower.contains('text') ||
        lower.contains('poi') ||
        lower.contains('shield') ||
        lower.contains('symbol') ||
        lower.contains('housenum')) {
      try {
        await controller.setLayerProperties(
          id,
          const mappls.SymbolLayerProperties(
            textColor: '#F3F4F6',
            textHaloColor: '#0A0B0E',
            textHaloWidth: 1.5,
          ),
        );
        return;
      } catch (_) {}
    }

    // Universal fallback chain: Fill -> Line -> Symbol -> hide unsupported raster/hillshade/extrusion
    try {
      await controller.setLayerProperties(
        id,
        const mappls.FillLayerProperties(
          fillColor: '#0B0D12',
          fillOpacity: 1.0,
          fillOutlineColor: '#161A24',
        ),
      );
      return;
    } catch (_) {}
    try {
      await controller.setLayerProperties(
        id,
        const mappls.LineLayerProperties(lineColor: '#2B3142'),
      );
      return;
    } catch (_) {}
    try {
      await controller.setLayerProperties(
        id,
        const mappls.SymbolLayerProperties(
          textColor: '#F3F4F6',
          textHaloColor: '#0A0B0E',
          textHaloWidth: 1.5,
        ),
      );
      return;
    } catch (_) {}
    try {
      await controller.setLayerVisibility(id, false);
    } catch (_) {}
  }

  Future<void> _toggleLightDarkMode() async {
    final next = _mapMode == AppMapStyleMode.dark
        ? AppMapStyleMode.light
        : AppMapStyleMode.dark;

    if (next == AppMapStyleMode.dark) {
      setState(() => _mapMode = AppMapStyleMode.dark);
      await _applyDarkVectorTheme();
      _scheduleAnnotationSync(force: true);
    } else {
      final cam = _mapplsController?.cameraPosition;
      if (cam != null) {
        _savedCamera = cam;
      }
      _isMapReady = false;
      _isStyleReady = false;
      _mapplsController = null;
      _symbolTapListener = null;
      _loadedImageKeys.clear();
      setState(() {
        _mapMode = AppMapStyleMode.light;
        _mapRebuildCounter++;
      });
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Map theme: ${next.label}'),
          duration: const Duration(seconds: 1),
        ),
      );
  }

  void _onMapplsSymbolTapped(mappls.Symbol symbol) {
    final data = symbol.data;
    if (data == null) return;
    final type = data['type'] as String?;
    if (type == 'member') {
      final userId = data['userId'] as String?;
      if (userId == null) return;
      final members = ref.read(familyMapControllerProvider).members;
      for (final m in members) {
        if (m.userId == userId) {
          unawaited(_locateMember(m));
          break;
        }
      }
    } else if (type == 'place') {
      final searched = ref.read(familyMapControllerProvider).searchedPlace;
      if (searched != null && searched.hasCoordinates) {
        unawaited(
          ref.read(familyMapControllerProvider.notifier).calculateRouteToTarget(
                destLat: searched.lat!,
                destLon: searched.lon!,
                targetName: searched.title,
              ),
        );
      }
    }
  }

  void _scheduleAnnotationSync({bool force = false}) {
    if (!_isStyleReady || _mapplsController == null || !mounted) return;
    final mapState = ref.read(familyMapControllerProvider);
    final activeSos = ref.read(activeSosControllerProvider);
    final sig = _computeAnnotationSignature(mapState, activeSos?.userId);
    if (!force && sig == _lastAnnotationSignature) return;
    _lastAnnotationSignature = sig;
    unawaited(_syncMapplsAnnotations());
  }

  String _computeAnnotationSignature(
    FamilyMapState mapState,
    String? activeSosUserId,
  ) {
    final membersSig = mapState.members
        .where((m) => m.hasLocation)
        .map((m) =>
            '${m.userId}:${m.lat!.toStringAsFixed(5)},${m.lng!.toStringAsFixed(5)}:${m.batteryLevel}:${m.isCharging}:${m.sharingPaused}:${m.motionMode}:${m.displayName}:${m.avatarUrl?.hashCode ?? 0}')
        .join('|');
    final zonesSig = mapState.safePlaces
        .map((z) => '${z.id}:${z.latitude}:${z.longitude}:${z.radiusMeters}')
        .join('|');
    final routeSig = mapState.activeRoute == null
        ? 'none'
        : '${mapState.activeRoute!.distanceMeters}:${mapState.activeRoute!.points.length}';
    final searchedSig = mapState.searchedPlace == null
        ? 'none'
        : '${mapState.searchedPlace!.lat},${mapState.searchedPlace!.lon}:${mapState.searchedPlace!.title}';
    return '$membersSig#$zonesSig#$routeSig#$searchedSig#${mapState.selectedMemberId}#$activeSosUserId';
  }

  Future<void> _syncMapplsAnnotations() async {
    if (_isSyncingAnnotations) {
      _pendingAnnotationSync = true;
      return;
    }
    final controller = _mapplsController;
    if (controller == null || !_isStyleReady || !mounted) return;

    _isSyncingAnnotations = true;
    try {
      final mapState = ref.read(familyMapControllerProvider);
      final activeSosUserId = ref.read(activeSosControllerProvider)?.userId;

      final fills = <mappls.FillOptions>[];
      for (final place in mapState.safePlaces) {
        final ring = GeoGeometryHelper.circlePolygonRing(
          centerLat: place.latitude,
          centerLon: place.longitude,
          radiusMeters: place.radiusMeters,
          steps: 48,
        );
        fills.add(
          mappls.FillOptions(
            geometry: [
              ring.map((p) => mappls.LatLng(p.lat, p.lon)).toList(growable: false),
            ],
            fillColor: '#22C55E',
            fillOpacity: 0.14,
            fillOutlineColor: '#22C55E',
          ),
        );
      }
      for (int i = 0; i < mapState.members.length; i++) {
        final member = mapState.members[i];
        if (!member.hasLocation) continue;
        final radiusMeters =
            (member.accuracy > 0 && member.accuracy <= 500) ? member.accuracy : 40.0;
        final isSos = activeSosUserId != null && member.userId == activeSosUserId;
        final ringColor = CustomMarkerGenerator.colorForMember(
          isSelf: member.isSelf,
          memberIndex: i,
          isPaused: member.sharingPaused,
          isSos: isSos,
        );
        final ring = GeoGeometryHelper.circlePolygonRing(
          centerLat: member.lat!,
          centerLon: member.lng!,
          radiusMeters: radiusMeters,
          steps: 32,
        );
        fills.add(
          mappls.FillOptions(
            geometry: [
              ring.map((p) => mappls.LatLng(p.lat, p.lon)).toList(growable: false),
            ],
            fillColor: _colorToHex(ringColor),
            fillOpacity: 0.12,
            fillOutlineColor: _colorToHex(ringColor),
          ),
        );
      }
      await controller.clearFills();
      if (fills.isNotEmpty && mounted) {
        await controller.addFills(fills);
      }

      final lines = <mappls.LineOptions>[];
      final route = mapState.activeRoute;
      if (route != null && route.points.isNotEmpty) {
        final pts = route.points
            .map((p) => mappls.LatLng(p.lat, p.lon))
            .toList(growable: false);
        lines.add(
          mappls.LineOptions(
            geometry: pts,
            lineColor: '#141312',
            lineWidth: 8.0,
            lineOpacity: 0.85,
          ),
        );
        lines.add(
          mappls.LineOptions(
            geometry: pts,
            lineColor: '#F39C6B',
            lineWidth: 4.8,
          ),
        );
      }
      await controller.clearLines();
      if (lines.isNotEmpty && mounted) {
        await controller.addLines(lines);
      }

      final symbolOptions = <mappls.SymbolOptions>[];
      final symbolData = <Map<String, dynamic>>[];

      for (int i = 0; i < mapState.members.length; i++) {
        final member = mapState.members[i];
        if (!member.hasLocation) continue;
        final isSos = activeSosUserId != null && member.userId == activeSosUserId;
        final isSelected = mapState.selectedMemberId == member.userId;
        final ringColor = CustomMarkerGenerator.colorForMember(
          isSelf: member.isSelf,
          memberIndex: i,
          isPaused: member.sharingPaused,
          isSos: isSos,
        );
        final imgKey = MapplsMarkerBitmapBuilder.memberImageKey(
          member,
          ringColor: ringColor,
          isSelected: isSelected,
          isSos: isSos,
        );
        if (!_loadedImageKeys.contains(imgKey)) {
          final png = await MapplsMarkerBitmapBuilder.buildMemberPinBitmap(
            member,
            ringColor: ringColor,
            isSelected: isSelected,
            isSos: isSos,
          );
          if (!mounted) return;
          await controller.addImage(imgKey, png);
          _loadedImageKeys.add(imgKey);
        }
        symbolOptions.add(
          mappls.SymbolOptions(
            geometry: mappls.LatLng(member.lat!, member.lng!),
            iconImage: imgKey,
            iconSize: 0.54,
            iconAnchor: 'bottom',
            zIndex: isSos ? 30 : (member.isSelf ? 20 : 10),
          ),
        );
        symbolData.add({'type': 'member', 'userId': member.userId});
      }

      final searched = mapState.searchedPlace;
      if (searched != null && searched.hasCoordinates) {
        final placeKey = 'place_${searched.title}_${searched.lat}_${searched.lon}';
        if (!_loadedImageKeys.contains(placeKey)) {
          final png = await MapplsMarkerBitmapBuilder.buildPlacePinBitmap(
            searched.title,
          );
          if (!mounted) return;
          await controller.addImage(placeKey, png);
          _loadedImageKeys.add(placeKey);
        }
        symbolOptions.add(
          mappls.SymbolOptions(
            geometry: mappls.LatLng(searched.lat!, searched.lon!),
            iconImage: placeKey,
            iconSize: 0.48,
            iconAnchor: 'bottom',
            zIndex: 15,
          ),
        );
        symbolData.add({'type': 'place'});
      }

      await controller.clearSymbols();
      if (symbolOptions.isNotEmpty && mounted) {
        await controller.addSymbols(symbolOptions, symbolData);
      }
    } catch (e) {
      debugPrint('Mappls annotation sync warning: $e');
    } finally {
      _isSyncingAnnotations = false;
      if (_pendingAnnotationSync && mounted) {
        _pendingAnnotationSync = false;
        unawaited(_syncMapplsAnnotations());
      }
    }
  }

  String _colorToHex(Color c) {
    final rgb = c.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }

  Future<void> _animateCameraTo(
    mappls.LatLng targetCenter,
    double targetZoom,
  ) async {
    final controller = _mapplsController;
    if (!_isMapReady || controller == null || !mounted) return;
    await controller.animateCamera(
      mappls.CameraUpdate.newLatLngZoom(
        targetCenter,
        targetZoom.clamp(2.0, 19.0),
      ),
    );
  }

  Future<void> _animateFitBounds(
    mappls.LatLngBounds bounds, {
    EdgeInsets padding = const EdgeInsets.fromLTRB(48, 175, 48, 250),
  }) async {
    final controller = _mapplsController;
    if (!_isMapReady || controller == null || !mounted) return;
    await controller.animateCamera(
      mappls.CameraUpdate.newLatLngBounds(
        bounds,
        left: padding.left,
        top: padding.top,
        right: padding.right,
        bottom: padding.bottom,
      ),
    );
  }

  Future<void> _locateMember(MemberMapState member) async {
    unawaited(
      ref.read(familyMapControllerProvider.notifier).selectMember(member.userId),
    );
    if (!member.hasLocation || !_isMapReady) return;

    await _animateCameraTo(
      mappls.LatLng(member.lat!, member.lng!),
      16.0,
    );
  }

  Future<void> _zoomIn() async {
    final controller = _mapplsController;
    if (!_isMapReady || controller == null) return;
    await controller.animateCamera(mappls.CameraUpdate.zoomIn());
  }

  Future<void> _zoomOut() async {
    final controller = _mapplsController;
    if (!_isMapReady || controller == null) return;
    await controller.animateCamera(mappls.CameraUpdate.zoomOut());
  }

  Future<void> _fitAllMembers() async {
    if (!_isMapReady) return;

    final bounds =
        ref.read(familyMapControllerProvider.notifier).calculateFamilyBounds();
    if (bounds != null) {
      await _animateFitBounds(
        mappls.LatLngBounds(
          southwest: mappls.LatLng(bounds.south, bounds.west),
          northeast: mappls.LatLng(bounds.north, bounds.east),
        ),
        padding: const EdgeInsets.fromLTRB(48, 175, 48, 250),
      );
      return;
    }

    await _centerOnDeviceGpsOnly();
  }

  Future<void> _centerOnMe() async {
    await _checkGpsStatus();
    final detected = await ref
        .read(familyMapControllerProvider.notifier)
        .publishCurrentDeviceLocation(requestPermission: true);

    if (!mounted) return;
    final members = ref.read(familyMapControllerProvider).members;
    MemberMapState? self;
    for (final m in members) {
      if (m.isSelf) {
        self = m;
        break;
      }
    }

    if (self != null && self.hasLocation) {
      await _locateMember(self);
      return;
    }

    if (detected != null && _isMapReady) {
      await _animateCameraTo(
        mappls.LatLng(detected.lat, detected.lon),
        16.0,
      );
      return;
    }

    await _centerOnDeviceGpsOnly();
  }

  Future<void> _centerOnDeviceGpsOnly() async {
    if (!_isMapReady) return;

    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
            desiredAccuracy: LocationAccuracy.medium,
            timeLimit: const Duration(seconds: 4),
          );
      if (!mounted) return;
      await _animateCameraTo(
        mappls.LatLng(pos.latitude, pos.longitude),
        15.5,
      );
    } catch (_) {
      // Keep default camera silently if GPS is unavailable offline
    }
  }

  Future<void> _routeToMember(
    MemberMapState member, {
    MapplsRouteMode? mode,
  }) async {
    if (!member.hasLocation) return;

    final resolvedMode = mode ?? MapplsRouteMode.fromMotionMode(member.motionMode);
    await ref.read(familyMapControllerProvider.notifier).calculateRouteToTarget(
          destLat: member.lat!,
          destLon: member.lng!,
          targetName: member.displayName,
          mode: resolvedMode,
        );

    final route = ref.read(familyMapControllerProvider).activeRoute;
    if (route != null && _isMapReady && route.points.isNotEmpty) {
      final box = GeoGeometryHelper.calculateBoundingBox(route.points);
      if (box != null) {
        await _animateFitBounds(
          mappls.LatLngBounds(
            southwest: mappls.LatLng(box.south, box.west),
            northeast: mappls.LatLng(box.north, box.east),
          ),
          padding: const EdgeInsets.fromLTRB(48, 185, 48, 260),
        );
      }
    }
  }

  void _onSearchQueryChanged(String value) {
    _searchDebounce?.cancel();
    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      setState(() {
        _searchResults = const [];
        _searchStatusMessage = null;
        _isSearchingPlaces = false;
      });
      return;
    }

    if (trimmed.length < 2) {
      setState(() {
        _searchResults = const [];
        _searchStatusMessage = 'Type at least 2 characters to see Mappls suggestions.';
      });
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_executePlaceSearch(trimmed));
    });
  }

  Future<void> _executePlaceSearch(String query) async {
    setState(() {
      _isSearchingPlaces = true;
      _searchStatusMessage = null;
    });

    try {
      // Prioritize user's live GPS coordinates over zoomed-out Fit-All camera midpoint
      double? biasLat;
      double? biasLon;
      for (final m in ref.read(familyMapControllerProvider).members) {
        if (m.isSelf && m.hasLocation) {
          biasLat = m.lat;
          biasLon = m.lng;
          break;
        }
      }
      if (biasLat == null || biasLon == null) {
        try {
          final last = await Geolocator.getLastKnownPosition();
          if (last != null) {
            biasLat = last.latitude;
            biasLon = last.longitude;
          }
        } catch (_) {}
      }
      if (biasLat == null || biasLon == null) {
        final camCenter = _mapplsController?.cameraPosition?.target;
        biasLat = camCenter?.latitude;
        biasLon = camCenter?.longitude;
      }

      final results = await ref.read(mapplsServiceProvider).searchPlaces(
            query,
            biasLat: biasLat,
            biasLon: biasLon,
            limit: 15,
          );

      if (!mounted) return;
      setState(() {
        _isSearchingPlaces = false;
        _searchResults = results;
        _searchStatusMessage =
            results.isEmpty ? 'No matching Mappls places found.' : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearchingPlaces = false;
        _searchResults = const [];
        _searchStatusMessage = e.toString();
      });
    }
  }

  Future<void> _selectSearchedPlace(MapplsPlaceResult place) async {
    setState(() => _isSearchingPlaces = true);
    try {
      var resolvedPlace = await ref
          .read(mapplsServiceProvider)
          .resolvePlaceCoordinates(place);

      if (resolvedPlace.hasCoordinates &&
          (MapplsPlaceResult.isCoordinateText(resolvedPlace.title) ||
              resolvedPlace.title == 'Nearby Location')) {
        try {
          final rev = await ref.read(mapplsServiceProvider).reverseGeocode(
                lat: resolvedPlace.lat!,
                lon: resolvedPlace.lon!,
                memberCacheKey:
                    'search_${resolvedPlace.lat!.toStringAsFixed(4)}_${resolvedPlace.lon!.toStringAsFixed(4)}',
              );
          if (rev != null) {
            resolvedPlace = rev;
          }
        } catch (_) {}
      }

      if (!mounted) return;
      ref.read(familyMapControllerProvider.notifier).setSearchedPlace(resolvedPlace);
      FocusScope.of(context).unfocus();
      setState(() {
        _isSearchingPlaces = false;
        _isSearchExpanded = false;
        _searchResults = const [];
        _searchStatusMessage = null;
      });

      if (_isMapReady && resolvedPlace.hasCoordinates) {
        await _animateCameraTo(
          mappls.LatLng(resolvedPlace.lat!, resolvedPlace.lon!),
          16.0,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearchingPlaces = false;
        _searchStatusMessage = 'Could not locate selected place: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mapState = ref.watch(familyMapControllerProvider);
    final familyAsync = ref.watch(currentFamilyProvider);
    final membersAsync = ref.watch(familyMembersProvider);
    final activeSos = ref.watch(activeSosControllerProvider);
    final chatUnread = ref.watch(chatNotificationControllerProvider);
    final currentUid = SupabaseService.currentUserId;
    final membersList = membersAsync.value ?? const <FamilyMemberModel>[];
    FamilyMemberModel? selfMember;
    for (final m in membersList) {
      if (m.userId == currentUid) {
        selfMember = m;
        break;
      }
    }
    _maybeTriggerMemberPrompts(
      selfMember: selfMember,
      members: membersList,
      familyId: familyAsync.value?.id,
    );
    final selectedMember = mapState.selectedMember;
    final screenH = MediaQuery.sizeOf(context).height;
    final sheetBottomGap =
        (screenH * _sheetExtent.clamp(0.065, 0.36)) + 14.0;

    if (_isStyleReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleAnnotationSync();
      });
    }

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: [
          // 1. Official Mappls Native Vector Map (authenticated via .a.olf / .a.conf)
          Positioned.fill(
            child: mappls.MapplsMap(
              key: ValueKey('mappls_$_mapRebuildCounter'),
              initialCameraPosition: _savedCamera,
              myLocationEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: _mapMode == AppMapStyleMode.light,
              compassEnabled: true,
              enableBuilding: _mapMode == AppMapStyleMode.light,
              trackCameraPosition: true,
              minMaxZoomPreference: const mappls.MinMaxZoomPreference(2.0, 19.0),
              onMapCreated: _onMapplsMapCreated,
              onStyleLoadedCallback: _onMapplsStyleLoaded,
              onMapError: (code, msg) {
                debugPrint('Mappls map error ($code): $msg');
              },
              onMapClick: (_, __) {
                if (_isSearchExpanded) {
                  FocusScope.of(context).unfocus();
                  setState(() => _isSearchExpanded = false);
                }
                if (mapState.selectedMemberId != null) {
                  unawaited(
                    ref
                        .read(familyMapControllerProvider.notifier)
                        .selectMember(null),
                  );
                }
              },
            ),
          ),

          // 2. Top Header Overlay (Status, Search, Check-in, Config & Alert Banners)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      // Family Pill (Flexible so narrow phones never overflow)
                      Flexible(
                        child: GlassContainer(
                          borderRadius: 24,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          backgroundColor:
                              AppTheme.surface.withValues(alpha: 0.88),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppTheme.copper.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: ClipOval(
                                  child: Image.asset(
                                    'assets/images/nearo_logo.png',
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  familyAsync.value?.name ?? 'Family Map',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),

                      // Realtime Connection Status Pill
                      LiveStatusPill(
                        status: mapState.connectionStatus,
                        onTap: () => unawaited(
                          ref
                              .read(familyMapControllerProvider.notifier)
                              .refreshFamilyData(),
                        ),
                      ),
                      const SizedBox(width: 6),

                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 1-Tap Light / Dark Map Theme Toggle
                          Tooltip(
                            message: 'Switch between Dark and Light map',
                            child: GestureDetector(
                              onTap: _toggleLightDarkMode,
                              child: GlassContainer(
                                borderRadius: 24,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                backgroundColor:
                                    AppTheme.surface.withValues(alpha: 0.88),
                                borderColor: _mapMode == AppMapStyleMode.dark
                                    ? AppTheme.copper.withValues(alpha: 0.55)
                                    : AppTheme.surfaceBorder,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _mapMode == AppMapStyleMode.dark
                                          ? Icons.dark_mode_rounded
                                          : Icons.light_mode_rounded,
                                      color: AppTheme.copperLight,
                                      size: 15,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      _mapMode.label,
                                      style: const TextStyle(
                                        color: AppTheme.textPrimary,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          // Address / Places Search Toggle
                          GlassContainer(
                            borderRadius: 24,
                            padding: const EdgeInsets.all(6.5),
                            backgroundColor:
                                AppTheme.surface.withValues(alpha: 0.88),
                            child: GestureDetector(
                              onTap: () => setState(
                                () => _isSearchExpanded = !_isSearchExpanded,
                              ),
                              child: Icon(
                                _isSearchExpanded
                                    ? Icons.close_rounded
                                    : Icons.search_rounded,
                                color: AppTheme.copperLight,
                                size: 18,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          // Hub / Safe Places / Sign-in shortcut
                          GlassContainer(
                            borderRadius: 24,
                            padding: const EdgeInsets.all(6.5),
                            backgroundColor:
                                AppTheme.surface.withValues(alpha: 0.88),
                            child: GestureDetector(
                              onTap: () {
                                if (AppConfig.hasSupabaseConfig) {
                                  context.push('/home');
                                } else {
                                  context.push('/safe-places');
                                }
                              },
                              child: Icon(
                                AppConfig.hasSupabaseConfig
                                    ? Icons.dashboard_rounded
                                    : Icons.shield_rounded,
                                color: AppTheme.textPrimary,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Expandable Mappls Address / Place Search Bar
                  if (_isSearchExpanded) ...[
                    _PlaceSearchCard(
                      controller: _searchController,
                      isSearching: _isSearchingPlaces,
                      results: _searchResults,
                      statusMessage: _searchStatusMessage,
                      onChanged: _onSearchQueryChanged,
                      onSubmitted: (q) => _executePlaceSearch(q),
                      onSelectResult: _selectSearchedPlace,
                      onClear: () {
                        _searchController.clear();
                        _onSearchQueryChanged('');
                        ref
                            .read(familyMapControllerProvider.notifier)
                            .setSearchedPlace(null);
                      },
                    ),
                    const SizedBox(height: 8),
                  ],

                  // One-tap Quick Check-in Status Pills
                  const StatusCheckinSelector(),

                  // Unread Chat Alert Banner (instant in-app visual alert alongside status-bar notification)
                  if (chatUnread.unreadCount > 0 &&
                      !chatUnread.isChatOpen &&
                      chatUnread.lastMessagePreview != null &&
                      familyAsync.value != null) ...[
                    const SizedBox(height: 8),
                    GestureDetector(
                      onTap: () {
                        final fam = familyAsync.value!;
                        showFamilyQuickChatSheet(
                          context,
                          familyId: fam.id,
                          familyName: fam.name,
                          senderDisplayName: selfMember?.displayName ?? 'Member',
                        );
                      },
                      child: GlassContainer(
                        borderRadius: 12,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        backgroundColor: const Color(0xFF231712).withValues(alpha: 0.94),
                        borderColor: AppTheme.copper.withValues(alpha: 0.65),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.mark_chat_unread_rounded,
                              color: AppTheme.copperLight,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${chatUnread.lastSenderName ?? 'Member'}: ${chatUnread.lastMessagePreview!}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.sosRed,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${chatUnread.unreadCount}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  // Admin Name Moderation Notification (Warning or Global Forced Rename Reason)
                  if (selfMember != null &&
                      (selfMember.hasUnacknowledgedForcedRename ||
                          selfMember.hasPendingNameChangeRequest)) ...[
                    const SizedBox(height: 8),
                    _ModerationNoticeBanner(
                      member: selfMember,
                      onAcknowledge: () async {
                        try {
                          await ref
                              .read(authRepositoryProvider)
                              .acknowledgeNameModeration(
                                familyId: selfMember!.familyId,
                              );
                          ref.invalidate(familyMembersProvider);
                        } catch (_) {}
                      },
                      onChangeName: () => context.push('/home'),
                    ),
                  ],

                  // Pending Backend Configuration Banner (Clear non-error state)
                  if (!AppConfig.hasSupabaseConfig) ...[
                    const SizedBox(height: 8),
                    _PendingConfigBanner(
                      missingSupabase: !AppConfig.hasSupabaseConfig,
                      onOpenSafePlaces: () => context.push('/safe-places'),
                      onBackToSignIn: () {
                        ref.read(offlinePreviewModeProvider.notifier).state = false;
                        context.go('/sign-in');
                      },
                    ),
                  ],

                  // Active Mappls Route Card
                  if (mapState.activeRoute != null) ...[
                    const SizedBox(height: 8),
                    _ActiveRouteBanner(
                      targetName: mapState.activeRouteTargetName ?? 'Destination',
                      route: mapState.activeRoute!,
                      onClear: () => ref
                          .read(familyMapControllerProvider.notifier)
                          .clearActiveRoute(),
                    ),
                  ],

                  // Transient feedback notice (e.g. Geoapify key pending / routing failure)
                  if (mapState.transientNotice != null) ...[
                    const SizedBox(height: 8),
                    GlassContainer(
                      borderRadius: 12,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      backgroundColor: AppTheme.surface.withValues(alpha: 0.92),
                      borderColor: AppTheme.copper.withValues(alpha: 0.5),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline_rounded,
                              color: AppTheme.copperLight, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              mapState.transientNotice!,
                              style: const TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => ref
                                .read(familyMapControllerProvider.notifier)
                                .clearTransientNotice(),
                            child: const Icon(Icons.close_rounded,
                                color: AppTheme.textMuted, size: 16),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Location Disabled Banner (if GPS is off)
                  if (!_isGpsEnabled) ...[
                    const SizedBox(height: 8),
                    LocationDisabledBanner(
                      onChecked: _checkGpsStatus,
                    ),
                  ],

                  // Offline Banner (when Supabase IS configured but disconnected)
                  if (AppConfig.hasSupabaseConfig &&
                      mapState.connectionStatus ==
                          RealtimeConnectionStatus.offline) ...[
                    const SizedBox(height: 8),
                    OfflineBanner(
                      pendingCount:
                          ref.watch(trackingControllerProvider).pendingOfflineCount,
                      onRetry: () => unawaited(
                        ref
                            .read(familyMapControllerProvider.notifier)
                            .refreshFamilyData(),
                      ),
                    ),
                  ],

                  // Low Battery Alert Banner (When any member drops below 15%)
                  ...(() {
                    final lowBatteryMembers =
                        mapState.members.where((m) => m.isLowBattery).toList();
                    if (lowBatteryMembers.isEmpty) return <Widget>[];

                    return <Widget>[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppTheme.sosRed.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.sosRed.withValues(alpha: 0.35),
                              blurRadius: 8,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.battery_alert_rounded,
                                color: Colors.white, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Low Battery Alert: ${lowBatteryMembers.map((m) => '${m.displayName} (${m.batteryLevel}%)').join(', ')}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ];
                  })(),
                ],
              ),
            ),
          ),

          // 3. Top Progress Indicator (Non-blocking)
          if (mapState.isLoading || mapState.isRouting)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                color: AppTheme.copper,
                backgroundColor: Colors.transparent,
                minHeight: 2,
              ),
            ),

          // 4. Floating Selected Member Action Pill (when a marker is tapped)
          if (selectedMember != null && selectedMember.hasLocation)
            Positioned(
              left: 16,
              right: 76,
              bottom: sheetBottomGap,
              child: _SelectedMemberCard(
                member: selectedMember,
                onClose: () => unawaited(
                  ref
                      .read(familyMapControllerProvider.notifier)
                      .selectMember(null),
                ),
                onRouteInApp: () => _routeToMember(selectedMember),
                onNavigateExternal: () => SosService.launchNavigation(
                  selectedMember.lat!,
                  selectedMember.lng!,
                ),
              ),
            ),

          // 4b. Selected Building / Searched Place Detail Card
          if (selectedMember == null &&
              mapState.searchedPlace != null &&
              mapState.searchedPlace!.hasCoordinates)
            Positioned(
              left: 16,
              right: 76,
              bottom: sheetBottomGap,
              child: _SelectedPlaceCard(
                place: mapState.searchedPlace!,
                onClose: () => ref
                    .read(familyMapControllerProvider.notifier)
                    .setSearchedPlace(null),
                onRouteInApp: () => unawaited(
                  ref
                      .read(familyMapControllerProvider.notifier)
                      .calculateRouteToTarget(
                        destLat: mapState.searchedPlace!.lat!,
                        destLon: mapState.searchedPlace!.lon!,
                        targetName: mapState.searchedPlace!.title,
                      ),
                ),
                onNavigateExternal: () => SosService.launchNavigation(
                  mapState.searchedPlace!.lat!,
                  mapState.searchedPlace!.lon!,
                ),
              ),
            ),

          // 4c. Left-Side Quick Group Chat Pill (2h Auto-Delete) with unread indicator below
          if (selectedMember == null &&
              mapState.searchedPlace == null &&
              familyAsync.value != null)
            Positioned(
              left: 16,
              bottom: sheetBottomGap,
              child: GestureDetector(
                onTap: () {
                  final fam = familyAsync.value!;
                  final sender = selfMember?.displayName ?? 'Member';
                  showFamilyQuickChatSheet(
                    context,
                    familyId: fam.id,
                    familyName: fam.name,
                    senderDisplayName: sender,
                  );
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: chatUnread.unreadCount > 0
                            ? [
                                BoxShadow(
                                  color: AppTheme.sosRed.withValues(alpha: 0.72),
                                  blurRadius: 16,
                                  spreadRadius: 2,
                                ),
                              ]
                            : null,
                      ),
                      child: GlassContainer(
                        borderRadius: 24,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        backgroundColor: AppTheme.surface.withValues(alpha: 0.92),
                        borderColor: chatUnread.unreadCount > 0
                            ? AppTheme.sosRed
                            : AppTheme.copper.withValues(alpha: 0.45),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  Icons.chat_bubble_rounded,
                                  color: chatUnread.unreadCount > 0
                                      ? AppTheme.sosRed
                                      : AppTheme.copperLight,
                                  size: 18,
                                ),
                                if (chatUnread.unreadCount > 0)
                                  Positioned(
                                    right: -5,
                                    bottom: -5,
                                    child: Container(
                                      width: 11,
                                      height: 11,
                                      decoration: BoxDecoration(
                                        color: AppTheme.sosRed,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 1.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: AppTheme.sosRed.withValues(alpha: 0.9),
                                            blurRadius: 8,
                                            spreadRadius: 2,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Chat',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (chatUnread.unreadCount > 0) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.sosRed,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.sosRed.withValues(alpha: 0.35),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                        child: Text(
                          '${chatUnread.unreadCount} new ${chatUnread.unreadCount == 1 ? 'msg' : 'msgs'}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

          // 5. Floating Action Buttons (Right Side — kept clear above bottom sheet)
          Positioned(
            right: 16,
            bottom: sheetBottomGap,
            child: Column(
              children: [
                // SOS Button (Tap for confirm dialog OR Hold 2s for instant trigger)
                SosPanicButton(
                  onTrigger: () async {
                    final sosNotifier =
                        ref.read(activeSosControllerProvider.notifier);
                    final ok = await sosNotifier.triggerEmergency();
                    if (!mounted) return;
                    if (!ok) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            sosNotifier.lastError ??
                                'Could not trigger SOS alert. Check your family room and connection.',
                          ),
                          backgroundColor: AppTheme.sosRed,
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 10),
                // Zoom In
                _MapActionButton(
                  icon: Icons.add_rounded,
                  tooltip: 'Zoom In',
                  onTap: _zoomIn,
                ),
                const SizedBox(height: 6),
                // Zoom Out
                _MapActionButton(
                  icon: Icons.remove_rounded,
                  tooltip: 'Zoom Out',
                  onTap: _zoomOut,
                ),
                const SizedBox(height: 6),
                // Fit All Members
                _MapActionButton(
                  icon: Icons.crop_free_rounded,
                  tooltip: 'Fit All Members',
                  onTap: _fitAllMembers,
                ),
                const SizedBox(height: 6),
                // Center on Me
                _MapActionButton(
                  icon: Icons.my_location_rounded,
                  tooltip: 'My Location',
                  onTap: _centerOnMe,
                ),
              ],
            ),
          ),

          // 6. Draggable Scrollable Member Cards Bottom Sheet (swipeable down to 6.5%)
          MemberBottomSheet(
            controller: _sheetController,
            members: mapState.members,
            selectedMemberId: mapState.selectedMemberId,
            isLoading: mapState.isLoading,
            onLocateMember: _locateMember,
            onRouteToMember: _routeToMember,
            onFitAll: _fitAllMembers,
          ),

          // 7. Full-Screen Emergency State Overlay (Dismissed once any action is picked)
          if (activeSos != null)
            EmergencyOverlay(
              alert: activeSos,
              onShowInAppRoute: () {
                unawaited(
                  ref
                      .read(activeSosControllerProvider.notifier)
                      .dismissAlert(activeSos.id),
                );
                unawaited(
                  ref
                      .read(familyMapControllerProvider.notifier)
                      .calculateRouteToTarget(
                        destLat: activeSos.lat,
                        destLon: activeSos.lng,
                        targetName: activeSos.senderName ?? 'SOS Member',
                      ),
                );
              },
              onNavigateExternal: () {
                unawaited(
                  ref
                      .read(activeSosControllerProvider.notifier)
                      .dismissAlert(activeSos.id),
                );
              },
              onResolve: () async {
                await ref
                    .read(activeSosControllerProvider.notifier)
                    .resolveEmergency(
                      activeSos.id,
                      familyId: activeSos.familyId,
                    );
              },
            ),
        ],
      ),
    );
  }
}

class _PendingConfigBanner extends StatelessWidget {
  final bool missingSupabase;
  final VoidCallback onOpenSafePlaces;
  final VoidCallback? onBackToSignIn;

  const _PendingConfigBanner({
    required this.missingSupabase,
    required this.onOpenSafePlaces,
    this.onBackToSignIn,
  });

  @override
  Widget build(BuildContext context) {
    final pending = <String>[
      if (missingSupabase) 'Mumbai Supabase URL/Key',
    ];

    return GlassContainer(
      borderRadius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      backgroundColor: const Color(0xFF231B12).withValues(alpha: 0.9),
      borderColor: AppTheme.warningAmber.withValues(alpha: 0.45),
      child: Row(
        children: [
          const Icon(Icons.vpn_key_outlined,
              color: AppTheme.warningAmber, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Waiting for Phase 4 Credentials',
                  style: TextStyle(
                    color: AppTheme.warningAmber,
                    fontWeight: FontWeight.bold,
                    fontSize: 11.5,
                  ),
                ),
                Text(
                  'Pending: ${pending.join(' • ')}',
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onOpenSafePlaces,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Safe Zones',
              style: TextStyle(
                color: AppTheme.copperLight,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (onBackToSignIn != null)
            TextButton(
              onPressed: onBackToSignIn,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Auth',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlaceSearchCard extends StatelessWidget {
  final TextEditingController controller;
  final bool isSearching;
  final List<MapplsPlaceResult> results;
  final String? statusMessage;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<MapplsPlaceResult> onSelectResult;
  final VoidCallback onClear;

  const _PlaceSearchCard({
    required this.controller,
    required this.isSearching,
    required this.results,
    this.statusMessage,
    required this.onChanged,
    required this.onSubmitted,
    required this.onSelectResult,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      backgroundColor: AppTheme.surface.withValues(alpha: 0.95),
      borderColor: AppTheme.surfaceBorder,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.search_rounded,
                  color: AppTheme.copperLight, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: controller,
                  style: const TextStyle(
                      color: AppTheme.textPrimary, fontSize: 13),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Search address, shop, school, or place (Mappls)...',
                    hintStyle: TextStyle(
                        color: AppTheme.textMuted, fontSize: 12),
                  ),
                  textInputAction: TextInputAction.search,
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                ),
              ),
              if (isSearching)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.copper,
                  ),
                )
              else if (controller.text.isNotEmpty)
                GestureDetector(
                  onTap: onClear,
                  child: const Icon(Icons.clear_rounded,
                      color: AppTheme.textMuted, size: 18),
                ),
            ],
          ),
          if (statusMessage != null) ...[
            const SizedBox(height: 6),
            Text(
              statusMessage!,
              style: const TextStyle(
                color: AppTheme.warningAmber,
                fontSize: 11,
              ),
            ),
          ],
          if (results.isNotEmpty) ...[
            const Divider(height: 12, color: AppTheme.surfaceBorder),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: results.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 8, color: AppTheme.surfaceBorder),
                itemBuilder: (context, index) {
                  final place = results[index];
                  return InkWell(
                    onTap: () => onSelectResult(place),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(Icons.location_on_outlined,
                              color: AppTheme.copperLight, size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  place.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (place.subtitle.isNotEmpty)
                                  Text(
                                    place.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                      fontSize: 11,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (place.distanceLabel != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.copper.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                place.distanceLabel!,
                                style: const TextStyle(
                                  color: AppTheme.copperLight,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ActiveRouteBanner extends StatelessWidget {
  final String targetName;
  final MapplsRouteResult route;
  final VoidCallback onClear;

  const _ActiveRouteBanner({
    required this.targetName,
    required this.route,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      backgroundColor: AppTheme.surface.withValues(alpha: 0.92),
      borderColor: AppTheme.copper.withValues(alpha: 0.6),
      child: Row(
        children: [
          const Icon(Icons.alt_route_rounded,
              color: AppTheme.copperLight, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Route to $targetName • ${route.formattedDistance} • ${route.formattedDuration} (${route.mode.label})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: onClear,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Clear',
              style: TextStyle(
                color: AppTheme.sosRed,
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectedMemberCard extends StatelessWidget {
  final MemberMapState member;
  final VoidCallback onClose;
  final VoidCallback onRouteInApp;
  final VoidCallback onNavigateExternal;

  const _SelectedMemberCard({
    required this.member,
    required this.onClose,
    required this.onRouteInApp,
    required this.onNavigateExternal,
  });

  @override
  Widget build(BuildContext context) {
    final coordsText = (member.lat != null && member.lng != null)
        ? 'Lat: ${member.lat!.toStringAsFixed(5)}, Lng: ${member.lng!.toStringAsFixed(5)}'
        : 'Waiting for GPS';
    final locationLabel = member.locationSummary != null
        ? '${member.locationSummary!}\n$coordsText'
        : coordsText;

    return GlassContainer(
      borderRadius: 16,
      padding: const EdgeInsets.all(12),
      backgroundColor: AppTheme.surface.withValues(alpha: 0.94),
      borderColor: AppTheme.copper.withValues(alpha: 0.55),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  member.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              Text(
                '${member.motionIcon} ${member.batteryLevel}%',
                style: const TextStyle(
                  color: AppTheme.copperLight,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: onClose,
                child: const Icon(Icons.close_rounded,
                    color: AppTheme.textMuted, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            locationLabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onRouteInApp,
                  icon: const Icon(Icons.route_rounded,
                      size: 14, color: AppTheme.copperLight),
                  label: const Text(
                    'Route',
                    style: TextStyle(
                      color: AppTheme.copperLight,
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    side: BorderSide(color: AppTheme.copper.withValues(alpha: 0.5)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onNavigateExternal,
                  icon: const Icon(Icons.directions_rounded, size: 14),
                  label: const Text(
                    'Turn-by-Turn',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    backgroundColor: AppTheme.copper,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MapActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _MapActionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 12,
      padding: EdgeInsets.zero,
      width: 40,
      height: 40,
      backgroundColor: AppTheme.surface.withValues(alpha: 0.9),
      borderColor: AppTheme.surfaceBorder,
      child: Material(
        color: Colors.transparent,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Center(
              child: Icon(icon, color: AppTheme.copperLight, size: 19),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectedPlaceCard extends StatelessWidget {
  final MapplsPlaceResult place;
  final VoidCallback onClose;
  final VoidCallback onRouteInApp;
  final VoidCallback onNavigateExternal;

  const _SelectedPlaceCard({
    required this.place,
    required this.onClose,
    required this.onRouteInApp,
    required this.onNavigateExternal,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      backgroundColor: AppTheme.surface.withValues(alpha: 0.94),
      borderColor: AppTheme.infoBlue.withValues(alpha: 0.55),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.infoBlue.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.place_rounded,
              color: AppTheme.infoBlue,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  place.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (place.formatted.isNotEmpty && place.formatted != place.title)
                  Text(
                    place.formatted,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 11,
                      height: 1.25,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            onPressed: onRouteInApp,
            tooltip: 'Route Here',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: const Icon(
              Icons.alt_route_rounded,
              color: AppTheme.copperLight,
              size: 18,
            ),
          ),
          IconButton(
            onPressed: onNavigateExternal,
            tooltip: 'Google Maps Directions',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: const Icon(
              Icons.directions_rounded,
              color: AppTheme.infoBlue,
              size: 18,
            ),
          ),
          IconButton(
            onPressed: onClose,
            tooltip: 'Close',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(
              Icons.close_rounded,
              color: AppTheme.textMuted,
              size: 17,
            ),
          ),
        ],
      ),
    );
  }
}

class _ModerationNoticeBanner extends StatelessWidget {
  final FamilyMemberModel member;
  final VoidCallback onAcknowledge;
  final VoidCallback onChangeName;

  const _ModerationNoticeBanner({
    required this.member,
    required this.onAcknowledge,
    required this.onChangeName,
  });

  @override
  Widget build(BuildContext context) {
    final isForced = member.hasUnacknowledgedForcedRename;
    final accentColor = isForced ? AppTheme.sosRed : AppTheme.warningAmber;
    final title = isForced
        ? 'Admin Changed Your Name to "${member.realName}"'
        : 'Name Change Requested (${member.nameChangeRequests}/3)';
    final reasonText = isForced
        ? 'Reason: ${member.forcedNameReason}'
        : 'Reason: ${member.nameRequestReason ?? "Inappropriate name"} — please update it cleanly.';

    return GlassContainer(
      borderRadius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      backgroundColor: const Color(0xFF231614).withValues(alpha: 0.94),
      borderColor: accentColor.withValues(alpha: 0.6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isForced ? Icons.gavel_rounded : Icons.warning_amber_rounded,
            color: accentColor,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: accentColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  reasonText,
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (!isForced)
                      TextButton(
                        onPressed: onChangeName,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: const Size(0, 26),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'Update Name',
                          style: TextStyle(
                            color: AppTheme.copperLight,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    TextButton(
                      onPressed: onAcknowledge,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        'OK, Got It',
                        style: TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
