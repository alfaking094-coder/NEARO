import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../map/data/mappls_service.dart';
import '../../../map/presentation/controllers/map_controller.dart';
import '../../domain/models/safe_place_model.dart';
import '../../services/safe_places_service.dart';

final safePlacesProvider = FutureProvider.autoDispose<List<SafePlaceModel>>((ref) async {
  final family = ref.watch(currentFamilyProvider).value;
  if (family == null) return [];
  final service = SafePlacesService();
  return service.getSafePlaces(family.id);
});

class SafePlacesScreen extends ConsumerStatefulWidget {
  const SafePlacesScreen({super.key});

  @override
  ConsumerState<SafePlacesScreen> createState() => _SafePlacesScreenState();
}

class _SafePlacesScreenState extends ConsumerState<SafePlacesScreen> {
  final _service = SafePlacesService();
  final _nameController = TextEditingController();
  final _addressSearchController = TextEditingController();
  final _latController = TextEditingController();
  final _lngController = TextEditingController();
  String _selectedIcon = 'home';
  double _radius = 150.0;

  @override
  void dispose() {
    _nameController.dispose();
    _addressSearchController.dispose();
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  void _showAddDialog(String familyId) {
    _nameController.clear();
    _addressSearchController.clear();
    _latController.clear();
    _lngController.clear();
    _radius = 150.0;
    _selectedIcon = 'home';

    List<MapplsPlaceResult> searchResults = const [];
    bool isSearching = false;
    bool isAutoDetecting = false;
    bool isSaving = false;
    String? searchNotice;
    String? saveError;
    String? detectedLocationSummary;
    bool startedInitialDetect = false;

    // Pre-fill instantly from live tracked self location if already available
    for (final member in ref.read(familyMapControllerProvider).members) {
      if (member.isSelf && member.hasLocation) {
        _latController.text = member.lat!.toStringAsFixed(6);
        _lngController.text = member.lng!.toStringAsFixed(6);
        detectedLocationSummary = member.resolvedAddress?.isNotEmpty == true
            ? member.resolvedAddress
            : 'Current Location (${member.lat!.toStringAsFixed(4)}, ${member.lng!.toStringAsFixed(4)})';
        break;
      }
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: AppTheme.surfaceBorder),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          Future<void> autoDetectCurrentLocation({bool autoPickName = true}) async {
            setDialogState(() {
              isAutoDetecting = true;
              searchNotice = null;
              saveError = null;
            });
            try {
              final serviceEnabled = await Geolocator.isLocationServiceEnabled();
              if (!serviceEnabled) {
                if (!dialogContext.mounted) return;
                setDialogState(() {
                  isAutoDetecting = false;
                  searchNotice = 'Turn on device GPS/Location and tap Auto-Detect.';
                });
                return;
              }

              var permission = await Geolocator.checkPermission();
              if (permission == LocationPermission.denied) {
                permission = await Geolocator.requestPermission();
              }
              if (permission == LocationPermission.denied ||
                  permission == LocationPermission.deniedForever) {
                if (!dialogContext.mounted) return;
                setDialogState(() {
                  isAutoDetecting = false;
                  searchNotice =
                      'Enable GPS permission to auto-detect your current location.';
                });
                return;
              }

              Position? pos = await Geolocator.getLastKnownPosition();
              if (pos != null && dialogContext.mounted) {
                _latController.text = pos.latitude.toStringAsFixed(6);
                _lngController.text = pos.longitude.toStringAsFixed(6);
                setDialogState(() {
                  detectedLocationSummary ??=
                      'GPS detected (${pos!.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
                });
              }

              try {
                pos = await Geolocator.getCurrentPosition(
                  desiredAccuracy: LocationAccuracy.medium,
                  timeLimit: const Duration(seconds: 7),
                );
              } catch (_) {
                pos ??= await Geolocator.getLastKnownPosition();
              }

              if (pos == null) {
                throw Exception('Current GPS fix unavailable. Enable GPS outdoors or search address.');
              }

              if (!dialogContext.mounted) return;
              _latController.text = pos.latitude.toStringAsFixed(6);
              _lngController.text = pos.longitude.toStringAsFixed(6);

              String summary =
                  'GPS detected (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
              try {
                final place = await ref
                    .read(mapplsServiceProvider)
                    .reverseGeocode(lat: pos.latitude, lon: pos.longitude);
                if (place != null) {
                  summary = place.formatted;
                  if (autoPickName &&
                      _nameController.text.trim().isEmpty &&
                      place.title != 'Nearby Location') {
                    _nameController.text = place.title;
                  }
                }
              } catch (_) {}

              if (!dialogContext.mounted) return;
              setDialogState(() {
                isAutoDetecting = false;
                detectedLocationSummary = summary;
              });
            } catch (e) {
              if (!dialogContext.mounted) return;
              setDialogState(() {
                isAutoDetecting = false;
                searchNotice = 'GPS lookup note: ${e.toString().replaceFirst('Exception: ', '')}';
              });
            }
          }

          if (!startedInitialDetect) {
            startedInitialDetect = true;
            Future.microtask(() => autoDetectCurrentLocation(autoPickName: false));
          }

          Future<void> runAddressLookup() async {
            final query = _addressSearchController.text.trim();
            if (query.length < 2) {
              setDialogState(() {
                searchNotice = 'Enter at least 2 characters to search an address.';
                searchResults = const [];
              });
              return;
            }

            setDialogState(() {
              isSearching = true;
              searchNotice = null;
            });

            try {
              final results = await ref
                  .read(mapplsServiceProvider)
                  .searchPlaces(
                    query,
                    biasLat: double.tryParse(_latController.text.trim()),
                    biasLon: double.tryParse(_lngController.text.trim()),
                    limit: 6,
                  );
              if (!dialogContext.mounted) return;
              setDialogState(() {
                isSearching = false;
                searchResults = results;
                if (results.isEmpty) {
                  searchNotice = 'No matching addresses found.';
                }
              });
            } catch (e) {
              if (!dialogContext.mounted) return;
              setDialogState(() {
                isSearching = false;
                searchResults = const [];
                searchNotice = e.toString();
              });
            }
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              14,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppTheme.textMuted.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Row(
                    children: [
                      Icon(Icons.shield_rounded, color: AppTheme.copperLight, size: 22),
                      SizedBox(width: 10),
                      Text(
                        'Add Safe Zone',
                        style: TextStyle(
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Family members entering this Haversine geofence radius are automatically marked inside the zone.',
                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 12),

                  // 1-Tap Auto-Detect Current GPS Location
                  OutlinedButton.icon(
                    onPressed: isAutoDetecting
                        ? null
                        : () => autoDetectCurrentLocation(),
                    icon: isAutoDetecting
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.copperLight,
                            ),
                          )
                        : const Icon(
                            Icons.my_location_rounded,
                            size: 17,
                            color: AppTheme.copperLight,
                          ),
                    label: Text(
                      isAutoDetecting
                          ? 'Detecting Current Location...'
                          : 'Use My Current Location (Auto-Detect)',
                      style: const TextStyle(
                        color: AppTheme.copperLight,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: AppTheme.surfaceElevated,
                      side: BorderSide(
                        color: AppTheme.copper.withValues(alpha: 0.45),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  if (detectedLocationSummary != null) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.successGreen.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppTheme.successGreen.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle_outline_rounded,
                            size: 14,
                            color: AppTheme.successGreen,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              detectedLocationSummary!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.successGreen,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),

                  // Mappls Address Lookup
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: AppTextField(
                          label: 'Search Address (Mappls)',
                          controller: _addressSearchController,
                          hint: 'Search street, school, or landmark',
                          prefixIcon: Icons.search_rounded,
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: isSearching ? null : runAddressLookup,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.surfaceElevated,
                            foregroundColor: AppTheme.copperLight,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: isSearching
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.copperLight,
                                  ),
                                )
                              : const Icon(Icons.travel_explore_rounded, size: 20),
                        ),
                      ),
                    ],
                  ),
                  if (searchNotice != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      searchNotice!,
                      style: const TextStyle(
                        color: AppTheme.warningAmber,
                        fontSize: 11,
                      ),
                    ),
                  ],
                  if (searchResults.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 130),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.surfaceBorder),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: searchResults.length,
                        separatorBuilder: (_, __) => const Divider(
                          height: 1,
                          color: AppTheme.surfaceBorder,
                        ),
                        itemBuilder: (context, idx) {
                          final place = searchResults[idx];
                          return ListTile(
                            dense: true,
                            title: Text(
                              place.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 12,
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
                            onTap: () async {
                              setDialogState(() {
                                isSearching = true;
                                searchNotice = null;
                              });
                              try {
                                final resolved = await ref
                                    .read(mapplsServiceProvider)
                                    .resolvePlaceCoordinates(place);
                                if (!dialogContext.mounted) return;
                                setDialogState(() {
                                  isSearching = false;
                                  if (_nameController.text.trim().isEmpty) {
                                    _nameController.text = resolved.title;
                                  }
                                  _latController.text =
                                      resolved.lat!.toStringAsFixed(6);
                                  _lngController.text =
                                      resolved.lon!.toStringAsFixed(6);
                                  searchResults = const [];
                                  searchNotice = null;
                                });
                              } catch (e) {
                                if (!dialogContext.mounted) return;
                                setDialogState(() {
                                  isSearching = false;
                                  searchNotice = e.toString();
                                });
                              }
                            },
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),

                  AppTextField(
                    label: 'Zone Name',
                    controller: _nameController,
                    hint: 'e.g., Home, Elementary School, Office',
                    prefixIcon: Icons.place_rounded,
                  ),
                  const SizedBox(height: 12),
                  // Icon Selector
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _iconOption('home', Icons.home_rounded, setDialogState),
                      _iconOption('school', Icons.school_rounded, setDialogState),
                      _iconOption('work', Icons.business_rounded, setDialogState),
                      _iconOption('gym', Icons.fitness_center_rounded, setDialogState),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: AppTextField(
                          label: 'Latitude',
                          controller: _latController,
                          hint: '19.0760',
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppTextField(
                          label: 'Longitude',
                          controller: _lngController,
                          hint: '72.8777',
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Geofence Radius: ${_radius.toInt()} meters',
                    style: const TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Slider(
                    value: _radius,
                    min: 50,
                    max: 800,
                    divisions: 15,
                    activeColor: AppTheme.copper,
                    inactiveColor: AppTheme.surfaceElevated,
                    onChanged: (val) {
                      setDialogState(() => _radius = val);
                    },
                  ),
                  if (saveError != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.sosRed.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.sosRed.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        saveError!,
                        style: const TextStyle(
                          color: AppTheme.sosRed,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            side: const BorderSide(color: AppTheme.surfaceBorder),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(color: AppTheme.textMuted),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: isSaving
                              ? null
                              : () async {
                                  final name = _nameController.text.trim();
                                  final lat = double.tryParse(_latController.text.trim());
                                  final lng = double.tryParse(_lngController.text.trim());

                                  if (name.isEmpty) {
                                    setDialogState(() =>
                                        saveError = 'Please enter a Zone Name (e.g. Home).');
                                    return;
                                  }
                                  if (lat == null || lng == null) {
                                    setDialogState(() => saveError =
                                        'Coordinates are required. Tap Auto-Detect or search an address.');
                                    return;
                                  }

                                  setDialogState(() {
                                    isSaving = true;
                                    saveError = null;
                                  });
                                  try {
                                    await _service.addSafePlace(
                                      familyId: familyId,
                                      name: name,
                                      icon: _selectedIcon,
                                      latitude: lat,
                                      longitude: lng,
                                      radiusMeters: _radius,
                                    );
                                    ref.invalidate(safePlacesProvider);
                                    ref
                                        .read(familyMapControllerProvider.notifier)
                                        .refreshFamilyData();
                                    if (ctx.mounted) Navigator.pop(ctx);
                                  } catch (e) {
                                    if (dialogContext.mounted) {
                                      setDialogState(() {
                                        isSaving = false;
                                        saveError =
                                            'Could not save zone: ${e.toString().replaceFirst('Exception: ', '')}';
                                      });
                                    }
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.copper,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: isSaving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Add Zone',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _iconOption(String key, IconData icon, StateSetter setDialogState) {
    final isSelected = _selectedIcon == key;
    return GestureDetector(
      onTap: () => setDialogState(() => _selectedIcon = key),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.copper.withOpacity(0.2)
              : AppTheme.surfaceElevated,
          shape: BoxShape.circle,
          border: Border.all(
            color: isSelected ? AppTheme.copper : AppTheme.surfaceBorder,
            width: 1.5,
          ),
        ),
        child: Icon(
          icon,
          color: isSelected ? AppTheme.copperLight : AppTheme.textSecondary,
          size: 20,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final family = ref.watch(currentFamilyProvider).value;
    final placesAsync = ref.watch(safePlacesProvider);

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Safe Places (Geofences)'),
        backgroundColor: AppTheme.surface,
        actions: [
          if (family != null)
            IconButton(
              icon: const Icon(
                Icons.add_location_alt_rounded,
                color: AppTheme.copperLight,
              ),
              tooltip: 'Add Safe Place',
              onPressed: () => _showAddDialog(family.id),
            ),
        ],
      ),
      body: placesAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppTheme.copper),
        ),
        error: (err, _) => Center(
          child: Text(
            'Error: $err',
            style: const TextStyle(color: AppTheme.sosRed),
          ),
        ),
        data: (places) {
          if (places.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: AppTheme.copper.withOpacity(0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.shield_outlined,
                        color: AppTheme.copperLight,
                        size: 36,
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'No Safe Places Yet',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      AppConfig.hasSupabaseConfig
                          ? 'Define locations like Home, School, or Office. When family members arrive or leave, status updates automatically.'
                          : 'Waiting for Mumbai Supabase credentials in Phase 4 to sync Safe Places to the cloud. Haversine geofence engine is active and preserved.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (family != null)
                      AppButton(
                        text: 'Add First Safe Place',
                        icon: Icons.add_rounded,
                        onPressed: () => _showAddDialog(family.id),
                      ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: places.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final place = places[index];
              return GlassContainer(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppTheme.copper.withOpacity(0.15),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppTheme.copper.withOpacity(0.3),
                        ),
                      ),
                      child: Icon(
                        _getIconData(place.icon),
                        color: AppTheme.copperLight,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            place.name,
                            style: const TextStyle(
                              color: AppTheme.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Radius: ${place.radiusMeters.toInt()}m • ${place.latitude.toStringAsFixed(4)}, ${place.longitude.toStringAsFixed(4)}',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: AppTheme.sosRed,
                        size: 20,
                      ),
                      onPressed: () async {
                        await _service.deleteSafePlace(place.id);
                        ref.invalidate(safePlacesProvider);
                      },
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  IconData _getIconData(String icon) {
    switch (icon) {
      case 'school':
        return Icons.school_rounded;
      case 'work':
        return Icons.business_rounded;
      case 'gym':
        return Icons.fitness_center_rounded;
      case 'home':
      default:
        return Icons.home_rounded;
    }
  }
}
