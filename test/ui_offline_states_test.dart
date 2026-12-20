import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:family_location_tracker/core/theme/app_theme.dart';
import 'package:family_location_tracker/core/widgets/member_avatar_widget.dart';
import 'package:family_location_tracker/features/auth/domain/models/family_model.dart';
import 'package:family_location_tracker/features/auth/domain/models/profile_model.dart';
import 'package:family_location_tracker/features/auth/presentation/controllers/auth_controller.dart';
import 'package:family_location_tracker/features/auth/presentation/screens/sign_in_screen.dart';
import 'package:family_location_tracker/features/auth/presentation/widgets/account_and_moderation_dialogs.dart';
import 'package:family_location_tracker/features/auth/presentation/widgets/logout_confirm_dialog.dart';
import 'package:family_location_tracker/features/chat/domain/models/family_message_model.dart';
import 'package:family_location_tracker/features/geofence/presentation/screens/safe_places_screen.dart';
import 'package:family_location_tracker/features/map/domain/models/member_map_state.dart';
import 'package:family_location_tracker/features/map/presentation/widgets/custom_marker_generator.dart';
import 'package:family_location_tracker/features/map/presentation/widgets/mappls_marker_bitmap_builder.dart';
import 'package:family_location_tracker/features/map/presentation/widgets/member_bottom_sheet.dart';
import 'package:family_location_tracker/features/sos/domain/models/sos_alert_model.dart';
import 'package:family_location_tracker/features/sos/presentation/widgets/emergency_overlay.dart';
import 'package:family_location_tracker/features/sos/presentation/widgets/sos_panic_button.dart';

