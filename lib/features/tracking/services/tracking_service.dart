import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import '../../../core/services/supabase_service.dart';
import '../data/offline_location_db.dart';
import '../domain/models/location_point.dart';
import 'device_status_service.dart';
import 'virtual_location_service.dart';

@pragma('vm:entry-point')
void startForegroundTrackingCallback() {
  FlutterForegroundTask.setTaskHandler(LocationTaskHandler());
}

class LocationTaskHandler extends TaskHandler {
  DateTime _lastHistoryWrite = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastBackgroundCheck = DateTime.fromMillisecondsSinceEpoch(0);
  Position? _lastHistoryPosition;
  bool _isPaused = false;

  static const Duration _backgroundInterval = Duration(minutes: 12);

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint('Quiet Foreground Location Task Started (12-minute interval)');
    await _ensureBackgroundSupabase();
    await _captureQuietLocation(force: true);
  }

  Future<void> _ensureBackgroundSupabase() async {
    if (SupabaseService.isInitialized) return;
    try {
      WidgetsFlutterBinding.ensureInitialized();
      await SupabaseService.initialize();
    } catch (e) {
      debugPrint('Background Supabase init warning: $e');
    }
  }

  Future<void> _captureQuietLocation({bool force = false}) async {
    if (_isPaused) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastBackgroundCheck) < const Duration(minutes: 10)) {
      await _syncOfflineQueue();
      return;
    }

    try {
      final virtual = await VirtualLocationService.instance.loadActiveOverride();
      if (virtual != null) {
        _lastBackgroundCheck = now;
        await _processNewPosition(
          Position(
            latitude: virtual.lat,
            longitude: virtual.lng,
            timestamp: now,
            accuracy: 8.0,
            altitude: 0.0,
            altitudeAccuracy: 0.0,
            heading: 0.0,
            headingAccuracy: 0.0,
            speed: 0.0,
            speedAccuracy: 0.0,
          ),
        );
        return;
      }

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;

      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 10),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }
      if (pos != null) {
        _lastBackgroundCheck = now;
        await _processNewPosition(pos);
      }
    } catch (e) {
      debugPrint('Quiet background location capture error: $e');
    }
  }

  Future<void> _processNewPosition(Position position) async {
    await _ensureBackgroundSupabase();
    final uid = SupabaseService.currentUserId;
    if (uid == null) return;

    final now = DateTime.now();
    final point = LocationPoint(
      userId: uid,
      lat: position.latitude,
      lng: position.longitude,
      speed: position.speed < 0 ? 0 : position.speed,
      heading: position.heading < 0 ? 0 : position.heading,
      accuracy: position.accuracy,
      recordedAt: now,
    );

    // 1. Adaptive logic check: Determine if history write is needed
    // History is written only every ~2 min (120s) OR after >= 50m displacement
    bool shouldWriteHistory = false;
    final secondsSinceHistory = now.difference(_lastHistoryWrite).inSeconds;

    if (_lastHistoryPosition == null || secondsSinceHistory >= 120) {
      shouldWriteHistory = true;
    } else {
      final distance = Geolocator.distanceBetween(
        _lastHistoryPosition!.latitude,
        _lastHistoryPosition!.longitude,
        position.latitude,
        position.longitude,
      );
      if (distance >= 50.0) {
        shouldWriteHistory = true;
      }
    }

    // 2. Publish to Supabase or Store in Offline SQLite
    try {
      // Upsert latest_location for live map pin
      await SupabaseService.client
          .from('latest_location')
          .upsert(point.toSupabaseLatest());

      // Write location_history if interval or distance threshold met
      if (shouldWriteHistory) {
        await SupabaseService.client
            .from('location_history')
            .insert(point.toSupabaseHistory());
        _lastHistoryWrite = now;
        _lastHistoryPosition = position;
      }

      // Check and flush offline queue since online connection is active
      await _syncOfflineQueue();
      await DeviceStatusService.instance.syncNowOnce();
    } catch (e) {
      debugPrint('Network error uploading location. Storing to offline SQLite: $e');
      // Store in SQLite queue for later synchronization
      await OfflineLocationDb.instance.insertLocation(point);
      if (shouldWriteHistory) {
        final historyPoint = LocationPoint(
          userId: point.userId,
          lat: point.lat,
          lng: point.lng,
          speed: point.speed,
          heading: point.heading,
          accuracy: point.accuracy,
          recordedAt: point.recordedAt,
          isHistory: true,
        );
        await OfflineLocationDb.instance.insertLocation(historyPoint);
        _lastHistoryWrite = now;
        _lastHistoryPosition = position;
      }
    }

    // Keep foreground notification quiet: do not call updateService on every tick
    // so Android does not repeatedly pop up heads-up banners.
  }

  Future<void> _syncOfflineQueue() async {
    final pending = await OfflineLocationDb.instance.getPendingLocations(limit: 50);
    if (pending.isEmpty) return;

    final syncedIds = <int>[];
    for (final point in pending) {
      try {
        if (point.isHistory) {
          await SupabaseService.client
              .from('location_history')
              .insert(point.toSupabaseHistory());
        } else {
          await SupabaseService.client
              .from('latest_location')
              .upsert(point.toSupabaseLatest());
        }
        if (point.id != null) syncedIds.add(point.id!);
      } catch (e) {
        debugPrint('Could not sync offline point id ${point.id}: $e');
        break; // Stop loop if network dropped again
      }
    }

    if (syncedIds.isNotEmpty) {
      await OfflineLocationDb.instance.deleteLocations(syncedIds);
      debugPrint('Synced ${syncedIds.length} offline location records to Supabase');
    }
  }

  @override
  Future<void> onRepeatEvent(DateTime timestamp) async {
    // Runs quietly every 12 minutes (within 10-15 min interval) without heads-up popups
    await _ensureBackgroundSupabase();
    await _captureQuietLocation();
    await _syncOfflineQueue();
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {
    debugPrint('Foreground Location Task Destroyed');
  }

  @override
  void onReceiveData(Object data) {
    if (data is Map<String, dynamic>) {
      final action = data['action'] as String?;
      if (action == 'pause') {
        _isPaused = true;
        FlutterForegroundTask.updateService(
          notificationTitle: 'Location Sharing Paused',
          notificationText: 'Family members cannot view your current coordinates',
        );
      } else if (action == 'resume') {
        _isPaused = false;
        FlutterForegroundTask.updateService(
          notificationTitle: 'Nearo Active',
          notificationText: 'Quietly checks location every 12 min',
        );
      } else if (action == 'sync') {
        _captureQuietLocation(force: true);
      }
    }
  }

  @override
  void onNotificationButtonPressed(String id) {}

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp('/');
  }
}

