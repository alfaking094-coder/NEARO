import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mappls_gl/mappls_gl.dart' as mappls;
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../map/data/mappls_service.dart';
import '../../../map/presentation/controllers/map_controller.dart';
import '../../services/virtual_location_service.dart';

/// Full-screen map picker unlocked by the promo code Easter egg.
/// Lets the user detect their real GPS, search any place by name (nearby first),
/// or freely scroll/zoom the map to drop the center pin anywhere.
class GhostLocationPickerScreen extends ConsumerStatefulWidget {
  final double? initialLat;
  final double? initialLng;
  final String? initialLabel;

  const GhostLocationPickerScreen({
    super.key,
    this.initialLat,
    this.initialLng,
    this.initialLabel,
  });

  @override
  ConsumerState<GhostLocationPickerScreen> createState() =>
      _GhostLocationPickerScreenState();
}

class _GhostLocationPickerScreenState
    extends ConsumerState<GhostLocationPickerScreen> {
  static const mappls.LatLng _fallbackIndiaCenter =
      mappls.LatLng(23.3441, 85.3096);

  mappls.MapplsMapController? _mapController;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  Timer? _reverseDebounce;

  bool _isMapReady = false;
  bool _isLocatingRealGps = false;
  bool _isSearching = false;
  bool _isReverseGeocoding = false;
  bool _isSaving = false;

  double _pinLat = _fallbackIndiaCenter.latitude;
  double _pinLng = _fallbackIndiaCenter.longitude;
  String _pinLabel = 'Move map or search a place';
  String _pinSubtext = '';
  double? _realGpsLat;
  double? _realGpsLng;
  String? _statusNotice;
  List<MapplsPlaceResult> _searchResults = const [];

  @override
  void initState() {
    super.initState();
    if (widget.initialLat != null && widget.initialLng != null) {
      _pinLat = widget.initialLat!;
      _pinLng = widget.initialLng!;
      _pinLabel = (widget.initialLabel?.trim().isNotEmpty == true)
          ? widget.initialLabel!.trim()
          : 'Selected Location';
    }
    unawaited(_detectRealDeviceGps(moveCamera: widget.initialLat == null));
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _reverseDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Always queries real physical hardware GPS, bypassing any active ghost override.
  Future<void> _detectRealDeviceGps({bool moveCamera = true}) async {
    if (mounted) {
      setState(() {
        _isLocatingRealGps = true;
        _statusNotice = null;
      });
    }

    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          setState(() {
            _isLocatingRealGps = false;
            _statusNotice = 'Turn on device GPS to detect your real location.';
          });
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _isLocatingRealGps = false;
            _statusNotice = 'Allow location permission to detect your location.';
          });
        }
        return;
      }

      Position? pos = await Geolocator.getLastKnownPosition();
      if (pos != null && mounted) {
        _realGpsLat = pos.latitude;
        _realGpsLng = pos.longitude;
        if (moveCamera) {
          _pinLat = pos.latitude;
          _pinLng = pos.longitude;
          unawaited(_moveCameraTo(pos.latitude, pos.longitude, 16.0));
        }
      }

      try {
        pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.medium,
          timeLimit: const Duration(seconds: 7),
        );
      } catch (_) {
        pos ??= await Geolocator.getLastKnownPosition();
      }

      if (!mounted) return;
      if (pos == null) {
        setState(() {
          _isLocatingRealGps = false;
          _statusNotice =
              'Could not get a GPS fix. Search a place or scroll the map to drop the pin.';
        });
        return;
      }

      _realGpsLat = pos.latitude;
      _realGpsLng = pos.longitude;
      setState(() {
        _isLocatingRealGps = false;
        _statusNotice = null;
      });

      if (moveCamera) {
        setState(() {
          _pinLat = pos!.latitude;
          _pinLng = pos.longitude;
        });
        await _moveCameraTo(pos.latitude, pos.longitude, 16.2);
        unawaited(_reverseLookup(pos.latitude, pos.longitude));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLocatingRealGps = false;
        _statusNotice = 'GPS detect issue: $e';
      });
    }
  }

  Future<void> _moveCameraTo(double lat, double lng, double zoom) async {
    final controller = _mapController;
    if (!_isMapReady || controller == null || !mounted) return;
    await controller.animateCamera(
      mappls.CameraUpdate.newLatLngZoom(mappls.LatLng(lat, lng), zoom),
    );
  }

  void _onMapCreated(mappls.MapplsMapController controller) {
    _mapController = controller;
    _isMapReady = true;
    unawaited(_moveCameraTo(_pinLat, _pinLng, 15.8));
    unawaited(_reverseLookup(_pinLat, _pinLng));
  }

  void _onCameraIdle() {
    final target = _mapController?.cameraPosition?.target;
    if (target == null || !mounted) return;

    final latChanged = (target.latitude - _pinLat).abs() > 0.00001;
    final lngChanged = (target.longitude - _pinLng).abs() > 0.00001;
    if (!latChanged && !lngChanged) return;

    setState(() {
      _pinLat = target.latitude;
      _pinLng = target.longitude;
    });

    _reverseDebounce?.cancel();
    _reverseDebounce = Timer(const Duration(milliseconds: 450), () {
      unawaited(_reverseLookup(target.latitude, target.longitude));
    });
  }

  Future<void> _reverseLookup(double lat, double lng) async {
    if (!mounted) return;
    setState(() => _isReverseGeocoding = true);
    try {
      final place = await ref.read(mapplsServiceProvider).reverseGeocode(
            lat: lat,
            lon: lng,
            memberCacheKey:
                'ghost_${lat.toStringAsFixed(4)}_${lng.toStringAsFixed(4)}',
            force: false,
          );
      if (!mounted) return;
      // Ignore stale lookup if user already scrolled elsewhere
      if ((lat - _pinLat).abs() > 0.001 || (lng - _pinLng).abs() > 0.001) {
        return;
      }
      if (place != null) {
        setState(() {
          _isReverseGeocoding = false;
          _pinLabel = place.title;
          _pinSubtext = place.formatted;
        });
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _isReverseGeocoding = false;
      _pinLabel = 'Pinned Map Spot';
      _pinSubtext = '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
    });
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _searchResults = const [];
        _isSearching = false;
        _statusNotice = null;
      });
      return;
    }
    if (trimmed.length < 2) {
      setState(() {
        _searchResults = const [];
        _statusNotice = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_runSearch(trimmed));
    });
  }

  Future<void> _runSearch(String query) async {
    if (!mounted) return;
    setState(() {
      _isSearching = true;
      _statusNotice = null;
    });
    try {
      final biasLat = _realGpsLat ?? _pinLat;
      final biasLon = _realGpsLng ?? _pinLng;
      final hits = await ref.read(mapplsServiceProvider).searchPlaces(
            query,
            biasLat: biasLat,
            biasLon: biasLon,
            limit: 12,
          );
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _searchResults = hits;
        _statusNotice = hits.isEmpty
            ? 'Not found in search — scroll the map and place the pin manually.'
            : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _searchResults = const [];
        _statusNotice = 'Search unavailable — scroll the map to pick a spot.';
      });
    }
  }

  Future<void> _selectSearchResult(MapplsPlaceResult place) async {
    setState(() => _isSearching = true);
    try {
      final resolved = await ref
          .read(mapplsServiceProvider)
          .resolvePlaceCoordinates(place);
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      setState(() {
        _isSearching = false;
        _searchResults = const [];
        _statusNotice = null;
        _pinLat = resolved.lat!;
        _pinLng = resolved.lon!;
        _pinLabel = resolved.title;
        _pinSubtext = resolved.formatted;
      });
      await _moveCameraTo(resolved.lat!, resolved.lon!, 16.5);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _statusNotice = 'Could not resolve place: $e';
      });
    }
  }

  Future<void> _confirmGhostLocation() async {
    setState(() => _isSaving = true);
    try {
      // Capture exact center target right when user taps Confirm
      final target = _mapController?.cameraPosition?.target;
      final finalLat = target?.latitude ?? _pinLat;
      final finalLng = target?.longitude ?? _pinLng;
      final label = _pinLabel.trim().isNotEmpty &&
              _pinLabel != 'Move map or search a place'
          ? _pinLabel.trim()
          : 'Pinned Location';

      final saved = await VirtualLocationService.instance.setOverride(
        lat: finalLat,
        lng: finalLng,
        label: label,
      );
      try {
        await ref
            .read(familyMapControllerProvider.notifier)
            .publishCurrentDeviceLocation(requestPermission: false);
      } catch (_) {}
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _statusNotice = 'Could not set location: $e';
      });
    }
  }

  Future<void> _endOverride() async {
    setState(() => _isSaving = true);
    await VirtualLocationService.instance.clearOverride();
    unawaited(
      ref
          .read(familyMapControllerProvider.notifier)
          .publishCurrentDeviceLocation(requestPermission: false),
    );
    if (!mounted) return;
    Navigator.of(context).pop(null);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Over — live GPS location restored.'),
        backgroundColor: AppTheme.successGreen,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeOverride =
        VirtualLocationService.instance.activeOverrideNotifier.value;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: [
          // 1. Scrollable / Zoomable Mappls Map
          Positioned.fill(
            child: mappls.MapplsMap(
              initialCameraPosition: mappls.CameraPosition(
                target: mappls.LatLng(_pinLat, _pinLng),
                zoom: 15.8,
              ),
              myLocationEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              compassEnabled: true,
              trackCameraPosition: true,
              minMaxZoomPreference: const mappls.MinMaxZoomPreference(2.0, 19.0),
              onMapCreated: _onMapCreated,
              onCameraIdle: _onCameraIdle,
              onMapClick: (_, __) {
                FocusScope.of(context).unfocus();
                if (_searchResults.isNotEmpty) {
                  setState(() => _searchResults = const []);
                }
              },
            ),
          ),

          // 2. Fixed Center Crosshair Pin (user scrolls map underneath to aim)
          IgnorePointer(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 42),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141312).withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.copperLight.withValues(alpha: 0.8),
                        ),
                      ),
                      child: const Text(
                        'Drag map to place pin',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Icon(
                      Icons.location_on_rounded,
                      size: 46,
                      color: AppTheme.copper,
                      shadows: [
                        Shadow(
                          color: Colors.black.withValues(alpha: 0.65),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: AppTheme.copperLight,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 3. Top Header + Live Search Bar
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      GlassContainer(
                        borderRadius: 24,
                        padding: const EdgeInsets.all(8),
                        backgroundColor:
                            AppTheme.surface.withValues(alpha: 0.92),
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).pop(),
                          child: const Icon(
                            Icons.arrow_back_rounded,
                            color: AppTheme.textPrimary,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassContainer(
                          borderRadius: 24,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          backgroundColor:
                              AppTheme.surface.withValues(alpha: 0.95),
                          borderColor: AppTheme.copper.withValues(alpha: 0.45),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.search_rounded,
                                color: AppTheme.copperLight,
                                size: 19,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  style: const TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontSize: 13.5,
                                  ),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText:
                                        'Search place, street, city...',
                                    hintStyle: TextStyle(
                                      color: AppTheme.textMuted,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  textInputAction: TextInputAction.search,
                                  onChanged: _onSearchChanged,
                                  onSubmitted: (q) => _runSearch(q.trim()),
                                ),
                              ),
                              if (_isSearching)
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.copperLight,
                                  ),
                                )
                              else if (_searchController.text.isNotEmpty)
                                GestureDetector(
                                  onTap: () {
                                    _searchController.clear();
                                    _onSearchChanged('');
                                  },
                                  child: const Icon(
                                    Icons.clear_rounded,
                                    color: AppTheme.textMuted,
                                    size: 18,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_statusNotice != null) ...[
                    const SizedBox(height: 6),
                    GlassContainer(
                      borderRadius: 12,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      backgroundColor: AppTheme.surface.withValues(alpha: 0.92),
                      borderColor:
                          AppTheme.warningAmber.withValues(alpha: 0.45),
                      child: Text(
                        _statusNotice!,
                        style: const TextStyle(
                          color: AppTheme.warningAmber,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                  ],
                  if (_searchResults.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    GlassContainer(
                      borderRadius: 16,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      backgroundColor: AppTheme.surface.withValues(alpha: 0.96),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _searchResults.length,
                          separatorBuilder: (_, __) => const Divider(
                            height: 1,
                            color: AppTheme.surfaceBorder,
                          ),
                          itemBuilder: (ctx, i) {
                            final place = _searchResults[i];
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 0,
                              ),
                              leading: const Icon(
                                Icons.location_on_outlined,
                                color: AppTheme.copperLight,
                                size: 18,
                              ),
                              title: Text(
                                place.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: place.subtitle.isNotEmpty
                                  ? Text(
                                      place.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                        fontSize: 11,
                                      ),
                                    )
                                  : null,
                              trailing: place.distanceLabel != null
                                  ? Text(
                                      place.distanceLabel!,
                                      style: const TextStyle(
                                        color: AppTheme.copperLight,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    )
                                  : null,
                              onTap: () => _selectSearchResult(place),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // 4. Right-Side Zoom & Real GPS Buttons
          Positioned(
            right: 14,
            bottom: activeOverride != null ? 250 : 200,
            child: Column(
              children: [
                _PickerMapButton(
                  icon: Icons.add_rounded,
                  tooltip: 'Zoom In',
                  onTap: () async {
                    await _mapController?.animateCamera(
                      mappls.CameraUpdate.zoomIn(),
                    );
                  },
                ),
                const SizedBox(height: 6),
                _PickerMapButton(
                  icon: Icons.remove_rounded,
                  tooltip: 'Zoom Out',
                  onTap: () async {
                    await _mapController?.animateCamera(
                      mappls.CameraUpdate.zoomOut(),
                    );
                  },
                ),
                const SizedBox(height: 8),
                _PickerMapButton(
                  icon: _isLocatingRealGps
                      ? Icons.gps_not_fixed_rounded
                      : Icons.my_location_rounded,
                  tooltip: 'Detect My Real Location',
                  isBusy: _isLocatingRealGps,
                  onTap: () => _detectRealDeviceGps(moveCamera: true),
                ),
              ],
            ),
          ),

          // 5. Bottom Selection Card & Confirm / Over Buttons
          Positioned(
            left: 12,
            right: 12,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: GlassContainer(
                borderRadius: 20,
                padding: const EdgeInsets.all(14),
                backgroundColor: AppTheme.surface.withValues(alpha: 0.96),
                borderColor: AppTheme.copper.withValues(alpha: 0.5),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.where_to_vote_rounded,
                          color: AppTheme.copperLight,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _pinLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _isReverseGeocoding
                                    ? 'Looking up address...'
                                    : (_pinSubtext.isNotEmpty
                                        ? _pinSubtext
                                        : '${_pinLat.toStringAsFixed(5)}, ${_pinLng.toStringAsFixed(5)}'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Coordinates: ${_pinLat.toStringAsFixed(6)}, ${_pinLng.toStringAsFixed(6)}',
                      style: const TextStyle(
                        color: AppTheme.copperLight,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    AppButton(
                      text: 'Set Ghost Location Here',
                      icon: Icons.check_circle_outline_rounded,
                      height: 46,
                      isLoading: _isSaving,
                      onPressed: _confirmGhostLocation,
                    ),
                    if (activeOverride != null) ...[
                      const SizedBox(height: 8),
                      AppButton(
                        text: 'Over (Return to Real GPS)',
                        icon: Icons.stop_circle_outlined,
                        variant: ButtonVariant.danger,
                        height: 42,
                        isLoading: _isSaving,
                        onPressed: _endOverride,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PickerMapButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isBusy;

  const _PickerMapButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isBusy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: isBusy ? null : onTap,
          borderRadius: BorderRadius.circular(14),
          child: GlassContainer(
            borderRadius: 14,
            padding: const EdgeInsets.all(10),
            backgroundColor: AppTheme.surface.withValues(alpha: 0.92),
            child: isBusy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.copperLight,
                    ),
                  )
                : Icon(icon, color: AppTheme.copperLight, size: 20),
          ),
        ),
      ),
    );
  }
}
