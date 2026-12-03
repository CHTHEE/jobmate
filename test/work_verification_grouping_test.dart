import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/work_attendance/work_assignment_creation_repository.dart';
import 'package:jobmate/features/work_attendance/work_assignment_creation_dialog.dart';
import 'package:jobmate/features/work_attendance/work_verification_pages.dart';
import 'package:jobmate/features/work_attendance/work_attendance_repository.dart';
import 'package:jobmate/features/work_attendance/engagement_closure_controls.dart';
import 'package:jobmate/features/jobs/job_postings_repository.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/widgets/app_workspace.dart';

import 'work_assignment_creation_repository_test.dart'
    show CandidateSource, uid, complete;
import 'work_attendance_repository_test.dart' show FakeSource, assignment;
import 'work_attendance_gps_test.dart' show GpsSource, gpsRow;

class _ShiftGpsSource extends GpsSource {
  _ShiftGpsSource() {
    userId = uid(1);
  }
  final reads = <String>[];
  @override
  Future<List<Map<String, dynamic>>> read(
    String companyId,
    String assignmentId,
  ) async {
    expect(companyId, uid(2));
    reads.add(assignmentId);
    return [
      gpsRow()
        ..['company_id'] = companyId
        ..['assignment_id'] = assignmentId,
    ];
  }
}

Map<String, dynamic> shift(int number, {int application = 4}) =>
    assignment(company: true)
      ..['assignment_id'] = uid(number)
      ..['application_id'] = uid(application)
      ..['job_id'] = uid(3)
      ..['worker_id'] = uid(5)
      ..['job_title'] = 'QA Assistant';

class FakeEngagementClosureGateway implements EngagementClosureGateway {
  FakeEngagementClosureGateway({this.eligible = true});
  final bool eligible;

  @override
  Future<Map<String, dynamic>> status(String applicationId) async => {
    'closure_status': eligible ? 'open' : 'ineligible',
    'eligible': eligible,
    if (!eligible) 'eligibility_reason': unresolvedEngagementShiftsReason,
  };

  @override
  Future<DateTime> close(String applicationId, String reason) async =>
      throw UnimplementedError();

  @override
  Future<String> request(String applicationId, String reason) async =>
      throw UnimplementedError();

  @override
  Future<List<Map<String, dynamic>>> companyRequests() async =>
      throw UnimplementedError();

  @override
  Future<DateTime?> respond(
    String requestId,
    String decision,
    String reason,
  ) async => throw UnimplementedError();
}

