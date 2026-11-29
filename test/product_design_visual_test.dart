import 'package:jobmate/features/admin/admin_dashboard_page.dart';
import 'package:jobmate/features/disputes/dispute_page.dart';
import 'package:jobmate/features/payments/application_payment_page.dart';
import 'package:jobmate/features/payments/payment_simulation_pages.dart';
import 'package:jobmate/features/payments/payment_simulation_gateway.dart';
import 'package:jobmate/features/payments/application_payment_repository.dart';
import 'package:jobmate/shared/widgets/design_primitives.dart';

import 'fixtures/dispute_gateway_fixture.dart';
import 'fixtures/application_payment_fixture.dart';
import 'fixtures/payment_simulation_gateway_fixture.dart';

import 'dart:io';

import 'package:jobmate/features/auth/login_page.dart';
import 'package:jobmate/features/home/job_seeker_dashboard.dart';
import 'package:jobmate/features/applications/my_applications_repository.dart';
import 'package:jobmate/features/work_attendance/work_attendance_pages.dart';

import 'fixtures/my_applications_source.dart';
import 'work_attendance_lifecycle_test.dart' show lifecycleRow;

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
import 'package:jobmate/features/jobs/job_postings_page.dart';
import 'package:jobmate/features/work_attendance/work_attendance_repository.dart';
import 'package:jobmate/features/work_attendance/work_verification_pages.dart';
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
    const Size(360, 800),
    const Size(840, 900),
    const Size(1920, 1080),
  ]) {
    for (final screen in [
      'admin',
      'disputes',
      'checkout',
      'landing',
      'seeker',
      'dashboard',
      'listing',
      'operational',
      'form',
      'edit-form',
      'postings',
      'settlement',
      'verification',
      'dialog',
    ]) {
      if (size.width == 360 || size.width == 840 || size.width == 1920) {
        if (!const {
          'landing',
          'dashboard',
          'seeker',
          'listing',
        }.contains(screen)) {
          continue;
        }
      }
      testWidgets('Product renders $screen at $size', (tester) async {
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
        if (screen != 'seeker') addTearDown(repository.dispose);
        addTearDown(source.changes.close);
        addTearDown(gateway.changes.close);
        addTearDown(work.changes.close);
        final draft = {
          ...completeJob(),
          'job_id': 'fixture-draft',
          'title': 'Retail Operations Assistant',
          'status': 'draft',
        };
        final jobs = TestJobs()..records.add(draft);
        final applications = ProductApplicationsFixture()
          ..rows = [
            {
              ...applicationRow('one'),
              'job_title': 'Customer Service Coordinator',
              'company_name': 'Meranti Retail',
            },
          ];
        addTearDown(applications.changes.close);
        work.workerRead = () async => [lifecycleRow()];
        const company = {
          'company_id': id,
          'company_name': 'Meranti Retail',
          'verification_status': 'verified',
          'industry': 'Retail',
          'location': 'Shah Alam',
        };
        jobs.access = const JobAccess(company, null);
        final payment = ApplicationPaymentRepository(
          const _SettlementFixture(),
        );
        final verification = WorkAttendanceRepository(work);
        addTearDown(payment.dispose);
        addTearDown(verification.dispose);
        final key = GlobalKey();
        final dispute = DisputeListFixture()
          ..result.complete([
            {
              'dispute_id': 'fixture-case',
              'category': 'work',
              'status': 'investigating',
              'created_at': '2026-11-20T08:00:00Z',
            },
          ]);
        final root = switch (screen) {
          'admin' => AppWorkspace(
            title: 'Admin',
            path: '/',
            role: 'administrator',
            navigationGroups: const {
              'Administration': [
                ('/admin-users', 'Users', Icons.people_outline),
              ],
            },
            child: WorkspaceContent(
              maxWidth: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PageHeading(
                    title: 'Platform overview',
                    description:
                        'Accounts, company reviews and platform operations',
                  ),
                  const AdminPlatformMetrics(
                    registeredUsers: 128,
                    pendingReviews: 4,
                    administrators: 3,
                  ),
                  const SizedBox(height: 24),
                  WorkspaceCard(
                    title: 'Review workspaces',
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {},
                          icon: const Icon(Icons.business_outlined),
                          label: const Text('Company reviews'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {},
                          icon: const Icon(Icons.gavel_outlined),
                          label: const Text('Disputes'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          'disputes' => DisputePage(
            admin: false,
            role: 'job_seeker',
            gateway: dispute,
          ),
          'checkout' => Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => SimulationCheckout(
                      gateway: const ProductPaymentFixture(),
                      actor: 'synthetic-job-seeker',
                      row: ApplicationPaymentSummary.fromJson({
                        ...paymentRow,
                        'proposal_id': '22222222-2222-4222-8222-222222222222',
                        'proposal_version': 1,
                        'proposal_status': 'confirmed',
                        'confirmed_base_sen': 8000,
                        'proposed_base_sen': 8000,
                      }),
                    ),
                  ),
                  child: const Text('Open checkout'),
                ),
              ),
            ),
          ),
          'landing' => const LoginPage(),
          'operational' => WorkAttendancePage(
            repository: WorkAttendanceRepository(work),
          ),
          'verification' => WorkVerificationPage(
            repository: verification,
            companyId: id,
            loadAccess: () async => const JobAccess(company, null),
            overview: true,
          ),
          'settlement' => ApplicationPaymentPage(
            role: 'employer',
            applicationId: paymentRow['application_id'] as String,
            repository: payment,
          ),
          'seeker' => AppWorkspace(
            title: 'Dashboard',
            path: '/',
            role: 'job_seeker',
            accountName: 'Aina Rahman',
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
                  jobs: repository.browse,
                  work: WorkAttendanceRepository(work),
                  loadProfile: (_) async => {},
                  loadReputation: () async => {
                    'core_average': 4.25,
                    'rated_application_count': 4,
                  },
                ),
              ),
            ),
          ),
          'listing' => BrowseJobsPage(repository: repository),
          'form' => JobFormPage(repository: jobs),
          'edit-form' => JobFormPage(repository: jobs, jobId: 'fixture-draft'),
          'postings' => JobPostingsPage(repository: jobs),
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
              debugShowCheckedModeBanner: false,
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
        if (screen == 'checkout') {
          await tester.tap(find.text('Open checkout'));
          await tester.pumpAndSettle();
          expect(
            find.text('Payment simulation. No money will be transferred.'),
            findsOneWidget,
          );
        }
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
            'build/product-design/current/$screen-${size.width.toInt()}x${size.height.toInt()}.png',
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

class _SettlementFixture implements ApplicationPaymentSource {
  const _SettlementFixture();

  @override
  String get userId => 'fixture-employer';

  @override
  Stream<String?> get accountChanges => const Stream.empty();

  @override
  Future<List<ApplicationPaymentSummary>> list() async => [
    ApplicationPaymentSummary.fromJson({
      ...paymentRow,
      'proposal_id': '22222222-2222-4222-8222-222222222222',
      'proposal_version': 1,
      'proposed_base_sen': 8000,
      'proposal_status': 'pending',
    }),
  ];

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ProductPaymentFixture extends PaymentSimulationGatewayFixture {
  const ProductPaymentFixture();
  @override
  Future<List<SimulationRecipient>> recipients(
    String actor, {
    String? applicationId,
  }) async => [
    SimulationRecipient.fromJson({
      'method_id': 'fixture-bank',
      'method_type': 'bank_transfer',
      'recipient_name': 'Aina Rahman',
      'bank_name': 'Maybank',
      'masked_identifier': '****4821',
    }),
  ];
}

class ProductApplicationsFixture extends TestMyApplicationsSource
    implements CompleteMyApplicationsSource {
  @override
  Future<MyApplicationSnapshot> listSnapshot() async =>
      (rows: rows, complete: true);
}
