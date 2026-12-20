import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/glass_container.dart';

class PermissionDeniedCard extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback? onRetry;

  const PermissionDeniedCard({
    super.key,
    this.title = 'Location Permission Denied',
    this.message = 'Nearo requires "Allow all the time" location access to keep your family members (up to 7) connected in background.',
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(20),
      backgroundColor: AppTheme.surfaceElevated.withOpacity(0.9),
      borderColor: AppTheme.warningAmber.withOpacity(0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.warningAmber.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.shield_outlined,
                  color: AppTheme.warningAmber,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            message,
            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  text: 'Open System Settings',
                  height: 42,
                  variant: ButtonVariant.secondary,
                  icon: Icons.settings_rounded,
                  onPressed: () => openAppSettings(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppButton(
                  text: 'Review Permissions',
                  height: 42,
                  variant: ButtonVariant.primary,
                  onPressed: () {
                    context.push('/tracking/permissions');
                    onRetry?.call();
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

