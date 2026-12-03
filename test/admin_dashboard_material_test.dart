import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/admin/admin_dashboard_page.dart';
import 'package:jobmate/features/phase4/admin_preview_pages.dart';
import 'package:jobmate/features/phase4/phase4_store.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/workspace_navigation_test_helper.dart';

class _DashboardSource implements AdminDashboardSource {
  final changes = StreamController<String?>.broadcast(sync: true);
  final requestedActors = <String>[];
  @override
  String? actorId = 'admin-a';
  Completer<AdminDashboardSnapshot?>? pending;
  bool fail = false;

  @override
  Stream<String?> get actorChanges => changes.stream;

  @override
  Future<AdminDashboardSnapshot?> load(String actor) async {
    requestedActors.add(actor);
    if (fail) throw StateError('Unavailable');
    if (pending case final result?) return result.future;
    return (
      permissions: {'can_review_companies': true},
      registeredUsers: 12,
      pendingCompanyReviews: 3,
      administratorAccounts: 1,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          (call) async => call.method == 'getAll' ? <String, Object>{} : true,
        );
    // No saved session and no network requests: only render the real shell.
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'fixture-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  testWidgets('an unkeyed expansion reads the parent scroll slot', (
    tester,
  ) async {
    final bucket = PageStorageBucket();
    var separate = false;
    Widget tree() => MaterialApp(
      home: Scaffold(
        body: PageStorage(
          bucket: bucket,
          child: KeyedSubtree(
            key: const PageStorageKey('stored-scroll'),
            child: Builder(
              builder: (context) {
                bucket.writeState(context, 480);
                return ExpansionTile(
                  key: separate
                      ? const PageStorageKey('separate-expansion')
                      : null,
                  title: const Text('Details'),
                  children: const [Text('Expanded details')],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(tree());
    expect(tester.takeException(), isA<TypeError>());
    separate = true;
    await tester.pumpWidget(tree());
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Expanded details'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Admin dashboard has one shared account control', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AdminDashboardPage(email: 'fixture@example.com')),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Notifications'), findsOneWidget);
    expect(find.text('Refresh dashboard'), findsNothing);
    expect(
      find.text('Sign in to view the administrator workspace.'),
      findsOneWidget,
    );
    expect(find.textContaining('Admin - '), findsNothing);
    if (kIsWeb) {
      expect(
        find.byKey(const ValueKey('workspace-account-menu')),
        findsOneWidget,
      );
    } else {
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      final accountDestinations = bar.destinations.where((destination) {
        if (destination is! NavigationDestination) {
          fail(
            'Unexpected workspace navigation widget: ${destination.runtimeType}.',
          );
        }
        return destination.label == 'Account';
      });
      expect(accountDestinations.length, 1);
      expect(
        find.byKey(const ValueKey('workspace-account-menu')),
        findsNothing,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shows server counts and authorized queues, with retry only on failure',
    (tester) async {
      final source = _DashboardSource()..fail = true;
      addTearDown(source.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          home: AdminDashboardPage(
            email: 'fixture@example.com',
            source: source,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The restored platform overview keeps its card structure visible while
      // the server data is unavailable, then fills in authoritative counts.
      expect(find.text('Registered users'), findsOneWidget);
      source.fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Registered users'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('Company Verification'), findsOneWidget);
      expect(find.text('Open disputes'), findsNothing);
      expect(find.text('User Reports'), findsNothing);
      expect(find.text('Demonstration workspaces'), findsNothing);
      expect(
        find.text('Sample records, separate from platform totals'),
        findsNothing,
      );
      expect(find.text('Retry'), findsNothing);
      expect(source.requestedActors, ['admin-a', 'admin-a']);
      await openWorkspaceMenu(tester);
      final trustGroup = find.widgetWithText(ExpansionTile, 'Trust & Safety');
      expect(trustGroup, findsOneWidget);
      await tester.tap(trustGroup);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: trustGroup,
          matching: find.text('Company Verification'),
        ),
        findsOneWidget,
      );
      expect(find.text('Payments (sandbox)'), findsNothing);
      expect(find.text('UI Sandbox (demo)'), findsNothing);
    },
  );

  testWidgets('warm dashboard keeps confirmed totals during a poll', (
    tester,
  ) async {
    final source = _DashboardSource();
    addTearDown(source.changes.close);
    await tester.pumpWidget(
      MaterialApp(
        home: AdminDashboardPage(email: 'fixture@example.com', source: source),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    source.pending = Completer<AdminDashboardSnapshot?>();
    await tester.pump(const Duration(seconds: 30));
    expect(source.requestedActors, ['admin-a', 'admin-a']);
    expect(find.text('12'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    source.pending!.complete((
      permissions: {'can_review_companies': true},
      registeredUsers: 19,
      pendingCompanyReviews: 3,
      administratorAccounts: 1,
    ));
    await tester.pumpAndSettle();
    expect(find.text('19'), findsOneWidget);
  });

  testWidgets(
    'polling does not overlap and a late response cannot restore signed out data',
    (tester) async {
      final source = _DashboardSource()
        ..pending = Completer<AdminDashboardSnapshot?>();
      addTearDown(source.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          home: AdminDashboardPage(
            email: 'fixture@example.com',
            source: source,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 91));
      expect(source.requestedActors, ['admin-a']);
      source.actorId = null;
      source.changes.add(null);
      source.pending!.complete((
        permissions: {'can_manage_disputes': true},
        registeredUsers: 999,
        pendingCompanyReviews: 999,
        administratorAccounts: 999,
      ));
      await tester.pumpAndSettle();
      expect(find.text('999'), findsNothing);
      expect(find.text('Requires attention'), findsNothing);
    },
  );

  testWidgets('queue navigation refreshes the dashboard on return', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = _DashboardSource();
    addTearDown(source.changes.close);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              AdminDashboardPage(email: 'fixture@example.com', source: source),
        ),
        GoRoute(
          path: AppRoutes.companyReviews,
          builder: (context, _) => Scaffold(
            body: Column(
              children: [
                const Text('Verification queue'),
                TextButton(
                  onPressed: () => context.go(AppRoutes.home),
                  child: const Text('Return to Dashboard'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final queue = find.text('Company Verification');
    await tester.ensureVisible(queue);
    await tester.tap(queue);
    await tester.pumpAndSettle();
    expect(find.text('Verification queue'), findsOneWidget);
    expect(source.requestedActors, ['admin-a']);
    expect(router.canPop(), isFalse);
    await tester.tap(find.text('Return to Dashboard'));
    await tester.pumpAndSettle();
    expect(source.requestedActors, ['admin-a', 'admin-a']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Admin sidebar ink remains visible when moderation is pushed and removed',
    (tester) async {
      Future<void> openDirectories() async {
        await openWorkspaceMenu(tester);
        if (find.widgetWithText(ListTile, 'Users').evaluate().isEmpty) {
          final group = find.widgetWithText(ListTile, 'Platform Management');
          await tester.ensureVisible(group);
          await tester.tap(group);
          await tester.pumpAndSettle();
        }
        expect(
          find.widgetWithText(ListTile, 'Users').hitTestable(),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(ListTile, 'Companies').hitTestable(),
          findsOneWidget,
        );
      }

      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = Phase4Store();
      addTearDown(store.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) =>
                const AdminDashboardPage(email: 'fixture@example.com'),
          ),
          GoRoute(
            path: AppRoutes.adminDemoJobs,
            builder: (_, _) => AdminPreviewPage(section: 'Jobs', store: store),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump(const Duration(milliseconds: 300));
      // Read-only directories are shared with all active Admins.
      await openDirectories();
      if (!kIsWeb) {
        Navigator.of(
          tester.element(find.byKey(const ValueKey('workspace-navigation'))),
        ).pop();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      router.push(AppRoutes.adminDemoJobs);
      await tester.pumpAndSettle();
      expect(find.byType(AdminPreviewPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      router.pop();
      await tester.pumpAndSettle();
      await openDirectories();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Signed out view'))),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
