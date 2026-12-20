import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';
import '../domain/models/family_message_model.dart';

/// Handles short-lived 24-hour family group chat messages via Supabase + Realtime.
class FamilyChatService {
  final SupabaseClient? _clientOverride;
  RealtimeChannel? _channel;

  FamilyChatService({SupabaseClient? client})
      : _clientOverride = client ?? SupabaseService.clientOrNull;

  SupabaseClient? get _maybeClient => _clientOverride ?? SupabaseService.clientOrNull;

  Future<List<FamilyMessageModel>> fetchActiveMessages(String familyId) async {
    final client = _maybeClient;
    if (client == null) return const [];

    // Let Supabase Postgres RLS (`expires_at > timezone('utc'::text, now())`) filter
    // expired messages authoritatively without failing on device clock skew.
    final rows = await client
        .from('family_messages')
        .select()
        .eq('family_id', familyId)
        .order('created_at', ascending: true)
        .limit(100);

    return (rows as List<dynamic>)
        .map((r) => FamilyMessageModel.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList(growable: false);
  }

  Future<FamilyMessageModel> sendMessage({
    required String familyId,
    required String senderName,
    required String text,
  }) async {
    final client = _maybeClient;
    if (client == null) {
      throw StateError('Supabase backend is not configured yet.');
    }
    final uid = client.auth.currentUser?.id;
    if (uid == null) {
      throw Exception('You must be signed in to send messages.');
    }

    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw Exception('Message cannot be empty.');
    }

    final cleanSender =
        senderName.trim().isEmpty ? 'Member' : senderName.trim();

    // Omit created_at / expires_at so Postgres server-side defaults set authoritative UTC timestamps.
    final inserted = await client
        .from('family_messages')
        .insert({
          'family_id': familyId,
          'user_id': uid,
          'sender_name':
              cleanSender.length > 60 ? cleanSender.substring(0, 60) : cleanSender,
          'message': trimmed.length > 500 ? trimmed.substring(0, 500) : trimmed,
        })
        .select()
        .single();

    return FamilyMessageModel.fromJson(Map<String, dynamic>.from(inserted));
  }

  void subscribe({
    required String familyId,
    required void Function(List<FamilyMessageModel> messages) onMessagesUpdated,
    String channelKey = 'default',
  }) {
    final client = _maybeClient;
    if (client == null) return;
    _channel?.unsubscribe();
    _channel = client.channel('family_chat_${familyId}_$channelKey');

    _channel!.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'family_messages',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'family_id',
        value: familyId,
      ),
      callback: (_) async {
        try {
          final latest = await fetchActiveMessages(familyId);
          onMessagesUpdated(latest);
        } catch (e) {
          debugPrint('Chat realtime refresh failed: $e');
        }
      },
    );

    _channel!.subscribe((status, [error]) {
      debugPrint('Chat realtime status ($channelKey): $status (error: $error)');
    });
  }

  void dispose() {
    _channel?.unsubscribe();
  }
}
