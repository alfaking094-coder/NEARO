import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/glass_container.dart';

class EmptyFamilyView extends StatelessWidget {
  final String familyName;
  final String inviteCode;
  final int currentMemberCount;

  const EmptyFamilyView({
    super.key,
    required this.familyName,
    required this.inviteCode,
    this.currentMemberCount = 1,
  });

  @override
  Widget build(BuildContext context) {
    final remainingSlots = 7 - currentMemberCount;

    return GlassContainer(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.copper.withOpacity(0.15),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.copper.withOpacity(0.3)),
                ),
                child: const Icon(Icons.group_add_rounded, color: AppTheme.copperLight, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Waiting for Family ($currentMemberCount/7)',
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Invite $remainingSlots more ${remainingSlots == 1 ? 'member' : 'members'} to complete your group',
                      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // 7 Slot Visual Representation (Horizontal scrollable or flex)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: List.generate(7, (index) {
                final isFilled = index < currentMemberCount;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6.0),
                  child: Column(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isFilled ? AppTheme.copper : AppTheme.surfaceElevated,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isFilled ? AppTheme.copperLight : AppTheme.surfaceBorder,
                            width: isFilled ? 2.0 : 1.0,
                          ),
                        ),
                        child: Center(
                          child: Icon(
                            isFilled ? Icons.person_rounded : Icons.person_outline_rounded,
                            color: isFilled ? Colors.white : AppTheme.textMuted,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        isFilled ? (index == 0 ? 'You' : 'Member') : 'Slot ${index + 1}',
                        style: TextStyle(
                          color: isFilled ? AppTheme.textPrimary : AppTheme.textMuted,
                          fontSize: 10,
                          fontWeight: isFilled ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 22),

          // Invite Code Container
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.copper.withOpacity(0.4)),
            ),
            child: Row(
              children: [
                const Icon(Icons.key_rounded, size: 18, color: AppTheme.copperLight),
                const SizedBox(width: 8),
                const Text(
                  'Code: ',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                ),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      inviteCode,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 3.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: inviteCode));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Invite code copied to clipboard!'),
                        backgroundColor: AppTheme.successGreen,
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppTheme.copper.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.copy_rounded, size: 14, color: AppTheme.copperLight),
                        SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(
                            color: AppTheme.copperLight,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          AppButton(
            text: 'Share Family Invite Code',
            icon: Icons.share_rounded,
            height: 46,
            onPressed: () {
              Clipboard.setData(ClipboardData(
                text: 'Join our private family location sharing group "$familyName"! Enter invite code: $inviteCode',
              ));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Invitation message copied to clipboard! Send to your family.'),
                  backgroundColor: AppTheme.successGreen,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

