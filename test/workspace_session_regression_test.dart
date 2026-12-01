import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:jobmate/main.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/navigation/workspace_memory.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('account changes isolate data, views and pending responses', () async {
    String? actor = 'employer';
    final memory = WorkspaceMemory(actor: () => actor);
    addTearDown(memory.dispose);
    const key = ('employer', 'postings', 'company-a');
    final oldView = memory.view(AppRoutes.jobPostings)!..fields = 'private';
    await memory.read(key, () async => 'old postings');
    final response = Completer<String>();
    final pending = memory.read(key, () => response.future);
    final discarded = expectLater(pending, throwsStateError);
    await Future<void>.value();

    actor = null;
    expect(memory.peek<String>(key), isNull);
    expect(memory.view(AppRoutes.jobPostings), isNull);
    memory.reset();
    actor = 'job-seeker';
    memory.reset();
    expect(memory.view(AppRoutes.jobPostings), isNot(same(oldView)));
    expect(memory.view(AppRoutes.jobPostings)?.fields, isNull);
    response.complete('old in-flight postings');
    await discarded;
    expect(memory.peek<String>(key), isNull);
  });

  test(
    'permission loss clears values while tracking independent access checks',
    () async {
      final memory = WorkspaceMemory(actor: () => 'admin');
      addTearDown(memory.dispose);
      expect(memory.observeAccess('account', 'active'), isFalse);
      expect(memory.observeAccess('moderation', true), isFalse);
      await memory.read('directory', () async => 'directory records');
      expect(memory.observeAccess('moderation', false), isTrue);
      expect(memory.peek<String>('directory'), isNull);
      final revision = memory.revision;
      expect(memory.observeAccess('moderation', false), isFalse);
      expect(memory.revision, revision);
      expect(memory.observeAccess('account', 'suspended'), isTrue);
    },
  );

  test('invalidation replaces a read started before a mutation', () async {
    final memory = WorkspaceMemory(actor: () => 'job-seeker');
    addTearDown(memory.dispose);
    const key = ('job_seeker', 'applications');
    final oldRead = Completer<String>();
    final currentRead = Completer<String>();
    var reads = 0;
    Future<String> fetch() =>
        ++reads == 1 ? oldRead.future : currentRead.future;

    final beforeMutation = memory.read(key, fetch);
    final duplicate = memory.read(key, fetch);
    await Future<void>.value();
    expect(reads, 1);
    memory.invalidate((entry) => entry == key);
    final refresh = memory.read(key, fetch);
    oldRead.complete('pending');
    await Future<void>.value();
    expect(memory.peek<String>(key), isNull);
    currentRead.complete('accepted');
    expect(await Future.wait([beforeMutation, duplicate, refresh]), [
      'accepted',
      'accepted',
      'accepted',
    ]);
    expect(reads, 2);
    expect(memory.peek<String>(key), 'accepted');
  });

  testWidgets(
    'postings recheck company access before showing cached records on route return',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const preferences = MethodChannel(
        'plugins.flutter.io/shared_preferences',
      );
      messenger.setMockMethodCallHandler(
        preferences,
        (call) async => call.method == 'getAll' ? <String, Object>{} : true,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(preferences, null));
      var company = 'company-a';
      var status = 'active';
      var companyChecks = 0;
      final postingReads = <String>[];
      Completer<void>? membershipCheck;
      await tester.runAsync(() async {
        await Supabase.initialize(
          url: 'https://example.supabase.co',
          publishableKey: 'fixture-key',
          authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            persistSession: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage(),
          ),
          httpClient: MockClient((request) async {
            final path = request.url.path.split('/').last;
            final Object? result;
            switch (path) {
              case 'users':
                result = {'role': 'employer', 'status': 'active'};
              case 'company_memberships':
                companyChecks++;
                await membershipCheck?.future;
                result = [
                  {
                    'company_id': company,
                    'member_role': 'owner',
                    'membership_status': status,
                  },
                ];
              case 'companies':
                final requestedId = request.url.queryParameters['company_id']!
                    .substring(3);
                result = {
                  'company_id': requestedId,
                  'company_name': requestedId,
                  'verification_status': 'verified',
                };
              case 'list_employer_job_postings':
                final params = jsonDecode(request.body) as Map<String, dynamic>;
                final requestedId = params['p_company_id'] as String;
                postingReads.add(requestedId);
                result = [
                  {
                    'job_id': 'job-$requestedId',
                    'company_id': requestedId,
                    'title': 'Posting for $requestedId',
                    'status': 'draft',
                  },
                ];
              case 'list_unseen_applicant_counts':
                result = [];
              default:
                throw StateError('Unexpected fixture request: $path');
            }
            return http.Response(
              jsonEncode(result),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        );
        addTearDown(() => Supabase.instance.dispose());
        await Supabase.instance.client.auth.setInitialSession(
          jsonEncode({
            'access_token':
                'eyJhbGciOiJub25lIn0.eyJyb2xlIjoiYXV0aGVudGljYXRlZCJ9.',
            'token_type': 'bearer',
            'user': {
              'id': 'employer-fixture',
              'email': 'fixture@example.invalid',
            },
          }),
        );
      });
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = createAppRouter();
      addTearDown(router.dispose);
      router.go('${AppRoutes.jobPostings}?status=draft');
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('Posting for company-a'), findsOneWidget);
      expect(postingReads, ['company-a']);
      if (kIsWeb) {
        expect(
          find.byKey(const ValueKey('workspace-navigation')).hitTestable(),
          findsOneWidget,
        );
      }

      router.push<void>(AppRoutes.terms);
      await tester.pumpAndSettle();
      final checksBeforeReturn = companyChecks;
      membershipCheck = Completer<void>();
      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(companyChecks, greaterThan(checksBeforeReturn));
      expect(find.text('Posting for company-a'), findsNothing);
      membershipCheck.complete();
      await tester.pumpAndSettle();
      expect(find.text('Posting for company-a'), findsOneWidget);
      expect(postingReads, ['company-a']);

      router.go(AppRoutes.terms);
      await tester.pumpAndSettle();
      company = 'company-b';
      await router.routeInformationProvider.didPushRouteInformation(
        RouteInformation(
          uri: Uri.parse('${AppRoutes.jobPostings}?status=draft'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Posting for company-a'), findsNothing);
      expect(find.text('Posting for company-b'), findsOneWidget);
      expect(postingReads, ['company-a', 'company-b']);

      router.push<void>(AppRoutes.terms);
      await tester.pumpAndSettle();
      status = 'revoked';
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Posting for company-b'), findsNothing);
      expect(
        find.text('An active company membership is required to manage jobs.'),
        findsOneWidget,
      );
      expect(postingReads, ['company-a', 'company-b']);
    },
  );
}