void main() {
  testWidgets('FamilyMemberMarkerWidget displays initial, battery, motion badge, and name', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(
          body: Center(
            child: FamilyMemberMarkerWidget(
              name: 'Mom',
              ringColor: AppTheme.copper,
              batteryLevel: 18,
              isCharging: false,
              isPaused: false,
              isSelected: true,
              motionIcon: '🚶',
              motionMode: 'Walking',
            ),
          ),
        ),
      ),
    );

    expect(find.text('M'), findsOneWidget);
    expect(find.text('18%'), findsOneWidget);
    expect(find.text('🚶'), findsOneWidget);
    expect(find.text('Mom'), findsOneWidget);
  });

  testWidgets('MemberBottomSheet shows 7-member cap counter, address summary, and actions', (tester) async {
    MemberMapState? locatedMember;
    MemberMapState? routedMember;

    const members = [
      MemberMapState(
        userId: 'u-1',
        name: 'Aarav',
        phoneModel: 'Pixel',
        role: 'admin',
        statusLabel: 'Available',
        lat: 19.076,
        lng: 72.877,
        batteryLevel: 88,
        isSelf: true,
        safePlaceName: 'Home',
      ),
      MemberMapState(
        userId: 'u-2',
        name: 'Priya',
        nickname: 'Mom',
        phoneModel: 'Galaxy',
        role: 'member',
        statusLabel: 'Available',
        lat: 19.085,
        lng: 72.890,
        speed: 5.0, // Walking
        batteryLevel: 14,
        resolvedAddress: 'Powai Lake Road, Mumbai',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Stack(
            children: [
              MemberBottomSheet(
                members: members,
                selectedMemberId: 'u-2',
                onLocateMember: (m) => locatedMember = m,
                onRouteToMember: (m) => routedMember = m,
                onFitAll: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('2/7'), findsOneWidget);

    await tester.tap(find.text('Locate').first);
    expect(locatedMember?.userId, equals('u-1'));

    // Expand sheet / scroll to reveal second member card ("Mom")
    await tester.drag(find.byType(ListView), const Offset(0, -240));
    await tester.pumpAndSettle();

    expect(find.text('Mom'), findsOneWidget);
    expect(find.text('Powai Lake Road, Mumbai'), findsOneWidget);

    await tester.tap(find.byTooltip('Route to Member').first);
    expect(routedMember?.userId, equals('u-2'));
  });

  testWidgets('SignInScreen clearly surfaces pending Mumbai Supabase configuration', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const SignInScreen(),
        ),
      ),
    );

    expect(find.text('Mumbai Backend Pending Configuration'), findsOneWidget);
    expect(find.text('Preview Mappls Map & Local Tools'), findsOneWidget);
  });

  testWidgets('SafePlacesScreen renders offline notice gracefully without Mumbai Supabase config', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const SafePlacesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No Safe Places Yet'), findsOneWidget);
    expect(
      find.textContaining('Waiting for Mumbai Supabase credentials in Phase 4'),
      findsOneWidget,
    );
  });

  testWidgets('SafePlacesScreen Add Zone bottom sheet renders controls cleanly without blank card', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentFamilyProvider.overrideWith(
            (ref) => FamilyModel(
              id: 'fam-1',
              name: 'HomeGroup',
              inviteCode: 'ABC123',
              createdBy: 'u-1',
              createdAt: DateTime.utc(2026, 12, 1),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const SafePlacesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_location_alt_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Add Safe Zone'), findsOneWidget);
    expect(find.text('Zone Name'), findsOneWidget);
    expect(find.text('Latitude'), findsOneWidget);
    expect(find.text('Longitude'), findsOneWidget);
    expect(find.text('Add Zone'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MemberBottomSheet renders 2/7 peer card with Route + Locate on 360px screen without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const members = [
      MemberMapState(
        userId: 'u-1',
        name: 'dark',
        phoneModel: 'Redmi 14 c',
        role: 'admin',
        statusLabel: 'Available',
        lat: 23.3441,
        lng: 85.3096,
        batteryLevel: 26,
        isSelf: true,
        resolvedAddress: 'Moti Fuel Centre, Pundag',
      ),
      MemberMapState(
        userId: 'u-2',
        name: 'Tera baap',
        phoneModel: 'moto',
        role: 'member',
        statusLabel: 'Available',
        lat: 25.57859,
        lng: 85.1376,
        distanceFromMe: 248300.0,
        batteryLevel: 86,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Stack(
            children: [
              MemberBottomSheet(
                members: members,
                selectedMemberId: null,
                onLocateMember: (_) {},
                onRouteToMember: (_) {},
                onFitAll: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2/7'), findsOneWidget);
    expect(find.text('dark'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -240));
    await tester.pumpAndSettle();

    expect(find.text('Tera baap'), findsOneWidget);
    expect(find.text('248.3 km away'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MemberBottomSheet swipes completely down to minimal bar without overflow', (tester) async {
    final sheetController = DraggableScrollableController();
    addTearDown(sheetController.dispose);

    const members = [
      MemberMapState(
        userId: 'u-1',
        name: 'dark',
        phoneModel: 'Redmi 14 c',
        role: 'admin',
        statusLabel: 'Available',
        lat: 23.3441,
        lng: 85.3096,
        batteryLevel: 26,
        isSelf: true,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Stack(
            children: [
              MemberBottomSheet(
                controller: sheetController,
                members: members,
                onLocateMember: (_) {},
                onFitAll: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    sheetController.jumpTo(0.065);
    await tester.pumpAndSettle();
    expect(sheetController.size, closeTo(0.065, 0.01));
    expect(tester.takeException(), isNull);

    sheetController.jumpTo(0.29);
    await tester.pumpAndSettle();
    expect(sheetController.size, closeTo(0.29, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('SosPanicButton tap confirmation dialog stays open without auto-closing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Center(
            child: SosPanicButton(onTrigger: () async {}),
          ),
        ),
      ),
    );

    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    expect(find.text('Send Emergency SOS?'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Send Emergency SOS?'), findsOneWidget);
    expect(find.text('SEND SOS'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Send Emergency SOS?'), findsNothing);
  });

  testWidgets('showLogoutConfirmDialog asks for confirmation before signing out', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showLogoutConfirmDialog(context, ref),
                child: const Text('Open Logout'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Logout'));
    await tester.pumpAndSettle();

    expect(find.text('Log Out?'), findsOneWidget);
    expect(
      find.textContaining('Are you sure you want to log out?'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Log Out?'), findsNothing);
  });

  test('FamilyMessageModel auto-expires cleanly after 2 hours', () {
    final now = DateTime.utc(2026, 12, 18, 12, 0);
    final activeMsg = FamilyMessageModel(
      id: 'm1',
      familyId: 'fam-1',
      userId: 'u-1',
      senderName: 'dark',
      message: 'Reached school safely',
      createdAt: now.subtract(const Duration(hours: 1)),
      expiresAt: now.add(const Duration(hours: 1)),
    );
    final expiredMsg = FamilyMessageModel(
      id: 'm2',
      familyId: 'fam-1',
      userId: 'u-1',
      senderName: 'dark',
      message: 'Old message',
      createdAt: now.subtract(const Duration(hours: 3)),
      expiresAt: now.subtract(const Duration(hours: 1)),
    );

    expect(activeMsg.isExpiredAt(now), isFalse);
    expect(activeMsg.remainingLabel(now), equals('1h left'));
    expect(expiredMsg.isExpiredAt(now), isTrue);
    expect(expiredMsg.remainingLabel(now), equals('Expiring'));
  });

  test('FamilyMemberModel enforces private admin alias and 3-request moderation flow', () {
    final profile = ProfileModel(
      id: 'u-2',
      name: 'Alex',
      phoneModel: 'Android',
      statusLabel: 'Available',
      updatedAt: DateTime.utc(2026, 12, 18),
    );
    final member = FamilyMemberModel(
      familyId: 'fam-1',
      userId: 'u-2',
      role: 'member',
      adminPrivateAlias: 'Little Bro (Admin Note)',
      nameChangeRequests: 3,
      nameRequestReason: 'Inappropriate handle',
      lastNameRequestAt: DateTime.utc(2026, 12, 18, 10, 0),
      forcedNameReason: 'Changed after 3 warnings',
      forcedNameUpdatedAt: DateTime.utc(2026, 12, 18, 11, 0),
      joinedAt: DateTime.utc(2026, 12, 1),
      profile: profile,
    );

    expect(member.effectiveDisplayName(viewerIsAdmin: true), equals('Little Bro (Admin Note)'));
    expect(member.effectiveDisplayName(viewerIsAdmin: false), equals('Alex'));
    expect(member.canAdminForceRename, isTrue);
    expect(member.hasUnacknowledgedForcedRename, isTrue);

    final twoReqMember = FamilyMemberModel(
      familyId: 'fam-1',
      userId: 'u-3',
      role: 'member',
      nameChangeRequests: 2,
      joinedAt: DateTime.utc(2026, 12, 1),
      profile: profile,
    );
    expect(twoReqMember.canAdminForceRename, isFalse);
  });

  testWidgets('MemberAvatarWidget renders preset icon avatars and initial fallbacks', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              MemberAvatarWidget(
                displayName: 'Dark',
                avatarUrl: 'preset:shield:D46A3E',
                size: 48,
              ),
              MemberAvatarWidget(
                displayName: 'Mom',
                avatarUrl: null,
                size: 48,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.shield_rounded), findsOneWidget);
    expect(find.text('M'), findsOneWidget);
  });

  testWidgets('EmergencyOverlay triggers dismiss/resolve callbacks cleanly on user actions', (tester) async {
    var routeCalled = false;
    var resolveCalled = false;

    final alert = SosAlertModel(
      id: 'sos-1',
      userId: 'peer-1',
      familyId: 'fam-1',
      lat: 23.351,
      lng: 85.287,
      active: true,
      createdAt: DateTime.utc(2026, 12, 18, 12, 0),
      senderName: 'Tera baap',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: EmergencyOverlay(
            alert: alert,
            onShowInAppRoute: () => routeCalled = true,
            onResolve: () => resolveCalled = true,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Plot Route on Map (Mappls)'));
    expect(routeCalled, isTrue);

    await tester.tap(find.text('Resolve Alert'));
    expect(resolveCalled, isTrue);
  });

  test('FamilyMemberModel caps nameChangeRequests at 3 and detects duplicate names', () {
    final capped = FamilyMemberModel.fromJson({
      'family_id': 'fam-1',
      'user_id': 'u-1',
      'role': 'member',
      'name_change_requests': 4,
      'last_name_request_at': '2026-12-19T05:00:00Z',
    });
    expect(capped.nameChangeRequests, equals(3));
    expect(capped.canAdminForceRename, isTrue);
    expect(capped.hasPendingNameChangeRequest, isFalse);

    final secondReport = FamilyMemberModel.fromJson({
      'family_id': 'fam-1',
      'user_id': 'u-1',
      'role': 'member',
      'name_change_requests': 2,
      'last_name_request_at': '2026-12-19T05:00:00Z',
    });
    expect(secondReport.hasPendingNameChangeRequest, isTrue);

    final peer = FamilyMemberModel(
      familyId: 'fam-1',
      userId: 'u-2',
      role: 'member',
      nickname: 'Alex',
      joinedAt: DateTime.utc(2026, 12, 18),
    );
    final self = FamilyMemberModel(
      familyId: 'fam-1',
      userId: 'u-1',
      role: 'member',
      nickname: 'alex',
      joinedAt: DateTime.utc(2026, 12, 18),
    );
    expect(
      findDuplicateNameMember([peer, self], candidateName: 'ALEX', excludeUserId: 'u-1'),
      equals(peer),
    );
    expect(
      findDuplicateNameMember([peer, self], candidateName: 'Sam', excludeUserId: 'u-1'),
      isNull,
    );
  });

  testWidgets('showNameReportPopupDialog shows Ignore and Change Now options', (tester) async {
    NameReportAction? chosen;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                chosen = await showNameReportPopupDialog(
                  context,
                  reportCount: 2,
                  reason: 'Use your real name',
                );
              },
              child: const Text('Open Report'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Report'));
    await tester.pumpAndSettle();

    expect(find.text('Name Reported (2/3)'), findsOneWidget);
    expect(find.text('Ignore'), findsOneWidget);
    expect(find.text('Change Now'), findsOneWidget);

    await tester.tap(find.text('Change Now'));
    await tester.pumpAndSettle();
    expect(chosen, equals(NameReportAction.changeNow));
  });

  testWidgets('showTypedConfirmDeleteDialog unlocks Confirm only when phrase matches', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showTypedConfirmDeleteDialog(
                  context,
                  title: 'Delete Group',
                  description: 'Type the exact phrase below:',
                  requiredPhrase: 'I want to delete this group',
                  confirmLabel: 'Confirm Delete Group',
                );
              },
              child: const Text('Open Delete'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Delete'));
    await tester.pumpAndSettle();

    // Tapping disabled button keeps dialog open
    await tester.tap(find.text('Confirm Delete Group'));
    await tester.pump();
    expect(find.text('Delete Group'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'I want to delete this group');
    await tester.pump();

    await tester.tap(find.text('Confirm Delete Group'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('MapplsMarkerBitmapBuilder generates valid PNG bytes for member pins', (tester) async {
    await tester.runAsync(() async {
      const member = MemberMapState(
        userId: 'u-1',
        name: 'Dark',
        phoneModel: 'Android',
        role: 'admin',
        statusLabel: 'Available',
        isSelf: true,
        batteryLevel: 85,
        isCharging: true,
        lat: 23.35,
        lng: 85.28,
        speed: 1.4,
      );
      final png = await MapplsMarkerBitmapBuilder.buildMemberPinBitmap(
        member,
        ringColor: AppTheme.copper,
        isSelected: false,
        isSos: false,
      );
      expect(png.length, greaterThan(500));
      // PNG magic header
      expect(png.sublist(0, 4), equals([0x89, 0x50, 0x4E, 0x47]));
    });
  });
}
