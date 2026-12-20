import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';

class StatusCheckinSelector extends ConsumerWidget {
  const StatusCheckinSelector({super.key});

  static const List<Map<String, dynamic>> _statusOptions = [
    {
      'label': 'At Home',
      'icon': Icons.home_rounded,
      'color': AppTheme.successGreen,
    },
    {
      'label': 'In Transit',
      'icon': Icons.directions_car_rounded,
      'color': AppTheme.infoBlue,
    },
    {
      'label': 'Busy',
      'icon': Icons.do_not_disturb_on_rounded,
      'color': AppTheme.warningAmber,
    },
    {
      'label': 'Need Help',
      'icon': Icons.warning_rounded,
      'color': AppTheme.sosRed,
    },
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentUserProfileProvider).value;
    final currentStatus = profile?.statusLabel ?? 'Available';

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: _statusOptions.map((opt) {
          final label = opt['label'] as String;
          final icon = opt['icon'] as IconData;
          final color = opt['color'] as Color;
          final isSelected = currentStatus == label;

          return Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: GestureDetector(
              onTap: () async {
                await HapticFeedback.lightImpact();
                final profile = ref.read(currentUserProfileProvider).value;
                if (profile != null) {
                  await ref.read(authActionControllerProvider.notifier).updateProfile(
                        name: profile.name,
                        phoneModel: profile.phoneModel,
                        statusLabel: label,
                      );
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected ? color.withOpacity(0.2) : AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected ? color : AppTheme.surfaceBorder,
                    width: isSelected ? 1.5 : 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 15,
                      color: isSelected ? color : AppTheme.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        color: isSelected ? Colors.white : AppTheme.textSecondary,
                        fontSize: 12,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

