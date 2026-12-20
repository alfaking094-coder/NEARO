import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../domain/models/family_message_model.dart';
import '../../services/family_chat_service.dart';
import '../controllers/chat_notification_controller.dart';

/// Opens a compact bottom sheet for 24-hour ephemeral family group chat.
Future<void> showFamilyQuickChatSheet(
  BuildContext context, {
  required String familyId,
  required String familyName,
  required String senderDisplayName,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: _FamilyQuickChatSheetBody(
        familyId: familyId,
        familyName: familyName,
        senderDisplayName: senderDisplayName,
      ),
    ),
  );
}

class _FamilyQuickChatSheetBody extends ConsumerStatefulWidget {
  final String familyId;
  final String familyName;
  final String senderDisplayName;

  const _FamilyQuickChatSheetBody({
    required this.familyId,
    required this.familyName,
    required this.senderDisplayName,
  });

  @override
  ConsumerState<_FamilyQuickChatSheetBody> createState() =>
      _FamilyQuickChatSheetBodyState();
}

class _FamilyQuickChatSheetBodyState
    extends ConsumerState<_FamilyQuickChatSheetBody> {
  final FamilyChatService _service = FamilyChatService();
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<FamilyMessageModel> _messages = const [];
  bool _isLoading = true;
  bool _isSending = false;
  String? _errorNotice;
  Timer? _expirySweepTimer;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) {
        ref.read(chatNotificationControllerProvider.notifier).markChatOpened();
      }
    });
    unawaited(_loadAndSubscribe());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_showTemporaryNoticeDialog());
      }
    });
    _expirySweepTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!mounted) return;
      try {
        final latest = await _service.fetchActiveMessages(widget.familyId);
        if (mounted && latest.length != _messages.length) {
          setState(() => _messages = latest);
        }
      } catch (_) {}
    });
  }

  Future<void> _showTemporaryNoticeDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: AppTheme.copper.withValues(alpha: 0.5)),
        ),
        title: const Row(
          children: [
            Icon(Icons.auto_delete_outlined, color: AppTheme.copperLight),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Temporary Message System',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: const Text(
          'This is a temporary family message system. Every message automatically disappears after 2 hours and cannot be recovered.',
          style: TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.copper,
              foregroundColor: Colors.white,
            ),
            child: const Text('Got It'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadAndSubscribe() async {
    if (!AppConfig.hasSupabaseConfig || !SupabaseService.isInitialized) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorNotice = 'Sign in with Supabase configured to use live chat.';
        });
      }
      return;
    }

    try {
      final initial = await _service.fetchActiveMessages(widget.familyId);
      if (!mounted) return;
      setState(() {
        _messages = initial;
        _isLoading = false;
        _errorNotice = null;
      });
      _scrollToBottom();

      _service.subscribe(
        familyId: widget.familyId,
        channelKey: 'sheet',
        onMessagesUpdated: (latest) {
          if (!mounted) return;
          setState(() => _messages = latest);
          _scrollToBottom();
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorNotice =
            'Group chat table not initialized yet. Run sql/migration_update.sql in Supabase SQL Editor.';
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _handleSend() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _isSending) return;

    setState(() => _isSending = true);
    try {
      final profileName = ref.read(currentUserProfileProvider).value?.name;
      final sent = await _service.sendMessage(
        familyId: widget.familyId,
        senderName: widget.senderDisplayName.isNotEmpty
            ? widget.senderDisplayName
            : (profileName ?? 'Member'),
        text: text,
      );
      _inputController.clear();
      if (!mounted) return;
      setState(() {
        if (!_messages.any((m) => m.id == sent.id)) {
          _messages = [..._messages, sent];
        }
        _isSending = false;
        _errorNotice = null;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not send message: $e'),
          backgroundColor: AppTheme.sosRed,
        ),
      );
    }
  }

  @override
  void dispose() {
    try {
      ref.read(chatNotificationControllerProvider.notifier).markChatClosed();
    } catch (_) {}
    _expirySweepTimer?.cancel();
    _service.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = SupabaseService.currentUserId;
    final maxH = MediaQuery.sizeOf(context).height * 0.62;

    return Container(
      height: maxH,
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AppTheme.surfaceBorder)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: AppTheme.textMuted.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
            child: Row(
              children: [
                const Icon(
                  Icons.chat_bubble_rounded,
                  color: AppTheme.copperLight,
                  size: 19,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${widget.familyName} • Quick Chat',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Text(
                        'Temporary chat • Disappears after 2 hours',
                        style: TextStyle(
                          color: AppTheme.copperLight,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.copper.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppTheme.copper.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_delete_outlined,
                          size: 12, color: AppTheme.copperLight),
                      SizedBox(width: 4),
                      Text(
                        '2h',
                        style: TextStyle(
                          color: AppTheme.copperLight,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded,
                      color: AppTheme.textMuted, size: 20),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.surfaceBorder),

          // Message Feed
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: AppTheme.copper),
                  )
                : _errorNotice != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            _errorNotice!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppTheme.warningAmber,
                              fontSize: 12.5,
                              height: 1.4,
                            ),
                          ),
                        ),
                      )
                    : _messages.isEmpty
                        ? const Center(
                        child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Text(
                                'No active messages.\nSay hi to your family — temporary messages disappear automatically after 2 hours.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: AppTheme.textMuted,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            itemCount: _messages.length,
                            itemBuilder: (context, index) {
                              final msg = _messages[index];
                              final isSelf = msg.userId == currentUserId;
                              return Align(
                                alignment: isSelf
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.sizeOf(context).width * 0.76,
                                  ),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelf
                                        ? AppTheme.copper.withValues(alpha: 0.22)
                                        : AppTheme.surfaceElevated,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isSelf
                                          ? AppTheme.copper.withValues(alpha: 0.5)
                                          : AppTheme.surfaceBorder,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              isSelf ? 'You' : msg.senderName,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: isSelf
                                                    ? AppTheme.copperLight
                                                    : AppTheme.infoBlue,
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            msg.remainingLabel(),
                                            style: const TextStyle(
                                              color: AppTheme.textMuted,
                                              fontSize: 10,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        msg.message,
                                        style: const TextStyle(
                                          color: AppTheme.textPrimary,
                                          fontSize: 13.5,
                                          height: 1.3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),

          // Input Bar
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceElevated,
                border: Border(top: BorderSide(color: AppTheme.surfaceBorder)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      maxLength: 500,
                      maxLines: 2,
                      minLines: 1,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _handleSend(),
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 13.5,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'Temporary message (disappears in 2h)...',
                        hintStyle: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 12.5,
                        ),
                        filled: true,
                        fillColor: AppTheme.surface,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide:
                              const BorderSide(color: AppTheme.surfaceBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: const BorderSide(color: AppTheme.copper),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _isSending ? null : _handleSend,
                    style: IconButton.styleFrom(
                      backgroundColor: AppTheme.copper,
                      foregroundColor: Colors.white,
                    ),
                    icon: _isSending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
