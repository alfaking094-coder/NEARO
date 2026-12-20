import 'package:flutter/material.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../domain/models/emergency_contact_model.dart';
import '../../domain/models/sos_alert_model.dart';
import '../../services/sos_service.dart';

class EmergencyOverlay extends StatelessWidget {
  final SosAlertModel alert;
  final VoidCallback onResolve;
  final VoidCallback? onShowInAppRoute;
  final VoidCallback? onNavigateExternal;

  const EmergencyOverlay({
    super.key,
    required this.alert,
    required this.onResolve,
    this.onShowInAppRoute,
    this.onNavigateExternal,
  });

  @override
  Widget build(BuildContext context) {
    final isSelf = alert.userId == SupabaseService.currentUserId;
    final senderTitle = isSelf ? 'Your Panic Button is Active' : '${alert.senderName ?? 'Family Member'} needs immediate help!';

    return PopScope(
      canPop: false,
      child: Material(
        color: Colors.black.withValues(alpha: 0.88),
        child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Pulsing Alarm Icon
              Center(
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: AppTheme.sosRed.withOpacity(0.2),
                    shape: BoxShape.circle,
                    border: Border.all(color: AppTheme.sosRed, width: 3),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.sosRed.withOpacity(0.5),
                        blurRadius: 30,
                        spreadRadius: 8,
                      ),
                    ],
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.white,
                      size: 44,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Title & Subtitle
              Text(
                isSelf ? 'EMERGENCY SOS ACTIVE' : '🚨 EMERGENCY SOS RECEIVED',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.sosRed,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                senderTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),

              // Details Glass Card
              GlassContainer(
                padding: const EdgeInsets.all(16),
                backgroundColor: AppTheme.surfaceElevated.withOpacity(0.9),
                borderColor: AppTheme.sosRed.withOpacity(0.5),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.location_on_rounded, color: AppTheme.sosRed, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Coordinates: ${alert.lat.toStringAsFixed(5)}, ${alert.lng.toStringAsFixed(5)}',
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Icon(Icons.access_time_filled_rounded, color: AppTheme.copperLight, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Triggered: ${alert.createdAt.toLocal().toString().split('.')[0]}',
                            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Emergency Contacts Quick Calling (Up to 4 contacts with phone dialer)
              FutureBuilder<List<EmergencyContactModel>>(
                future: SosService().getEmergencyContacts(alert.userId),
                builder: (context, snapshot) {
                  final contacts = snapshot.data ?? [];
                  if (contacts.isEmpty) return const SizedBox.shrink();

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        isSelf
                            ? '📞 Quick-Call Your Emergency Contacts:'
                            : '📞 Direct-Call ${alert.senderName ?? "Member"}\'s Contacts:',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...contacts.map((contact) => Padding(
                        padding: const EdgeInsets.only(bottom: 8.0),
                        child: Material(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => SosService.makePhoneCall(contact.phoneNumber),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: AppTheme.successGreen.withOpacity(0.15),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.phone_in_talk_rounded,
                                      color: AppTheme.successGreen,
                                      size: 18,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          contact.name,
                                          style: const TextStyle(
                                            color: AppTheme.textPrimary,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                        Text(
                                          contact.phoneNumber,
                                          style: const TextStyle(
                                            color: AppTheme.textSecondary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.arrow_forward_ios_rounded,
                                    color: AppTheme.copper,
                                    size: 14,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )),
                      const SizedBox(height: 12),
                    ],
                  );
                },
              ),

              // Action Buttons
              if (!isSelf) ...[
                if (onShowInAppRoute != null) ...[
                  AppButton(
                    text: 'Plot Route on Map (Mappls)',
                    icon: Icons.alt_route_rounded,
                    height: 48,
                    onPressed: onShowInAppRoute,
                  ),
                  const SizedBox(height: 10),
                ],
                // Turn-by-Turn External Navigation Deep Link
                AppButton(
                  text: 'Navigate to Member',
                  icon: Icons.directions_car_rounded,
                  variant: onShowInAppRoute != null
                      ? ButtonVariant.secondary
                      : ButtonVariant.primary,
                  height: 52,
                  onPressed: () {
                    onNavigateExternal?.call();
                    SosService.launchNavigation(alert.lat, alert.lng);
                  },
                ),
                const SizedBox(height: 12),
                AppButton(
                  text: 'Resolve Alert',
                  variant: ButtonVariant.secondary,
                  height: 48,
                  onPressed: onResolve,
                ),
              ] else ...[
                // Sender Resolve Button
                AppButton(
                  text: 'I Am Safe • Resolve Emergency',
                  variant: ButtonVariant.danger,
                  height: 52,
                  icon: Icons.check_circle_outline_rounded,
                  onPressed: onResolve,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    );
  }
}

