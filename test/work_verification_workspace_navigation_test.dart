import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:jobmate/features/profile/public_people_profile_page.dart';
import 'package:jobmate/features/work_attendance/work_attendance_pages.dart';
import 'package:jobmate/features/work_attendance/work_verification_pages.dart';
import 'package:jobmate/main.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/offline_realtime.dart';

void main() {
  testWidgets(
    'workspace navigation keeps one root Navigator across transitions',
    (tester) async {
      const companyId = '11111111-1111-4111-8111-111111111111';
      const preferences = MethodChannel(
        'plugins.flutter.io/shared_preferences',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        preferences,
        (call) async => call.method == 'getAll' ? <String, Object>{} : true,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(preferences, null));
      Future<void> signIn(String id) =>
          Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token':
                  'eyJhbGciOiJub25lIn0.eyJyb2xlIjoiYXV0aGVudGljYXRlZCJ9.',
              'token_type': 'bearer',
              'user': {'id': id, 'email': 'fixture@example.invalid'},
            }),
          );

      await tester.runAsync(() async {
        await Supabase.initialize(
          url: 'https://verification.example.invalid',
          publishableKey: 'fixture-key',
          authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            persistSession: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage(),
          ),
          realtimeClientOptions: offlineRealtimeOptions,
          httpClient: MockClient((request) async {
            final Object? response = switch (request.url.pathSegments.last) {
              'get_my_admin_invitation' => null,
              'users' => {
                'role':
                    request.url.queryParameters['user_id'] ==
                        'eq.worker-fixture'
                    ? 'job_seeker'
                    : 'employer',
                'status': 'active',
                'name': 'Demo',
              },
              'company_memberships' => [
                {
                  'company_id': companyId,
                  'member_role': 'owner',
                  'membership_status': 'active',
                },
              ],
              'companies' => {
                'company_id': companyId,
                'company_name': 'Example Company',
                'verification_status': 'verified',
              },
              _ => [],
            };
            return http.Response(
              jsonEncode(response),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        );
        addTearDown(() => Supabase.instance.dispose());
        await signIn('employer-fixture');
      });
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = createAppRouter(webChromeForTesting: true);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      final rootKey = router.configuration.navigatorKey;
      final rootNavigator = rootKey.currentState;
      expect(rootNavigator, isNotNull);
      final sidebar = find.byKey(const ValueKey('workspace-navigation'));
      Future<void> verifyRoute(String path) async {
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(router.routeInformationProvider.value.uri.path, path);
        expect(rootKey.currentState, same(rootNavigator));
        expect(find.byKey(rootKey, skipOffstage: false), findsOneWidget);
      }

      Future<void> open(String label, String path) async {
        await tester.tap(
          find.descendant(of: sidebar, matching: find.text(label)),
        );
        await verifyRoute(path);
      }

      Future<void> replayLocation(String path) async {
        await router.routeInformationProvider.didPushRouteInformation(
          RouteInformation(uri: Uri.parse(path)),
        );
        await verifyRoute(path);
      }

      await open('Work Verification', AppRoutes.workVerification);
      expect(find.byType(WorkVerificationPage), findsOneWidget);
      await open('Company Workers', AppRoutes.workers);
      await open('Work Verification', AppRoutes.workVerification);
      expect(find.byType(WorkVerificationPage), findsOneWidget);

      await replayLocation(AppRoutes.workers);
      await replayLocation(AppRoutes.workVerification);
      tester.view.physicalSize = const Size(680, 820);
      await verifyRoute(AppRoutes.workVerification);
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await open('Company Workers', AppRoutes.workers);
      tester.view.physicalSize = const Size(1440, 900);
      await verifyRoute(AppRoutes.workers);

      await replayLocation(
        AppRoutes.publicPeopleProfileLocation('public-user'),
      );
      expect(find.byType(PublicPeopleProfilePage), findsOneWidget);
      await open('Dashboard', AppRoutes.home);
      await open('Work Verification', AppRoutes.workVerification);

      await signIn('worker-fixture');
      router.refresh();
      await verifyRoute(AppRoutes.workVerification);
      expect(find.byType(WorkVerificationPage), findsNothing);
      expect(
        find.text('An active employer account is required.'),
        findsOneWidget,
      );
      await open('My Work Shifts', AppRoutes.workAttendance);
      expect(find.byType(WorkAttendancePage), findsOneWidget);

      await signIn('employer-fixture');
      router.refresh();
      await verifyRoute(AppRoutes.workAttendance);
      expect(find.byType(WorkAttendancePage), findsNothing);
      await open('Work Verification', AppRoutes.workVerification);
      expect(find.byType(WorkVerificationPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
