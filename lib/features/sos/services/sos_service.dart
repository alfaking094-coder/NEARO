import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/services/supabase_service.dart';
import '../domain/models/emergency_contact_model.dart';
import '../domain/models/sos_alert_model.dart';

class SosService {
  final SupabaseClient? _clientOverride;
  RealtimeChannel? _sosChannel;

  SosService({SupabaseClient? client})
      : _clientOverride = client ?? SupabaseService.clientOrNull;

  SupabaseClient? get _maybeClient => _clientOverride ?? SupabaseService.clientOrNull;

  SupabaseClient get _client {
    final c = _maybeClient;
    if (c == null) {
      throw StateError('Supabase backend is not configured yet.');
    }
    return c;
  }

  /// Trigger a new SOS panic alert (first closing any stale active alert in the family)
  Future<SosAlertModel> triggerSos({
    required String familyId,
    required double lat,
    required double lng,
  }) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw Exception('User not authenticated');

    final nowIso = DateTime.now().toUtc().toIso8601String();
    try {
      await _client
          .from('sos_alerts')
          .update({'active': false, 'resolved_at': nowIso})
          .eq('family_id', familyId)
          .eq('active', true);
    } catch (_) {}

    final payload = {
      'user_id': uid,
      'family_id': familyId,
      'lat': lat,
      'lng': lng,
      'active': true,
      'created_at': nowIso,
    };

    final response = await _client
        .from('sos_alerts')
        .insert(payload)
        .select()
        .single();

    return SosAlertModel.fromJson(response);
  }

  /// Resolve active SOS alerts via atomic RPC, with direct table update fallback.
  Future<void> resolveSos(String alertId, {String? familyId}) async {
    try {
      await _client.rpc<dynamic>('resolve_sos_alert', params: {
        'alert_id': alertId,
      });
    } catch (rpcErr) {
      debugPrint('resolve_sos_alert RPC fallback triggered: $rpcErr');
      final nowIso = DateTime.now().toUtc().toIso8601String();
      if (familyId != null && familyId.isNotEmpty) {
        await _client
            .from('sos_alerts')
            .update({'active': false, 'resolved_at': nowIso})
            .eq('family_id', familyId)
            .eq('active', true);
      } else {
        await _client
            .from('sos_alerts')
            .update({'active': false, 'resolved_at': nowIso})
            .eq('id', alertId);
      }
    }
  }

  /// Fetch the latest recent active SOS for a family (ignoring alerts > 3h old).
  Future<SosAlertModel?> getActiveSos(String familyId) async {
    final client = _maybeClient;
    if (client == null) return null;
    try {
      final threeHoursAgo =
          DateTime.now().toUtc().subtract(const Duration(hours: 3)).toIso8601String();
      final response = await client
          .from('sos_alerts')
          .select()
          .eq('family_id', familyId)
          .eq('active', true)
          .gte('created_at', threeHoursAgo)
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();

      if (response == null) return null;

      String? senderName;
      final userId = response['user_id'] as String?;
      if (userId != null && userId.isNotEmpty) {
        try {
          final profile = await client
              .from('profiles')
              .select('name')
              .eq('id', userId)
              .maybeSingle();
          senderName = profile?['name'] as String?;
        } catch (e) {
          debugPrint('Optional SOS sender profile lookup failed: $e');
        }
      }

      return SosAlertModel.fromJson(response, senderName: senderName);
    } catch (e) {
      debugPrint('Error fetching active SOS: $e');
      return null;
    }
  }

  /// Deep Link to device turn-by-turn navigation app with web directions fallback
  static Future<bool> launchNavigation(double lat, double lng) async {
    // 1. Try Android Native Navigation Intent
    final nativeUri = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
    try {
      if (await canLaunchUrl(nativeUri)) {
        return await launchUrl(nativeUri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('Native navigation intent failed, trying web fallback: $e');
    }

    // 2. Fallback to Google Maps Universal Directions URL
    final webUri = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');
    if (await canLaunchUrl(webUri)) {
      return await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }

    return false;
  }

  /// Make a direct phone call via device dialer
  static Future<bool> makePhoneCall(String phoneNumber) async {
    final clean = phoneNumber.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri.parse('tel:$clean');
    try {
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri);
      }
    } catch (e) {
      debugPrint('Failed to open phone dialer: $e');
    }
    return false;
  }

  /// Get emergency contacts for a user (up to 4)
  Future<List<EmergencyContactModel>> getEmergencyContacts(String userId) async {
    final client = _maybeClient;
    if (client == null) return [];
    try {
      final data = await client
          .from('emergency_contacts')
          .select()
          .eq('user_id', userId)
          .order('created_at', ascending: true);

      return (data as List)
          .map((m) => EmergencyContactModel.fromJson(m as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('Error getting emergency contacts: $e');
      return [];
    }
  }

  /// Add emergency contact (Strict limit: max 4 contacts per user)
  Future<EmergencyContactModel> addEmergencyContact({
    required String name,
    required String phoneNumber,
  }) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw Exception('Not authenticated');

    final existing = await getEmergencyContacts(uid);
    if (existing.length >= 4) {
      throw Exception('Maximum of 4 emergency contacts allowed.');
    }

    final data = await _client
        .from('emergency_contacts')
        .insert({
          'user_id': uid,
          'name': name.trim(),
          'phone_number': phoneNumber.trim(),
        })
        .select()
        .single();

    return EmergencyContactModel.fromJson(data);
  }

  /// Delete emergency contact
  Future<void> deleteEmergencyContact(String contactId) async {
    await _client.from('emergency_contacts').delete().eq('id', contactId);
  }

  /// Subscribe to Realtime changes on `sos_alerts`
  void subscribeToSosAlerts({
    required String familyId,
    required void Function(SosAlertModel?) onAlertChanged,
  }) {
    final client = _maybeClient;
    if (client == null) return;
    _sosChannel?.unsubscribe();
    _sosChannel = client.channel('family_sos_$familyId');

    _sosChannel!.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'sos_alerts',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'family_id',
        value: familyId,
      ),
      callback: (payload) async {
        debugPrint('Realtime SOS event received: ${payload.eventType}');
        final newRecord = payload.newRecord;
        if (payload.eventType == PostgresChangeEvent.delete ||
            newRecord['active'] == false) {
          onAlertChanged(null);
          return;
        }
        final activeAlert = await getActiveSos(familyId);
        if (activeAlert != null) {
          onAlertChanged(activeAlert);
        }
      },
    );

    _sosChannel!.subscribe();
  }

  void dispose() {
    _sosChannel?.unsubscribe();
  }
}

