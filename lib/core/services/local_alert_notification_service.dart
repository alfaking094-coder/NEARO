import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Dispatches native Android high-priority notifications for SOS and Group Chat.
class LocalAlertNotificationService {
  LocalAlertNotificationService._();

  static final LocalAlertNotificationService instance =
      LocalAlertNotificationService._();

  static const MethodChannel _channel =
      MethodChannel('com.nearo.app_69/notifications');

  Future<void> notifyChatMessage({
    required String messageId,
    required String senderName,
    required String text,
  }) async {
    try {
      await _channel.invokeMethod<bool>('showChatNotification', {
        'id': (messageId.hashCode & 0x7fffffff) % 90000 + 2000,
        'title': '$senderName • Nearo Chat',
        'body': text,
      });
    } on MissingPluginException {
      // Safe no-op in widget tests / non-Android hosts
    } catch (e) {
      debugPrint('Chat local notification warning: $e');
    }
  }

  Future<void> notifySosEmergency({
    required String alertId,
    required String senderName,
    required double lat,
    required double lng,
  }) async {
    try {
      await _channel.invokeMethod<bool>('showSosNotification', {
        'id': (alertId.hashCode & 0x7fffffff) % 90000 + 9000,
        'title': 'EMERGENCY SOS: $senderName',
        'body':
            '$senderName triggered SOS (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}). Tap to open Nearo!',
      });
    } on MissingPluginException {
      // Safe no-op in widget tests / non-Android hosts
    } catch (e) {
      debugPrint('SOS local notification warning: $e');
    }
  }
}
