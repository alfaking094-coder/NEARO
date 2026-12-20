import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../../core/widgets/member_avatar_widget.dart';
import '../../domain/models/family_model.dart';
import '../controllers/auth_controller.dart';
import '../widgets/account_and_moderation_dialogs.dart';
import '../widgets/logout_confirm_dialog.dart';

class ProfileSetupScreen extends ConsumerStatefulWidget {
  const ProfileSetupScreen({super.key});

  @override
  ConsumerState<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends ConsumerState<ProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();
  late TextEditingController _nameController;
  late TextEditingController _phoneController;
  String _selectedStatus = 'Available';
  String? _avatarUrl;
  bool _clearAvatar = false;

  static const List<String> _presetAvatars = [
    'preset:shield:D46A3E',
    'preset:star:14B8A6',
    'preset:bolt:8B5CF6',
    'preset:favorite:F43F5E',
    'preset:explore:0284C7',
    'preset:home:10B981',
  ];

  final List<String> _statusOptions = [
    'Available',
    'At Home',
    'In Transit',
    'Busy',
    'At Work',
    'At School',
  ];

  @override
  void initState() {
    super.initState();
    final profile = ref.read(currentUserProfileProvider).value;
    _nameController = TextEditingController(text: profile?.name ?? '');
    _phoneController = TextEditingController(text: profile?.phoneModel ?? 'Android Phone');
    _avatarUrl = profile?.avatarUrl;
    if (profile?.statusLabel != null && _statusOptions.contains(profile!.statusLabel)) {
      _selectedStatus = profile.statusLabel;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 160,
        maxHeight: 160,
        imageQuality: 65,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 180000 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Photo is large; pick a smaller image under 180 KB.'),
            backgroundColor: AppTheme.warningAmber,
          ),
        );
        return;
      }
      final mime = file.path.toLowerCase().endsWith('.png') ? 'png' : 'jpeg';
      final dataUri = 'data:image/$mime;base64,${base64Encode(bytes)}';
      if (mounted) {
        setState(() {
          _avatarUrl = dataUri;
          _clearAvatar = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick photo: $e')),
        );
      }
    }
  }

  Future<void> _showAvatarOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Change Profile Picture',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _pickImage(ImageSource.gallery);
                      },
                      icon: const Icon(Icons.photo_library_rounded,
                          color: AppTheme.copperLight, size: 18),
                      label: const Text('Gallery',
                          style: TextStyle(color: AppTheme.textPrimary)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppTheme.surfaceBorder),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _pickImage(ImageSource.camera);
                      },
                      icon: const Icon(Icons.camera_alt_rounded,
                          color: AppTheme.copperLight, size: 18),
                      label: const Text('Camera',
                          style: TextStyle(color: AppTheme.textPrimary)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppTheme.surfaceBorder),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'Or Choose Quick Avatar Icon',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: _presetAvatars.map((preset) {
                  final selected = _avatarUrl == preset;
                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        _avatarUrl = preset;
                        _clearAvatar = false;
                      });
                      Navigator.pop(ctx);
                    },
                    child: MemberAvatarWidget(
                      displayName: _nameController.text,
                      avatarUrl: preset,
                      size: 46,
                      borderWidth: selected ? 2.5 : 1,
                      borderColor:
                          selected ? AppTheme.copperLight : AppTheme.surfaceBorder,
                    ),
                  );
                }).toList(),
              ),
              if (_avatarUrl != null && _avatarUrl!.isNotEmpty) ...[
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _avatarUrl = null;
                      _clearAvatar = true;
                    });
                    Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: AppTheme.sosRed, size: 18),
                  label: const Text(
                    'Remove Profile Picture',
                    style: TextStyle(color: AppTheme.sosRed),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    final trimmedName = _nameController.text.trim();
    final family = ref.read(currentFamilyProvider).value;
    final members = ref.read(familyMembersProvider).value ?? const <FamilyMemberModel>[];
    final myUid = ref.read(authRepositoryProvider).currentUser?.id;
    if (family != null && myUid != null) {
      final self = members.where((m) => m.userId == myUid).firstOrNull;
      final effective = (self?.nickname != null && self!.nickname!.trim().isNotEmpty)
          ? self.nickname!.trim()
          : trimmedName;
      final conflict = findDuplicateNameMember(
        members,
        candidateName: effective,
        excludeUserId: myUid,
      );
      if (conflict != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '"$effective" is already used by another member in ${family.name}. Please choose another name.',
            ),
            backgroundColor: AppTheme.warningAmber,
          ),
        );
        return;
      }
    }

    final success = await ref.read(authActionControllerProvider.notifier).updateProfile(
          name: trimmedName,
          phoneModel: _phoneController.text.trim(),
          statusLabel: _selectedStatus,
          avatarUrl: _clearAvatar ? null : _avatarUrl,
          clearAvatar: _clearAvatar,
        );

    if (success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Profile updated successfully'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final authAction = ref.watch(authActionControllerProvider);
    final isLoading = authAction.isLoading;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Member Profile'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Avatar representation (Tap to change profile picture)
                Center(
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: _showAvatarOptions,
                        child: Stack(
                          children: [
                            MemberAvatarWidget(
                              displayName: _nameController.text.isNotEmpty
                                  ? _nameController.text
                                  : 'M',
                              avatarUrl: _avatarUrl,
                              size: 92,
                              fontSize: 34,
                              borderWidth: 2,
                              borderColor: AppTheme.copper,
                            ),
                            Positioned(
                              bottom: 0,
                              right: 0,
                              child: Container(
                                padding: const EdgeInsets.all(7),
                                decoration: const BoxDecoration(
                                  color: AppTheme.copper,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.camera_alt_rounded,
                                  size: 15,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: _showAvatarOptions,
                        icon: const Icon(Icons.photo_camera_outlined,
                            size: 16, color: AppTheme.copperLight),
                        label: const Text(
                          'Change Profile Picture',
                          style: TextStyle(
                            color: AppTheme.copperLight,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                GlassContainer(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppTextField(
                        controller: _nameController,
                        label: 'Display Name',
                        hint: 'e.g. Dad, Sarah',
                        prefixIcon: Icons.badge_outlined,
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter your name';
                          }
                          return null;
                        },
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 16),
                      AppTextField(
                        controller: _phoneController,
                        label: 'Device Model',
                        hint: 'e.g. Redmi Note 12',
                        prefixIcon: Icons.smartphone_outlined,
                      ),
                      const SizedBox(height: 20),

                      const Text(
                        'Status Label',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _statusOptions.map((status) {
                          final isSelected = _selectedStatus == status;
                          return ChoiceChip(
                            label: Text(status),
                            selected: isSelected,
                            onSelected: (selected) {
                              if (selected) setState(() => _selectedStatus = status);
                            },
                            backgroundColor: AppTheme.surfaceElevated,
                            selectedColor: AppTheme.copper,
                            labelStyle: TextStyle(
                              color: isSelected ? Colors.white : AppTheme.textSecondary,
                              fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                              fontSize: 13,
                            ),
                            side: BorderSide(
                              color: isSelected ? AppTheme.copper : AppTheme.surfaceBorder,
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                AppButton(
                  text: 'Save Profile',
                  isLoading: isLoading,
                  icon: Icons.check_circle_outline_rounded,
                  onPressed: _handleSave,
                ),
                const SizedBox(height: 14),

                OutlinedButton.icon(
                  onPressed: isLoading
                      ? null
                      : () => _showChangePasswordDialog(context, ref),
                  icon: const Icon(Icons.lock_reset_rounded,
                      size: 18, color: AppTheme.copperLight),
                  label: const Text(
                    'Change Password',
                    style: TextStyle(
                      color: AppTheme.copperLight,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: BorderSide(
                      color: AppTheme.copper.withValues(alpha: 0.45),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                OutlinedButton.icon(
                  onPressed: isLoading
                      ? null
                      : () => showLogoutConfirmDialog(context, ref),
                  icon: const Icon(Icons.logout_rounded,
                      size: 18, color: AppTheme.sosRed),
                  label: const Text(
                    'Log Out',
                    style: TextStyle(
                      color: AppTheme.sosRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    side: BorderSide(
                      color: AppTheme.sosRed.withValues(alpha: 0.45),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                OutlinedButton.icon(
                  onPressed: isLoading
                      ? null
                      : () async {
                          final confirmed = await showTypedConfirmDeleteDialog(
                            context,
                            title: 'Delete Your Profile?',
                            description:
                                'This permanently deletes your profile, location history, and account.\n\nType the sentence below and tap Confirm Delete Profile:',
                            requiredPhrase: 'I want to delete my profile',
                            confirmLabel: 'Confirm Delete Profile',
                          );
                          if (!confirmed || !context.mounted) return;
                          final ok = await ref
                              .read(authActionControllerProvider.notifier)
                              .deleteMyProfile();
                          if (!context.mounted) return;
                          if (ok) {
                            context.go('/auth');
                          } else {
                            final err =
                                ref.read(authActionControllerProvider).error;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Failed to delete profile: $err'),
                                backgroundColor: AppTheme.sosRed,
                              ),
                            );
                          }
                        },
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
                    minimumSize: const Size.fromHeight(46),
                    side: BorderSide(
                      color: AppTheme.sosRed.withValues(alpha: 0.5),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showChangePasswordDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final newPassword = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _ChangePasswordDialog(),
  );
  if (newPassword == null || !context.mounted) return;

  final ok = await ref
      .read(authActionControllerProvider.notifier)
      .changePassword(newPassword);
  if (!context.mounted) return;

  if (ok) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Password changed successfully.'),
        backgroundColor: AppTheme.successGreen,
      ),
    );
  } else {
    final err = ref.read(authActionControllerProvider).error;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Could not change password: $err'),
        backgroundColor: AppTheme.sosRed,
      ),
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _passController = TextEditingController();
  final _confirmController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _passController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _submit() {
    final p1 = _passController.text;
    final p2 = _confirmController.text;
    if (p1.length < 6) {
      setState(() => _error = 'Password must be at least 6 characters.');
      return;
    }
    if (p1 != p2) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    Navigator.pop(context, p1);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.surfaceBorder),
      ),
      title: const Row(
        children: [
          Icon(Icons.lock_reset_rounded, color: AppTheme.copperLight, size: 22),
          SizedBox(width: 8),
          Text(
            'Change Password',
            style: TextStyle(
              color: AppTheme.textPrimary,
              fontSize: 16.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _passController,
              obscureText: true,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'New Password (min 6 chars)',
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _confirmController,
              obscureText: true,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
              decoration: InputDecoration(
                labelText: 'Confirm New Password',
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: AppTheme.sosRed, fontSize: 12),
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
            backgroundColor: AppTheme.copper,
            foregroundColor: Colors.white,
          ),
          child: const Text('Update Password'),
        ),
      ],
    );
  }
}

