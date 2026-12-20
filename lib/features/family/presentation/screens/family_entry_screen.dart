import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../auth/domain/models/family_model.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../auth/presentation/widgets/account_and_moderation_dialogs.dart';
import '../../../auth/presentation/widgets/logout_confirm_dialog.dart';
import '../../services/room_share_service.dart';

class FamilyEntryScreen extends ConsumerStatefulWidget {
  const FamilyEntryScreen({super.key});

  @override
  ConsumerState<FamilyEntryScreen> createState() => _FamilyEntryScreenState();
}

class _FamilyEntryScreenState extends ConsumerState<FamilyEntryScreen> {
  bool _isCreating = true;

  final _createFormKey = GlobalKey<FormState>();
  final _joinFormKey = GlobalKey<FormState>();

  final _familyNameController = TextEditingController();
  final _inviteCodeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Check for deep link or invite code query parameter
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final codeParam = GoRouterState.of(context).uri.queryParameters['code'];
      if (codeParam != null && codeParam.trim().isNotEmpty) {
        setState(() {
          _isCreating = false;
          _inviteCodeController.text = _extractCode(codeParam);
        });
      }
    });
  }

  String _extractCode(String input) {
    final trimmed = input.trim();
    if (trimmed.contains('code=')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null && uri.queryParameters.containsKey('code')) {
        return uri.queryParameters['code']!.trim().toUpperCase();
      }
    }
    return trimmed.toUpperCase();
  }

  @override
  void dispose() {
    _familyNameController.dispose();
    _inviteCodeController.dispose();
    super.dispose();
  }

  Future<void> _handleCreateFamily() async {
    if (!_createFormKey.currentState!.validate()) return;
    final success = await ref
        .read(authActionControllerProvider.notifier)
        .createFamily(_familyNameController.text.trim());

    if (success && mounted) {
      // Re-fetch family to get the newly generated invite code
      final family = await ref.read(currentFamilyProvider.future);
      if (!mounted) return;
      if (family != null) {
        _showSuccessDialog(family.inviteCode, family.name);
      } else {
        context.go('/home');
      }
    }
  }

  Future<void> _handleJoinFamily() async {
    if (!_joinFormKey.currentState!.validate()) return;
    final code = _extractCode(_inviteCodeController.text);
    final success = await ref
        .read(authActionControllerProvider.notifier)
        .joinFamily(code);

    if (success && mounted) {
      final family = await ref.read(currentFamilyProvider.future);
      final repo = ref.read(authRepositoryProvider);
      final uid = repo.currentUser?.id;
      if (family != null && uid != null && mounted) {
        final members = await repo.getFamilyMembers(family.id);
        final self = members.where((m) => m.userId == uid).firstOrNull;
        if (self != null && mounted) {
          final conflict = findDuplicateNameMember(
            members,
            candidateName: self.displayName,
            excludeUserId: uid,
          );
          if (conflict != null) {
            await showDuplicateNameOptionDialog(
              context,
              ref,
              familyId: family.id,
              conflictingName: self.displayName,
              currentNickname: self.nickname,
            );
          }
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Joined room successfully!'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
      context.go('/home');
    }
  }

  void _showSuccessDialog(String inviteCode, String familyName) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppTheme.surfaceBorder),
        ),
        title: Text(
          '$familyName Created!',
          style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Share this 6-character code with up to 6 other members to join your room (7 members max):',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.copper.withOpacity(0.5)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        inviteCode,
                        style: const TextStyle(
                          color: AppTheme.copperLight,
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 4,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    icon: const Icon(Icons.copy_rounded, color: AppTheme.copperLight),
                    tooltip: 'Copy Code',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: inviteCode));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Invite code copied to clipboard')),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Maximum 7 members allowed per room / family group.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () {
                RoomShareService.showShareOptionsModal(
                  context: context,
                  roomName: familyName,
                  inviteCode: inviteCode,
                );
              },
              icon: const Icon(Icons.share_rounded, size: 16),
              label: const Text('Share (WhatsApp, Instagram, SMS)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.copper,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
        actions: [
          AppButton(
            text: 'Go to Family Map',
            onPressed: () {
              Navigator.of(ctx).pop();
              context.go('/map');
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authAction = ref.watch(authActionControllerProvider);
    final isLoading = authAction.isLoading;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Family Setup'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppTheme.textMuted),
            tooltip: 'Log Out',
            onPressed: () => showLogoutConfirmDialog(context, ref),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Segmented Toggle
              Container(
                height: 48,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _isCreating = true),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            color: _isCreating ? AppTheme.copper : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          alignment: Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Create Room / Family',
                              style: TextStyle(
                                color: _isCreating ? Colors.white : AppTheme.textSecondary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _isCreating = false),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            color: !_isCreating ? AppTheme.copper : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          alignment: Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Join Room with Code',
                              style: TextStyle(
                                color: !_isCreating ? Colors.white : AppTheme.textSecondary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Error display
              if (authAction.hasError) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: AppTheme.sosRed.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.sosRed.withOpacity(0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: AppTheme.sosRed, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          authAction.error.toString(),
                          style: const TextStyle(color: AppTheme.sosRed, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (_isCreating) ...[
                // Create Family Form
                GlassContainer(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _createFormKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.family_restroom_rounded, color: AppTheme.copperLight),
                            SizedBox(width: 10),
                            Text(
                              'Start a New Family Group',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'You will be designated as Family Admin and receive a 6-character invite code.',
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                        ),
                        const SizedBox(height: 20),
                        AppTextField(
                          controller: _familyNameController,
                          label: 'Family Name',
                          hint: 'e.g. Miller Family',
                          prefixIcon: Icons.home_outlined,
                          validator: (val) {
                            if (val == null || val.trim().length < 2) {
                              return 'Enter at least 2 characters';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 24),
                        AppButton(
                          text: 'Create Family',
                          isLoading: isLoading,
                          icon: Icons.add_circle_outline_rounded,
                          onPressed: _handleCreateFamily,
                        ),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                // Join Family Form
                GlassContainer(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _joinFormKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.key_rounded, color: AppTheme.copperLight),
                            SizedBox(width: 10),
                            Text(
                              'Enter 6-Character Invite Code',
                              style: TextStyle(
                                color: AppTheme.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Ask your family admin for their invite code to link your location.',
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                        ),
                        const SizedBox(height: 20),
                        AppTextField(
                          controller: _inviteCodeController,
                          label: 'Invite Code',
                          hint: 'e.g. 7K9X2P',
                          prefixIcon: Icons.pin_outlined,
                          keyboardType: TextInputType.text,
                          validator: (val) {
                            if (val == null || val.trim().length < 4) {
                              return 'Enter a valid invite code';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 24),
                        AppButton(
                          text: 'Join Family Group',
                          isLoading: isLoading,
                          icon: Icons.group_add_rounded,
                          onPressed: _handleJoinFamily,
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 24),
              // Privacy Info Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.surfaceBorder),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.shield_outlined, color: AppTheme.copperLight, size: 20),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Each room / family group is strictly capped at 7 members. Only confirmed room peers can view your coordinates.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 12, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

