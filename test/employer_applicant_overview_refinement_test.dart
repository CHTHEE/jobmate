import 'package:material_ui/material_ui.dart';

import 'support/workspace_navigation_test_helper.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/applications/employer_applicant_card.dart';
import 'package:jobmate/features/applications/employer_applicants_page.dart';
import 'package:jobmate/features/applications/employer_applicants_repository.dart';
import 'package:jobmate/features/applications/employer_applicant_profile.dart';
import 'package:jobmate/features/applications/employer_resume_button.dart';
import 'package:jobmate/features/applications/employer_status_change_form.dart';
import 'package:jobmate/features/applications/my_applications_repository.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';

import 'fixtures/employer_applicants_source.dart';

void main() {
  late TestEmployerApplicantsSource source;
  setUp(() => source = TestEmployerApplicantsSource());
  tearDown(() => source.changes.close());

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String field, String value) async {
    final dropdown = find.byWidgetPredicate(
      (widget) =>
          widget is DropdownButtonFormField<String> &&
          widget.decoration.labelText == field,
    );
    if (dropdown.evaluate().isEmpty) await toggleWorkspaceFilters(tester);
    await tap(
      tester,
      find.descendant(
        of: dropdown,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tap(tester, find.text(value).last);
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: EmployerApplicantsPage(source: source, jobId: 'real-job-id'),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<String> ids(WidgetTester tester) => tester
      .widgetList<EmployerApplicantCard>(find.byType(EmployerApplicantCard))
      .map((card) => card.applicant.id)
      .toList();

  testWidgets(
    'summary filters retain authoritative counts, status counts, search, sorting and reset',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.rows = [
        for (var i = 0; i < MyApplicationStatus.values.length; i++)
          {
            ...applicantRow(
              MyApplicationStatus.values[i].name,
              status: MyApplicationStatus.values[i].name,
            ),
            'applicant_name':
                '${MyApplicationStatus.values[i].label} applicant',
            'applied_at':
                '2026-11-${(i + 4).toString().padLeft(2, '0')}T10:00:00Z',
          },
      ];
      await show(tester);
      expect(find.text('8 matching applications'), findsOneWidget);
      expect(find.byType(EmployerApplicantCard), findsNWidgets(8));
      expect(ids(tester).first, 'withdrawn');
      final heights = [
        for (final label in ['All', 'Active', 'Completed'])
          tester
              .getSize(find.byKey(ValueKey('applicant-summary-$label')))
              .height,
      ];
      expect(heights.toSet().length, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('applicant-summary-All')),
          matching: find.text('8'),
        ),
        findsOneWidget,
      );
      for (final label in ['Active', 'Completed']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('applicant-summary-$label')),
            matching: find.text('4'),
          ),
          findsOneWidget,
        );
        await tap(tester, find.byKey(ValueKey('applicant-summary-$label')));
        expect(find.text('4 matching applications'), findsOneWidget);
        expect(
          tester
              .widgetList<EmployerApplicantCard>(
                find.byType(EmployerApplicantCard),
              )
              .every(
                (card) =>
                    card.applicant.status.completed == (label == 'Completed'),
              ),
          isTrue,
        );
      }
      await tap(tester, find.byKey(const ValueKey('applicant-summary-All')));
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'shortlisted');
      await tester.pumpAndSettle();
      expect(ids(tester), ['shortlisted']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('applicant-summary-All')),
          matching: find.text('8'),
        ),
        findsOneWidget,
      );
      await tap(tester, find.byKey(const ValueKey('workspace-filters-toggle')));
      await choose(tester, 'Application status', 'Hired: 1');
      expect(find.text('No matching applicants'), findsOneWidget);
      await tap(tester, find.text('Clear filters'));
      expect(find.text('8 matching applications'), findsOneWidget);
      for (final state in MyApplicationStatus.values) {
        await choose(tester, 'Application status', '${state.label}: 1');
        expect(ids(tester), [state.name]);
      }
      await tap(tester, find.text('Clear filters'));
      await choose(tester, 'Sort', 'Oldest');
      expect(ids(tester).first, 'submitted');
      await choose(tester, 'Sort', 'Name');
      final actual = tester
          .widgetList<EmployerApplicantCard>(find.byType(EmployerApplicantCard))
          .map((card) => card.applicant.name)
          .toList();
      expect(actual, [...actual]..sort());
      await tap(tester, find.text('Clear filters'));
      expect(ids(tester).first, 'withdrawn');
      expect(source.updates, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'matching result grammar handles zero, one and multiple applications',
    (tester) async {
      source.rows = [
        applicantRow('one'),
        {...applicantRow('two'), 'applicant_name': 'Other applicant'},
      ];
      await show(tester);
      expect(find.text('2 matching applications'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Alex');
      await tester.pumpAndSettle();
      expect(find.text('1 matching application'), findsOneWidget);
      expect(find.text('1 matching applications'), findsNothing);
      await tester.enterText(find.byType(TextField), 'No such applicant');
      await tester.pumpAndSettle();
      expect(find.text('0 matching applications'), findsOneWidget);
    },
  );

  testWidgets(
    'direct posting URLs hide the selector and the unscoped route can select a job',
    (tester) async {
      source.fetchApplicants = (id) async => [
        {...applicantRow(id), 'applicant_name': 'Applicant for $id'},
      ];
      final router = GoRouter(
        initialLocation: '/applicants?posting=real-job-id',
        routes: [
          GoRoute(
            path: '/applicants',
            builder: (_, state) => EmployerApplicantsPage(
              source: source,
              jobId: state.uri.queryParameters['posting'],
            ),
          ),
          GoRoute(
            path: '/job-postings',
            builder: (_, _) => const Scaffold(body: Text('Posting root')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('Applicant for real-job-id'), findsOneWidget);
      expect(find.text('All Job Posts'), findsNothing);
      expect(find.text('Job posting'), findsNothing);
      expect(find.text('View Job'), findsOneWidget);
      expect(find.text('Edit Job'), findsOneWidget);
      router.go('/applicants?posting=');
      await tester.pumpAndSettle();
      expect(find.text('Select a job to view applicants'), findsOneWidget);
      expect(find.byType(ApplicantSummaryFilters), findsNothing);
      await choose(tester, 'Job posting', 'Closed posting (Closed)');
      expect(
        router.routeInformationProvider.value.uri.queryParameters['posting'],
        'closed-job-id',
      );
      expect(find.text('Applicant for closed-job-id'), findsOneWidget);
      expect(find.text('Applicant for real-job-id'), findsNothing);
      expect(find.text('Edit Job'), findsNothing);
      expect(find.text('Job posting'), findsNothing);
      expect(source.requests, ['real-job-id', 'closed-job-id']);
      await tap(tester, find.text('Back to My Job Postings'));
      expect(find.text('Posting root'), findsOneWidget);
    },
  );

  testWidgets(
    'profile and resume entry widgets keep real application identities',
    (tester) async {
      source.rows = [
        {...applicantRow('owned'), 'resume_id': 'resume'},
      ];
      await show(tester);
      expect(
        tester
            .widget<ApplicantProfileButton>(find.byType(ApplicantProfileButton))
            .applicationId,
        'owned',
      );
      expect(
        tester
            .widget<EmployerResumeButton>(find.byType(EmployerResumeButton))
            .applicant
            .resumeId,
        'resume',
      );
      await tap(tester, find.text('Shortlist'));
      final dialog = tester.widget<EmployerStatusChangeForm>(
        find.byType(EmployerStatusChangeForm),
      );
      expect(dialog.applicant.id, 'owned');
      expect(dialog.next, MyApplicationStatus.shortlisted);
      expect(source.updates, isEmpty);
      expect(source.resumeRequests, isEmpty);
    },
  );

  testWidgets(
    'card actions preserve every status without rendering internal IDs or generic explanations',
    (tester) async {
      var profiles = 0, resumes = 0, messages = 0, offers = 0;
      final transitions = <MyApplicationStatus>[];
      for (final status in MyApplicationStatus.values) {
        final applicant = JobApplicant({
          ...applicantRow('app', status: status.name),
          'resume_id': 'resume',
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: JobMateTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: EmployerApplicantCard(
                  applicant: applicant,
                  jobTitle: 'Selected job',
                  updating: false,
                  profileAction: TextButton(
                    onPressed: () => profiles++,
                    child: const Text('Profile callback'),
                  ),
                  resumeAction: TextButton(
                    onPressed: () => resumes++,
                    child: const Text('Resume callback'),
                  ),
                  messageAction: TextButton(
                    onPressed: () => messages++,
                    child: const Text('Message callback'),
                  ),
                  onTransition: transitions.add,
                  onViewOffer: () => offers++,
                ),
              ),
            ),
          ),
        );
        expect(find.text(status.label), findsOneWidget);
        if (status == MyApplicationStatus.offered) {
          expect(find.text('Make Offer'), findsNothing);
          await tap(tester, find.text('View Offer'));
        } else {
          expect(find.text('View Offer'), findsNothing);
          for (final next in applicant.employerNext.where(
            (state) => state != MyApplicationStatus.rejected,
          )) {
            await tap(tester, find.text(employerTransitionLabel(next)));
          }
        }
        expect(
          tester.widgetList<FilledButton>(find.byType(FilledButton)).length,
          status == MyApplicationStatus.offered
              ? 1
              : applicant.employerNext
                    .where((next) => next != MyApplicationStatus.rejected)
                    .length,
        );
        expect(find.text('Reject'), findsNothing);
        if (status.lifecycleExplanation != null) {
          expect(find.text(status.lifecycleExplanation!), findsNothing);
        }
        expect(find.textContaining('Application ID:'), findsNothing);
        expect(find.text('app'), findsNothing);
        expect(
          tester
              .widget<EmployerApplicantCard>(find.byType(EmployerApplicantCard))
              .applicant
              .id,
          'app',
        );
        await tap(tester, find.text('Profile callback'));
        await tap(tester, find.text('Resume callback'));
        await tap(tester, find.text('Message callback'));
      }
      expect(profiles, 8);
      expect(resumes, 8);
      expect(messages, 8);
      expect(offers, 1);
      expect(transitions, [
        MyApplicationStatus.shortlisted,
        MyApplicationStatus.interview,
        MyApplicationStatus.offered,
      ]);
    },
  );

  testWidgets('desktop applicant rows align footers across resume states', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1050);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    source.rows = [
      {
        ...applicantRow('attached'),
        'applicant_name':
            'Regional Customer Service and Operations Coordinator',
        'resume_id': 'attached-resume',
        'cover_note': List.filled(
          8,
          'I can work on the advertised shifts.',
        ).join(' '),
      },
      applicantRow('unattached', status: 'shortlisted'),
    ];
    await show(tester);
    final attached = find.byKey(const ValueKey('attached'));
    final unattached = find.byKey(const ValueKey('unattached'));
    Finder inCard(Finder card, Finder child) =>
        find.descendant(of: card, matching: child);
    double top(Finder card, Finder child) =>
        tester.getTopLeft(inCard(card, child)).dy;
    expect(tester.getTopLeft(attached).dy, tester.getTopLeft(unattached).dy);
    expect(tester.getSize(attached).height, tester.getSize(unattached).height);
    for (final child in [
      find.byKey(const ValueKey('applicant-action-footer')),
      find.text('View Profile'),
      find.text('Message'),
    ]) {
      expect(top(attached, child), top(unattached, child));
    }
    expect(
      top(attached, find.text('View Resume')),
      top(unattached, find.text('Resume unavailable')),
    );
    expect(
      top(attached, find.text('Shortlist')),
      top(unattached, find.text('Move to Interview')),
    );
    expect(
      top(attached, find.text('View Profile')),
      top(attached, find.text('View Resume')),
    );
    expect(
      top(attached, find.text('Message')),
      closeTo(top(attached, find.text('Shortlist')), 2),
    );
    expect(
      top(attached, find.text('Message')),
      greaterThan(top(attached, find.text('View Profile'))),
    );
    for (final (label, description) in [
      ('View Profile', 'View applicant profile'),
      ('Message', 'Message Applicant'),
    ]) {
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == description,
        ),
        findsNWidgets(2),
      );
      expect(
        tester
            .widgetList<Text>(find.text(label))
            .map((text) => text.semanticsLabel),
        [description, description],
      );
    }
    expect(find.byType(EmployerResumeButton), findsOneWidget);
    final unavailable = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Resume unavailable'),
        matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
      ),
    );
    expect(unavailable.onPressed, isNull);
    expect(source.resumeRequests, isEmpty);
  });

  testWidgets('overflow retains dispute and eligible rejection confirmation', (
    tester,
  ) async {
    source.rows = [
      applicantRow('pending'),
      applicantRow('hired', status: 'hired'),
    ];
    await show(tester);
    final pendingMenu = find.descendant(
      of: find.byKey(const ValueKey('pending')),
      matching: find.byTooltip('More actions'),
    );
    expect(find.text('Reject'), findsNothing);
    await tap(tester, pendingMenu);
    expect(find.text('Report a dispute'), findsOneWidget);
    await tap(tester, find.text('Reject'));
    expect(find.text('Reject applicant?'), findsOneWidget);
    expect(source.updates, isEmpty);
    await tap(tester, find.text('Confirm Reject'));
    expect(source.updates.single.$1, 'pending');
    expect(source.updates.single.$2, MyApplicationStatus.rejected);
    await tap(tester, find.text('Done'));
    final hiredMenu = find.descendant(
      of: find.byKey(const ValueKey('hired')),
      matching: find.byTooltip('More actions'),
    );
    await tap(tester, hiredMenu);
    expect(find.text('Report a dispute'), findsOneWidget);
    expect(find.text('Reject'), findsNothing);
  });

  testWidgets(
    'issued offer opens read-only status and can be explicitly revised',
    (tester) async {
      const id = '00000000-0000-4000-8000-000000000073';
      source.data = EmployerPostingContext(source.data.access, [
        for (final job in source.data.jobs)
          {...job, 'employment_type': 'part_time', 'salary_period': 'hourly'},
      ]);
      source.rows = [applicantRow(id, status: 'interview')];
      await show(tester);
      await tap(tester, find.text('Make Offer'));
      await tap(tester, find.text('Confirm Make Offer'));
      expect(find.text('Offer sent'), findsOneWidget);
      expect(find.text('Issued compensation'), findsOneWidget);
      expect(find.textContaining('Version 1'), findsNothing);
      await tap(tester, find.text('Done'));
      expect(find.text('Make Offer'), findsNothing);
      await tap(tester, find.text('View Offer'));
      expect(find.text('Awaiting the applicant’s response.'), findsOneWidget);
      expect(source.offerRequests, hasLength(1));
      await tap(tester, find.text('Revise Offer'));
      expect(find.text('Revise Offer?'), findsOneWidget);
      expect(source.offerRequests, hasLength(1));
      await tap(tester, find.text('Confirm Revise Offer'));
      expect(find.text('Offer revised'), findsOneWidget);
      expect(find.text('Issued compensation'), findsOneWidget);
      expect(find.textContaining('Version 2'), findsNothing);
      expect(
        source.offerRequests.map((request) => request.$2).toSet(),
        hasLength(2),
      );
      expect(source.offerRequests.map((request) => request.$1), [id, id]);
      expect(source.updates, isEmpty);
      await tap(tester, find.text('Done'));
      expect(find.text('View Offer'), findsOneWidget);
      expect(find.text('Make Offer'), findsNothing);
    },
  );

  testWidgets('legacy outstanding offer has no revision action', (
    tester,
  ) async {
    source.data = EmployerPostingContext(source.data.access, [
      for (final job in source.data.jobs)
        {...job, 'employment_type': 'full_time', 'salary_period': 'monthly'},
    ]);
    source.rows = [applicantRow('legacy', status: 'offered')];
    await show(tester);
    await tap(tester, find.text('View Offer'));
    expect(find.text('Revise Offer'), findsNothing);
    expect(find.text('Make Offer'), findsNothing);
    expect(source.offerRequests, isEmpty);
    expect(source.updates, isEmpty);
  });

  testWidgets(
    'long identities, metadata, terminal text and filters wrap from 320 to 1920',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      source.data = EmployerPostingContext(source.data.access, [
        for (final job in source.data.jobs)
          {
            ...job,
            'title': 'A long job title for customer service, event coordination and workplace operations',
          },
      ]);
      source.rows = [
        {
          ...applicantRow('hired', status: 'hired'),
          'applicant_name':
              'An applicant with a very long name for responsive coverage',
        },
        applicantRow('applied'),
      ];
      for (final width in [
        320.0,
        360.0,
        390.0,
        430.0,
        600.0,
        768.0,
        840.0,
        1024.0,
        1280.0,
        1440.0,
        1920.0,
      ]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
              child: EmployerApplicantsPage(
                key: ValueKey(width),
                source: source,
                jobId: 'real-job-id',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(EmployerApplicantCard), findsNWidgets(2));
        expect(find.text('No resume attached'), findsNWidgets(2));
        expect(find.byType(EmployerResumeButton), findsNothing);
        await tester.ensureVisible(find.text('Shortlist'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width $width');
      }
    },
  );
}