void main() {
  late CandidateSource candidates;
  late FakeSource source;
  late WorkAttendanceRepository repository;
  late List<Map<String, dynamic>> rows;
  late _ShiftGpsSource gps;
  late FakeEngagementClosureGateway defaultClosureGateway;
  Future<JobAccess> loadAccess() => candidates.access();
  setUp(() {
    candidates = CandidateSource();
    source = FakeSource()..userId = candidates.userId;
    repository = WorkAttendanceRepository(source);
    rows = [shift(10)];
    source.companyRead = (_) async => rows;
    candidates.assignments = (_) async => complete(rows);
    gps = _ShiftGpsSource();
    defaultClosureGateway = FakeEngagementClosureGateway();
  });
  tearDown(() async {
    repository.dispose();
    await source.changes.close();
    await candidates.changes.close();
    await gps.changes.close();
  });

  Widget page({bool eligible = true, bool overview = false, String? jobId}) =>
      WorkVerificationPage(
        repository: repository,
        companyId: candidates.company,
        loadAccess: loadAccess,
        loadWorkerName: (_, _) async => 'Synthetic worker',
        gpsSource: gps,
        closureGateway: eligible
            ? defaultClosureGateway
            : FakeEngagementClosureGateway(eligible: false),
        overview: overview,
        jobId: jobId,
        createAssignmentRepository: () => WorkAssignmentCreationRepository(
          candidates,
          ledger: WorkAssignmentCreationLedger(),
          now: () => DateTime.utc(2026, 11, 1),
        ),
      );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'overview groups by job identity and keeps duplicate titles separate',
    (tester) async {
      rows = [shift(10), shift(11, application: 6)..['job_id'] = uid(7)];
      await tester.pumpWidget(MaterialApp(home: page(overview: true)));
      await tester.pumpAndSettle();
      expect(find.text('QA Assistant'), findsNWidgets(2));
      expect(find.text('Manage Work Assignments'), findsNWidgets(2));
      expect(find.text('1 worker'), findsNWidgets(2));
      expect(find.text('1 shift'), findsNWidgets(2));
      expect(find.text('Show application shifts'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('overview navigation preserves authoritative job context', (
    tester,
  ) async {
    rows = [shift(10), shift(11, application: 6)..['job_id'] = uid(7)];
    final router = GoRouter(
      initialLocation: '/work-verification',
      routes: [
        GoRoute(
          path: '/work-verification',
          builder: (_, state) {
            final jobId = state.uri.queryParameters['job'];
            return page(overview: jobId == null, jobId: jobId);
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await tap(tester, find.byKey(ValueKey('manage-work-${uid(3)}')));
    expect(router.state.uri.queryParameters['job'], uid(3));
    expect(find.text('Back to Work Management'), findsOneWidget);
    expect(find.text('Show application shifts'), findsOneWidget);

    await tap(tester, find.text('Back to Work Management'));
    expect(router.state.uri.queryParameters['job'], isNull);
    expect(find.text('Manage Work Assignments'), findsNWidgets(2));
  });

  Future<void> expandApplications(WidgetTester tester) async {
    final show = find.text('Show application shifts');
    final count = show.evaluate().length;
    for (var i = 0; i < count; i++) {
      await tap(tester, show.first);
    }
  }

  Future<void> show(WidgetTester tester, {bool expand = true}) async {
    await tester.pumpWidget(MaterialApp(home: page()));
    await tester.pumpAndSettle();
    if (expand) await expandApplications(tester);
  }

  testWidgets(
    'engagement summary is concise and expands to the closure rules',
    (tester) async {
      await tester.pumpWidget(MaterialApp(home: page(eligible: false)));
      await tester.pumpAndSettle();
      expect(find.text('Engagement: Open'), findsOneWidget);
      expect(
        find.text('Closure available once all shifts are resolved.'),
        findsOneWidget,
      );
      expect(find.text(unresolvedEngagementShiftsReason), findsNothing);
      expect(find.text('Add shift'), findsOneWidget);
      expect(find.text('Close Engagement'), findsNothing);
      await tap(tester, find.text('Show application shifts'));
      expect(
        find.textContaining('Verifying a shift completes that shift.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'To close this engagement, each shift must be verified, confirmed absent, or have an audited cancellation.',
        ),
        findsOneWidget,
      );
      expect(find.text('Close Engagement'), findsNothing);
    },
  );

  testWidgets('verified employer shift has one evidence panel and action', (
    tester,
  ) async {
    rows = [
      shift(10)
        ..['assignment_status'] = 'completed'
        ..['verification_status'] = 'verified'
        ..['check_in_at'] = '2026-11-05T01:00:00Z'
        ..['check_out_at'] = '2026-11-05T09:00:00Z',
    ];
    await show(tester);
    await tap(tester, find.byTooltip('Show shift details'));
    expect(find.text('Work Evidence'), findsOneWidget);
    expect(find.text('Work Verified'), findsOneWidget);
    expect(find.text('View Verification Details'), findsOneWidget);
    expect(find.text('Evidence'), findsNothing);
    expect(find.text('Technical details'), findsNothing);
    expect(find.textContaining(uid(10)), findsNothing);
    expect(find.text('View attendance GPS'), findsOneWidget);
  });

  testWidgets(
    'application groups omit raw ID details while retaining independent controls and shifts',
    (tester) async {
      rows = [shift(10), shift(11, application: 6)];
      await show(tester, expand: false);
      Finder group(int application) =>
          find.byKey(ValueKey('application-${uid(application)}'));
      Finder inGroup(int application, String text) =>
          find.descendant(of: group(application), matching: find.text(text));
      void expectNoRawDetails() {
        expect(find.text('Application details'), findsNothing);
        expect(find.textContaining('Application ID:'), findsNothing);
        expect(find.text(uid(4)), findsNothing);
        expect(find.text(uid(6)), findsNothing);
      }

      expectNoRawDetails();
      expect(find.text('Show application shifts'), findsNWidgets(2));
      expect(find.text('Next upcoming shift'), findsNothing);
      expect(find.text('Hired'), findsNWidgets(2));
      expect(find.byKey(ValueKey(uid(10))), findsNothing);
      expect(find.byKey(ValueKey(uid(11))), findsNothing);
      for (final application in [4, 6]) {
        final shiftId = application == 4 ? 10 : 11;
        final otherShiftId = application == 4 ? 11 : 10;
        expect(inGroup(application, 'Engagement: Open'), findsOneWidget);
        expect(inGroup(application, '1 total shift'), findsOneWidget);
        expect(inGroup(application, '0 verified'), findsOneWidget);
        expect(inGroup(application, '0 awaiting review'), findsOneWidget);
        expect(
          inGroup(application, 'Worker: Synthetic worker'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.descendant(
                  of: group(application),
                  matching: find.widgetWithText(OutlinedButton, 'Add shift'),
                ),
              )
              .onPressed,
          isNotNull,
        );
        await tap(tester, inGroup(application, 'Show application shifts'));
        expect(find.byKey(ValueKey(uid(shiftId))), findsOneWidget);
        expect(
          find.byKey(ValueKey(uid(otherShiftId))),
          application == 4 ? findsNothing : findsOneWidget,
        );
        expect(inGroup(application, 'Engagement status: Open'), findsOneWidget);
        expect(inGroup(application, 'Close Engagement'), findsOneWidget);
        expectNoRawDetails();
        expect(tester.takeException(), isNull);
      }
      await tap(tester, inGroup(4, 'Hide application shifts'));
      await tap(tester, find.byTooltip('Refresh company assignments'));
      expect(find.byKey(ValueKey(uid(10))), findsNothing);
      expect(find.byKey(ValueKey(uid(11))), findsOneWidget);
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.pumpAndSettle();
      await show(tester, expand: false);
      expect(find.text('Show application shifts'), findsNWidgets(2));
      expect(repository.company.rows.map((r) => r.applicationId), [
        uid(4),
        uid(6),
      ]);
      expect(source.checkIns, 0);
      expect(source.checkOuts, 0);
    },
  );

  Future<void> schedule(
    WidgetTester tester, {
    String startDate = '2026-11-07',
    String startTime = '09:00',
    String endDate = '2026-11-07',
    String endTime = '17:00',
  }) async {
    for (final entry in {
      'Shift date (MYT)': startDate,
      'Start time (MYT)': startTime,
      'End time (MYT)': endTime,
      'Workplace location': 'Agreed workplace',
    }.entries) {
      final field = find.widgetWithText(TextFormField, entry.key);
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      if (entry.key.contains('time (MYT)')) {
        final parts = entry.value.split(':').map(int.parse).toList();
        await tester.tap(field);
        await tester.pumpAndSettle();
        // Grouping tests supply the picker result; dial/input interactions are
        // covered by work_assignment_creation_dialog_test.dart.
        Navigator.of(tester.element(find.byType(TimePickerDialog)))
            .pop(TimeOfDay(hour: parts[0], minute: parts[1]));
        await tester.pumpAndSettle();
      } else {
        await tester.enterText(field, entry.value);
      }
      await tester.pump();
    }
  }

  testWidgets(
    'job statistics use all loaded shifts for that job before filters',
    (tester) async {
      rows = [
        shift(10)..['attendance_as_of'] = '2026-11-05T12:00:00Z',
        shift(11)
          ..['attendance_as_of'] = '2026-11-05T12:00:00Z'
          ..['check_in_at'] = '2026-11-05T01:00:00Z'
          ..['check_out_at'] = '2026-11-05T08:00:00Z'
          ..['assignment_status'] = 'awaiting_verification'
          ..['verification_status'] = 'pending_review',
        shift(12, application: 6)
          ..['job_id'] = uid(8)
          ..['job_title'] = 'Other job'
          ..['assignment_status'] = 'completed'
          ..['verification_status'] = 'verified',
        shift(13, application: 6)
          ..['job_id'] = uid(8)
          ..['job_title'] = 'Other job'
          ..['assignment_status'] = 'awaiting_verification'
          ..['verification_status'] = 'pending_review',
      ];
      await tester.pumpWidget(MaterialApp(home: page(jobId: uid(3))));
      await tester.pumpAndSettle();
      final reads = source.calls;
      void expectMetrics() {
        for (final (label, count) in [
          ('Total shifts', '2'),
          ('Awaiting verification', '1'),
          ('Verified', '0'),
          ('Attendance issues', '1'),
        ]) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey('overview-$label')),
              matching: find.text(count),
            ),
            findsOneWidget,
          );
        }
      }

      expect(
        find.text('Overview of this job’s loaded records'),
        findsOneWidget,
      );
      expectMetrics();
      expect(find.text('Showing 2 of 2 loaded shifts'), findsOneWidget);
      expect(
        tester
            .widget<AppWorkspace>(find.byType(AppWorkspace))
            .navigationActionCounts,
        {AppRoutes.workVerification: 2},
      );
      final search = find.byType(TextField);
      await tester.ensureVisible(search);
      await tester.enterText(search, 'Other job');
      await tester.pumpAndSettle();
      expect(find.text('Showing 0 of 2 loaded shifts'), findsOneWidget);
      expectMetrics();
      await tester.enterText(search, 'QA Assistant');
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const ValueKey('workspace-filters-toggle')));
      expect(find.byKey(const ValueKey('Job:')), findsNothing);
      await tap(tester, find.byKey(const ValueKey('Verification status:')));
      await tap(tester, find.text('Pending review').last);
      expect(find.text('Showing 1 of 2 loaded shifts'), findsOneWidget);
      expectMetrics();
      await tap(tester, find.text('Clear filters'));
      expect(find.text('Showing 2 of 2 loaded shifts'), findsOneWidget);
      expect(source.calls, reads);
    },
  );

  testWidgets(
    'overview uses verification state and filters locally without losing actions',
    (tester) async {
      rows = [
        shift(10)..['assignment_status'] = 'awaiting_verification',
        shift(11)
          ..['verification_status'] = 'pending_review'
          ..['assignment_status'] = 'active',
        shift(12, application: 6)
          ..['job_id'] = uid(8)
          ..['job_title'] = 'Second job'
          ..['verification_status'] = 'verified'
          ..['assignment_status'] = 'completed',
      ];
      await show(tester);
      for (final (label, count) in [
        ('Total shifts', '3'),
        ('Awaiting verification', '1'),
        ('Verified', '1'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('overview-$label')),
            matching: find.text(count),
          ),
          findsOneWidget,
        );
      }
      final reads = source.calls;
      final search = find.widgetWithText(
        TextField,
        'Search job title or worker name',
      );
      await tester.ensureVisible(search);
      await tester.enterText(search, 'Second job');
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(uid(12))), findsOneWidget);
      expect(find.byKey(ValueKey(uid(10))), findsNothing);
      expect(find.text('Showing 1 of 3 loaded shifts'), findsOneWidget);
      await tester.enterText(search, 'Synthetic worker');
      await tester.pumpAndSettle();
      expect(find.text('Showing 3 of 3 loaded shifts'), findsOneWidget);
      await tester.enterText(search, 'no matching worker');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No shifts match your search'),
        findsOneWidget,
      );
      await tap(tester, find.byKey(const ValueKey('workspace-filters-toggle')));
      await tester.ensureVisible(find.text('Clear filters'));
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      final filter = find.widgetWithText(
        DropdownButtonFormField<String>,
        'Verification status',
      );
      await tester.ensureVisible(filter);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pending review').last);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(uid(11))), findsOneWidget);
      expect(find.byKey(ValueKey(uid(10))), findsNothing);
      expect(find.byKey(ValueKey(uid(12))), findsNothing);
      expect(find.text('Create Assignment'), findsOneWidget);
      expect(find.text('Add shift'), findsOneWidget);
      expect(find.text('View attendance GPS'), findsNothing);
      expect(source.calls, reads);
      expect(source.checkIns, 0);
      expect(source.checkOuts, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'job and shift filters compose and clear restores the authorized list',
    (tester) async {
      rows = [
        shift(10),
        shift(12, application: 6)
          ..['job_id'] = uid(8)
          ..['job_title'] = 'Second job'
          ..['assignment_status'] = 'active',
      ];
      await show(tester);
      await tap(tester, find.byKey(const ValueKey('workspace-filters-toggle')));
      Future<void> choose(String label, String value) async {
        final filter = find.widgetWithText(
          DropdownButtonFormField<String>,
          label,
        );
        await tester.ensureVisible(filter);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        await tester.tap(find.text(value).last);
        await tester.pumpAndSettle();
      }

      await choose('Job', 'Second job');
      expect(find.byKey(ValueKey(uid(10))), findsNothing);
      await choose('Shift status', 'Scheduled');
      expect(
        find.textContaining('No shifts match your search'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Clear filters'));
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(uid(10))), findsOneWidget);
      expect(find.byKey(ValueKey(uid(12))), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (timestamp, expected) in <(String?, String?)>[
    (null, null),
    ('2026-11-05T00:30:00Z', 'On Time'),
    ('2026-11-05T01:15:00Z', 'On Time'),
    ('2026-11-05T01:15:01Z', 'Late'),
  ]) {
    testWidgets('saved check-in timing presentation: $timestamp', (
      tester,
    ) async {
      rows = [shift(10)..['check_in_at'] = timestamp];
      await show(tester);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message?.startsWith('Check-in timing:') ?? false),
        ),
        expected == null ? findsNothing : findsOneWidget,
      );
      if (expected != null) {
        expect(find.text(expected), findsOneWidget);
      }
      expect(source.checkIns, 0);
      expect(source.checkOuts, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'shift expansion is independent and follows IDs through filters, refresh and reordering',
    (tester) async {
      rows = [
        shift(10),
        shift(11)
          ..['scheduled_start'] = '2026-11-06T01:00:00Z'
          ..['scheduled_end'] = '2026-11-06T09:00:00Z',
      ];
      await show(tester);
      Finder card(int n) => find.byKey(ValueKey(uid(n)));
      Finder toggle(int n, String label) =>
          find.descendant(of: card(n), matching: find.byTooltip(label));
      expect(find.byTooltip('Show shift details'), findsNWidgets(2));
      expect(find.textContaining('Scheduled start:'), findsNothing);
      expect(find.text('View attendance GPS'), findsNothing);
      await tap(tester, toggle(10, 'Show shift details'));
      expect(toggle(10, 'Hide shift details'), findsOneWidget);
      expect(toggle(11, 'Show shift details'), findsOneWidget);
      expect(
        find.descendant(of: card(10), matching: find.text('Scheduled shift')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card(10),
          matching: find.text('9:00 AM – 5:00 PM MYT'),
        ),
        findsOneWidget,
      );
      expect(find.text('Technical details'), findsNothing);
      final search = find.widgetWithText(
        TextField,
        'Search job title or worker name',
      );
      await tester.ensureVisible(search);
      await tester.enterText(search, 'no matching job');
      await tester.pumpAndSettle();
      expect(card(10), findsNothing);
      await tap(tester, find.byKey(const ValueKey('workspace-filters-toggle')));
      await tester.ensureVisible(find.text('Clear filters'));
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(toggle(10, 'Hide shift details'), findsOneWidget);
      expect(toggle(11, 'Show shift details'), findsOneWidget);
      rows = [rows.last, rows.first];
      rows.last['scheduled_start'] = '2026-11-07T01:00:00Z';
      rows.last['scheduled_end'] = '2026-11-07T09:00:00Z';
      await tester.tap(find.byTooltip('Refresh company assignments'));
      await tester.pumpAndSettle();
      final group = find.byKey(ValueKey('application-${uid(4)}'));
      expect(
        tester
            .widgetList<Card>(
              find.descendant(of: group, matching: find.byType(Card)),
            )
            .map((c) => c.key),
        [ValueKey(uid(11)), ValueKey(uid(10))],
      );
      expect(toggle(10, 'Hide shift details'), findsOneWidget);
      expect(toggle(11, 'Show shift details'), findsOneWidget);
      await tap(tester, toggle(11, 'Show shift details'));
      expect(find.byTooltip('Hide shift details'), findsNWidgets(2));
      await tap(tester, toggle(10, 'Hide shift details'));
      expect(toggle(10, 'Show shift details'), findsOneWidget);
      expect(toggle(11, 'Hide shift details'), findsOneWidget);
      expect(find.text('Add shift'), findsOneWidget);
      expect(source.checkIns, 0);
      expect(source.checkOuts, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'groups only by application ID with worker, count and chronological shifts',
    (tester) async {
      rows = [
        shift(10)
          ..['scheduled_start'] = '2026-11-07T01:00:00Z'
          ..['scheduled_end'] = '2026-11-07T09:00:00Z',
        shift(12, application: 6),
        shift(11),
      ];
      await show(tester);
      final group = find.byKey(ValueKey('application-${uid(4)}'));
      final separate = find.byKey(ValueKey('application-${uid(6)}'));
      expect(group, findsOneWidget);
      expect(separate, findsOneWidget);
      expect(find.text('Worker: Synthetic worker'), findsNWidgets(2));
      expect(find.text('QA Assistant'), findsNWidgets(2));
      expect(find.text('2 total shifts'), findsOneWidget);
      expect(find.text('1 total shift'), findsOneWidget);
      expect(find.text('2 shifts'), findsNothing);
      expect(find.textContaining('Application: '), findsNothing);
      expect(
        tester
            .widgetList<Card>(
              find.descendant(of: group, matching: find.byType(Card)),
            )
            .map((card) => card.key),
        [ValueKey(uid(11)), ValueKey(uid(10))],
      );
      expect(
        find.descendant(of: separate, matching: find.byType(Card)),
        findsOneWidget,
      );
      expect(repository.company.rows.map((row) => row.assignmentId), [
        uid(10),
        uid(12),
        uid(11),
      ]);
    },
  );

  testWidgets(
    'group Add shift creates independent daily schedules after confirmation',
    (tester) async {
      candidates.applicants = (_) async => complete([
        for (final app in [4, 6])
          {
            'application_id': uid(app),
            'applicant_id': uid(5),
            'applicant_name': 'Synthetic worker',
            'status': 'hired',
          },
      ]);
      rows.add(shift(12, application: 6));
      final original = rows.map(Map<String, dynamic>.of).toList();
      final parameters = <Map<String, dynamic>>[];
      candidates.create = (params) async {
        parameters.add(Map.of(params));
        final number = 90 + parameters.length;
        rows.add(
          shift(number)
            ..['scheduled_start'] = params['p_scheduled_start']
            ..['scheduled_end'] = params['p_scheduled_end']
            ..['workplace_location'] = params['p_workplace_location'],
        );
        return uid(number);
      };
      await show(tester);
      for (final lateEvening in [false, true]) {
        final group = find.byKey(ValueKey('application-${uid(4)}'));
        await tap(
          tester,
          find.descendant(of: group, matching: find.text('Add shift')),
        );
        expect(
          find.descendant(
            of: find.byType(WorkAssignmentCreationDialog),
            matching: find.byType(DropdownButtonFormField<String>),
          ),
          findsNothing,
        );
        expect(find.textContaining('Worker: Synthetic worker'), findsWidgets);
        if (lateEvening) {
          await schedule(
            tester,
            startDate: '2026-11-09',
            startTime: '22:30',
            endDate: '2026-11-09',
            endTime: '23:15',
          );
        } else {
          await schedule(tester);
        }
        await tap(tester, find.text('Review Shift'));
        expect(candidates.creates, lateEvening ? 1 : 0);
        await tap(tester, find.text('Confirm & Save'));
        expect(find.byType(AlertDialog), findsNothing);
      }
      expect(parameters.map((p) => p['p_application_id']), [uid(4), uid(4)]);
      expect(parameters.map((p) => p['p_scheduled_start']), [
        '2026-11-07T01:00:00.000Z',
        '2026-11-09T14:30:00.000Z',
      ]);
      expect(parameters.map((p) => p['p_scheduled_end']), [
        '2026-11-07T09:00:00.000Z',
        '2026-11-09T15:15:00.000Z',
      ]);
      expect(rows.take(2), original);
      expect(find.text('3 total shifts'), findsOneWidget);
      expect(find.text('1 total shift'), findsOneWidget);
    },
  );

  testWidgets('Add shift fails closed if application is no longer eligible', (
    tester,
  ) async {
    // Other eligible applications must not become a fallback selection.
    candidates.applicants = (_) async => complete([
      {
        'application_id': uid(6),
        'applicant_id': uid(5),
        'applicant_name': 'Synthetic worker',
        'status': 'hired',
      },
    ]);
    await show(tester);
    await tap(tester, find.text('Add shift'));
    expect(
      find.textContaining('no longer available for scheduling'),
      findsOneWidget,
    );
    expect(find.text('Review Shift'), findsNothing);
    expect(candidates.creates, 0);
    expect(candidates.reservations, 0);
    await tap(tester, find.byTooltip('Close assignment dialog'));
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'scoped creation retries reads, protects input and rejects overlaps',
    (tester) async {
      candidates.jobs = (_) async => throw TimeoutException('offline');
      await show(tester);
      await tap(tester, find.text('Add shift'));
      expect(find.textContaining('Check your connection'), findsOneWidget);
      candidates.jobs = (_) async => complete([
        {
          'job_id': uid(3),
          'company_id': candidates.company,
          'title': 'QA Assistant',
          'employment_type': 'part_time',
        },
      ]);
      await tap(tester, find.text('Retry loading applications'));
      await schedule(tester, startDate: '2026-11-05', endDate: '2026-11-05');
      await tap(tester, find.byTooltip('Close assignment dialog'));
      expect(find.text('Your unsaved input will be lost.'), findsOneWidget);
      await tap(tester, find.text('Stay'));
      await tap(tester, find.text('Review Shift'));
      await tap(tester, find.text('Confirm & Save'));
      expect(
        find.text(
          'This shift already exists or overlaps another worker shift.',
        ),
        findsOneWidget,
      );
      expect(candidates.reservations, 0);
      expect(candidates.creates, 0);
    },
  );

  testWidgets(
    'grouped shifts preserve independent completion, GPS and evidence actions',
    (tester) async {
      rows = [
        shift(10)
          ..['assignment_status'] = 'completed'
          ..['verification_status'] = 'verified'
          ..['check_in_at'] = '2026-11-05T01:00:00Z'
          ..['check_out_at'] = '2026-11-05T09:00:00Z'
          ..['verified_at'] = '2026-11-05T10:00:00Z',
        shift(11)
          ..['assignment_status'] = 'awaiting_verification'
          ..['verification_status'] = 'pending_review'
          ..['check_in_at'] = '2026-11-05T01:00:00Z'
          ..['check_out_at'] = '2026-11-05T09:00:00Z',
      ];
      final router = GoRouter(
        initialLocation: '/work-verification',
        routes: [
          GoRoute(path: '/work-verification', builder: (_, _) => page()),
          GoRoute(
            path: '/work-verification/:assignmentId/evidence',
            builder: (_, state) => Scaffold(
              body: Text('Evidence ${state.pathParameters['assignmentId']}'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await expandApplications(tester);
      final completed = find.byKey(ValueKey(uid(10)));
      final pending = find.byKey(ValueKey(uid(11)));
      expect(
        find.descendant(of: completed, matching: find.text('Work Verified')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pending,
          matching: find.text('Verification: Pending review'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pending,
          matching: find.textContaining('Verified at:'),
        ),
        findsNothing,
      );
      await tap(
        tester,
        find.descendant(
          of: completed,
          matching: find.byTooltip('Show shift details'),
        ),
      );
      expect(find.text('Effective duration: 8 hours'), findsOneWidget);
      expect(find.textContaining('Original check-in:'), findsNothing);
      expect(find.text('Original attendance records'), findsNothing);
      expect(find.text('9:00 AM'), findsOneWidget);
      expect(find.text('5:00 PM'), findsOneWidget);
      await tap(
        tester,
        find.descendant(
          of: completed,
          matching: find.byTooltip('Hide shift details'),
        ),
      );
      for (final number in [10, 11]) {
        final card = find.byKey(ValueKey(uid(number)));
        await tap(
          tester,
          find.descendant(of: card, matching: find.text('View attendance GPS')),
        );
        expect(gps.reads.last, uid(number));
        await tap(tester, find.text('Close'));
        await tap(
          tester,
          find.descendant(of: card, matching: find.byType(FilledButton)),
        );
        expect(find.text('Evidence ${uid(number)}'), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
      }
      expect(gps.reads, [uid(10), uid(11)]);
      expect(source.checkIns, 0);
      expect(source.checkOuts, 0);
    },
  );

  for (final width in [320.0, 840.0, 1440.0]) {
    testWidgets('grouped employer shifts fit $width with large text', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      rows.add(shift(11));
      for (final row in rows) {
        row['job_title'] = List.filled(10, 'Long job title').join(' ');
      }
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: page(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 total shifts'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expandApplications(tester);
      await tap(tester, find.byTooltip('Show shift details').first);
      expect(find.byTooltip('Hide shift details'), findsOneWidget);
      expect(find.text('View attendance GPS'), findsNothing);
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Add shift'));
      await schedule(tester);
      await tap(tester, find.text('Review Shift'));
      expect(find.text('Confirm & Save'), findsOneWidget);
      expect(candidates.creates, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
