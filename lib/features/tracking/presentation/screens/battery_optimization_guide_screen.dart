import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/glass_container.dart';
import '../../services/tracking_service.dart';

class BatteryOptimizationGuideScreen extends StatefulWidget {
  const BatteryOptimizationGuideScreen({super.key});

  @override
  State<BatteryOptimizationGuideScreen> createState() =>
      _BatteryOptimizationGuideScreenState();
}

class _BatteryOptimizationGuideScreenState
    extends State<BatteryOptimizationGuideScreen> {
  int _selectedBrandIndex = 0;

  final List<Map<String, dynamic>> _brands = [
    {
      'name': 'Xiaomi / POCO / Redmi',
      'ui': 'MIUI / HyperOS',
      'steps': [
        'Open Settings -> Apps -> Manage Apps -> Nearo.',
        'Enable "Autostart" (toggle ON).',
        'Tap "Battery Saver" and select "No Restrictions".',
        'Open Recent Apps screen, long press Nearo, and tap the Padlock icon to lock it in memory.',
      ],
    },
    {
      'name': 'Oppo / Realme',
      'ui': 'ColorOS / Realme UI',
      'steps': [
        'Open Settings -> Battery -> More Battery Settings.',
        'Select "Optimize Battery Use" -> Nearo -> Choose "Don\'t optimize".',
        'Go to App Info -> Battery usage -> Enable "Allow background activity" & "Allow auto-launch".',
        'Lock app in the recent apps tray.',
      ],
    },
    {
      'name': 'Vivo / iQOO',
      'ui': 'FuntouchOS / OriginOS',
      'steps': [
        'Open Settings -> Battery -> High background power consumption.',
        'Find Nearo and enable "Allow high background power consumption".',
        'Go to Settings -> More Settings -> Applications -> Autostart -> Turn ON for Nearo.',
      ],
    },
    {
      'name': 'Samsung',
      'ui': 'One UI',
      'steps': [
        'Open Settings -> Apps -> Nearo -> Battery.',
        'Select "Unrestricted" (do NOT leave on Optimized).',
        'Settings -> Device Care -> Battery -> Background usage limits -> Add Nearo to "Never sleeping apps".',
      ],
    },
  ];

  @override
  Widget build(BuildContext context) {
    final currentBrand = _brands[_selectedBrandIndex];

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Background Durability'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.battery_charging_full_rounded, color: AppTheme.copperLight, size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Keep Location Sharing Alive',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Android phone manufacturers aggressively kill background services to save battery. Follow the instructions for your phone brand below:',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 20),

              // Brand Selector Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: List.generate(_brands.length, (idx) {
                    final brand = _brands[idx];
                    final isSelected = _selectedBrandIndex == idx;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: ChoiceChip(
                        label: Text(brand['name'] as String),
                        selected: isSelected,
                        onSelected: (selected) {
                          if (selected) setState(() => _selectedBrandIndex = idx);
                        },
                        backgroundColor: AppTheme.surfaceElevated,
                        selectedColor: AppTheme.copper,
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : AppTheme.textSecondary,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          fontSize: 12,
                        ),
                        side: BorderSide(
                          color: isSelected ? AppTheme.copper : AppTheme.surfaceBorder,
                        ),
                      ),
                    );
                  }),
                ),
              ),
              const SizedBox(height: 20),

              // Steps Card
              GlassContainer(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          currentBrand['name'] as String,
                          style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            currentBrand['ui'] as String,
                            style: const TextStyle(color: AppTheme.copperLight, fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    ...List.generate(
                      (currentBrand['steps'] as List<String>).length,
                      (i) => Padding(
                        padding: const EdgeInsets.only(bottom: 12.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              decoration: const BoxDecoration(
                                color: AppTheme.copper,
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Text(
                                  '${i + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                (currentBrand['steps'] as List<String>)[i],
                                style: const TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontSize: 13,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Button to directly open Android App Info Settings
              AppButton(
                text: 'Open Android System App Settings',
                variant: ButtonVariant.outline,
                icon: Icons.settings_outlined,
                onPressed: () => openAppSettings(),
              ),
              const SizedBox(height: 14),

              // Completion Button
              AppButton(
                text: 'Complete Setup & Start Sharing',
                icon: Icons.check_circle_rounded,
                onPressed: () async {
                  await TrackingService.instance.startTracking();
                  if (context.mounted) context.go('/home');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

