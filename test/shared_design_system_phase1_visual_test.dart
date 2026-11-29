import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jobmate/features/applications/browse_jobs_page.dart';
import 'package:jobmate/features/applications/job_application_form.dart';
import 'package:jobmate/features/applications/module2_repository.dart';
import 'package:jobmate/features/applications/module2_widgets.dart';
import 'package:jobmate/features/home/employer_dashboard.dart';
import 'package:jobmate/features/jobs/job_form_page.dart';
import 'package:jobmate/features/jobs/job_postings_repository.dart';
import 'package:jobmate/features/work_attendance/work_attendance_repository.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:jobmate/shared/widgets/app_workspace.dart';

import 'fixtures/job_application_gateway.dart';
import 'fixtures/published_jobs_source.dart';
import 'job_postings_test.dart' show TestJobs, completeJob;
import 'published_jobs_test.dart' show publishedRow;
import 'work_attendance_repository_test.dart' show FakeSource, id;

// Actual Flutter rasterization using in-memory sources; no Supabase initialization.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final entry in {
      'Outfit': 'Outfit-Variable.ttf',
      'DM Serif Display': 'DMSerifDisplay-Regular.ttf',
      'DM Mono': 'DMMono-Regular.ttf',
    }.entries) {
      await (FontLoader(
        entry.key,
      )..addFont(rootBundle.load('assets/fonts/${entry.value}'))).load();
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

  for (final size in [
    const Size(1440, 1000),
    const Size(390, 844),
    const Size(1024, 480),
    const Size(320, 720),
  ]) {
    for (final screen in ['dashboard', 'listing', 'form', 'dialog']) {
      testWidgets('Phase 1 renders $screen at $size', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final source = TestPublishedJobsSource()
          ..rows = [
            for (var index = 0; index < 4; index++)
              {
                ...publishedRow('fixture-$index', visible: true),
                'title': [
                  'Retail Operations Assistant',
                  'Customer Service Coordinator',
                  'Weekend Cafe Crew',
                  'Warehouse Assistant',
                ][index],
                'company_name': 'Meranti Retail',
                'work_arrangement': 'remote',
              },
          ];
        final repository = Module2Repository(publishedSource: source);
        final gateway = TestApplicationGateway();
        final work = FakeSource()..companyRead = (_) async => [];
        addTearDown(repository.dispose);
        addTearDown(source.changes.close);
        addTearDown(gateway.changes.close);
        addTearDown(work.changes.close);
        final jobs = TestJobs();
        const company = {
          'company_id': id,
          'company_name': 'Meranti Retail',
          'verification_status': 'verified',
          'industry': 'Retail',
          'location': 'Shah Alam',
        };
        final key = GlobalKey();
        final root = switch (screen) {
          'listing' => BrowseJobsPage(repository: repository),
          'form' => JobFormPage(repository: jobs),
          'dashboard' => AppWorkspace(
            title: 'Dashboard',
            path: '/',
            role: 'employer',
            child: WorkspaceContent(
              maxWidth: double.infinity,
              child: EmployerDashboard(
                profile: const {
                  'role': 'employer',
                  'status': 'active',
                  'name': 'Aina Rahman',
                },
                email: 'aina@example.invalid',
                company: company,
                companyError: null,
                memberRole: 'owner',
                onProfile: () {},
                onCompany: () {},
                onVerification: () {},
                createData: () => EmployerDashboardData(
                  loadAccess: () async => const JobAccess(company, null),
                  listPostings: (_) async => [
                    for (var index = 0; index < 3; index++)
                      {
                        ...completeJob(),
                        'job_id': 'fixture-$index',
                        'title': source.rows[index]['title'],
                        'status': 'published',
                        'application_deadline': '2099-12-31',
                      },
                  ],
                  work: WorkAttendanceRepository(work),
                ),
              ),
            ),
          ),
          _ => Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => moduleModal<void>(
                    context,
                    JobApplicationForm(
                      job: BrowseJob.published(source.rows.first),
                      repository: repository,
                      gateway: gateway,
                    ),
                  ),
                  child: const Text('Open application'),
                ),
              ),
            ),
          ),
        };
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: JobMateTheme.light(),
              home: root,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(size.width == 320 ? 1.6 : 1),
                ),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (screen == 'dialog') {
          await tester.tap(find.text('Open application'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/phase1-design/current/$screen-${size.width.toInt()}x${size.height.toInt()}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}
