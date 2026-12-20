import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../config/app_config.dart';
import '../../features/auth/presentation/controllers/auth_controller.dart';
import '../../features/auth/presentation/screens/profile_setup_screen.dart';
import '../../features/auth/presentation/screens/sign_in_screen.dart';
import '../../features/family/presentation/screens/family_entry_screen.dart';
import '../../features/home/presentation/screens/home_shell_screen.dart';
import '../../features/map/presentation/screens/family_map_screen.dart';
import '../../features/tracking/presentation/screens/battery_optimization_guide_screen.dart';
import '../../features/tracking/presentation/screens/permission_flow_screen.dart';
import '../../features/sos/presentation/screens/emergency_contacts_screen.dart';
import '../../features/geofence/presentation/screens/safe_places_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  // Listen to current user auth state
  final currentUser = ref.watch(currentUserProvider);
  final offlinePreview =
      !AppConfig.hasSupabaseConfig && ref.watch(offlinePreviewModeProvider);

  return GoRouter(
    initialLocation: '/map',
    debugLogDiagnostics: false,
    redirect: (BuildContext context, GoRouterState state) {
      final isAuthenticated = currentUser != null;
      final isAuthRoute = state.matchedLocation == '/sign-in';
      final isPreviewAllowedRoute = offlinePreview &&
          (state.matchedLocation == '/map' ||
              state.matchedLocation == '/safe-places' ||
              state.matchedLocation == '/tracking/permissions' ||
              state.matchedLocation == '/tracking/battery-guide');

      if (isPreviewAllowedRoute) {
        return null;
      }

      // 1. If not authenticated and not on sign-in, redirect to sign-in
      if (!isAuthenticated && !isAuthRoute) {
        return '/sign-in';
      }

      // 2. If authenticated and on sign-in, forward to map
      if (isAuthenticated && isAuthRoute) {
        return '/map';
      }

      return null; // No redirection needed
    },
    routes: [
      GoRoute(
        path: '/sign-in',
        builder: (context, state) => const SignInScreen(),
      ),
      GoRoute(
        path: '/map',
        builder: (context, state) => const FamilyMapScreen(),
      ),
      GoRoute(
        path: '/home',
        builder: (context, state) => const HomeShellScreen(),
      ),
      GoRoute(
        path: '/onboarding/family',
        builder: (context, state) => const FamilyEntryScreen(),
      ),
      GoRoute(
        path: '/join',
        redirect: (context, state) {
          final code = state.uri.queryParameters['code'];
          if (code != null && code.isNotEmpty) {
            return '/onboarding/family?code=$code';
          }
          return '/onboarding/family';
        },
      ),
      GoRoute(
        path: '/profile',
        builder: (context, state) => const ProfileSetupScreen(),
      ),
      GoRoute(
        path: '/tracking/permissions',
        builder: (context, state) => const PermissionFlowScreen(),
      ),
      GoRoute(
        path: '/tracking/battery-guide',
        builder: (context, state) => const BatteryOptimizationGuideScreen(),
      ),
      GoRoute(
        path: '/emergency-contacts',
        builder: (context, state) => const EmergencyContactsScreen(),
      ),
      GoRoute(
        path: '/safe-places',
        builder: (context, state) => const SafePlacesScreen(),
      ),
    ],
  );
});

