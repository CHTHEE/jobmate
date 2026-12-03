import 'support/workspace_navigation_test_helper.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/jobs/job_postings_repository.dart';
import 'package:jobmate/features/work_attendance/company_workers_page.dart';
import 'package:jobmate/features/work_attendance/company_workers_repository.dart';
import 'package:jobmate/features/work_attendance/work_assignment_creation_repository.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/navigation/workspace_destinations.dart';
import 'package:jobmate/shared/widgets/design_primitives.dart';
import 'package:jobmate/shared/navigation/workspace_branches.dart';

import 'company_workers_repository_test.dart' show hired, workerShift;
import 'work_assignment_creation_repository_test.dart'
    show CandidateSource, complete, uid;

void main() {
  late CandidateSource source;
  late CompanyWorkersRepository repository;
  setUp(() {
    source = CandidateSource();
    repository = CompanyWorkersRepository(source);
    source.jobs = (_) async => complete([
      {
        'job_id': uid(3),
        'company_id': source.company,
        'title': 'Retail assistant',
      },
      {
        'job_id': uid(8),
        'company_id': source.company,
        'title': 'Event assistant',
      },
    ]);
    source.applicants = (job) async => complete(
      job == uid(3)
          ? [hired(4, 5, 'Alex Worker')]
          : [hired(6, 7, 'Blair Worker')],
    );
  });
  tearDown(() async {
    repository.dispose();
    await source.changes.close();
  });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CompanyWorkersPage(repository: repository)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('warm worker navigation restores the roster after live access', (
    tester,
  ) async {
    Widget workspace(int index) => MaterialApp(
      home: WorkspaceBranches(
        index: index,
        children: [
          CompanyWorkersPage(repository: repository),
          const Scaffold(body: Text('Other workspace')),
        ],
      ),
    );
    await tester.pumpWidget(workspace(0));
    await tester.pumpAndSettle();
    expect(find.text('Alex Worker'), findsOneWidget);
    final state = tester.state(find.byType(CompanyWorkersPage));
    await tester.pumpWidget(workspace(1));

    final access = Completer<JobAccess>();
    final records = Completer<WorkAssignmentCandidateRead>();
    source.access = () => access.future;
    source.jobs = (_) => records.future;
    final accessReads = source.calls
        .where((call) => call.$1 == 'access')
        .length;
    await tester.pumpWidget(workspace(0));
    expect(tester.state(find.byType(CompanyWorkersPage)), same(state));
    expect(find.text('Company Workers'), findsWidgets);
    expect(find.text('Alex Worker'), findsNothing);
    expect(
      source.calls.where((call) => call.$1 == 'access'),
      hasLength(accessReads + 1),
    );

    access.complete(
      JobAccess({
        'company_id': source.company,
        'company_name': 'Authorized company',
      }, null),
    );
    await tester.pump();
    expect(find.text('Alex Worker'), findsOneWidget);
    expect(find.text('Refreshing company workers'), findsOneWidget);
    expect(records.isCompleted, isFalse);

    final denied = Completer<JobAccess>();
    source.access = () => denied.future;
    await tester.pumpWidget(workspace(1));
    await tester.pumpWidget(workspace(0));
    expect(find.text('Alex Worker'), findsNothing);
    records.complete(complete([]));
    await tester.pump();
    denied.complete(const JobAccess(null, 'Membership revoked'));
    await tester.pumpAndSettle();
    expect(find.text('Alex Worker'), findsNothing);
    expect(find.text('Company workers unavailable'), findsOneWidget);
    expect(
      source.calls.where((call) => call.$1 == 'access'),
      hasLength(accessReads + 2),
    );
  });

  test('workers navigation points to the existing real workers path', () {
    final workers = workspaceDestinations('employer').values
        .expand((v) => v)
        .singleWhere((v) => v.$1 == AppRoutes.workers);
    expect(workers.$2, 'Company Workers');
    expect(AppRoutes.workers, '/workers');
  });

  testWidgets('real projections, local search/job filter and clear filters', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Alex Worker'), findsOneWidget);
    expect(find.text('Blair Worker'), findsOneWidget);
    expect(find.text('Assigned Shifts'), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byKey(ValueKey(uid(5))),
        matching: find.text('0'),
      ),
      findsNWidgets(2),
    );
    expect(find.text('Hired'), findsNWidgets(2));
    expect(find.text('AW'), findsOneWidget);
    expect(find.textContaining('demo'), findsNothing);
    final reads = source.calls.length;
    final search = find.widgetWithText(TextField, 'Search workers or jobs');
    await tester.ensureVisible(search);
    await tester.enterText(search, 'blair');
    await tester.pumpAndSettle();
    expect(find.text('Alex Worker'), findsNothing);
    expect(find.text('Blair Worker'), findsOneWidget);
    await tester.enterText(search, 'retail');
    await tester.pumpAndSettle();
    expect(find.text('Alex Worker'), findsOneWidget);
    expect(find.text('Blair Worker'), findsNothing);
    await tester.enterText(search, 'nobody');
    await tester.pumpAndSettle();
    expect(find.text('No matching workers'), findsOneWidget);
    await toggleWorkspaceFilters(tester);
    await tester.ensureVisible(find.text('Clear filters'));
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Alex Worker'), findsOneWidget);
    expect(find.text('Blair Worker'), findsOneWidget);
    final job = find.widgetWithText(DropdownButtonFormField<String>, 'Job');
    await tester.ensureVisible(job);
    await tester.tap(job);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Event assistant').last);
    await tester.pumpAndSettle();
    expect(find.text('Alex Worker'), findsNothing);
    expect(find.text('Blair Worker'), findsOneWidget);
    expect(source.calls.length, reads);
    expect(source.creates, 0);
    expect(source.reservations, 0);
  });

  testWidgets('loading, empty, error and retry states', (tester) async {
    final pending = Completer<WorkAssignmentCandidateRead>();
    source.jobs = (_) => pending.future;
    await tester.pumpWidget(
      MaterialApp(home: CompanyWorkersPage(repository: repository)),
    );
    await tester.pump();
    expect(find.byType(WorkspaceLoadingRows), findsOneWidget);
    expect(find.text('Loading company workers'), findsOneWidget);
    expect(find.text('No hired workers yet'), findsNothing);
    expect(find.text('Company workers unavailable'), findsNothing);
    expect(find.text('Company Workers'), findsWidgets);
    pending.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Company workers unavailable'), findsOneWidget);
    expect(find.byType(WorkspaceLoadingRows), findsNothing);
    expect(find.text('No hired workers yet'), findsNothing);
    expect(find.text('Alex Worker'), findsNothing);
    source.jobs = (_) async => complete([]);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No hired workers yet'), findsOneWidget);
    expect(find.text('Company workers unavailable'), findsNothing);
  });

  testWidgets('missing counts do not display invented zeroes', (tester) async {
    source.assignments = (_) async => throw Exception('unavailable');
    await show(tester);
    expect(find.text('Alex Worker'), findsOneWidget);
    expect(
      find.text('Shift counts unavailable. Refresh to try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('Assigned shifts:'), findsNothing);
    expect(find.textContaining('Verified shifts:'), findsNothing);
  });

  testWidgets('View Work Assignments uses the existing route', (tester) async {
    final router = GoRouter(
      initialLocation: AppRoutes.workers,
      routes: [
        GoRoute(
          path: AppRoutes.workers,
          builder: (_, _) => CompanyWorkersPage(repository: repository),
        ),
        GoRoute(
          path: AppRoutes.workVerification,
          builder: (_, _) =>
              const Scaffold(body: Text('Existing work assignments')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final action = find.text('View Work Assignments').first;
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(
      router.routeInformationProvider.value.uri.path,
      AppRoutes.workVerification,
    );
    expect(find.text('Existing work assignments'), findsOneWidget);
  });

  testWidgets('summary totals use loaded counts and stay unchanged by search', (
    tester,
  ) async {
    source.assignments = (_) async => complete([
      workerShift(20, 4, 5, 3, verified: true),
      workerShift(21, 6, 7, 8),
    ]);
    await show(tester);
    void total(String label, String expected) => expect(
      find.descendant(
        of: find.byKey(ValueKey('summary-$label')),
        matching: find.text(expected),
      ),
      findsOneWidget,
    );
    total('Hired Workers', '2');
    total('Total Assigned Shifts', '2');
    total('Verified Shifts', '1');
    final search = find.widgetWithText(TextField, 'Search workers or jobs');
    await tester.ensureVisible(search);
    await tester.enterText(search, 'Alex');
    await tester.pumpAndSettle();
    total('Hired Workers', '2');
    total('Total Assigned Shifts', '2');
    total('Verified Shifts', '1');
    expect(find.text('Blair Worker'), findsNothing);
  });

  testWidgets(
    'unavailable totals show dashes and count definitions are accessible',
    (tester) async {
      source.assignments = (_) async => throw Exception('offline');
      await show(tester);
      for (final label in ['Total Assigned Shifts', 'Verified Shifts']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('summary-$label')),
            matching: find.text('\u2014'),
          ),
          findsOneWidget,
        );
      }
      final info = find.text('About shift counts');
      await tester.ensureVisible(info);
      await tester.tap(info);
      await tester.pumpAndSettle();
      expect(find.textContaining('including cancelled shifts'), findsOneWidget);
      expect(find.textContaining('A dash means'), findsOneWidget);
    },
  );

  testWidgets('worker cards reveal all hired jobs without new reads', (
    tester,
  ) async {
    source.jobs = (_) async => complete([
      for (final (n, title) in [
        (3, 'First job'),
        (8, 'Second job'),
        (9, 'Third job'),
      ])
        {'job_id': uid(n), 'company_id': source.company, 'title': title},
    ]);
    source.applicants = (job) async => complete([
      hired(
        job == uid(3)
            ? 4
            : job == uid(8)
            ? 6
            : 10,
        5,
        'Alex Worker',
      ),
    ]);
    await show(tester);
    expect(find.text('3 hired jobs'), findsOneWidget);
    expect(find.text('First job'), findsOneWidget);
    expect(find.text('Second job'), findsOneWidget);
    expect(find.text('Third job'), findsNothing);
    final reads = source.calls.length;
    final reveal = find.text('+1 more');
    await tester.ensureVisible(reveal);
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(find.text('Third job'), findsOneWidget);
    await tester.tap(find.text('Show fewer jobs'));
    await tester.pumpAndSettle();
    expect(find.text('Third job'), findsNothing);
    expect(source.calls.length, reads);
  });

  testWidgets('a single worker keeps a compact desktop card', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    source.applicants = (_) async => complete([hired(4, 5, 'Alex Worker')]);
    // A single hired job keeps the directory small while the page remains wide.
    source.jobs = (_) async => complete([
      {
        'job_id': uid(3),
        'company_id': source.company,
        'title': 'Retail assistant',
      },
    ]);
    await show(tester);
    expect(tester.getSize(find.byKey(ValueKey(uid(5)))).width, lessThan(500));
    expect(find.text('View Work Assignments'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an authorized refresh keeps the roster and exposes a fresh error',
    (tester) async {
      await show(tester);
      final pending = Completer<WorkAssignmentCandidateRead>();
      source.jobs = (_) => pending.future;
      await tester.tap(find.byTooltip('Refresh company workers'));
      await tester.pump();
      expect(find.text('Alex Worker'), findsOneWidget);
      expect(find.text('Refreshing company workers'), findsOneWidget);
      pending.completeError(Exception('no connection'));
      await tester.pumpAndSettle();
      expect(find.text('Company workers unavailable'), findsOneWidget);
      expect(find.text('Alex Worker'), findsNothing);
    },
  );

  testWidgets('wide directory aligns metrics and actions across many records', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    source.jobs = (_) async => complete([
      for (var i = 0; i < 3; i++)
        {
          'job_id': uid(30 + i),
          'company_id': source.company,
          'title': 'A long fixture job title for the weekend retail team $i',
        },
    ]);
    source.applicants = (id) async => complete([
      for (var i = 0; i < 3; i++)
        if (id == uid(30 + i))
          hired(40 + i, 10, 'Alexandria Longname-Rahman with a long surname'),
      if (id == uid(30))
        for (var i = 0; i < 4; i++) hired(50 + i, 20 + i, 'Worker $i'),
    ]);
    await show(tester);
    final first = find.byKey(ValueKey(uid(10)));
    final second = find.byKey(ValueKey(uid(20)));
    Finder inside(Finder card, String label) =>
        find.descendant(of: card, matching: find.text(label));
    for (final label in ['Assigned Shifts', 'View Work Assignments']) {
      expect(
        tester.getTopLeft(inside(first, label)).dx,
        tester.getTopLeft(inside(second, label)).dx,
      );
    }
    expect(find.text('Showing 5 of 5 hired workers'), findsOneWidget);
    expect(find.text('3 hired jobs'), findsOneWidget);
    expect(find.text('1 hired job'), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact summary keeps roster rows within reach at 390 pixels', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester);
    final hired = find.byKey(const ValueKey('summary-Hired Workers'));
    final verified = find.byKey(const ValueKey('summary-Verified Shifts'));
    expect(tester.getTopLeft(verified).dy, tester.getTopLeft(hired).dy);
    expect(
      tester.getTopLeft(verified).dx,
      greaterThan(tester.getTopLeft(hired).dx),
    );
    expect(tester.getTopLeft(find.text('Alex Worker')).dy, lessThan(760));
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 840.0, 1200.0]) {
    testWidgets('company worker cards fit $width with enlarged text', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: CompanyWorkersPage(repository: repository),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alex Worker'), findsOneWidget);
      expect(find.text('Blair Worker'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
