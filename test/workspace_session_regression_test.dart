import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:jobmate/features/chat/workforce_chat_source.dart';
import 'package:jobmate/main.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/navigation/workspace_memory.dart';
import 'package:jobmate/shared/navigation/workspace_session.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures/chat_ui.dart';
import 'fixtures/notifications_source.dart';
import 'fixtures/offline_realtime.dart';

void main() {
  testWidgets(
    'worker discovers a rejoin from Dashboard with the drawer closed',
    (tester) async {
      const url = 'https://workforce-discovery.example.invalid';
      dotenv.loadFromString(envString: 'SUPABASE_URL=$url');
      addTearDown(dotenv.clean);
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
      var period = chatId(51);
      var invited = false;
      var baselineReads = 0, notificationReads = 0, markReads = 0;
      Completer<void>? holdHistory;
      await tester.runAsync(() async {
        await Supabase.initialize(
          url: url,
          publishableKey: 'fixture-key',
          authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            persistSession: false,
            detectSessionInUri: false,
            localStorage: EmptyLocalStorage(),
          ),
          realtimeClientOptions: offlineRealtimeOptions,
          httpClient: MockClient((request) async {
            final Object? result;
            switch (request.url.pathSegments.last) {
              case 'users':
                result = {
                  'role': 'job_seeker',
                  'status': 'active',
                  'name': 'Worker',
                };
              case 'get_my_admin_invitation':
                result = null;
              case 'list_my_notifications':
                notificationReads++;
                result = [
                  if (invited)
                    {
                      ...notificationRow(id: chatId(76)),
                      'notification_type': 'workforce_chat_invitation',
                    },
                ];
              case 'list_my_workforce_chat_groups':
              case 'list_my_workforce_chat_groups_v1':
                final args = jsonDecode(request.body) as Map;
                if (args['p_limit'] == 100) baselineReads++;
                result = [
                  {
                    ...conversationRow(last: 0),
                    'group_name': 'Discovery crew',
                    'membership_id': period,
                  },
                ];
              case 'list_workforce_chat_attachments_timeline_v1':
              case 'list_workforce_chat_timeline_v1':
              case 'list_workforce_chat_messages':
                await holdHistory?.future;
                result = [];
              case 'mark_workforce_chat_read':
                markReads++;
                result = false;
              default:
                result = [];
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
            'user': {'id': chatActor, 'email': 'fixture@example.invalid'},
          }),
        );
      });
      tester.view.physicalSize = const Size(760, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = createAppRouter(webChromeForTesting: true);
      addTearDown(router.dispose);
      Future<void> pumpRoute() async {
        await tester.pump();
        for (var frame = 0; frame < 5; frame++) {
          await tester.pump(const Duration(milliseconds: 120));
        }
      }

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await pumpRoute();
      expect(find.byTooltip('Notifications'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-navigation')), findsNothing);
      expect(baselineReads, greaterThan(0));
      final previousReads = baselineReads;
      final polls = notificationReads;
      period = chatId(52);
      invited = true;
      await tester.pump(const Duration(seconds: 15));
      await pumpRoute();
      expect(notificationReads, polls + 1);
      expect(baselineReads, previousReads + 1);
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        AppRoutes.home,
      );
      tester.view.physicalSize = const Size(1440, 900);
      await pumpRoute();
      final dot = find.byKey(const ValueKey('messages-discovery-dot'));
      expect(tester.widget<Badge>(dot).isLabelVisible, isTrue);
      expect(
        tester.widget<Badge>(dot).backgroundColor,
        const Color(0xFFC6273C),
      );
      await tester.tap(
        find.byKey(
          const ValueKey(('workspace-destination', AppRoutes.messages)),
        ),
      );
      await pumpRoute();
      final groups = find.byKey(const ValueKey('groups-discovery'));
      expect(groups, findsOneWidget);
      await tester.tap(find.text('Groups'));
      await pumpRoute();
      final row = find.byKey(ValueKey(('group-discovery', chatConversation)));
      expect(groups, findsOneWidget);
      expect(row, findsOneWidget);
      expect(find.byKey(const ValueKey('groups-unread')), findsNothing);
      holdHistory = Completer<void>();
      await tester.tap(find.text('Discovery crew'));
      await pumpRoute();
      expect(groups, findsOneWidget);
      expect(row, findsOneWidget);
      holdHistory.complete();
      await pumpRoute();
      expect(groups, findsNothing);
      expect(row, findsNothing);
      expect(tester.widget<Badge>(dot).isLabelVisible, isFalse);
      expect(find.byKey(const ValueKey('groups-unread')), findsNothing);
      expect(markReads, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    },
    skip: !workforceGroupChatEnabled,
  );

  for (final workforce in [false, true]) {
    testWidgets(
      '${workforce ? 'Group' : 'Private'} detail keeps workspace chrome and checks direct-route access',
      (tester) async {
        const url = 'https://chat-route.example.invalid';
        dotenv.loadFromString(envString: 'SUPABASE_URL=$url');
        addTearDown(dotenv.clean);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const preferences = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        messenger.setMockMethodCallHandler(
          preferences,
          (call) async => call.method == 'getAll' ? <String, Object>{} : true,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(preferences, null),
        );

        final initialAccount = Completer<void>();
        var accountReads = 0, historyReads = 0, inboxReads = 0;
        var accountStatus = 'active';
        var allowedConversation = true;
        var pendingHistory = Completer<void>();
        Completer<void>? pendingInbox;
        final conversation = {
          ...conversationRow(last: 0),
          'company_name': workforce ? 'Example company' : 'Chat route test',
          'group_name': 'Chat route test',
          'membership_id': chatId(51),
        };
        final secondId = chatId(82);
        final secondConversation = {
          ...conversation,
          'conversation_id': secondId,
          'company_name': 'Second company',
          'group_name': 'Second crew',
          'membership_id': chatId(83),
        };
        await tester.runAsync(() async {
          await Supabase.initialize(
            url: url,
            publishableKey: 'fixture-key',
            authOptions: const FlutterAuthClientOptions(
              autoRefreshToken: false,
              persistSession: false,
              detectSessionInUri: false,
              localStorage: EmptyLocalStorage(),
            ),
            realtimeClientOptions: offlineRealtimeOptions,
            httpClient: MockClient((request) async {
              final Object? result;
              switch (request.url.pathSegments.last) {
                case 'list_my_notifications':
                  result = [
                    {
                      ...notificationRow(),
                      'notification_type': 'company_review',
                      'title': 'Company review update',
                    },
                  ];
                case 'users':
                  accountReads++;
                  await initialAccount.future;
                  result = {
                    'role': 'job_seeker',
                    'status': accountStatus,
                    'name': 'Fixture',
                  };
                case 'list_my_chat_conversations':
                case 'list_jobmate_messages_v1':
                case 'list_my_workforce_chat_groups':
                case 'list_my_workforce_chat_groups_v1':
                  final forWorkforce = request.url.pathSegments.last.startsWith(
                    'list_my_workforce_chat_groups',
                  );
                  final parameters = jsonDecode(request.body) as Map;
                  if (workforce == forWorkforce &&
                      parameters['p_limit'] == 50 &&
                      parameters['p_conversation_id'] == null) {
                    inboxReads++;
                    await pendingInbox?.future;
                  }
                  result = allowedConversation && workforce == forWorkforce
                      ? switch (parameters['p_conversation_id']) {
                          null => [secondConversation, conversation],
                          final id when id == secondId => [secondConversation],
                          _ => [conversation],
                        }
                      : [];
                case 'list_chat_messages':
                case 'list_chat_messages_basic_v1':
                case 'list_workforce_chat_timeline_v1':
                case 'list_workforce_chat_attachments_timeline_v1':
                case 'list_workforce_chat_messages':
                  historyReads++;
                  await pendingHistory.future;
                  final id =
                      (jsonDecode(request.body) as Map)['p_conversation_id'];
                  result = [
                    {
                      ...messageRow(2),
                      'conversation_id': id,
                      'body': id == secondId
                          ? 'Second authorized thread'
                          : 'Protected chat history',
                    },
                  ];
                default:
                  result = [];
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
              'user': {'id': chatActor, 'email': 'fixture@example.invalid'},
            }),
          );
        });
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final router = createAppRouter(webChromeForTesting: true);
        addTearDown(router.dispose);
        final inbox = workforce
            ? AppRoutes.workforceMessages
            : AppRoutes.messages;
        final thread = '$inbox/$chatConversation';
        final header = find.byKey(const ValueKey('workspace-shared-header'));
        final sidebar = find.byKey(const ValueKey('workspace-navigation'));
        final checking = find.text('Checking account access...');
        final loading = find.text('Loading conversation…');
        final history = find.text('Protected chat history');
        final search = find.widgetWithText(TextField, 'Search conversations');
        Future<void> pumpRoute() async {
          await tester.pump();
          for (var index = 0; index < 5; index++) {
            await tester.pump(const Duration(milliseconds: 120));
          }
        }

        router.go(thread);
        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
          ),
        );
        await pumpRoute();
        expect(checking, findsOneWidget);
        expect(historyReads, 0);
        expect(header, findsNothing);
        initialAccount.complete();
        await pumpRoute();
        expect(accountReads, 1);
        expect(historyReads, 1);
        expect(header, findsOneWidget);
        expect(sidebar, findsOneWidget);
        expect(loading, findsOneWidget);
        expect(history, findsNothing);
        pendingHistory.complete();
        await pumpRoute();
        expect(history, findsOneWidget);
        expect(find.byTooltip('Notifications'), findsOneWidget);
        await tester.tap(find.byTooltip('Notifications'));
        await pumpRoute();
        expect(find.text('Company review update'), findsOneWidget);
        await tester.tap(find.byTooltip('Close notifications'));
        await pumpRoute();

        router.go(inbox);
        await pumpRoute();
        final sharedHeader = tester.element(header);
        final previousInboxReads = inboxReads;
        pendingHistory = Completer<void>();
        await tester.tap(find.text('Chat route test').hitTestable());
        await pumpRoute();
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          thread,
        );
        expect(tester.element(header), same(sharedHeader));
        expect(sidebar, findsOneWidget);
        expect(checking, findsNothing);
        expect(loading, findsOneWidget);
        expect(history, findsNothing);
        expect(accountReads, 1);
        expect(inboxReads, previousInboxReads);
        pendingHistory.complete();
        await pumpRoute();
        expect(history, findsOneWidget);

        final inboxSearch = tester.element(search);
        await tester.enterText(search, 'Second');
        final switchReads = inboxReads, switchHistoryReads = historyReads;
        pendingHistory = Completer<void>();
        // Exercise the same keyed replacement used by the Web split inbox.
        unawaited(router.replace<void>('$inbox/$secondId'));
        await pumpRoute();
        expect(tester.element(search), same(inboxSearch));
        expect(tester.widget<TextField>(search).controller!.text, 'Second');
        expect(history, findsNothing);
        expect(historyReads, switchHistoryReads + 1);
        expect(inboxReads, switchReads);
        pendingHistory.complete();
        await pumpRoute();
        expect(find.text('Second authorized thread'), findsOneWidget);
        expect(tester.element(header), same(sharedHeader));
        await tester.enterText(search, '');

        router.pop();
        await pumpRoute();
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          inbox,
        );
        if (workforce) {
          router.go(AppRoutes.messages);
          await pumpRoute();
          await tester.enterText(search, 'remembered private search');
          final searchPosition = tester.getTopLeft(search);
          workspaceSession(Supabase.instance.client)
              .invalidate((key) => key == ('chat-inbox', true));
          pendingInbox = Completer<void>();
          await tester.tap(find.text('Groups').hitTestable());
          await pumpRoute();
          expect(find.text('Conversations'), findsOneWidget);
          expect(find.text('Private'), findsOneWidget);
          expect(tester.getTopLeft(search), searchPosition);
          expect(find.text('Loading conversations'), findsOneWidget);
          expect(find.text('Loading messages...'), findsNothing);
          expect(accountReads, 1);
          pendingInbox.complete();
          await pumpRoute();
          expect(find.text('Chat route test'), findsOneWidget);
          await tester.tap(find.text('Private').hitTestable());
          await pumpRoute();
          expect(
            tester.widget<TextField>(search).controller!.text,
            'remembered private search',
          );
        }
        allowedConversation = false;
        router.go(thread);
        await pumpRoute();
        expect(find.text('Conversation unavailable'), findsOneWidget);
        expect(history, findsNothing);
        expect(header, findsOneWidget);

        accountStatus = 'suspended';
        allowedConversation = true;
        final previousHistoryReads = historyReads;
        workspaceSession(Supabase.instance.client).reset();
        await pumpRoute();
        expect(find.text('Page unavailable'), findsOneWidget);
        expect(header, findsNothing);
        expect(history, findsNothing);
        expect(historyReads, previousHistoryReads);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 300));
      },
      skip: workforce && !workforceGroupChatEnabled,
    );
  }

  for (final role in ['employer', 'administrator']) {
    testWidgets('$role dashboard reads only the data it needs', (tester) async {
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
      final requests = <String>[];
      var accountName = 'Fixture';
      Completer<void>? pendingAccount;
      Completer<void>? pendingDirectory;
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
          realtimeClientOptions: offlineRealtimeOptions,
          httpClient: MockClient((request) async {
            final endpoint = request.url.pathSegments.last;
            requests.add(endpoint);
            if (endpoint == 'users') await pendingAccount?.future;
            if (endpoint == 'list_user_accounts_page_v1') {
              await pendingDirectory?.future;
            }
            final Object? result = switch (endpoint) {
              'list_my_notifications' => [
                {
                  ...notificationRow(),
                  'notification_type': 'account_reactivate',
                  'title': 'Account reactivated',
                },
              ],
              'users' => {
                'role': role,
                'status': 'active',
                'name': accountName,
              },
              'get_my_admin_invitation' => null,
              'admin-invitations' => {
                'isAdmin': role == 'administrator',
                'canInviteAdmins': false,
                'canManageAdminPermissions': false,
              },
              'administrator_profiles' => {'user_id': 'dashboard-fixture'},
              'get_admin_dashboard_summary' => [
                {
                  'registered_users': 12,
                  'pending_company_reviews': 3,
                  'administrator_accounts': 1,
                },
              ],
              'list_user_accounts_page_v1' => {
                'accounts': [],
                'total_count': 0,
                'has_more': false,
              },
              _ => [],
            };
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
              'id': 'dashboard-fixture',
              'email': 'fixture@example.invalid',
            },
          }),
        );
      });
      final router = createAppRouter();
      addTearDown(router.dispose);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
          ),
        );
        // The Functions client decodes JSON in an isolate on native.
        for (var i = 0; i < 50; i++) {
          await tester.pumpAndSettle();
          final ready = role == 'employer'
              ? requests.contains('company_memberships')
              : find.text('12').evaluate().isNotEmpty;
          if (ready) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });

      int reads(String name) =>
          requests.where((request) => request == name).length;
      expect(reads('get_my_admin_invitation'), 1);
      if (role == 'employer') {
        expect(reads('users'), 1, reason: requests.toString());
        expect(reads('company_memberships'), 1);
        expect(reads('admin-invitations'), 0);
        expect(reads('list_employer_job_postings'), 0);
        if (!kIsWeb) {
          final bottomBar = find.byKey(
            const ValueKey('workspace-bottom-navigation'),
          );
          expect(bottomBar, findsOneWidget);
          await tester.tap(find.byTooltip('Notifications'));
          await tester.pumpAndSettle();
          expect(find.text('Account reactivated'), findsOneWidget);
          expect(
            router.routerDelegate.currentConfiguration.last.matchedLocation,
            AppRoutes.notifications,
          );
          router.pop();
          await tester.pumpAndSettle();
          expect(bottomBar, findsOneWidget);
        }

        final client = Supabase.instance.client;
        accountName = 'Updated fixture';
        invalidateWorkspaceAccount(client, 'another-account');
        expect(recentWorkspaceAccount(client)?.name, 'Fixture');
        invalidateWorkspaceAccount(client, 'dashboard-fixture');
        expect(recentWorkspaceAccount(client), isNull);
        final refreshed = await loadWorkspaceAccount(client, reuseFresh: true);
        expect(refreshed?.name, 'Updated fixture');
        expect(reads('users'), 2);
      } else {
        expect(find.text('12'), findsOneWidget, reason: requests.toString());
        expect(reads('get_admin_dashboard_summary'), 1);
        expect(reads('list_user_accounts_page_v1'), 0);
        expect(reads('list_admin_company_directory_v2'), 0);

        invalidateWorkspaceAccount(
          Supabase.instance.client,
          'dashboard-fixture',
        );
        pendingAccount = Completer<void>();
        pendingDirectory = Completer<void>();
        router.go(AppRoutes.adminUsers);
        await tester.pumpAndSettle();
        expect(find.text('Checking account access...'), findsOneWidget);
        expect(reads('list_user_accounts_page_v1'), 0);
        if (!kIsWeb) {
          expect(
            tester
                .widget<NavigationBar>(find.byType(NavigationBar))
                .selectedIndex,
            1,
          );
        }
        pendingAccount.complete();
        await tester.pumpAndSettle();
        expect(find.text('Loading accounts'), findsOneWidget);
        expect(reads('list_user_accounts_page_v1'), 1);
        router.go(AppRoutes.home);
        await tester.pumpAndSettle();
        expect(find.text('Loading accounts'), findsNothing);
        pendingDirectory.complete();
        await tester.pumpAndSettle();
        router.go(AppRoutes.adminUsers);
        await tester.pumpAndSettle();
        expect(find.text('Loading accounts'), findsNothing);
        expect(reads('list_user_accounts_page_v1'), 1);
        expect(reads('list_admin_company_directory_v2'), 0);

        router.go(AppRoutes.adminCompanies);
        await tester.pumpAndSettle();
        expect(reads('list_admin_company_directory_v2'), 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    });
  }

  test('workspace reads reuse fresh data and refetch expired data', () async {
    var now = DateTime(2026, 12, 1);
    final memory = WorkspaceMemory(actor: () => 'admin', now: () => now);
    addTearDown(memory.dispose);
    const freshness = Duration(seconds: 30);
    var reads = 0;
    Future<int> load() =>
        memory.read('directory', () async => ++reads, freshFor: freshness);

    expect(await load(), 1);
    now = now.add(const Duration(seconds: 29));
    expect(await load(), 1);
    now = now.add(const Duration(seconds: 1));
    expect(await load(), 2);
  });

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
      expect(find.text('Loading job postings...'), findsOneWidget);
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
