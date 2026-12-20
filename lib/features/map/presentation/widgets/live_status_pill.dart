import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../data/realtime_subscription_service.dart';

class LiveStatusPill extends StatelessWidget {
  final RealtimeConnectionStatus status;
  final VoidCallback? onTap;

  const LiveStatusPill({
    super.key,
    required this.status,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    Color indicatorColor;
    String label;
    IconData? icon;

    switch (status) {
      case RealtimeConnectionStatus.live:
        indicatorColor = AppTheme.successGreen;
        label = 'Live';
        break;
      case RealtimeConnectionStatus.reconnecting:
        indicatorColor = AppTheme.warningAmber;
        label = 'Reconnecting...';
        icon = Icons.sync_rounded;
        break;
      case RealtimeConnectionStatus.offline:
        indicatorColor = AppTheme.sosRed;
        label = 'Offline';
        icon = Icons.cloud_off_rounded;
        break;
    }

    return GestureDetector(
      onTap: onTap,
      child: GlassContainer(
        borderRadius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        backgroundColor: AppTheme.surface.withOpacity(0.85),
        borderColor: indicatorColor.withOpacity(0.3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: indicatorColor),
              const SizedBox(width: 6),
            ] else ...[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: indicatorColor,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: indicatorColor.withOpacity(0.6),
                      blurRadius: 6,
                      spreadRadius: 1,
                    )
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                color: indicatorColor,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

