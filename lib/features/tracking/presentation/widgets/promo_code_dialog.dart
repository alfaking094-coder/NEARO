import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../map/data/mappls_service.dart';
import '../../../map/presentation/controllers/map_controller.dart';
import '../../services/virtual_location_service.dart';
import '../screens/ghost_location_picker_screen.dart';

/// Opens the Promo Code Easter-Egg sheet.
/// Once unlocked, the user can place their own shared pin anywhere until they tap "Over".
Future<void> showPromoCodeSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  await VirtualLocationService.instance.loadActiveOverride();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      side: BorderSide(color: AppTheme.surfaceBorder),
    ),
    builder: (ctx) => _PromoCodeSheetBody(parentRef: ref),
  );
}

class _PromoCodeSheetBody extends ConsumerStatefulWidget {
  final WidgetRef parentRef;
  const _PromoCodeSheetBody({required this.parentRef});

  @override
  ConsumerState<_PromoCodeSheetBody> createState() =>
      _PromoCodeSheetBodyState();
}

class _PromoCodeSheetBodyState extends ConsumerState<_PromoCodeSheetBody> {
  final _codeController = TextEditingController();
  final _searchController = TextEditingController();
  final _labelController = TextEditingController();
  final _latController = TextEditingController();
  final _lngController = TextEditingController();

  bool _unlocked = false;
  bool _showPicker = false;
  bool _isLocating = false;
  bool _isSearching = false;
  bool _isSaving = false;
  double? _realGpsLat;
  double? _realGpsLng;
  String? _error;
  List<MapplsPlaceResult> _results = const [];

