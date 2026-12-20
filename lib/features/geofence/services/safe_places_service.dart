import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/services/supabase_service.dart';
import '../domain/models/safe_place_model.dart';

class SafePlacesService {
  final SupabaseClient? _clientOverride;

  SafePlacesService({SupabaseClient? client})
      : _clientOverride = client ?? SupabaseService.clientOrNull;

  SupabaseClient? get _maybeClient => _clientOverride ?? SupabaseService.clientOrNull;

  SupabaseClient get _client {
    final c = _maybeClient;
    if (c == null) {
      throw StateError('Supabase backend is not configured yet.');
    }
    return c;
  }

  /// Fetch all safe places for a family
  Future<List<SafePlaceModel>> getSafePlaces(String familyId) async {
    final client = _maybeClient;
    if (client == null) return [];
    try {
      final response = await client
          .from('safe_places')
          .select()
          .eq('family_id', familyId)
          .order('created_at', ascending: true);

      return (response as List<dynamic>)
          .map((item) => SafePlaceModel.fromJson(item as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('Error loading safe places: $e');
      return [];
    }
  }

  /// Create a new geofenced safe place
  Future<SafePlaceModel?> addSafePlace({
    required String familyId,
    required String name,
    String icon = 'home',
    required double latitude,
    required double longitude,
    double radiusMeters = 150.0,
  }) async {
    try {
      final uid = SupabaseService.currentUserId;
      final cleanIcon = const {'home', 'school', 'work', 'gym', 'custom'}
              .contains(icon)
          ? icon
          : 'custom';
      final payload = <String, dynamic>{
        'family_id': familyId,
        'name': name.trim(),
        'icon': cleanIcon,
        'latitude': latitude,
        'longitude': longitude,
        'radius_meters': radiusMeters.clamp(50.0, 2000.0),
        if (uid != null) 'created_by': uid,
      };
      final response = await _client
          .from('safe_places')
          .insert(payload)
          .select()
          .single();

      return SafePlaceModel.fromJson(response);
    } on PostgrestException catch (e) {
      debugPrint('Error creating safe place: ${e.message}');
      throw Exception(e.message);
    } catch (e) {
      debugPrint('Error creating safe place: $e');
      rethrow;
    }
  }

  /// Delete a safe place
  Future<void> deleteSafePlace(String id) async {
    try {
      await _client.from('safe_places').delete().eq('id', id);
    } catch (e) {
      debugPrint('Error deleting safe place: $e');
      rethrow;
    }
  }

  /// Check which safe place encloses a given coordinate, if any
  static SafePlaceModel? findEnclosingPlace(List<SafePlaceModel> places, double lat, double lng) {
    for (final place in places) {
      if (place.contains(lat, lng)) {
        return place;
      }
    }
    return null;
  }
}

