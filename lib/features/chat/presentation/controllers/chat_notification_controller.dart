import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/services/local_alert_notification_service.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../domain/models/family_message_model.dart';
import '../../services/family_chat_service.dart';

class ChatUnreadState {
  final int unreadCount;
  final String? lastSenderName;
  final String? lastMessagePreview;
  final bool isChatOpen;

  const ChatUnreadState({
    this.unreadCount = 0,
    this.lastSenderName,
    this.lastMessagePreview,
    this.isChatOpen = false,
  });

  ChatUnreadState copyWith({
    int? unreadCount,
    String? lastSenderName,
    String? lastMessagePreview,
    bool? isChatOpen,
    bool clearPreview = false,
  }) {
    return ChatUnreadState(
      unreadCount: unreadCount ?? this.unreadCount,
      lastSenderName:
          clearPreview ? null : (lastSenderName ?? this.lastSenderName),
      lastMessagePreview:
          clearPreview ? null : (lastMessagePreview ?? this.lastMessagePreview),
      isChatOpen: isChatOpen ?? this.isChatOpen,
    );
  }
}

final chatNotificationControllerProvider =
    StateNotifierProvider<ChatNotificationNotifier, ChatUnreadState>((ref) {
  return ChatNotificationNotifier(ref);
});

class ChatNotificationNotifier extends StateNotifier<ChatUnreadState> {
  final Ref _ref;
  final FamilyChatService _service = FamilyChatService();
  final Set<String> _seenMessageIds = <String>{};
  String? _subscribedFamilyId;
  bool _initialBaselineLoaded = false;
  Timer? _fallbackPollTimer;

  ChatNotificationNotifier(this._ref) : super(const ChatUnreadState()) {
    _ref.listen(currentUserProvider, (prev, next) {
      if (next == null || prev?.id != next.id) {
        _bindFamily(null);
      }
    });
    _ref.listen(currentFamilyProvider, (_, next) {
      final familyId = next.value?.id;
      if (familyId != _subscribedFamilyId) {
        _bindFamily(familyId);
      }
    });
    final existingFamilyId = _ref.read(currentFamilyProvider).value?.id;
    if (existingFamilyId != null) {
      _bindFamily(existingFamilyId);
    }
  }

  Future<void> _bindFamily(String? familyId) async {
    _fallbackPollTimer?.cancel();
    _fallbackPollTimer = null;
    _service.dispose();
    _seenMessageIds.clear();
    _initialBaselineLoaded = false;
    _subscribedFamilyId = familyId;

    if (familyId == null ||
        !AppConfig.hasSupabaseConfig ||
        !SupabaseService.isInitialized) {
      if (mounted) {
        state = const ChatUnreadState();
      }
      return;
    }

    try {
      final initial = await _service.fetchActiveMessages(familyId);
      for (final msg in initial) {
        _seenMessageIds.add(msg.id);
      }
      _initialBaselineLoaded = true;
    } catch (_) {
      _initialBaselineLoaded = true;
    }

    _service.subscribe(
      familyId: familyId,
      channelKey: 'notifier',
      onMessagesUpdated: _handleMessages,
    );

    // Poll every 5s so unread glow & notifications fire promptly even if WebSocket stalls
    _fallbackPollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!mounted || _subscribedFamilyId != familyId) return;
      try {
        final latest = await _service.fetchActiveMessages(familyId);
        _handleMessages(latest);
      } catch (_) {}
    });
  }

  void _handleMessages(List<FamilyMessageModel> messages) {
    if (!mounted) return;
    final myUid = SupabaseService.currentUserId;
    final newlyArrived = <FamilyMessageModel>[];

    for (final msg in messages) {
      if (_seenMessageIds.add(msg.id)) {
        if (_initialBaselineLoaded && msg.userId != myUid) {
          newlyArrived.add(msg);
        }
      }
    }

    if (newlyArrived.isEmpty) return;

    if (state.isChatOpen) {
      // Messages were seen live inside open chat sheet; do not show badge/notification
      return;
    }

    final latest = newlyArrived.last;
    state = state.copyWith(
      unreadCount: state.unreadCount + newlyArrived.length,
      lastSenderName: latest.senderName,
      lastMessagePreview: latest.message,
    );

    unawaited(
      LocalAlertNotificationService.instance.notifyChatMessage(
        messageId: latest.id,
        senderName: latest.senderName,
        text: latest.message,
      ),
    );
  }

  void markChatOpened() {
    state = state.copyWith(
      unreadCount: 0,
      isChatOpen: true,
      clearPreview: true,
    );
  }

  void markChatClosed() {
    state = state.copyWith(isChatOpen: false);
  }

  @override
  void dispose() {
    _fallbackPollTimer?.cancel();
    _service.dispose();
    super.dispose();
  }
}
