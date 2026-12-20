import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../../../core/widgets/member_avatar_widget.dart';
import '../../../../core/widgets/skeleton_loader.dart';
import '../../domain/models/member_map_state.dart';
import 'custom_marker_generator.dart';

class MemberBottomSheet extends StatefulWidget {
  final List<MemberMapState> members;
  final String? selectedMemberId;
  final bool isLoading;
  final DraggableScrollableController? controller;
  final ValueChanged<MemberMapState> onLocateMember;
  final ValueChanged<MemberMapState>? onRouteToMember;
  final VoidCallback onFitAll;

  const MemberBottomSheet({
    super.key,
    required this.members,
    this.selectedMemberId,
    this.isLoading = false,
    this.controller,
    required this.onLocateMember,
    this.onRouteToMember,
    required this.onFitAll,
  });

  @override
  State<MemberBottomSheet> createState() => _MemberBottomSheetState();
}

class _MemberBottomSheetState extends State<MemberBottomSheet> {
  late final DraggableScrollableController _internalController;
  bool _isMinimized = false;

  DraggableScrollableController get _effectiveController =>
      widget.controller ?? _internalController;

  @override
  void initState() {
    super.initState();
    _internalController = DraggableScrollableController();
    _effectiveController.addListener(_onSheetExtentChanged);
  }

  void _onSheetExtentChanged() {
    if (!mounted || !_effectiveController.isAttached) return;
    final minimized = _effectiveController.size <= 0.12;
    if (minimized != _isMinimized) {
      setState(() => _isMinimized = minimized);
    }
  }

  @override
  void dispose() {
    _effectiveController.removeListener(_onSheetExtentChanged);
    _internalController.dispose();
    super.dispose();
  }

