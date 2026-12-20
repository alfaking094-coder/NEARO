import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_theme.dart';
import '../controllers/auth_controller.dart';

/// Prompts the user to confirm before signing out so accidental taps cannot
/// interrupt live family tracking.
Future<void> showLogoutConfirmDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppTheme.surfaceBorder),
      ),
      title: const Row(
        children: [
          Icon(Icons.logout_rounded, color: AppTheme.sosRed),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Log Out?',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: const Text(
        'Are you sure you want to log out? Live location sharing will pause until you sign back in.',
        style: TextStyle(
          color: AppTheme.textSecondary,
          fontSize: 13,
          height: 1.45,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AppTheme.textMuted),
          ),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.sosRed,
            foregroundColor: Colors.white,
          ),
          child: const Text('Log Out'),
        ),
      ],
    ),
  );

  if (confirmed == true && context.mounted) {
    await ref.read(authActionControllerProvider.notifier).signOut();
    if (context.mounted) {
      context.go('/sign-in');
    }
  }
}
