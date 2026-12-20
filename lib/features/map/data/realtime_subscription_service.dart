import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';

enum RealtimeConnectionStatus { live, reconnecting, offline }

class RealtimeSubscriptionService {
  final SupabaseClient? _clientOverride;
  RealtimeChannel? _familyChannel;

  final _statusController =
      StreamController<RealtimeConnectionStatus>.broadcast();
  Stream<RealtimeConnectionStatus> get statusStream => _statusController.stream;
  RealtimeConnectionStatus _currentStatus = RealtimeConnectionStatus.offline;
  RealtimeConnectionStatus get currentStatus => _currentStatus;

  // Callbacks for data updates
  void Function(Map<String, dynamic>)? onLocationChanged;
  void Function(Map<String, dynamic>)? onDeviceStatusChanged;
  void Function(Map<String, dynamic>)? onProfileChanged;

  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  RealtimeSubscriptionService({SupabaseClient? client})
      : _clientOverride = client ?? SupabaseService.clientOrNull;

  SupabaseClient? get _client => _clientOverride ?? SupabaseService.clientOrNull;

  Future<void> subscribeToFamilyChannel(String familyId) async {
    await unsubscribe();
    final client = _client;
    if (client == null) {
      _updateStatus(RealtimeConnectionStatus.offline);
      return;
    }
    _updateStatus(RealtimeConnectionStatus.reconnecting);

    try {
      _familyChannel = client.channel('family_realtime_$familyId');

      // 1. Listen to latest_location updates
      _familyChannel!.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'latest_location',
        callback: (payload) {
          debugPrint('Realtime: latest_location update received');
          final record = payload.newRecord;
          if (record.isNotEmpty) {
            onLocationChanged?.call(record);
          }
        },
      );

      // 2. Listen to device_status updates
      _familyChannel!.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'device_status',
        callback: (payload) {
          debugPrint('Realtime: device_status update received');
          final record = payload.newRecord;
          if (record.isNotEmpty) {
            onDeviceStatusChanged?.call(record);
          }
        },
      );

      // 3. Listen to profiles updates
      _familyChannel!.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'profiles',
        callback: (payload) {
          debugPrint('Realtime: profile update received');
          final record = payload.newRecord;
          if (record.isNotEmpty) {
            onProfileChanged?.call(record);
          }
        },
      );

      // 4. Subscribe and monitor connection lifecycle
      _familyChannel!.subscribe((status, [error]) {
        debugPrint('Supabase Realtime Channel status: $status (error: $error)');
        switch (status) {
          case RealtimeSubscribeStatus.subscribed:
            _reconnectAttempts = 0;
            _reconnectTimer?.cancel();
            _updateStatus(RealtimeConnectionStatus.live);
            break;
          case RealtimeSubscribeStatus.timedOut:
          case RealtimeSubscribeStatus.channelError:
            _updateStatus(RealtimeConnectionStatus.reconnecting);
            _scheduleReconnect(familyId);
            break;
          case RealtimeSubscribeStatus.closed:
            _updateStatus(RealtimeConnectionStatus.offline);
            break;
        }
      });
    } catch (e) {
      debugPrint('Error subscribing to family realtime: $e');
      _updateStatus(RealtimeConnectionStatus.reconnecting);
      _scheduleReconnect(familyId);
    }
  }

  void _scheduleReconnect(String familyId) {
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySeconds = (_reconnectAttempts * 3).clamp(3, 30);
    debugPrint('Scheduling realtime reconnect in $delaySeconds seconds (attempt $_reconnectAttempts)');

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      subscribeToFamilyChannel(familyId);
    });
  }

  void _updateStatus(RealtimeConnectionStatus status) {
    if (_currentStatus != status) {
      _currentStatus = status;
      _statusController.add(status);
    }
  }

  Future<void> unsubscribe() async {
    _reconnectTimer?.cancel();
    final client = _client;
    if (_familyChannel != null && client != null) {
      await client.removeChannel(_familyChannel!);
      _familyChannel = null;
    } else {
      _familyChannel = null;
    }
    _updateStatus(RealtimeConnectionStatus.offline);
  }

  void dispose() {
    _reconnectTimer?.cancel();
    unsubscribe();
    _statusController.close();
  }
}

