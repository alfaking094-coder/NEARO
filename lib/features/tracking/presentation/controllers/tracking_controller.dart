import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/offline_location_db.dart';
import '../../services/tracking_service.dart';

class TrackingState {
  final bool isRunning;
  final bool isPaused;
  final int pendingOfflineCount;

  const TrackingState({
    required this.isRunning,
    required this.isPaused,
    required this.pendingOfflineCount,
  });

  TrackingState copyWith({
    bool? isRunning,
    bool? isPaused,
    int? pendingOfflineCount,
  }) {
    return TrackingState(
      isRunning: isRunning ?? this.isRunning,
      isPaused: isPaused ?? this.isPaused,
      pendingOfflineCount: pendingOfflineCount ?? this.pendingOfflineCount,
    );
  }
}

final trackingControllerProvider =
    StateNotifierProvider<TrackingController, TrackingState>((ref) {
  return TrackingController();
});

class TrackingController extends StateNotifier<TrackingState> {
  TrackingController()
      : super(const TrackingState(
          isRunning: false,
          isPaused: false,
          pendingOfflineCount: 0,
        )) {
    _init();
  }

  Future<void> _init() async {
    await TrackingService.instance.init();
    await refreshOfflineCount();
    state = state.copyWith(
      isRunning: TrackingService.instance.isRunning,
      isPaused: TrackingService.instance.isPaused,
    );
  }

  Future<void> refreshOfflineCount() async {
    final count = await OfflineLocationDb.instance.getPendingCount();
    state = state.copyWith(pendingOfflineCount: count);
  }

  Future<bool> startTracking() async {
    final success = await TrackingService.instance.startTracking();
    state = state.copyWith(
      isRunning: success,
      isPaused: false,
    );
    await refreshOfflineCount();
    return success;
  }

  Future<void> stopTracking() async {
    await TrackingService.instance.stopTracking();
    state = state.copyWith(isRunning: false);
  }

  Future<void> togglePauseSharing() async {
    await TrackingService.instance.togglePauseSharing();
    state = state.copyWith(
      isPaused: TrackingService.instance.isPaused,
    );
  }

  Future<void> syncOfflineQueue() async {
    await TrackingService.instance.triggerOfflineSync();
    await Future<void>.delayed(const Duration(seconds: 1));
    await refreshOfflineCount();
  }
}

