import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/applications/my_applications_repository.dart';
import 'package:jobmate/features/home/job_seeker_dashboard.dart';
import 'package:jobmate/features/work_attendance/company_workers_page.dart';
import 'package:jobmate/features/work_attendance/company_workers_repository.dart';
import 'package:jobmate/features/work_attendance/work_attendance_repository.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/app_workspace.dart';
import 'package:material_ui/material_ui.dart';

import 'company_workers_repository_test.dart' show hired, workerShift;
import 'fixtures/my_applications_source.dart';
import 'fixtures/published_jobs_source.dart';
import 'work_assignment_creation_repository_test.dart'
    show CandidateSource, complete, uid;
import 'work_attendance_repository_test.dart' show FakeSource;

class _SnapshotSource extends TestMyApplicationsSource
    implements CompleteMyApplicationsSource {
  @override
  Future<MyApplicationSnapshot> listSnapshot() async =>
      (rows: await list(), complete: true);
}

void main() {
  final capture = Platform.environment['JOBMATE_COMPARISON_CAPTURE'];
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (capture == null) return;
    for (final (family, name) in [
      ('Outfit', 'Outfit-Variable.ttf'),
      ('DM Mono', 'DMMono-Regular.ttf'),
    ]) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$name'))).load();
    }
    var directory = File(Platform.resolvedExecutable).parent;
    for (var depth = 0; depth < 9; depth++) {
      final font = File(
        '${directory.path}/artifacts/material_fonts/materialicons-regular.otf',
      );
      if (await font.exists()) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(ByteData.sublistView(await font.readAsBytes())),
            ))
            .load();
        break;
      }
      directory = directory.parent;
    }
  });

  testWidgets('seven jobs complete with deterministic request delays', (
    tester,
  ) async {
    final source = CandidateSource();
    final access = source.access;
    Future<T> afterDelay<T>(Future<T> Function() result) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return result();
    }

    source.access = () => afterDelay(access);
    source.jobs = (_) => afterDelay(
      () async => complete([
        for (var i = 0; i < 7; i++)
          {
            'job_id': uid(100 + i),
            'company_id': source.company,
            'title': 'Job $i',
          },
      ]),
    );
    source.applicants = (job) => afterDelay(
      () async => complete([
        for (var i = 0; i < 7; i++)
          if (job == uid(100 + i)) hired(200 + i, 10, 'Fixture worker'),
      ]),
    );
    source.assignments = (_) => afterDelay(() async => complete([]));
    final repository = CompanyWorkersRepository(source);
    addTearDown(() async {
      repository.dispose();
      await source.changes.close();
    });
    final start = tester.binding.clock.now();
    final load = repository.load();
    for (var i = 0; i < 15 && repository.loading; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(repository.loading, isFalse);
    await load;
    final elapsed = tester.binding.clock.now().difference(start).inMilliseconds;
    expect(source.calls.length, 11);
    expect(repository.workers.single.jobs.length, 7);
    final expected = capture == 'tmp/jobmate-comparative-review/before'
        ? 1100
        : 600;
    expect(elapsed, expected);
    debugPrint(
      'Seven-job fixture: ${source.calls.length} source calls, $elapsed ms virtual time.',
    );
  });

  for (final width in [390.0, 840.0, 1440.0]) {
    for (final screen in ['workers', 'dashboard']) {
      testWidgets('$screen renders the comparison fixture at $width', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, width < 600 ? 844 : 1000);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final boundaryKey = GlobalKey();
        Widget page;
        if (screen == 'workers') {
          final source = CandidateSource();
          const titles = [
            'Weekend retail operations coordinator',
            'Store inventory assistant',
            'Customer service counter assistant',
            'Community event support',
            'Retail floor associate',
            'Seasonal fulfilment assistant',
            'Morning cafe assistant',
          ];
          source.jobs = (_) async => complete([
            for (final (index, title) in titles.indexed)
              {
                'job_id': uid(100 + index),
                'company_id': source.company,
                'title': title,
              },
          ]);
          source.applicants = (job) async => complete([
            for (var index = 0; index < titles.length; index++)
              if (job == uid(100 + index))
                hired(
                  200 + index,
                  index == 6 ? 8 : 7,
                  index == 6
                      ? 'Siti Nadia Ismail'
                      : 'Nur Aina Binti Muhammad Rahman',
                ),
          ]);
          source.assignments = (_) async => complete([
            for (var i = 0; i < 12; i++)
              workerShift(
                300 + i,
                200 + i % 6,
                7,
                100 + i % 6,
                verified: i < 6,
              ),
          ]);
          final repository = CompanyWorkersRepository(source);
          addTearDown(() async {
            repository.dispose();
            await source.changes.close();
          });
          page = CompanyWorkersPage(repository: repository);
        } else {
          final applications = _SnapshotSource()
            ..rows = [
              applicationRow('applied-1'),
              applicationRow('applied-2'),
              applicationRow('shortlist', status: 'shortlisted'),
            ];
          final jobs = TestPublishedJobsSource()
            ..rows = [
              for (final (index, title) in [
                'Regional customer operations and community support coordinator',
                'Inventory assistant',
                'Weekend retail associate',
              ].indexed)
                {
                  'job_id': 'recommended-$index',
                  'title': title,
                  'company_name': index == 0
                      ? 'Meranti Retail and Community Services'
                      : 'Taman Retail',
                  'location': index == 0
                      ? 'Kuala Lumpur city centre and surrounding neighbourhoods'
                      : 'Shah Alam',
                  'status': 'published',
                  'employment_type': 'part_time',
                  'work_arrangement': 'on_site',
                  'published_at': '2026-11-24T09:00:00Z',
                  'application_deadline': '2099-01-01',
                  'salary_visible': index == 0,
                  'salary_min': 12,
                  'salary_max': 18,
                  'salary_period': 'hourly',
                  if (index == 0)
                    'requirements': [
                      'Skills: Excel, Python, Adobe, French, Welding, SAP, CAD, Driving, Accounting, Photoshop, Cooking',
                    ],
                },
            ];
          final work = FakeSource()..workerRead = () async => [];
          addTearDown(() async {
            await applications.changes.close();
            await jobs.changes.close();
            await work.changes.close();
          });
          page = AppWorkspace(
            title: 'Dashboard',
            path: '/',
            role: 'job_seeker',
            child: WorkspaceContent(
              maxWidth: double.infinity,
              child: JobSeekerDashboard(
                name: 'Aina Rahman',
                email: 'aina@example.invalid',
                phone: '0123456789',
                photo: '',
                onProfile: () {},
                createData: () => JobSeekerDashboardData(
                  applications: MyApplicationsRepository(
                    applications,
                    verifyCompleteness: true,
                  ),
                  jobs: PublishedJobsRepository(jobs, requirePublished: true),
                  work: WorkAttendanceRepository(work),
                  loadProfile: (_) async => {
                    'skills': [
                      {'skill_name': 'Excel'},
                    ],
                  },
                  loadReputation: () async => {
                    'rated_application_count': 0,
                    'published_application_count': 0,
                    'verified_completed_shift_count': 0,
                  },
                ),
              ),
            ),
          );
        }
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: JobMateTheme.light(),
              home: page,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            screen == 'workers'
                ? '6 hired jobs'
                : 'Current application statuses',
          ),
          findsOneWidget,
        );
        if (screen == 'workers') {
          expect(find.text('1 hired job'), findsOneWidget);
          expect(find.text('View Work Assignments'), findsNWidgets(2));
        }
        expect(tester.takeException(), isNull);
        if (capture != null) {
          Future<void> save(String name) => tester.runAsync(() async {
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File(
              '$capture/$name-${width.toInt()}x${image.height}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
          await save(screen);
          if (screen == 'dashboard') {
            expect(find.text('Estimated Match 9%'), findsOneWidget);
            expect(find.text('Limited evidence'), findsNWidgets(2));
            await tester.ensureVisible(find.text('Recommended for you'));
            await tester.pumpAndSettle();
            await save('dashboard-recommendations');
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
