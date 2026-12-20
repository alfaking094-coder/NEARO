import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/services/app_update_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_update_dialog.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../../core/widgets/member_avatar_widget.dart';
import '../../../../core/widgets/skeleton_loader.dart';
import '../../../auth/domain/models/family_model.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../auth/presentation/widgets/account_and_moderation_dialogs.dart';
import '../../../auth/presentation/widgets/logout_confirm_dialog.dart';
import '../../../chat/presentation/controllers/chat_notification_controller.dart';
import '../../../chat/presentation/widgets/family_chat_sheet.dart';
import '../../../checkin/presentation/widgets/status_checkin_selector.dart';
import '../../../family/presentation/widgets/empty_family_view.dart';
import '../../../family/services/room_share_service.dart';
import '../../../sos/presentation/controllers/sos_controller.dart';
import '../../../tracking/presentation/controllers/tracking_controller.dart';
import '../../../tracking/presentation/widgets/promo_code_dialog.dart';
import '../../../tracking/services/virtual_location_service.dart';

class HomeShellScreen extends ConsumerStatefulWidget {
  const HomeShellScreen({super.key});

  @override
  ConsumerState<HomeShellScreen> createState() => _HomeShellScreenState();
}

class _HomeShellScreenState extends ConsumerState<HomeShellScreen> {
  String? _lastPromptedReportIso;
  String? _lastPromptedDuplicateKey;
  bool _isDialogOpen = false;

