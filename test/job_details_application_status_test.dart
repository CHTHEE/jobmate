import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jobmate/features/applications/job_details_page.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/applications/my_applications_repository.dart';
import 'package:jobmate/features/profile/resume_page.dart';
import 'package:jobmate/features/profile/resume_repository.dart';

import 'fixtures/published_jobs_source.dart';
import 'fixtures/my_applications_source.dart';
import 'fixtures/job_application_gateway.dart';
import 'fixtures/personal_resume_gateway.dart';
import 'published_jobs_test.dart' show publishedRow;

void main() {
  late TestPublishedJobsSource jobs;
  late TestMyApplicationsSource applications;
  late TestApplicationGateway gateway;
  late TestResumes resumes;
  late Module2Repository module;
  late GoRouter router;
  Future<bool> Function()? resumeExitGuard;
  Map<String, dynamic> existing(String status) =>
      applicationRow('application', status: status)..['job_id'] = 'job';
  setUp(() {
    jobs = TestPublishedJobsSource()..rows = [publishedRow('job')];
    applications = TestMyApplicationsSource();
    gateway = TestApplicationGateway();
    resumes = TestResumes();
    resumeExitGuard = null;
    gateway.load = resumes.list;
    module = Module2Repository(
      publishedSource: jobs,
      myApplicationsSource: applications,
      applicationGatewayFactory: () => gateway,
    );
    router = GoRouter(
      initialLocation: '/jobs/job',
      routes: [
        GoRoute(
          path: '/document-submission',
          builder: (_, _) => ResumePage(
            gateway: resumes,
            pickFile: () async => pdfFile('updated.pdf'),
            registerExitGuard: (guard) => resumeExitGuard = guard,
          ),
          onExit: (_, _) async => await resumeExitGuard?.call() ?? true,
        ),
        GoRoute(
          path: '/jobs/:id',
          builder: (_, state) => JobDetailsPage(
            jobId: state.pathParameters['id']!,
            repository: module,
          ),
        ),
        GoRoute(
          path: '/applications/:id',
          builder: (_, state) =>
              Scaffold(body: Text('Application ${state.pathParameters['id']}')),
        ),
        GoRoute(
          path: '/away',
          builder: (_, _) => const Scaffold(body: Text('Other page')),
        ),
      ],
    );
  });
  tearDown(() async {
    router.dispose();
    module.dispose();
    await jobs.changes.close();
    await applications.changes.close();
    await gateway.changes.close();
  });
  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'performance: job details show retained content while rechecking eligibility',
    (tester) async {
      await module.browse.load();
      final result = Completer<List<Map<String, dynamic>>>();
      jobs.fetch = () => result.future;
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      expect(find.text('Flutter Developer'), findsOneWidget);
      final checking = find.widgetWithText(
        FilledButton,
        'Checking application status…',
      );
      expect(tester.widget<FilledButton>(checking).onPressed, isNull);
      result.complete(jobs.rows);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Apply Now'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  for (final status in MyApplicationStatus.values) {
    testWidgets(
      'existing ${status.label} application replaces Apply and retains owned details link',
      (tester) async {
        applications.rows = [existing(status.name)];
        await show(tester);
        expect(find.text('Apply Now'), findsNothing);
        expect(
          find.text('Application status: ${status.label}'),
          findsOneWidget,
        );
        await tap(tester, 'View Application');
        expect(find.text('Application application'), findsOneWidget);
        expect(gateway.submissions, 0);
      },
    );
  }
  testWidgets(
    'unknown/error lookup cannot enable Apply; retry resolves empty list',
    (tester) async {
      final pending = Completer<List<Map<String, dynamic>>>();
      applications.fetch = () => pending.future;
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final checking = find.widgetWithText(
        FilledButton,
        'Checking application status…',
      );
      expect(tester.widget<FilledButton>(checking).onPressed, isNull);
      pending.completeError(Exception('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Apply Now'), findsNothing);
      applications.fetch = () async => [];
      await tap(tester, 'Retry application status');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Apply Now'),
            )
            .onPressed,
        isNotNull,
      );
      expect(gateway.submissions, 0);
    },
  );
  testWidgets(
    'successful submission immediately replaces Apply even if subsequent list is stale',
    (tester) async {
      await show(tester);
      await tap(tester, 'Apply Now');
      await tap(tester, 'Submit application');
      expect(find.text('Application submitted'), findsWidgets);
      await tap(tester, 'Done');
      expect(find.text('Apply Now'), findsNothing);
      expect(find.text('View Application'), findsOneWidget);
      expect(gateway.submissions, 1);
    },
  );
  testWidgets('return navigation refreshes changed lifecycle state', (
    tester,
  ) async {
    await show(tester);
    router.push('/away');
    await tester.pumpAndSettle();
    applications.rows = [existing('hired')];
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Application status: Hired'), findsOneWidget);
    expect(find.text('Apply Now'), findsNothing);
  });

  for (final back in ['visible', 'system', 'history']) {
    testWidgets(
      'My Resume return via $back restores the originating application',
      (tester) async {
        await show(tester);
        final jobHistory = router.routeInformationParser
            .restoreRouteInformation(
              router.routerDelegate.currentConfiguration,
            )!;
        await tap(tester, 'Apply Now');
        await tester.ensureVisible(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'Draft for this job');
        await tap(tester, 'Visit My Resume');
        expect(find.text('My Resume'), findsOneWidget);
        final resumeHistory = router.routeInformationParser
            .restoreRouteInformation(
              router.routerDelegate.currentConfiguration,
            )!;
        await tap(tester, 'Choose PDF');
        await tap(tester, 'Save resume');
        expect(find.text('updated.pdf'), findsOneWidget);
        switch (back) {
          case 'visible':
            await tester.tap(find.byTooltip('Back'));
          case 'system':
            await tester.binding.handlePopRoute();
          case 'history':
            await router.routeInformationProvider.didPushRouteInformation(
              jobHistory,
            );
        }
        await tester.pumpAndSettle();
        expect(find.text('My Resume'), findsNothing);
        expect(find.text('Resume (Optional)'), findsOneWidget);
        expect(find.text('updated.pdf'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Draft for this job',
        );
        expect(
          find.text('This application will be submitted without a resume.'),
          findsOneWidget,
        );
        expect(jobs.calls, 1);
        expect(gateway.submissions, 0);
        if (back == 'history') {
          await router.routeInformationProvider.didPushRouteInformation(
            resumeHistory,
          );
          await tester.pumpAndSettle();
          expect(find.text('My Resume'), findsOneWidget);
          await tap(tester, 'Replace Resume');
          await router.routeInformationProvider.didPushRouteInformation(
            jobHistory,
          );
          await tester.pumpAndSettle();
          expect(find.text('Leave this page?'), findsOneWidget);
          await tap(tester, 'Leave page');
          expect(find.text('My Resume'), findsNothing);
          expect(find.text('Resume (Optional)'), findsOneWidget);
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            'Draft for this job',
          );
        }
      },
    );
  }

  testWidgets(
    'Returning after a profile replacement keeps the checked resume and note',
    (tester) async {
      const original = ResumeFile(
        id: 'original-id',
        path: 'owner/original/document.pdf',
        name: 'Original CV.pdf',
        size: 512,
        bucket: 'jobmate-resumes',
        uploadedAt: null,
      );
      resumes.versions.add(original);
      await show(tester);
      await tap(tester, 'Apply Now');
      await tap(tester, 'Attach this resume to my application');
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Preserve my application');
      await tap(tester, 'Visit My Resume');
      await tap(tester, 'Replace Resume');
      await tap(tester, 'Save resume');
      expect(find.text('updated.pdf'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text(original.name), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await tap(tester, 'Submit application');
      expect(gateway.sentResume, original.id);
      expect(gateway.sentNote, 'Preserve my application');
    },
  );

  testWidgets(
    'Returning from My Resume after a switch does not reopen the old draft',
    (tester) async {
      await show(tester);
      await tap(tester, 'Apply Now');
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Private draft');
      await tap(tester, 'Visit My Resume');
      gateway.switchAccount('seeker-b');
      jobs.switchAccount('seeker-b');
      applications.switchAccount('seeker-b');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Resume (Optional)'), findsNothing);
      expect(module.noteDraft('application:seeker-a:job'), isEmpty);
      expect(gateway.submissions, 0);
    },
  );
  testWidgets('Application reopens after an in-flight status check finishes', (
    tester,
  ) async {
    await show(tester);
    await tap(tester, 'Apply Now');
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Draft during refresh');
    await tap(tester, 'Visit My Resume');
    final status = Completer<List<Map<String, dynamic>>>();
    applications.fetch = () => status.future;
    final priorCalls = applications.calls;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(applications.calls, priorCalls + 1);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('My Resume'), findsNothing);
    expect(find.text('Resume (Optional)'), findsNothing);
    status.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Resume (Optional)'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Draft during refresh',
    );
  });
  testWidgets(
    'account change discards stale lookup and never leaks previous application',
    (tester) async {
      final pending = Completer<List<Map<String, dynamic>>>();
      applications.fetch = () => pending.future;
      await show(tester);
      applications.fetch = () async => [];
      jobs.switchAccount('seeker-b');
      applications.switchAccount('seeker-b');
      await tester.pumpAndSettle();
      pending.complete([existing('hired')]);
      await tester.pumpAndSettle();
      expect(find.text('View Application'), findsNothing);
      expect(find.text('Application status: Hired'), findsNothing);
      expect(find.text('Apply Now'), findsOneWidget);
    },
  );
}