class TrackingService {
  static final TrackingService instance = TrackingService._internal();
  TrackingService._internal();

  bool _isServiceRunning = false;
  bool _isSharingPaused = false;

  bool get isRunning => _isServiceRunning;
  bool get isPaused => _isSharingPaused;

  Future<void> init() async {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'family_location_silent_v2',
        channelName: 'Nearo Quiet Sync',
        channelDescription: 'Silent low-priority foreground service checking location every 12 minutes',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        playSound: false,
        enableVibration: false,
        showWhen: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        // Quiet periodic check every 12 minutes (720,000 ms) instead of every-second alerts
        eventAction: ForegroundTaskEventAction.repeat(LocationTaskHandler._backgroundInterval.inMilliseconds),
        autoRunOnBoot: true, // Auto-restart after reboot
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  Future<bool> startTracking() async {
    if (await FlutterForegroundTask.isRunningService) {
      _isServiceRunning = true;
      return true;
    }

    final req = await FlutterForegroundTask.startService(
      serviceId: 256,
      notificationTitle: 'Nearo Active',
      notificationText: 'Quietly checks location every 12 min',
      callback: startForegroundTrackingCallback,
    );

    _isServiceRunning = req is ServiceRequestSuccess;
    // Start battery & connectivity status monitoring
    await DeviceStatusService.instance.startMonitoring();

    return _isServiceRunning;
  }

  Future<bool> stopTracking() async {
    final req = await FlutterForegroundTask.stopService();
    _isServiceRunning = req is! ServiceRequestSuccess;
    DeviceStatusService.instance.dispose();
    return !_isServiceRunning;
  }

  Future<void> togglePauseSharing() async {
    _isSharingPaused = !_isSharingPaused;
    DeviceStatusService.instance.setSharingPaused(_isSharingPaused);

    FlutterForegroundTask.sendDataToTask({
      'action': _isSharingPaused ? 'pause' : 'resume',
    });
  }

  Future<void> triggerOfflineSync() async {
    FlutterForegroundTask.sendDataToTask({'action': 'sync'});
  }
}

