import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../../../../core/services/local_alert_notification_service.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../tracking/data/offline_location_db.dart';
import '../../../tracking/domain/models/location_point.dart';
import '../../domain/models/sos_alert_model.dart';
import '../../services/sos_service.dart';

final sosServiceProvider = Provider<SosService>((ref) {
  return SosService();
});

final activeSosControllerProvider =
    StateNotifierProvider<SosNotifier, SosAlertModel?>((ref) {
  return SosNotifier(ref);
});

class SosNotifier extends StateNotifier<SosAlertModel?> {
  final Ref _ref;
  final SosService _service;
  final Set<String> _notifiedAlertIds = <String>{};
  Timer? _sosLiveLocationTimer;
  Timer? _sosPollTimer;
  String? _boundFamilyId;
  String? lastError;

  SosNotifier(this._ref)
      : _service = _ref.read(sosServiceProvider),
        super(null) {
    _ref.listen(currentFamilyProvider, (_, next) {
      final nextFamilyId = next.value?.id;
      if (nextFamilyId != _boundFamilyId) {
        unawaited(_bindFamily(nextFamilyId));
      }
    });
    _init();
  }

  Future<void> _init() async {
    final family = await _ref.read(currentFamilyProvider.future);
    await _bindFamily(family?.id);
  }

  Future<void> _bindFamily(String? familyId) async {
    _sosPollTimer?.cancel();
    _sosPollTimer = null;
    _notifiedAlertIds.clear();
    _boundFamilyId = familyId;

    if (familyId == null) {
      _stopEmergencyLiveStream();
      if (mounted) state = null;
      return;
    }

    await _syncActiveSos(familyId);

    // Listen for realtime SOS alerts
    _service.subscribeToSosAlerts(
      familyId: familyId,
      onAlertChanged: (SosAlertModel? alert) async {
        await _applyIncomingAlert(alert);
      },
    );

    // Backup poll every 15s so emergency alerts never miss on spotty mobile networks
    _sosPollTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!mounted || _boundFamilyId != familyId) return;
      await _syncActiveSos(familyId);
    });
  }

  Future<void> _syncActiveSos(String familyId) async {
    try {
      final existingAlert = await _service.getActiveSos(familyId);
      await _applyIncomingAlert(existingAlert);
    } catch (_) {}
  }

  Future<void> _applyIncomingAlert(SosAlertModel? alert) async {
    if (!mounted) return;
    if (alert == null) {
      _stopEmergencyLiveStream();
      state = null;
      return;
    }
    final dismissed =
        await OfflineLocationDb.instance.isSosAlertDismissed(alert.id);
    if (!mounted) return;
    if (!dismissed) {
      state = alert;
      _maybeNotifyPeerSos(alert);
    }
  }

  void _maybeNotifyPeerSos(SosAlertModel alert) {
    final myUid = SupabaseService.currentUserId;
    if (alert.userId == myUid) return;
    if (!_notifiedAlertIds.add(alert.id)) return;
    unawaited(
      LocalAlertNotificationService.instance.notifySosEmergency(
        alertId: alert.id,
        senderName: alert.senderName ?? 'Family Member',
        lat: alert.lat,
        lng: alert.lng,
      ),
    );
  }

  void _startEmergencyLiveStream() {
    _sosLiveLocationTimer?.cancel();
    // Automatically broadcast precise live coordinates every 15s while own SOS is active
    _sosLiveLocationTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_pushEmergencyLiveFix()),
    );
  }

  void _stopEmergencyLiveStream() {
    _sosLiveLocationTimer?.cancel();
    _sosLiveLocationTimer = null;
  }

  Future<void> _pushEmergencyLiveFix() async {
    if (!mounted || state == null || !state!.active) {
      _stopEmergencyLiveStream();
      return;
    }
    final uid = SupabaseService.currentUserId;
    if (uid == null || state!.userId != uid) {
      _stopEmergencyLiveStream();
      return;
    }
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 6),
      );
      final point = LocationPoint(
        userId: uid,
        lat: pos.latitude,
        lng: pos.longitude,
        speed: pos.speed < 0 ? 0 : pos.speed,
        heading: pos.heading < 0 ? 0 : pos.heading,
        accuracy: pos.accuracy,
        recordedAt: DateTime.now().toUtc(),
      );
      await SupabaseService.client
          .from('latest_location')
          .upsert(point.toSupabaseLatest());
    } catch (_) {}
  }

  Future<bool> triggerEmergency() async {
    lastError = null;
    try {
      final family = await _ref.read(currentFamilyProvider.future);
      if (family == null) {
        throw Exception('Join or create a family room before triggering SOS.');
      }

      // Fetch precise GPS coordinates for emergency payload
      Position position;
      try {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 5),
        );
      } catch (_) {
        position = await Geolocator.getLastKnownPosition() ??
            Position(
              latitude: 0.0,
              longitude: 0.0,
              timestamp: DateTime.now(),
              accuracy: 0.0,
              altitude: 0.0,
              altitudeAccuracy: 0.0,
              heading: 0.0,
              headingAccuracy: 0.0,
              speed: 0.0,
              speedAccuracy: 0.0,
            );
      }

      final alert = await _service.triggerSos(
        familyId: family.id,
        lat: position.latitude,
        lng: position.longitude,
      );

      state = alert;
      _startEmergencyLiveStream();
      return true;
    } catch (e) {
      lastError = e.toString().replaceFirst('Exception: ', '');
      debugPrint('Failed to trigger SOS alert: $e');
      return false;
    }
  }

  /// Hides this alert permanently for the current user (used after picking Route/Navigate)
  /// until a brand-new SOS button press creates a new alert ID.
  Future<void> dismissAlert(String alertId) async {
    _stopEmergencyLiveStream();
    await OfflineLocationDb.instance.markSosAlertDismissed(alertId);
    if (mounted) {
      state = null;
    }
  }

  Future<bool> resolveEmergency(String alertId, {String? familyId}) async {
    _stopEmergencyLiveStream();
    await OfflineLocationDb.instance.markSosAlertDismissed(alertId);
    final resolvedFamilyId = familyId ?? state?.familyId;
    if (mounted) {
      state = null;
    }
    try {
      await _service.resolveSos(alertId, familyId: resolvedFamilyId);
      return true;
    } catch (e) {
      debugPrint('Failed to resolve SOS alert on server: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _sosPollTimer?.cancel();
    _stopEmergencyLiveStream();
    _service.dispose();
    super.dispose();
  }
}

