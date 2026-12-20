import 'dart:async';
import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import '../../../core/services/supabase_service.dart';

class DeviceStatusService {
  static final DeviceStatusService instance = DeviceStatusService._internal();
  DeviceStatusService._internal();

  final Battery _battery = Battery();
  final Connectivity _connectivity = Connectivity();

  StreamSubscription<BatteryState>? _batteryStateSub;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _periodicBatteryTimer;
  Timer? _debounceTimer;

  int _lastBatteryLevel = -1;
  bool _lastIsCharging = false;
  String _lastNetworkStatus = 'unknown';
  bool _isSharingPaused = false;
  bool _isMonitoring = false;
  DateTime _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> startMonitoring() async {
    if (_isMonitoring) {
      await syncNowOnce();
      return;
    }
    _isMonitoring = true;
    // 1. Initial State Read
    await _readInitialState();

    // 2. Listen to Battery State (Charging / Unplugged)
    _batteryStateSub = _battery.onBatteryStateChanged.listen((state) {
      final isCharging = state == BatteryState.charging || state == BatteryState.full;
      if (isCharging != _lastIsCharging) {
        _lastIsCharging = isCharging;
        _triggerReport(immediate: true);
      }
    });

    // 3. Listen to Network Connectivity
    _connectivitySub = _connectivity.onConnectivityChanged.listen((results) {
      final status = _parseConnectivity(results);
      if (status != _lastNetworkStatus) {
        _lastNetworkStatus = status;
        _triggerReport(immediate: true);
      }
    });

    // 4. Periodic Battery Check (Every 15s to detect level changes)
    _periodicBatteryTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      try {
        final currentLevel = await _battery.batteryLevel;
        if (currentLevel != _lastBatteryLevel) {
          _lastBatteryLevel = currentLevel;
          _triggerReport(immediate: false); // Debounced
        }
      } catch (e) {
        debugPrint('Error reading battery: $e');
      }
    });
  }

  Future<({int batteryLevel, bool isCharging})> syncNowOnce() async {
    try {
      _lastBatteryLevel = await _battery.batteryLevel;
      final state = await _battery.batteryState;
      _lastIsCharging = state == BatteryState.charging || state == BatteryState.full;
      final results = await _connectivity.checkConnectivity();
      _lastNetworkStatus = _parseConnectivity(results);
      await _sendReport();
    } catch (e) {
      debugPrint('Error syncing live battery status: $e');
    }
    return (
      batteryLevel: _lastBatteryLevel < 0 ? 100 : _lastBatteryLevel,
      isCharging: _lastIsCharging,
    );
  }

  Future<void> _readInitialState() async {
    await syncNowOnce();
  }

  String _parseConnectivity(List<ConnectivityResult> results) {
    if (results.isEmpty || results.contains(ConnectivityResult.none)) {
      return 'offline';
    }
    if (results.contains(ConnectivityResult.wifi)) {
      return 'wifi';
    }
    if (results.contains(ConnectivityResult.mobile)) {
      return 'cellular';
    }
    return 'online';
  }

  void setSharingPaused(bool paused) {
    if (_isSharingPaused != paused) {
      _isSharingPaused = paused;
      _triggerReport(immediate: true);
    }
  }

  void _triggerReport({required bool immediate}) {
    final now = DateTime.now();
    final elapsed = now.difference(_lastSentAt).inSeconds;

    if (immediate || elapsed >= 30) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _sendReport();
    } else {
      // Debounce to respect the 30-second cap
      if (_debounceTimer == null) {
        final remaining = 30 - elapsed;
        _debounceTimer = Timer(Duration(seconds: remaining), () {
          _sendReport();
          _debounceTimer = null;
        });
      }
    }
  }

  Future<void> _sendReport() async {
    final uid = SupabaseService.currentUserId;
    if (uid == null) return;

    try {
      final payload = {
        'user_id': uid,
        'battery_level': _lastBatteryLevel < 0 ? 100 : _lastBatteryLevel,
        'is_charging': _lastIsCharging,
        'network_status': _lastNetworkStatus,
        'sharing_paused': _isSharingPaused,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      await SupabaseService.client
          .from('device_status')
          .upsert(payload);

      _lastSentAt = DateTime.now();
      debugPrint('Device status updated: Battery $_lastBatteryLevel%, Net $_lastNetworkStatus');
    } catch (e) {
      debugPrint('Failed to send device status report: $e');
    }
  }

  void dispose() {
    _isMonitoring = false;
    _batteryStateSub?.cancel();
    _connectivitySub?.cancel();
    _periodicBatteryTimer?.cancel();
    _debounceTimer?.cancel();
  }
}