  @override
  void initState() {
    super.initState();
    final active = VirtualLocationService.instance.activeOverrideNotifier.value;
    if (active != null) {
      _unlocked = true;
      _labelController.text = active.label;
      _latController.text = active.lat.toStringAsFixed(6);
      _lngController.text = active.lng.toStringAsFixed(6);
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _searchController.dispose();
    _labelController.dispose();
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  void _verifyCode() {
    final code = _codeController.text.trim();
    if (!VirtualLocationService.isValidPromoCode(code)) {
      setState(() => _error = 'Invalid or expired promo code.');
      return;
    }
    setState(() {
      _unlocked = true;
      _showPicker = true;
      _error = null;
    });
    if (_latController.text.trim().isEmpty ||
        _lngController.text.trim().isEmpty) {
      unawaited(_detectRealLocation(fillFields: true));
    }
  }

  /// Always queries real physical hardware GPS, bypassing any active ghost override.
  Future<void> _detectRealLocation({bool fillFields = true}) async {
    if (mounted) {
      setState(() {
        _isLocating = true;
        _error = null;
      });
    }
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          setState(() {
            _isLocating = false;
            _error = 'Turn on device GPS to detect your real location.';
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
            _isLocating = false;
            _error = 'Allow location permission to detect your real location.';
          });
        }
        return;
      }

      Position? pos = await Geolocator.getLastKnownPosition();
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
          _isLocating = false;
          _error =
              'Could not get a GPS fix. Use Pick on Map or search a place.';
        });
        return;
      }

      _realGpsLat = pos.latitude;
      _realGpsLng = pos.longitude;

      if (fillFields) {
        _latController.text = pos.latitude.toStringAsFixed(6);
        _lngController.text = pos.longitude.toStringAsFixed(6);
        try {
          final rev = await ref.read(mapplsServiceProvider).reverseGeocode(
                lat: pos.latitude,
                lon: pos.longitude,
                memberCacheKey:
                    'ghost_self_${pos.latitude.toStringAsFixed(4)}_${pos.longitude.toStringAsFixed(4)}',
                force: false,
              );
          if (mounted) {
            _labelController.text =
                (rev != null && rev.title.trim().isNotEmpty)
                    ? rev.title
                    : 'My Current Location';
          }
        } catch (_) {
          if (mounted && _labelController.text.trim().isEmpty) {
            _labelController.text = 'My Current Location';
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _isLocating = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLocating = false;
        _error = 'Could not detect real location: $e';
      });
    }
  }

  Future<void> _openMapPicker() async {
    final hadActiveOverride =
        VirtualLocationService.instance.activeOverrideNotifier.value != null;
    final parsedLat = double.tryParse(_latController.text.trim());
    final parsedLng = double.tryParse(_lngController.text.trim());
    final active = VirtualLocationService.instance.activeOverrideNotifier.value;

    final saved = await Navigator.of(context).push<VirtualLocationOverride>(
      MaterialPageRoute(
        builder: (_) => GhostLocationPickerScreen(
          initialLat: parsedLat ?? active?.lat ?? _realGpsLat,
          initialLng: parsedLng ?? active?.lng ?? _realGpsLng,
          initialLabel: _labelController.text.trim().isNotEmpty
              ? _labelController.text.trim()
              : active?.label,
        ),
      ),
    );
    if (!mounted) return;

    if (saved != null) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Location set to ${saved.label} until you tap Over.'),
          backgroundColor: AppTheme.copper,
        ),
      );
      return;
    }

    // If user tapped "Over" inside the map picker, close the sheet cleanly.
    final nowActive =
        VirtualLocationService.instance.activeOverrideNotifier.value != null;
    if (hadActiveOverride && !nowActive) {
      Navigator.pop(context);
    } else {
      setState(() {});
    }
  }

  Future<void> _searchPlaces() async {
    final query = _searchController.text.trim();
    if (query.length < 2) {
      setState(() => _error = 'Type at least 2 characters to search.');
      return;
    }
    setState(() {
      _isSearching = true;
      _error = null;
    });
    try {
      final active =
          VirtualLocationService.instance.activeOverrideNotifier.value;
      final biasLat = _realGpsLat ??
          double.tryParse(_latController.text.trim()) ??
          active?.lat;
      final biasLon = _realGpsLng ??
          double.tryParse(_lngController.text.trim()) ??
          active?.lng;
      final hits = await ref.read(mapplsServiceProvider).searchPlaces(
            query,
            biasLat: biasLat,
            biasLon: biasLon,
            limit: 8,
          );
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _results = hits;
        if (hits.isEmpty) {
          _error = 'No matching places found — tap Pick on Map to place a pin.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _error = 'Search failed: $e';
      });
    }
  }

  Future<void> _applyVirtualLocation() async {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      setState(() => _error = 'Pick a place or enter valid Latitude/Longitude.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      final label = _labelController.text.trim().isNotEmpty
          ? _labelController.text.trim()
          : 'Custom Location';
      await VirtualLocationService.instance.setOverride(
        lat: lat,
        lng: lng,
        label: label,
      );
      try {
        await ref
            .read(familyMapControllerProvider.notifier)
            .publishCurrentDeviceLocation(requestPermission: false);
      } catch (_) {}
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Location set to $label until you tap Over.'),
          backgroundColor: AppTheme.copper,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _error = 'Could not apply location: $e';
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
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Over — live GPS location restored.'),
        backgroundColor: AppTheme.successGreen,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = VirtualLocationService.instance.activeOverrideNotifier.value;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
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
            Row(
              children: [
                Icon(
                  _unlocked
                      ? Icons.where_to_vote_rounded
                      : Icons.confirmation_number_outlined,
                  color: AppTheme.copperLight,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Text(
                  _unlocked ? 'Promo Mode Active' : 'Redeem Promo Code',
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (!_unlocked) ...[
              const Text(
                'Enter your promo code below to unlock special account options.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              AppTextField(
                controller: _codeController,
                label: 'Promo Code',
                hint: 'Enter code',
                prefixIcon: Icons.vpn_key_outlined,
                onSubmitted: (_) => _verifyCode(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(color: AppTheme.sosRed, fontSize: 12),
                ),
              ],
              const SizedBox(height: 16),
              AppButton(
                text: 'Apply Code',
                icon: Icons.check_circle_outline_rounded,
                height: 46,
                onPressed: _verifyCode,
              ),
            ] else ...[
              if (active != null && !_showPicker) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppTheme.copper.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        active.label,
                        style: const TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${active.lat.toStringAsFixed(5)}, ${active.lng.toStringAsFixed(5)}',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Your shared pin stays at this spot until you tap Over.',
                        style: TextStyle(
                          color: AppTheme.copperLight,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                AppButton(
                  text: 'Pick on Map (Search or Drag Pin)',
                  icon: Icons.map_rounded,
                  height: 46,
                  onPressed: _openMapPicker,
                ),
                const SizedBox(height: 10),
                AppButton(
                  text: 'Over (Return to Real GPS)',
                  icon: Icons.stop_circle_outlined,
                  variant: ButtonVariant.danger,
                  height: 48,
                  isLoading: _isSaving,
                  onPressed: _endOverride,
                ),
                const SizedBox(height: 10),
                AppButton(
                  text: 'Enter Coordinates / Search',
                  icon: Icons.edit_location_alt_rounded,
                  variant: ButtonVariant.secondary,
                  height: 44,
                  onPressed: () => setState(() => _showPicker = true),
                ),
              ] else ...[
                const Text(
                  'Search a place, detect your real GPS, or open the map to drag the pin anywhere. It stays until you tap Over.',
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 12),
                AppButton(
                  text: 'Pick on Map (Search or Drag Pin)',
                  icon: Icons.map_rounded,
                  height: 48,
                  onPressed: _openMapPicker,
                ),
                const SizedBox(height: 8),
                AppButton(
                  text: _isLocating
                      ? 'Detecting Real GPS...'
                      : 'Use My Real Location',
                  icon: Icons.my_location_rounded,
                  variant: ButtonVariant.secondary,
                  height: 42,
                  isLoading: _isLocating,
                  onPressed: () => _detectRealLocation(fillFields: true),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: AppTextField(
                        controller: _searchController,
                        label: 'Search Any Place',
                        hint: 'City, landmark, street...',
                        prefixIcon: Icons.search_rounded,
                        onSubmitted: (_) => _searchPlaces(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _isSearching ? null : _searchPlaces,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.surfaceElevated,
                          foregroundColor: AppTheme.copperLight,
                        ),
                        child: _isSearching
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppTheme.copperLight,
                                ),
                              )
                            : const Icon(Icons.travel_explore_rounded),
                      ),
                    ),
                  ],
                ),
                if (_results.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 150),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.surfaceBorder),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _results.length,
                      separatorBuilder: (_, __) => const Divider(
                        height: 1,
                        color: AppTheme.surfaceBorder,
                      ),
                      itemBuilder: (ctx, i) {
                        final p = _results[i];
                        return ListTile(
                          dense: true,
                          title: Text(
                            p.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.textPrimary,
                              fontSize: 12.5,
                            ),
                          ),
                          subtitle: p.subtitle.isNotEmpty
                              ? Text(
                                  p.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 11,
                                  ),
                                )
                              : null,
                          trailing: p.distanceLabel != null
                              ? Text(
                                  p.distanceLabel!,
                                  style: const TextStyle(
                                    color: AppTheme.copperLight,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                )
                              : null,
                          onTap: () async {
                            try {
                              final resolved = await ref
                                  .read(mapplsServiceProvider)
                                  .resolvePlaceCoordinates(p);
                              if (!mounted) return;
                              setState(() {
                                _labelController.text = resolved.title;
                                _latController.text =
                                    resolved.lat!.toStringAsFixed(6);
                                _lngController.text =
                                    resolved.lon!.toStringAsFixed(6);
                                _results = const [];
                                _error = null;
                              });
                            } catch (e) {
                              if (mounted) {
                                setState(() => _error = e.toString());
                              }
                            }
                          },
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                AppTextField(
                  controller: _labelController,
                  label: 'Place Label',
                  hint: 'e.g., Connaught Place, Delhi',
                  prefixIcon: Icons.place_outlined,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppTextField(
                        controller: _latController,
                        label: 'Latitude',
                        hint: '28.6315',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppTextField(
                        controller: _lngController,
                        label: 'Longitude',
                        hint: '77.2167',
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(color: AppTheme.sosRed, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 16),
                AppButton(
                  text: 'Set Location',
                  icon: Icons.location_on_rounded,
                  height: 48,
                  isLoading: _isSaving,
                  onPressed: _applyVirtualLocation,
                ),
                if (active != null) ...[
                  const SizedBox(height: 8),
                  AppButton(
                    text: 'Over (Return to Real GPS)',
                    icon: Icons.stop_circle_outlined,
                    variant: ButtonVariant.danger,
                    height: 44,
                    isLoading: _isSaving,
                    onPressed: _endOverride,
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}