  void _toggleExpandCollapse() {
    if (!_effectiveController.isAttached) return;
    final target = _effectiveController.size <= 0.12 ? 0.30 : 0.065;
    _effectiveController.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      controller: _effectiveController,
      initialChildSize: 0.29,
      minChildSize: 0.065,
      maxChildSize: 0.72,
      snap: true,
      snapSizes: const [0.065, 0.29, 0.72],
      builder: (BuildContext context, ScrollController scrollController) {
        final itemCount = widget.isLoading ? 4 : widget.members.length;
        return GlassContainer(
          borderRadius: 24,
          padding: EdgeInsets.zero,
          backgroundColor: AppTheme.surface.withOpacity(0.92),
          borderColor: AppTheme.surfaceBorder,
          child: ListView.builder(
            controller: scrollController,
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 12),
            itemCount: itemCount + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleExpandCollapse,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        child: Column(
                          children: [
                            // Pill handle
                            Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: AppTheme.textMuted.withOpacity(0.55),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      const Flexible(
                                        child: Text(
                                          'Family Members',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: AppTheme.textPrimary,
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppTheme.copper.withOpacity(0.2),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '${widget.members.length}/7',
                                          style: const TextStyle(
                                            color: AppTheme.copperLight,
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        _isMinimized
                                            ? Icons.keyboard_arrow_up_rounded
                                            : Icons.keyboard_arrow_down_rounded,
                                        size: 18,
                                        color: AppTheme.textMuted,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                TextButton.icon(
                                  onPressed: widget.onFitAll,
                                  icon: const Icon(
                                    Icons.crop_free_rounded,
                                    size: 15,
                                    color: AppTheme.copperLight,
                                  ),
                                  label: const Text(
                                    'Fit All',
                                    style: TextStyle(
                                      color: AppTheme.copperLight,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 32),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    backgroundColor: AppTheme.surfaceElevated,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: AppTheme.surfaceBorder),
                      const SizedBox(height: 8),
                    ],
                  ),
                );
              }

              final itemIndex = index - 1;
              if (widget.isLoading) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                  child: MemberCardSkeleton(),
                );
              }

              final member = widget.members[itemIndex];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                child: _MemberCard(
                  member: member,
                  memberIndex: itemIndex,
                  isSelected: member.userId == widget.selectedMemberId,
                  onLocate: () => widget.onLocateMember(member),
                  onRoute: (!member.isSelf && widget.onRouteToMember != null)
                      ? () => widget.onRouteToMember!(member)
                      : null,
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _MemberCard extends StatelessWidget {
  final MemberMapState member;
  final int memberIndex;
  final bool isSelected;
  final VoidCallback onLocate;
  final VoidCallback? onRoute;

  const _MemberCard({
    required this.member,
    required this.memberIndex,
    this.isSelected = false,
    required this.onLocate,
    this.onRoute,
  });

  @override
  Widget build(BuildContext context) {
    final ringColor = member.isSelf
        ? AppTheme.copper
        : CustomMarkerGenerator.memberColors[memberIndex % CustomMarkerGenerator.memberColors.length];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated.withOpacity(isSelected ? 0.85 : 0.6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected
              ? ringColor
              : (member.isSelf ? AppTheme.copper.withOpacity(0.4) : AppTheme.surfaceBorder),
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Member Avatar
          Stack(
            children: [
              MemberAvatarWidget(
                displayName: member.displayName,
                avatarUrl: member.avatarUrl,
                size: 58,
                fontSize: 21,
                backgroundColor: AppTheme.surface,
                borderColor: ringColor,
                borderWidth: 2.5,
              ),
              // Small status dot
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: member.sharingPaused
                        ? AppTheme.warningAmber
                        : (member.hasLocation ? AppTheme.successGreen : AppTheme.textMuted),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppTheme.surface, width: 2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),

          // Member Details
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      member.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    if (member.isSelf)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: AppTheme.copper.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text(
                          'YOU',
                          style: TextStyle(color: AppTheme.copperLight, fontSize: 9, fontWeight: FontWeight.bold),
                        ),
                      ),
                    if (member.role == 'admin')
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceBorder,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text(
                          'ADMIN',
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 9, fontWeight: FontWeight.bold),
                        ),
                      ),
                  ],
                ),
                if (member.hasCustomNickname) ...[
                  Text(
                    'Real Name: ${member.realName}',
                    style: TextStyle(
                      color: AppTheme.textMuted.withOpacity(0.9),
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
                const SizedBox(height: 3),

                // Distance & Status Label
                Row(
                  children: [
                    Flexible(
                      flex: 3,
                      child: Text(
                        member.formattedDistance,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.copperLight,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text('•', style: TextStyle(color: AppTheme.textMuted, fontSize: 10)),
                    const SizedBox(width: 5),
                    Flexible(
                      flex: 2,
                      child: Text(
                        member.effectiveStatus,
                        maxLines: 1,
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),

                // Cached Safe Zone, Mappls Address, or Live Lat/Lng Coordinates
                if (member.locationSummary != null || member.hasLocation) ...[
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined,
                          size: 12, color: AppTheme.textMuted),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          member.locationSummary ??
                              '${member.lat!.toStringAsFixed(5)}, ${member.lng!.toStringAsFixed(5)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],

                // Low Battery Alert Warning Banner if < 15%
                if (member.isLowBattery) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.sosRed.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: AppTheme.sosRed.withOpacity(0.4)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.battery_alert_rounded, size: 12, color: AppTheme.sosRed),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Low Battery (${member.batteryLevel}%) • Charge needed',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.sosRed,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Realtime Motion Activity Badge (Walking, On Bike, In Car)
                if (member.motionMode != 'Stationary') ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: member.motionMode == 'In Car'
                          ? const Color(0xFF0284C7).withOpacity(0.18)
                          : (member.motionMode == 'On Bike'
                              ? const Color(0xFFF59E0B).withOpacity(0.18)
                              : const Color(0xFF10B981).withOpacity(0.18)),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: member.motionMode == 'In Car'
                            ? const Color(0xFF0284C7).withOpacity(0.4)
                            : (member.motionMode == 'On Bike'
                                ? const Color(0xFFF59E0B).withOpacity(0.4)
                                : const Color(0xFF10B981).withOpacity(0.4)),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(member.motionIcon, style: const TextStyle(fontSize: 11)),
                        const SizedBox(width: 4),
                        Text(
                          '${member.motionMode} • ${member.speedKmH.toStringAsFixed(0)} km/h',
                          style: TextStyle(
                            color: member.motionMode == 'In Car'
                                ? const Color(0xFF38BDF8)
                                : (member.motionMode == 'On Bike'
                                    ? const Color(0xFFFCD34D)
                                    : const Color(0xFF34D399)),
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Telemetry: Battery % + Last Updated
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          member.isCharging
                              ? Icons.battery_charging_full_rounded
                              : (member.batteryLevel <= 20
                                  ? Icons.battery_alert_rounded
                                  : Icons.battery_std_rounded),
                          size: 14,
                          color: member.isCharging
                              ? AppTheme.successGreen
                              : (member.batteryLevel <= 20 ? AppTheme.sosRed : AppTheme.textSecondary),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '${member.batteryLevel}%${member.isCharging ? ' ⚡' : ''}',
                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                    const Text('•', style: TextStyle(color: AppTheme.textMuted, fontSize: 10)),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.access_time_rounded, size: 12, color: AppTheme.textMuted.withOpacity(0.8)),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            member.relativeLastSeen,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          // Action Buttons ("Locate" + Optional "Route" stacked cleanly to prevent horizontal overflow)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              ElevatedButton(
                onPressed: member.hasLocation ? onLocate : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.copper,
                  disabledBackgroundColor: AppTheme.surfaceElevated,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.navigation_rounded, size: 14),
                    SizedBox(width: 4),
                    Text(
                      'Locate',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
              if (onRoute != null) ...[
                const SizedBox(height: 6),
                Tooltip(
                  message: 'Route to Member',
                  child: OutlinedButton.icon(
                    onPressed: member.hasLocation ? onRoute : null,
                    icon: const Icon(
                      Icons.alt_route_rounded,
                      size: 14,
                      color: AppTheme.copperLight,
                    ),
                    label: const Text(
                      'Route',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.copperLight,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: AppTheme.surface,
                      side: BorderSide(
                        color: AppTheme.copper.withValues(alpha: 0.35),
                      ),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

