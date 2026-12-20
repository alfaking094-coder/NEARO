import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../services/tracking_service.dart';

class PermissionFlowScreen extends StatefulWidget {
  const PermissionFlowScreen({super.key});

  @override
  State<PermissionFlowScreen> createState() => _PermissionFlowScreenState();
}

class _PermissionFlowScreenState extends State<PermissionFlowScreen> {
  bool _hasForegroundLocation = false;
  bool _hasBackgroundLocation = false;
  bool _hasNotification = false;
  bool _hasBatteryOptimization = false;
  bool _isChecking = true;

  @override
  void initState() {
    super.initState();
    _checkPermissions();
  }

  Future<void> _checkPermissions() async {
    setState(() => _isChecking = true);
    final foreground = await Permission.locationWhenInUse.isGranted;
    final background = await Permission.locationAlways.isGranted;
    final notification = await Permission.notification.isGranted;
    final battery = await Permission.ignoreBatteryOptimizations.isGranted;

    if (mounted) {
      setState(() {
        _hasForegroundLocation = foreground;
        _hasBackgroundLocation = background;
        _hasNotification = notification;
        _hasBatteryOptimization = battery;
        _isChecking = false;
      });
    }
  }

  Future<void> _requestForegroundLocation() async {
    final status = await Permission.locationWhenInUse.request();
    if (status.isGranted) {
      await _checkPermissions();
    } else if (status.isPermanentlyDenied) {
      await openAppSettings();
    }
  }

  Future<void> _requestBackgroundLocation() async {
    // Show mandatory explanatory dialog first
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Allow All The Time', style: TextStyle(color: AppTheme.textPrimary)),
        content: const Text(
          'To share your live location with family when your screen is locked or the app is closed, select "Allow all the time" on the next system prompt.',
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
        ),
        actions: [
          AppButton(
            text: 'Continue to Prompt',
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    );

    final status = await Permission.locationAlways.request();
    if (status.isGranted) {
      await _checkPermissions();
    } else if (status.isPermanentlyDenied) {
      await openAppSettings();
    }
  }

  Future<void> _requestNotification() async {
    final status = await Permission.notification.request();
    if (status.isGranted) {
      await _checkPermissions();
    }
  }

  Future<void> _requestBatteryOptimization() async {
    final status = await Permission.ignoreBatteryOptimizations.request();
    if (status.isGranted) {
      await _checkPermissions();
    }
  }

  bool get _allRequiredGranted =>
      _hasForegroundLocation && _hasBackgroundLocation && _hasNotification;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Location Setup'),
      ),
      body: SafeArea(
        child: _isChecking
            ? const Center(child: CircularProgressIndicator(color: AppTheme.copper))
            : SingleChildScrollView(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Required Permissions',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'To enable reliable real-time tracking for your 4 family members, grant each permission below:',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
                    ),
                    const SizedBox(height: 24),

                    // Step 1: Foreground Location
                    _PermissionCard(
                      step: 1,
                      title: 'Precise Location (In Use)',
                      description: 'Allows reading GPS satellites when the app is active.',
                      isGranted: _hasForegroundLocation,
                      onTap: _requestForegroundLocation,
                    ),
                    const SizedBox(height: 12),

                    // Step 2: Background Location
                    _PermissionCard(
                      step: 2,
                      title: 'Background Location (Always)',
                      description: 'Essential for live updates when the phone is in your pocket.',
                      isGranted: _hasBackgroundLocation,
                      isEnabled: _hasForegroundLocation,
                      onTap: _hasForegroundLocation ? _requestBackgroundLocation : null,
                    ),
                    const SizedBox(height: 12),

                    // Step 3: Notifications
                    _PermissionCard(
                      step: 3,
                      title: 'Persistent Notification',
                      description: 'Keeps the Android foreground tracking service running continuously.',
                      isGranted: _hasNotification,
                      onTap: _requestNotification,
                    ),
                    const SizedBox(height: 12),

                    // Step 4: Battery Optimization Exemption
                    _PermissionCard(
                      step: 4,
                      title: 'Ignore Battery Optimizations',
                      description: 'Prevents the system from putting the GPS service to sleep.',
                      isGranted: _hasBatteryOptimization,
                      onTap: _requestBatteryOptimization,
                    ),
                    const SizedBox(height: 28),

                    // Continue Button
                    AppButton(
                      text: _allRequiredGranted ? 'View OEM Battery Guide' : 'Grant Permissions Above',
                      icon: Icons.arrow_forward_rounded,
                      onPressed: _allRequiredGranted
                          ? () => context.push('/tracking/battery-guide')
                          : null,
                    ),
                    const SizedBox(height: 12),
                    if (_allRequiredGranted)
                      TextButton(
                        onPressed: () async {
                          await TrackingService.instance.startTracking();
                          if (context.mounted) context.go('/home');
                        },
                        child: const Text(
                          'Skip Guide & Start Tracking Immediately',
                          style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  final int step;
  final String title;
  final String description;
  final bool isGranted;
  final bool isEnabled;
  final VoidCallback? onTap;

  const _PermissionCard({
    required this.step,
    required this.title,
    required this.description,
    required this.isGranted,
    this.isEnabled = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderColor: isGranted ? AppTheme.successGreen.withOpacity(0.5) : AppTheme.glassBorder,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isGranted
                  ? AppTheme.successGreen.withOpacity(0.2)
                  : AppTheme.surfaceElevated,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: isGranted
                  ? const Icon(Icons.check, color: AppTheme.successGreen, size: 20)
                  : Text(
                      '$step',
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!isGranted)
            ElevatedButton(
              onPressed: isEnabled ? onTap : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.copper,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Allow', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
            ),
        ],
      ),
    );
  }
}

