import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/member_avatar_widget.dart';

class CustomMarkerGenerator {
  CustomMarkerGenerator._();

  /// Distinct high-contrast colors for up to 7 family members.
  static const List<Color> memberColors = [
    AppTheme.copper,     // 1. Self (Copper)
    Color(0xFF14B8A6),   // 2. Teal
    Color(0xFF8B5CF6),   // 3. Violet
    Color(0xFFF59E0B),   // 4. Amber
    Color(0xFF0284C7),   // 5. Sky Blue
    Color(0xFF10B981),   // 6. Emerald Green
    Color(0xFFF43F5E),   // 7. Rose
  ];

  static Color colorForMember({
    required bool isSelf,
    required int memberIndex,
    bool isPaused = false,
    bool isSos = false,
  }) {
    if (isSos) return AppTheme.sosRed;
    if (isPaused) return AppTheme.textMuted;
    if (isSelf) return AppTheme.copper;
    return memberColors[memberIndex % memberColors.length];
  }
}

/// Custom marker card pin widget for each family member (up to 7).
/// Supports profile photo or initial, distinct color ring, battery badge,
/// motion activity emoji (🚶/🚲/🚗), and active selection/SOS state.
class FamilyMemberMarkerWidget extends StatelessWidget {
  static const Size markerSize = Size(92, 92);

  final String name;
  final String? avatarUrl;
  final Color ringColor;
  final int batteryLevel;
  final bool isCharging;
  final bool isPaused;
  final bool isSelected;
  final bool isSos;
  final String motionIcon;
  final String motionMode;
  final VoidCallback? onTap;

  const FamilyMemberMarkerWidget({
    super.key,
    required this.name,
    this.avatarUrl,
    required this.ringColor,
    required this.batteryLevel,
    required this.isCharging,
    required this.isPaused,
    this.isSelected = false,
    this.isSos = false,
    this.motionIcon = '🛑',
    this.motionMode = 'Stationary',
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasMotion = motionMode != 'Stationary';
    final batteryColor = isCharging
        ? AppTheme.successGreen
        : (batteryLevel <= 20 ? AppTheme.sosRed : AppTheme.surfaceElevated);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: markerSize.width,
        height: markerSize.height,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            SizedBox(
              width: 64,
              height: 58,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  // Pin pointer tail anchored near bottom center
                  Positioned(
                    bottom: 0,
                    child: CustomPaint(
                      size: const Size(16, 10),
                      painter: _PinTailPainter(color: ringColor),
                    ),
                  ),

                  // Avatar circle with colored border & glow
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: ringColor,
                        width: isSelected || isSos ? 3.5 : 2.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: ringColor.withValues(
                            alpha: isSos ? 0.65 : (isSelected ? 0.55 : 0.3),
                          ),
                          blurRadius: isSos || isSelected ? 12 : 6,
                          spreadRadius: isSos || isSelected ? 2 : 0,
                        ),
                      ],
                    ),
                    child: MemberAvatarWidget(
                      displayName: name,
                      avatarUrl: avatarUrl,
                      size: 48,
                      fontSize: 18,
                      backgroundColor: AppTheme.surface,
                    ),
                  ),

                  // Top-right Battery % / Charging Badge
                  Positioned(
                    top: -2,
                    right: 2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: batteryColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.background, width: 1.5),
                      ),
                      child: Text(
                        isCharging ? '⚡$batteryLevel' : '$batteryLevel%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ),

                  // Top-left Motion Indicator Badge (🚶/🚲/🚗) when moving
                  if (hasMotion)
                    Positioned(
                      top: -2,
                      left: 2,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: _motionBgColor(motionMode),
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.background, width: 1.5),
                        ),
                        child: Center(
                          child: Text(
                            motionIcon,
                            style: const TextStyle(fontSize: 11, height: 1.0),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            // Member Name Pill
            Container(
              constraints: const BoxConstraints(maxWidth: 88),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: isSelected
                    ? ringColor.withValues(alpha: 0.95)
                    : AppTheme.surface.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isSelected ? Colors.white70 : ringColor.withValues(alpha: 0.7),
                  width: 1,
                ),
              ),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected ? Colors.white : AppTheme.textPrimary,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Color _motionBgColor(String motionMode) {
    switch (motionMode) {
      case 'In Car':
        return AppTheme.infoBlue;
      case 'On Bike':
        return AppTheme.warningAmber;
      case 'Walking':
      default:
        return AppTheme.successGreen;
    }
  }
}

class _PinTailPainter extends CustomPainter {
  final Color color;

  const _PinTailPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _PinTailPainter oldDelegate) =>
      oldDelegate.color != color;
}