  void _maybeTriggerMemberPrompts({
    required FamilyMemberModel? selfMember,
    required List<FamilyMemberModel> members,
    required String? familyId,
  }) {
    if (_isDialogOpen || selfMember == null || familyId == null) return;

    // 1. Admin report popup (Reports 1 & 2 ask Ignore / Change Now; 3rd report changes directly)
    if (selfMember.hasPendingNameChangeRequest &&
        selfMember.lastNameRequestAt != null) {
      final iso = selfMember.lastNameRequestAt!.toIso8601String();
      if (_lastPromptedReportIso != iso) {
        _lastPromptedReportIso = iso;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || _isDialogOpen) return;
          _isDialogOpen = true;
          try {
            final action = await showNameReportPopupDialog(
              context,
              reportCount: selfMember.nameChangeRequests,
              reason: selfMember.nameRequestReason ??
                  'Inappropriate display name',
            );
            if (!mounted) return;
            if (action == NameReportAction.ignore) {
              await ref
                  .read(authRepositoryProvider)
                  .acknowledgeNameModeration(familyId: selfMember.familyId);
              ref.invalidate(familyMembersProvider);
            } else if (action == NameReportAction.changeNow) {
              await _showEditNicknameDialog(
                context,
                ref,
                selfMember.familyId,
                selfMember.nickname ?? '',
              );
            }
          } finally {
            _isDialogOpen = false;
          }
        });
        return;
      }
    }

    // 2. Duplicate name check across room members
    final conflict = findDuplicateNameMember(
      members,
      candidateName: selfMember.displayName,
      excludeUserId: selfMember.userId,
    );
    if (conflict != null) {
      final dupKey = '$familyId:${selfMember.displayName.toLowerCase()}';
      if (_lastPromptedDuplicateKey != dupKey) {
        _lastPromptedDuplicateKey = dupKey;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted || _isDialogOpen) return;
          _isDialogOpen = true;
          try {
            await showDuplicateNameOptionDialog(
              context,
              ref,
              familyId: familyId,
              conflictingName: selfMember.displayName,
              currentNickname: selfMember.nickname,
            );
          } finally {
            _isDialogOpen = false;
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final familyAsync = ref.watch(currentFamilyProvider);
    final membersAsync = ref.watch(familyMembersProvider);
    final profileAsync = ref.watch(currentUserProfileProvider);
    final trackingState = ref.watch(trackingControllerProvider);
    final activeSos = ref.watch(activeSosControllerProvider);
    final chatUnread = ref.watch(chatNotificationControllerProvider);

    final membersList = membersAsync.value ?? const <FamilyMemberModel>[];
    final currentUid = profileAsync.value?.id;
    FamilyMemberModel? selfMember;
    for (final m in membersList) {
      if (m.userId == currentUid) {
        selfMember = m;
        break;
      }
    }
    _maybeTriggerMemberPrompts(
      selfMember: selfMember,
      members: membersList,
      familyId: familyAsync.value?.id,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          context.go('/map');
        }
      },
      child: Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary),
          tooltip: 'Back to Family Map',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/map');
            }
          },
        ),
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppTheme.copper.withOpacity(0.4)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/images/nearo_logo.png',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                familyAsync.value?.name ?? 'Family Hub',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
            ),
          ],
        ),
        actions: [
          if (familyAsync.value != null)
            IconButton(
              tooltip: 'Family Chat',
              onPressed: () {
                final fam = familyAsync.value!;
                final sender = profileAsync.value?.name ?? 'Member';
                showFamilyQuickChatSheet(
                  context,
                  familyId: fam.id,
                  familyName: fam.name,
                  senderDisplayName: sender,
                );
              },
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.chat_bubble_outline_rounded,
                      color: AppTheme.textPrimary),
                  if (chatUnread.unreadCount > 0)
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppTheme.sosRed,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: AppTheme.background, width: 1.5),
                        ),
                        child: Text(
                          chatUnread.unreadCount > 9
                              ? '9+'
                              : '${chatUnread.unreadCount}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          TextButton.icon(
            onPressed: () => context.go('/map'),
            icon: const Icon(Icons.map_rounded, color: AppTheme.copperLight, size: 18),
            label: const Text(
              'Map',
              style: TextStyle(color: AppTheme.copperLight, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.person_outline_rounded, color: AppTheme.textPrimary),
            tooltip: 'Profile Settings',
            onPressed: () => context.push('/profile'),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppTheme.copper,
          backgroundColor: AppTheme.surfaceElevated,
          onRefresh: () async {
            ref.invalidate(currentFamilyProvider);
            ref.invalidate(familyMembersProvider);
            ref.invalidate(currentUserProfileProvider);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: const EdgeInsets.all(20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Active SOS Warning Banner
                if (activeSos != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: AppTheme.sosRed.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.sosRed, width: 1.5),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: AppTheme.sosRed, size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ACTIVE SOS EMERGENCY',
                                style: TextStyle(
                                  color: AppTheme.sosRed,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${activeSos.senderName ?? 'Member'} triggered panic button',
                                style: const TextStyle(color: Colors.white, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () => context.go('/map'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.sosRed,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('View', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                ],

                // Quick Status Check-in Selector
                const Padding(
                  padding: EdgeInsets.only(bottom: 16.0),
                  child: StatusCheckinSelector(),
                ),

                // Admin Name Moderation Notification (for affected member)
                Builder(
                  builder: (context) {
                    final myId = profileAsync.value?.id;
                    FamilyMemberModel? selfMember;
                    for (final m in membersAsync.value ?? const <FamilyMemberModel>[]) {
                      if (m.userId == myId) {
                        selfMember = m;
                        break;
                      }
                    }
                    if (selfMember == null ||
                        (!selfMember.hasUnacknowledgedForcedRename &&
                            !selfMember.hasPendingNameChangeRequest)) {
                      return const SizedBox.shrink();
                    }
                    final isForced = selfMember.hasUnacknowledgedForcedRename;
                    final accentColor =
                        isForced ? AppTheme.sosRed : AppTheme.warningAmber;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: accentColor.withValues(alpha: 0.55)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                isForced
                                    ? Icons.gavel_rounded
                                    : Icons.warning_amber_rounded,
                                color: accentColor,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isForced
                                      ? 'Admin Changed Your Name to "${selfMember.realName}"'
                                      : 'Name Change Requested (${selfMember.nameChangeRequests.clamp(0, 3)}/3)',
                                  style: TextStyle(
                                    color: accentColor,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            isForced
                                ? 'Reason: ${selfMember.forcedNameReason}'
                                : 'Reason: ${selfMember.nameRequestReason ?? "Inappropriate display name"}\nPlease change your group name before 3 warnings.',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 12,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (!isForced)
                                TextButton(
                                  onPressed: () => _showEditNicknameDialog(
                                    context,
                                    ref,
                                    selfMember!.familyId,
                                    selfMember.nickname ?? '',
                                  ),
                                  child: const Text(
                                    'Change Name',
                                    style: TextStyle(
                                      color: AppTheme.copperLight,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ElevatedButton(
                                onPressed: () async {
                                  await ref
                                      .read(authRepositoryProvider)
                                      .acknowledgeNameModeration(
                                        familyId: selfMember!.familyId,
                                      );
                                  ref.invalidate(familyMembersProvider);
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: accentColor,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  minimumSize: const Size(0, 32),
                                ),
                                child: const Text(
                                  'OK, Got It',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Top Family Status Card
                familyAsync.when(
                  loading: () => const LinearProgressIndicator(color: AppTheme.copper),
                  error: (err, _) => GlassContainer(
                    child: Text('Error: $err', style: const TextStyle(color: AppTheme.sosRed)),
                  ),
                  data: (family) {
                    if (family == null) {
                      return GlassContainer(
                        child: Column(
                          children: [
                            const Text('No Family Found', style: TextStyle(color: AppTheme.textPrimary)),
                            const SizedBox(height: 12),
                            AppButton(
                              text: 'Create or Join Family',
                              onPressed: () => context.go('/onboarding/family'),
                            ),
                          ],
                        ),
                      );
                    }

                    final memberCount = membersAsync.value?.length ?? 0;

                    return GlassContainer(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      family.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppTheme.textPrimary,
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '$memberCount of 7 Members Connected',
                                      style: const TextStyle(
                                        color: AppTheme.textSecondary,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: AppTheme.copper.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppTheme.copper.withOpacity(0.3)),
                                ),
                                child: Text(
                                  '$memberCount/7',
                                  style: const TextStyle(
                                    color: AppTheme.copperLight,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          // Invite Code Banner
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppTheme.surfaceElevated,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppTheme.surfaceBorder),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.vpn_key_outlined, size: 18, color: AppTheme.copperLight),
                                const SizedBox(width: 10),
                                const Text(
                                  'Invite Code: ',
                                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                                ),
                                Text(
                                  family.inviteCode,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                    letterSpacing: 2,
                                  ),
                                ),
                                const Spacer(),
                                GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(ClipboardData(text: family.inviteCode));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Invite code copied!')),
                                    );
                                  },
                                  child: const Row(
                                    children: [
                                      Icon(Icons.copy_rounded, size: 16, color: AppTheme.copperLight),
                                      SizedBox(width: 4),
                                      Text(
                                        'Copy',
                                        style: TextStyle(
                                          color: AppTheme.copperLight,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              TextButton.icon(
                                onPressed: () {
                                  RoomShareService.showShareOptionsModal(
                                    context: context,
                                    roomName: family.name,
                                    inviteCode: family.inviteCode,
                                  );
                                },
                                icon: const Icon(Icons.share_rounded, size: 15, color: AppTheme.copperLight),
                                label: const Text(
                                  'Share Room',
                                  style: TextStyle(
                                    color: AppTheme.copperLight,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () => _showLeaveFamilyDialog(context, ref),
                                icon: const Icon(Icons.meeting_room_outlined, size: 15, color: AppTheme.textMuted),
                                label: const Text(
                                  'Switch Room',
                                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),

                // Quick Trigger Emergency SOS Card (Hub)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          backgroundColor: AppTheme.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                            side: const BorderSide(color: AppTheme.sosRed),
                          ),
                          title: const Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, color: AppTheme.sosRed),
                              SizedBox(width: 8),
                              Text(
                                'Send Emergency SOS?',
                                style: TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          content: const Text(
                            'This will immediately alert all connected family members with your live GPS coordinates.',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
                            ),
                            ElevatedButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.sosRed,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('SEND SOS'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true && context.mounted) {
                        final ok = await ref
                            .read(activeSosControllerProvider.notifier)
                            .triggerEmergency();
                        if (context.mounted) {
                          if (ok) {
                            context.go('/map');
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Could not send SOS. Ensure you belong to a family room and are online.'),
                                backgroundColor: AppTheme.sosRed,
                              ),
                            );
                          }
                        }
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.sosRed.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.sosRed.withOpacity(0.55)),
                      ),
                      child: const Row(
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: AppTheme.sosRed,
                            child: Icon(Icons.sos_rounded, color: Colors.white, size: 22),
                          ),
                          SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Trigger Emergency SOS',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Tap to broadcast an immediate SOS alert to your family',
                                  style: TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_ios_rounded,
                            color: AppTheme.sosRed,
                            size: 15,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Quick Family Group Chat Card (24h Auto-Delete)
                if (familyAsync.value != null) ...[
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        final fam = familyAsync.value!;
                        final sender = profileAsync.value?.name ?? 'Member';
                        showFamilyQuickChatSheet(
                          context,
                          familyId: fam.id,
                          familyName: fam.name,
                          senderDisplayName: sender,
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          color: AppTheme.copper.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.copper.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppTheme.copper.withValues(alpha: 0.18),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.chat_bubble_rounded,
                                    color: AppTheme.copperLight,
                                    size: 22,
                                  ),
                                ),
                                if (chatUnread.unreadCount > 0)
                                  Positioned(
                                    right: -2,
                                    bottom: -2,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: AppTheme.sosRed,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                            color: AppTheme.background,
                                            width: 1.5),
                                      ),
                                      child: Text(
                                        chatUnread.unreadCount > 9
                                            ? '9+'
                                            : '${chatUnread.unreadCount}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Text(
                                        'Family Quick Chat',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      if (chatUnread.unreadCount > 0) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppTheme.sosRed,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            '${chatUnread.unreadCount} new',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    chatUnread.unreadCount > 0 &&
                                            chatUnread.lastMessagePreview != null
                                        ? '${chatUnread.lastSenderName ?? 'Member'}: ${chatUnread.lastMessagePreview}'
                                        : 'Temporary chat • Auto-deletes after 2 hours',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: chatUnread.unreadCount > 0
                                          ? AppTheme.copperLight
                                          : AppTheme.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              color: AppTheme.copperLight,
                              size: 15,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // SOS Emergency Contacts Card (Up to 4 Contacts)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => context.push('/emergency-contacts'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.sosRed.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.sosRed.withOpacity(0.25)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.sosRed.withOpacity(0.18),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.contact_phone_rounded, color: AppTheme.sosRed, size: 22),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'SOS Emergency Contacts',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Up to 4 contacts with 1-tap phone dialer',
                                  style: TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.arrow_forward_ios_rounded,
                            color: AppTheme.copperLight,
                            size: 15,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Geofenced Safe Zones (Home / School / Work)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => context.push('/safe-places'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.copper.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.copper.withOpacity(0.25)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.copper.withOpacity(0.18),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.shield_rounded, color: AppTheme.copperLight, size: 22),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Safe Places & Geofences',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Auto check-in for Home, School & Office',
                                  style: TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.arrow_forward_ios_rounded,
                            color: AppTheme.copperLight,
                            size: 15,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Background Tracking Live Control Card
                GlassContainer(
                  padding: const EdgeInsets.all(16),
                  backgroundColor: AppTheme.surfaceElevated.withOpacity(0.5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: trackingState.isRunning
                                      ? (trackingState.isPaused
                                          ? AppTheme.warningAmber
                                          : AppTheme.successGreen)
                                      : AppTheme.textMuted,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                trackingState.isRunning
                                    ? (trackingState.isPaused
                                        ? 'Sharing Paused'
                                        : 'Live Tracking Active')
                                    : 'Tracking Inactive',
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.tune_rounded, size: 18, color: AppTheme.copperLight),
                            tooltip: 'Permission & Battery Settings',
                            onPressed: () => context.push('/tracking/permissions'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        trackingState.isRunning
                            ? (trackingState.isPaused
                                ? 'Your location updates are paused. Tap resume to share.'
                                : 'Quiet background checks every 12 min (silent notification). Live updates run while viewing the map.')
                            : 'Foreground service is currently stopped. Tap below to activate.',
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                      ),
                      const SizedBox(height: 14),

                      // Offline Queue Alert if any points are pending
                      if (trackingState.pendingOfflineCount > 0) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.warningAmber.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.warningAmber.withOpacity(0.3)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.cloud_off_rounded, size: 16, color: AppTheme.warningAmber),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${trackingState.pendingOfflineCount} offline locations queued',
                                  style: const TextStyle(color: AppTheme.warningAmber, fontSize: 12),
                                ),
                              ),
                              GestureDetector(
                                onTap: () => ref.read(trackingControllerProvider.notifier).syncOfflineQueue(),
                                child: const Text(
                                  'Sync Now',
                                  style: TextStyle(
                                    color: AppTheme.warningAmber,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Quick Toggle Actions
                      Row(
                        children: [
                          if (trackingState.isRunning) ...[
                            Expanded(
                              child: AppButton(
                                text: trackingState.isPaused ? 'Resume Sharing' : 'Pause Sharing',
                                height: 42,
                                variant: trackingState.isPaused ? ButtonVariant.primary : ButtonVariant.secondary,
                                icon: trackingState.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                                onPressed: () => ref.read(trackingControllerProvider.notifier).togglePauseSharing(),
                              ),
                            ),
                            const SizedBox(width: 10),
                            IconButton(
                              icon: const Icon(Icons.stop_circle_outlined, color: AppTheme.sosRed),
                              tooltip: 'Stop Service',
                              onPressed: () => ref.read(trackingControllerProvider.notifier).stopTracking(),
                            ),
                          ] else ...[
                            Expanded(
                              child: AppButton(
                                text: 'Start Background Tracking',
                                height: 42,
                                icon: Icons.gps_fixed_rounded,
                                onPressed: () async {
                                  final success = await ref.read(trackingControllerProvider.notifier).startTracking();
                                  if (!success && context.mounted) {
                                    await context.push('/tracking/permissions');
                                  }
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Members Section Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Family Members',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Max 7 Members',
                      style: TextStyle(color: AppTheme.textMuted.withOpacity(0.8), fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Member List (with Skeletons and Empty State handling)
                membersAsync.when(
                  loading: () => Column(
                    children: List.generate(4, (_) => const MemberCardSkeleton()),
                  ),
                  error: (err, _) => GlassContainer(
                    child: Text('Failed to load members: $err', style: const TextStyle(color: AppTheme.sosRed)),
                  ),
                  data: (members) {
                    if (members.isEmpty) {
                      return const Center(child: Text('No members yet'));
                    }
                    final currentMember = members.firstWhere((m) => m.userId == profileAsync.value?.id, orElse: () => members.first);
                    final isViewerAdmin = currentMember.isAdmin;
                    final isViewerCoAdmin = currentMember.isCoAdmin;

                    return Column(
                      children: [
                        ...members.map((member) {
                          final isSelf = member.userId == profileAsync.value?.id;
                          final hasCustomNickname = member.nickname != null && member.nickname!.trim().isNotEmpty;
                          final hasPrivateAlias = isViewerAdmin && member.hasPrivateAlias;
                          final displayName = member.effectiveDisplayName(viewerIsAdmin: isViewerAdmin);
                          final realName = member.profile?.name ?? 'Unknown';
                          final device = member.profile?.phoneModel ?? 'Android';
                          final status = member.profile?.statusLabel ?? 'Available';

                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppTheme.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isSelf ? AppTheme.copper.withOpacity(0.4) : AppTheme.surfaceBorder,
                              ),
                            ),
                            child: Row(
                              children: [
                                MemberAvatarWidget(
                                  displayName: displayName,
                                  avatarUrl: member.profile?.avatarUrl,
                                  size: 44,
                                  backgroundColor: isSelf ? AppTheme.copper : AppTheme.surfaceElevated,
                                  borderWidth: isSelf ? 1.5 : 0,
                                  borderColor: AppTheme.copperLight,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              displayName,
                                              style: const TextStyle(
                                                color: AppTheme.textPrimary,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 15,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (isSelf) ...[
                                            const SizedBox(width: 4),
                                            GestureDetector(
                                              onTap: () => _showEditNicknameDialog(
                                                context,
                                                ref,
                                                member.familyId,
                                                member.nickname ?? '',
                                              ),
                                              child: const Padding(
                                                padding: EdgeInsets.all(4.0),
                                                child: Icon(Icons.edit_outlined, size: 14, color: AppTheme.copperLight),
                                              ),
                                            ),
                                          ],
                                          if (isSelf) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: AppTheme.copper.withOpacity(0.2),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'YOU',
                                                style: TextStyle(
                                                  color: AppTheme.copperLight,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                          if (member.isAdmin) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: AppTheme.surfaceElevated,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'ADMIN',
                                                style: TextStyle(
                                                  color: AppTheme.textSecondary,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                          if (member.isCoAdmin) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF8B5CF6).withOpacity(0.2),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: const Color(0xFF8B5CF6).withOpacity(0.4)),
                                              ),
                                              child: const Text(
                                                'CO-ADMIN',
                                                style: TextStyle(
                                                  color: Color(0xFFA78BFA),
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                        if ((hasCustomNickname || hasPrivateAlias) &&
                                            (isViewerAdmin || isViewerCoAdmin || isSelf)) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            hasPrivateAlias
                                                ? 'Private to Admin • Public: ${member.displayName}'
                                                : 'Real Name: $realName',
                                            style: TextStyle(
                                              color: AppTheme.textMuted.withOpacity(0.9),
                                              fontSize: 11,
                                              fontStyle: FontStyle.italic,
                                            ),
                                          ),
                                        ],
                                        if (member.nameChangeRequests > 0 &&
                                            (isViewerAdmin || isSelf)) ...[
                                          const SizedBox(height: 3),
                                          Text(
                                            'Name Warning ${member.nameChangeRequests.clamp(0, 3)}/3${member.canAdminForceRename ? ' • Ready to Change Name' : ''}',
                                            style: const TextStyle(
                                              color: AppTheme.warningAmber,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 3),
                                        Text(
                                          '$device • $status',
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // Admin/Co-Admin Member Actions (Private Alias, 3-Request Moderation, Role, Remove)
                                  if (!isSelf && isViewerAdmin) ...[
                                    PopupMenuButton<String>(
                                      icon: const Icon(Icons.more_vert_rounded, size: 18, color: AppTheme.textSecondary),
                                      color: AppTheme.surfaceElevated,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      onSelected: (val) async {
                                        // Allow PopupMenuRoute to complete deactivation before pushing a new dialog route
                                        await Future<void>.delayed(const Duration(milliseconds: 90));
                                        if (!context.mounted) return;
                                        if (val == 'private_alias') {
                                          await _showAdminPrivateAliasDialog(
                                            context,
                                            ref,
                                            member: member,
                                          );
                                        } else if (val == 'request_name_change') {
                                          await _showRequestNameChangeDialog(
                                            context,
                                            ref,
                                            member: member,
                                          );
                                        } else if (val == 'force_global_rename') {
                                          await _showForceGlobalRenameDialog(
                                            context,
                                            ref,
                                            member: member,
                                          );
                                        } else if (val == 'toggle_coadmin') {
                                          final newRole = member.isCoAdmin ? 'member' : 'co_admin';
                                          await ref.read(authRepositoryProvider).setMemberRole(
                                            targetUserId: member.userId,
                                            newRole: newRole,
                                          );
                                          if (context.mounted) {
                                            ref.invalidate(familyMembersProvider);
                                          }
                                        } else if (val == 'remove') {
                                          await _confirmRemoveMember(context, ref, member.userId, displayName);
                                        }
                                      },
                                      itemBuilder: (ctx) => [
                                        const PopupMenuItem(
                                          value: 'private_alias',
                                          child: Text(
                                            'Private Name (Only You See)',
                                            style: TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'request_name_change',
                                          child: Text(
                                            member.nameChangeRequests >= 3
                                                ? 'Report Limit Reached (3/3)'
                                                : 'Request Name Change (${member.nameChangeRequests.clamp(0, 3)}/3)',
                                            style: const TextStyle(color: AppTheme.warningAmber, fontSize: 13),
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'force_global_rename',
                                          child: Text(
                                            member.canAdminForceRename
                                                ? 'Change Name for All (Unlocked)'
                                                : 'Change Name for All (Need 3 Requests)',
                                            style: TextStyle(
                                              color: member.canAdminForceRename
                                                  ? AppTheme.copperLight
                                                  : AppTheme.textMuted,
                                              fontSize: 13,
                                              fontWeight: member.canAdminForceRename
                                                  ? FontWeight.bold
                                                  : FontWeight.normal,
                                            ),
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'toggle_coadmin',
                                          child: Text(
                                            member.isCoAdmin ? 'Demote to Member' : 'Promote to Co-Admin',
                                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'remove',
                                          child: Text(
                                            'Remove from Room',
                                            style: TextStyle(color: AppTheme.sosRed, fontSize: 13, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                ] else if (!isSelf && isViewerCoAdmin && member.role == 'member') ...[
                                  IconButton(
                                    icon: const Icon(Icons.person_remove_rounded, color: AppTheme.sosRed, size: 18),
                                    tooltip: 'Remove Member',
                                    onPressed: () => _confirmRemoveMember(context, ref, member.userId, displayName),
                                  ),
                                ] else ...[
                                  // Online indicator
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.successGreen,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        }),
                        if (members.length < 7 && familyAsync.value != null) ...[
                          const SizedBox(height: 14),
                          EmptyFamilyView(
                            familyName: familyAsync.value!.name,
                            inviteCode: familyAsync.value!.inviteCode,
                            currentMemberCount: members.length,
                          ),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),

                // More Features Coming Soon + Feature Request Card
                GlassContainer(
                  padding: const EdgeInsets.all(16),
                  backgroundColor: AppTheme.surfaceElevated.withOpacity(0.45),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.auto_awesome_rounded, color: AppTheme.copperLight, size: 20),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'More Features Coming Soon',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.copper.withOpacity(0.16),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.copper.withOpacity(0.35)),
                            ),
                            child: const Text(
                              'v${AppConfig.appVersion}',
                              style: TextStyle(
                                color: AppTheme.copperLight,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Have an idea or need a specific feature for your family? Send us your request directly.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, height: 1.4),
                      ),
                      const SizedBox(height: 12),
                      AppButton(
                        text: 'Request a Feature',
                        icon: Icons.mail_outline_rounded,
                        height: 42,
                        variant: ButtonVariant.secondary,
                        onPressed: () => _showFeatureRequestDialog(
                          context,
                          senderName: profileAsync.value?.name,
                          familyName: familyAsync.value?.name,
                        ),
                      ),
                      const SizedBox(height: 8),
                      AppButton(
                        text: 'Check for Updates',
                        icon: Icons.system_update_rounded,
                        height: 40,
                        variant: ButtonVariant.secondary,
                        onPressed: () async {
                          final release = await AppUpdateService.instance
                              .checkForUpdate(respectSessionOnce: false);
                          if (!context.mounted) return;
                          if (release != null) {
                            await showAppUpdateDialog(context, release);
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Nearo v${AppConfig.appVersion} is up to date.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Account & Log Out Card (placed safely at the bottom away from header controls)
                GlassContainer(
                  padding: const EdgeInsets.all(16),
                  borderColor: AppTheme.surfaceBorder,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.manage_accounts_rounded,
                              color: AppTheme.textSecondary, size: 18),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Account & Session',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => context.push('/profile'),
                            child: const Text(
                              'Edit Profile',
                              style: TextStyle(
                                color: AppTheme.copperLight,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ValueListenableBuilder<VirtualLocationOverride?>(
                        valueListenable: VirtualLocationService
                            .instance.activeOverrideNotifier,
                        builder: (context, activeOverride, _) {
                          final isActive = activeOverride != null;
                          return OutlinedButton.icon(
                            onPressed: () => showPromoCodeSheet(context, ref),
                            icon: Icon(
                              isActive
                                  ? Icons.where_to_vote_rounded
                                  : Icons.confirmation_number_outlined,
                              size: 17,
                              color: isActive
                                  ? AppTheme.warningAmber
                                  : AppTheme.copperLight,
                            ),
                            label: Text(
                              isActive
                                  ? 'Promo Active (${activeOverride.label}) • Over'
                                  : 'Redeem Promo Code',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isActive
                                    ? AppTheme.warningAmber
                                    : AppTheme.copperLight,
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(42),
                              side: BorderSide(
                                color: (isActive
                                        ? AppTheme.warningAmber
                                        : AppTheme.copper)
                                    .withValues(alpha: 0.4),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () => showLogoutConfirmDialog(context, ref),
                        icon: const Icon(Icons.logout_rounded,
                            size: 18, color: AppTheme.sosRed),
                        label: const Text(
                          'Log Out of Account',
                          style: TextStyle(
                            color: AppTheme.sosRed,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          side: BorderSide(
                            color: AppTheme.sosRed.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      if (familyAsync.value != null &&
                          (selfMember?.isAdmin ?? false)) ...[
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => _handleDeleteGroup(
                            context,
                            ref,
                            familyId: familyAsync.value!.id,
                            familyName: familyAsync.value!.name,
                          ),
                          icon: const Icon(Icons.delete_sweep_rounded,
                              size: 18, color: AppTheme.sosRed),
                          label: const Text(
                            'Delete Group',
                            style: TextStyle(
                              color: AppTheme.sosRed,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(44),
                            side: BorderSide(
                              color: AppTheme.sosRed.withValues(alpha: 0.45),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => _handleDeleteProfile(context, ref),
                        icon: const Icon(Icons.person_off_rounded,
                            size: 18, color: AppTheme.sosRed),
                        label: const Text(
                          'Delete Profile',
                          style: TextStyle(
                            color: AppTheme.sosRed,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          side: BorderSide(
                            color: AppTheme.sosRed.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}

Future<void> _showEditNicknameDialog(
  BuildContext context,
  WidgetRef ref,
  String familyId,
  String currentNickname,
) async {
  final result = await showDialog<({String primary, String secondary})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SafePromptDialog(
      title: 'Edit Group Nickname',
      description:
          'Your nickname is visible to family members on the live map. The family admin can still view your registered real name.',
      initialPrimary: currentNickname,
      primaryHint: 'Enter nickname (e.g. Mom, Dad, Alex)...',
      confirmLabel: 'Save',
      confirmColor: AppTheme.copper,
    ),
  );
  if (result == null || !context.mounted) return;

  try {
    final repo = ref.read(authRepositoryProvider);
    final currentUid = repo.currentUser?.id;
    final candidate = result.primary.trim();
    if (candidate.isNotEmpty && currentUid != null) {
      final conflict = await repo.findNameConflictInFamily(
        familyId: familyId,
        candidateName: candidate,
        excludeUserId: currentUid,
      );
      if (conflict != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '"$candidate" is already used by another member. Please choose a different name.',
            ),
            backgroundColor: AppTheme.warningAmber,
          ),
        );
        return;
      }
    }

    await repo.updateMemberNickname(
      familyId: familyId,
      nickname: candidate,
    );
    if (context.mounted) {
      ref.invalidate(familyMembersProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nickname updated!')),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update nickname: $e')),
      );
    }
  }
}

Future<void> _showAdminPrivateAliasDialog(
  BuildContext context,
  WidgetRef ref, {
  required FamilyMemberModel member,
}) async {
  final result = await showDialog<({String primary, String secondary})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SafePromptDialog(
      title: 'Private Name (Admin Only)',
      description:
          'Set a private label for ${member.displayName}. ONLY you (the Admin) will see this name on your map and member list.',
      initialPrimary: member.adminPrivateAlias ?? '',
      primaryHint: 'Leave blank to restore default name...',
      maxPrimaryLength: 50,
      confirmLabel: 'Save Private Name',
      confirmColor: AppTheme.copper,
    ),
  );
  if (result == null || !context.mounted) return;

  try {
    await ref.read(authRepositoryProvider).setAdminPrivateAlias(
          familyId: member.familyId,
          targetUserId: member.userId,
          alias: result.primary,
        );
    if (context.mounted) {
      ref.invalidate(familyMembersProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.primary.isEmpty
                ? 'Private admin name cleared.'
                : 'Private name "${result.primary}" saved (visible only to you).',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save private name: $e')),
      );
    }
  }
}

Future<void> _showRequestNameChangeDialog(
  BuildContext context,
  WidgetRef ref, {
  required FamilyMemberModel member,
}) async {
  // Never increment past 3/3 — directly change the member's name once 3 reports are reached.
  if (member.nameChangeRequests >= 3) {
    await _showForceGlobalRenameDialog(
      context,
      ref,
      member: member,
    );
    return;
  }

  final result = await showDialog<({String primary, String secondary})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SafePromptDialog(
      title: 'Request Name Change (${member.nameChangeRequests.clamp(0, 3)}/3)',
      description:
          'Send a warning asking ${member.displayName} to change their name. After 3 reports, you can change their name directly without asking.',
      borderColor: AppTheme.warningAmber,
      initialPrimary: 'Inappropriate display name — please update it.',
      primaryLabel: 'Reason for report',
      primaryMaxLines: 2,
      confirmLabel: 'Send Report',
      confirmColor: AppTheme.warningAmber,
      confirmTextColor: Colors.black,
    ),
  );
  if (result == null || !context.mounted) return;

  try {
    final nextCount =
        (await ref.read(authRepositoryProvider).requestMemberNameChange(
              familyId: member.familyId,
              targetUserId: member.userId,
              reason: result.primary,
            ))
            .clamp(0, 3);
    if (!context.mounted) return;
    ref.invalidate(familyMembersProvider);

    if (nextCount >= 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Report 3/3 reached for ${member.displayName}. Changing name directly now.',
          ),
        ),
      );
      await _showForceGlobalRenameDialog(
        context,
        ref,
        member: member,
        bypassLockCheck: true,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Name report $nextCount/3 sent to ${member.displayName}.',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send report: $e')),
      );
    }
  }
}

Future<void> _showForceGlobalRenameDialog(
  BuildContext context,
  WidgetRef ref, {
  required FamilyMemberModel member,
  bool bypassLockCheck = false,
}) async {
  if (!bypassLockCheck && !member.canAdminForceRename) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppTheme.surfaceBorder),
        ),
        title: const Text(
          '3 Reports Required First',
          style: TextStyle(
            color: AppTheme.textPrimary,
            fontSize: 16.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'You have sent ${member.nameChangeRequests.clamp(0, 3)}/3 reports to ${member.displayName}.\n\nSend ${3 - member.nameChangeRequests.clamp(0, 3)} more report(s) before changing their name directly.',
          style: const TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK', style: TextStyle(color: AppTheme.copperLight)),
          ),
        ],
      ),
    );
    return;
  }

  final result = await showDialog<({String primary, String secondary})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SafePromptDialog(
      title: 'Rename for All Group Members',
      description:
          'This changes ${member.displayName}\'s name across the entire family group and sends them a notification with your reason.',
      borderColor: AppTheme.copper,
      primaryLabel: 'New Display Name',
      maxPrimaryLength: 50,
      minPrimaryLength: 2,
      minPrimaryError: 'Enter at least 2 characters for the new name.',
      showSecondary: true,
      initialSecondary: 'Changed by Admin after 3 inappropriate-name requests.',
      secondaryLabel: 'Reason (sent to member)',
      confirmLabel: 'Apply & Notify',
      confirmColor: AppTheme.copper,
    ),
  );
  if (result == null || !context.mounted) return;

  try {
    await ref.read(authRepositoryProvider).adminForceMemberName(
          familyId: member.familyId,
          targetUserId: member.userId,
          newName: result.primary,
          reason: result.secondary,
        );
    if (context.mounted) {
      ref.invalidate(familyMembersProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Updated display name to "${result.primary}" for all group members.',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to change member name: $e')),
      );
    }
  }
}

/// Stateful dialog that owns and cleanly disposes its TextEditingControllers
/// when Flutter completes route teardown, avoiding `_dependents.isEmpty` assertions.
class _SafePromptDialog extends StatefulWidget {
  final String title;
  final String description;
  final String initialPrimary;
  final String? primaryLabel;
  final String? primaryHint;
  final int primaryMaxLines;
  final int? maxPrimaryLength;
  final int minPrimaryLength;
  final String? minPrimaryError;
  final bool showSecondary;
  final String initialSecondary;
  final String? secondaryLabel;
  final String confirmLabel;
  final Color confirmColor;
  final Color confirmTextColor;
  final Color borderColor;

  const _SafePromptDialog({
    required this.title,
    required this.description,
    this.initialPrimary = '',
    this.primaryLabel,
    this.primaryHint,
    this.primaryMaxLines = 1,
    this.maxPrimaryLength,
    this.minPrimaryLength = 0,
    this.minPrimaryError,
    this.showSecondary = false,
    this.initialSecondary = '',
    this.secondaryLabel,
    required this.confirmLabel,
    required this.confirmColor,
    this.confirmTextColor = Colors.white,
    this.borderColor = AppTheme.surfaceBorder,
  });

  @override
  State<_SafePromptDialog> createState() => _SafePromptDialogState();
}

class _SafePromptDialogState extends State<_SafePromptDialog> {
  late final TextEditingController _primaryController;
  late final TextEditingController _secondaryController;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _primaryController = TextEditingController(text: widget.initialPrimary);
    _secondaryController = TextEditingController(text: widget.initialSecondary);
  }

  @override
  void dispose() {
    _primaryController.dispose();
    _secondaryController.dispose();
    super.dispose();
  }

  void _submit() {
    final primary = _primaryController.text.trim();
    if (primary.length < widget.minPrimaryLength) {
      setState(() {
        _validationError = widget.minPrimaryError ??
            'Please enter at least ${widget.minPrimaryLength} characters.';
      });
      return;
    }
    Navigator.pop(
      context,
      (primary: primary, secondary: _secondaryController.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: widget.borderColor),
      ),
      title: Text(
        widget.title,
        style: const TextStyle(
          color: AppTheme.textPrimary,
          fontSize: 16.5,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.description,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _primaryController,
              maxLength: widget.maxPrimaryLength,
              maxLines: widget.primaryMaxLines,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                counterText: '',
                labelText: widget.primaryLabel,
                labelStyle: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                ),
                hintText: widget.primaryHint,
                hintStyle: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 12.5,
                ),
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.copper),
                ),
              ),
            ),
            if (widget.showSecondary) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _secondaryController,
                maxLines: 2,
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 13,
                ),
                decoration: InputDecoration(
                  labelText: widget.secondaryLabel,
                  labelStyle: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 12,
                  ),
                  filled: true,
                  fillColor: AppTheme.surfaceElevated,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                  ),
                ),
              ),
            ],
            if (_validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                _validationError!,
                style: const TextStyle(color: AppTheme.sosRed, fontSize: 11.5),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: widget.confirmColor,
            foregroundColor: widget.confirmTextColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

Future<void> _showLeaveFamilyDialog(BuildContext context, WidgetRef ref) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.surfaceBorder),
      ),
      title: const Row(
        children: [
          Icon(Icons.meeting_room_outlined, color: AppTheme.sosRed, size: 22),
          SizedBox(width: 8),
          Text(
            'Leave / Switch Room',
            style: TextStyle(color: AppTheme.textPrimary, fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: const Text(
        'If you leave this room, your live coordinates will no longer be shared with these members. You can immediately create a brand new room or join another room with an invite code.',
        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.sosRed,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('Leave Room'),
        ),
      ],
    ),
  );

  if (confirmed == true) {
    try {
      await ref.read(authRepositoryProvider).leaveFamily();
      ref.invalidate(currentFamilyProvider);
      ref.invalidate(familyMembersProvider);
      if (context.mounted) {
        context.go('/onboarding/family');
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to leave room: $e')),
        );
      }
    }
  }
}

Future<void> _confirmRemoveMember(
  BuildContext context,
  WidgetRef ref,
  String userId,
  String name,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.surfaceBorder),
      ),
      title: const Row(
        children: [
          Icon(Icons.person_remove_rounded, color: AppTheme.sosRed, size: 22),
          SizedBox(width: 8),
          Text(
            'Remove Member',
            style: TextStyle(color: AppTheme.textPrimary, fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: Text(
        'Are you sure you want to remove "$name" from this room? They will immediately lose access to the map and live locations.',
        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.sosRed,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('Remove'),
        ),
      ],
    ),
  );

  if (confirmed == true) {
    try {
      await ref.read(authRepositoryProvider).removeFamilyMember(userId);
      ref.invalidate(familyMembersProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('"$name" removed from room')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to remove member: $e')),
        );
      }
    }
  }
}

Future<void> _showFeatureRequestDialog(
  BuildContext context, {
  String? senderName,
  String? familyName,
}) async {
  final controller = TextEditingController();
  const targetEmail = 'shloksah094@gmail.com';

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.surfaceBorder),
      ),
      title: const Row(
        children: [
          Icon(Icons.auto_awesome_rounded, color: AppTheme.copperLight, size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Request a Feature',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Describe the feature or improvement you want. It will open directly in your email to send to $targetEmail.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, height: 1.4),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              maxLines: 4,
              minLines: 3,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Example: Add place arrival alerts, trip timeline, etc...',
                hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppTheme.copper),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
        ),
        ElevatedButton.icon(
          onPressed: () async {
            final text = controller.text.trim();
            if (text.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Please enter your feature request first.')),
              );
              return;
            }
            final body = StringBuffer()
              ..writeln('Feature Request (${AppConfig.appName} v${AppConfig.appVersion}):')
              ..writeln()
              ..writeln(text)
              ..writeln()
              ..writeln('---')
              ..writeln('From: ${senderName ?? 'Family User'}')
              ..writeln('Room: ${familyName ?? 'N/A'}');

            final mailUri = Uri(
              scheme: 'mailto',
              path: targetEmail,
              query:
                  'subject=${Uri.encodeComponent('${AppConfig.appName} v${AppConfig.appVersion} - Feature Request')}'
                  '&body=${Uri.encodeComponent(body.toString())}',
            );

            Navigator.pop(ctx);
            try {
              final launched = await launchUrl(
                mailUri,
                mode: LaunchMode.externalApplication,
              );
              if (!launched && context.mounted) {
                await Clipboard.setData(
                  ClipboardData(text: 'To: $targetEmail\n\n$body'),
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'No email app found. Copied request & $targetEmail to clipboard.',
                      ),
                    ),
                  );
                }
              }
            } catch (_) {
              await Clipboard.setData(
                ClipboardData(text: 'To: $targetEmail\n\n$body'),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Could not open mail app. Copied request & $targetEmail to clipboard.',
                    ),
                  ),
                );
              }
            }
          },
          icon: const Icon(Icons.send_rounded, size: 16),
          label: const Text('Send Mail'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.copper,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ],
    ),
  );
  controller.dispose();
}

Future<void> _handleDeleteGroup(
  BuildContext context,
  WidgetRef ref, {
  required String familyId,
  required String familyName,
}) async {
  final confirmed = await showTypedConfirmDeleteDialog(
    context,
    title: 'Delete "$familyName"?',
    description:
        'This permanently deletes the entire group, safe zones, temporary chats, and member links for everyone.\n\nTo continue, type the exact sentence below and tap Confirm Delete Group:',
    requiredPhrase: 'I want to delete this group',
    confirmLabel: 'Confirm Delete Group',
  );
  if (!confirmed || !context.mounted) return;

  final ok = await ref
      .read(authActionControllerProvider.notifier)
      .deleteFamilyGroup(familyId);
  if (!context.mounted) return;

  if (ok) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Group "$familyName" deleted.'),
        backgroundColor: AppTheme.successGreen,
      ),
    );
    context.go('/onboarding/family');
  } else {
    final err = ref.read(authActionControllerProvider).error;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Could not delete group: $err'),
        backgroundColor: AppTheme.sosRed,
      ),
    );
  }
}

Future<void> _handleDeleteProfile(
  BuildContext context,
  WidgetRef ref,
) async {
  final confirmed = await showTypedConfirmDeleteDialog(
    context,
    title: 'Delete Your Profile?',
    description:
        'This permanently removes your profile, location data, and account access from Nearo.\n\nTo continue, type the exact sentence below and tap Confirm Delete Profile:',
    requiredPhrase: 'I want to delete my profile',
    confirmLabel: 'Confirm Delete Profile',
  );
  if (!confirmed || !context.mounted) return;

  final ok =
      await ref.read(authActionControllerProvider.notifier).deleteMyProfile();
  if (!context.mounted) return;

  if (ok) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Your profile has been deleted.'),
        backgroundColor: AppTheme.successGreen,
      ),
    );
    context.go('/auth');
  } else {
    final err = ref.read(authActionControllerProvider).error;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Could not delete profile: $err'),
        backgroundColor: AppTheme.sosRed,
      ),
    );
  }
}

