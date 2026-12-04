import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// Supabase's injectable HTTP client uses the existing transitive test support.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:jobmate/features/admin/admin_accounts_repository.dart';
import 'package:jobmate/features/admin/admin_users_page.dart';
import 'package:jobmate/features/admin/company_management_gateway.dart';
import 'package:jobmate/features/admin/company_management_page.dart';
import 'package:jobmate/features/admin/company_review_details.dart';
import 'package:jobmate/features/admin/company_review_page.dart';
import 'package:jobmate/features/admin/job_moderation_gateway.dart';
import 'package:jobmate/features/admin/job_moderation_page.dart';
import 'package:jobmate/features/admin/user_account_details_dialog.dart';
import 'package:jobmate/features/admin/user_management_gateway.dart';
import 'package:jobmate/features/admin/user_reports_gateway.dart';
import 'package:jobmate/features/admin/user_reports_page.dart';
import 'package:jobmate/features/applications/employer_applicant_profile.dart';
import 'package:jobmate/features/applications/employer_applicants_repository.dart';
import 'package:jobmate/features/auth/terms_privacy_page.dart';
import 'package:jobmate/features/disputes/dispute_gateway.dart';
import 'package:jobmate/features/disputes/dispute_page.dart';
import 'package:jobmate/features/profile/document_submission_page.dart';
import 'package:jobmate/features/profile/profile_page.dart';
import 'package:jobmate/features/work_attendance/company_workers_page.dart';
import 'package:jobmate/features/work_attendance/company_workers_repository.dart';
import 'package:jobmate/features/work_attendance/work_attendance_repository.dart';
import 'package:jobmate/features/work_attendance/work_verification_pages.dart';
import 'package:jobmate/shared/navigation/app_routes.dart';
import 'package:jobmate/shared/theme/jobmate_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'company_review_page_test.dart' as verification;
import 'company_workers_repository_test.dart' show hired, workerShift;
import 'fixtures/dispute_gateway_fixture.dart';
import 'fixtures/employer_applicants_source.dart';
import 'fixtures/offline_realtime.dart';
import 'work_assignment_creation_repository_test.dart'
    show CandidateSource, complete, uid;
import 'work_attendance_repository_test.dart' show FakeSource;
import 'work_verification_grouping_test.dart' show shift;

const snapshotDate = '2026-11-19T09:30:00Z';
const syntheticWorker = 'Nur Aina Binti Muhammad Rahman';
const companyName = 'Meranti Retail and Community Services';
const jobTitle = 'Weekend Retail Operations Coordinator';
const reportHeadline = 'Repeated requests to change agreed working hours';
const caseEvidence = 'November shift records and correspondence.pdf';

const accountRow = <String, dynamic>{
  'user_id': 'sample-account',
  'name': syntheticWorker,
  'role': 'job_seeker',
  'account_status': 'active',
  'verification_status': 'verified',
  'created_at': snapshotDate,
};

class _Accounts implements AdminAccountsRepository {
  @override
  Future<AdminAccountsPage> fetchPage({
    required String? role,
    required String? status,
    required String search,
    required int limit,
    required int offset,
  }) async => AdminAccountsPage(
    accounts:
        [
              accountRow,
              {
                ...accountRow,
                'user_id': 'sample-employer',
                'name': 'Siti Nadia Ismail',
                'role': 'employer',
                'account_status': 'suspended',
              },
            ]
            .where(
              (row) =>
                  search.isEmpty ||
                  (row['name'] as String).toLowerCase().contains(
                    search.toLowerCase(),
                  ),
            )
            .toList(),
    totalCount: search.isEmpty ? 2 : 1,
    hasMore: false,
  );
}

class _AccountDetail implements UserManagementGateway {
  @override
  Future<Map<String, dynamic>?> directoryDetails(String userId) async =>
      accountRow;

  @override
  Future<Map<String, dynamic>?> details(String userId) async => {
    ...accountRow,
    'email': 'aina@example.invalid',
    'memberships': [
      {'company_name': companyName, 'member_role': 'worker'},
    ],
  };

  @override
  Future<List<Map<String, dynamic>>> history(String userId, int offset) async =>
      [
        {
          'action': 'reactivated',
          'reason': 'Identity information confirmed following account review.',
          'actor_name': 'Case reviewer',
          'performed_at': snapshotDate,
        },
      ];

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const companyRow = <String, dynamic>{
  'company_id': 'sample-company',
  'company_name': companyName,
  'verification_status': 'verified',
  'restriction_status': 'restricted',
  'member_count': 1,
  'location': 'Shah Alam, Selangor',
  'industry': 'Retail operations',
  'members': [
    {'name': 'Siti Nadia Ismail', 'member_role': 'owner'},
  ],
};

class _Companies implements CompanyManagementGateway {
  @override
  Future<List<Map<String, dynamic>>> list({
    required int limit,
    required int offset,
    String? search,
    String? verificationStatus,
    String? restrictionStatus,
  }) async => [companyRow];

  @override
  Future<bool> canManageRestrictions() async => true;

  @override
  Future<Map<String, dynamic>> details(String companyId) async => companyRow;

  @override
  Future<Map<String, dynamic>> managementDetails(String companyId) async =>
      companyRow;

  @override
  Future<List<Map<String, dynamic>>> history(String companyId) async => [
    {
      'action': 'restricted',
      'reason': 'Follow-up required on submitted verification documents.',
      'actor_name': 'Case reviewer',
      'performed_at': snapshotDate,
    },
  ];

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const jobRow = <String, dynamic>{
  'job_id': 'sample-job',
  'title': jobTitle,
  'company_name': companyName,
  'job_status': 'published',
  'moderation_status': 'under_review',
  'employment_type': 'part_time',
  'department': 'Store operations',
  'location': 'Shah Alam, Selangor',
  'original_description': 'Support the weekend retail team with inventory counts, queue coordination and customer assistance.',
};

class _Moderation implements JobModerationGateway {
  @override
  Future<List<Map<String, dynamic>>> list({
    required String? status,
    required int limit,
    required int offset,
  }) async => [jobRow];

  @override
  Future<Map<String, dynamic>> details(String jobId) async => jobRow;

  @override
  Future<List<Map<String, dynamic>>> history(String jobId) async => [
    {
      'action': 'start_review',
      'previous_status': 'flagged',
      'new_status': 'under_review',
      'created_at': snapshotDate,
      'reason': 'Assess information supplied in the posting.',
      'actor_name': 'Case reviewer',
    },
  ];

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const reportRow = <String, dynamic>{
  'report_id': 'sample-report',
  'subject': reportHeadline,
  'category': 'work',
  'status': 'investigating',
  'reporter_name': syntheticWorker,
  'target_company_name': companyName,
  'description': 'The schedule changed after confirmation. The worker requests a review of the original shift details.',
};

class _Reports implements UserReportsGateway {
  @override
  Future<List<Map<String, dynamic>>> list({
    required bool admin,
    required int limit,
    required int offset,
  }) async => [reportRow];

  @override
  Future<Map<String, dynamic>> details(String reportId) async => reportRow;

  @override
  Future<List<Map<String, dynamic>>> history(String reportId) async => [
    {
      'action': 'investigate',
      'new_status': 'investigating',
      'actor_name': 'Case reviewer',
      'reason': 'Review requested by the reporting worker.',
    },
  ];

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Disputes implements DisputeGateway {
  static const row = <String, dynamic>{
    'dispute_id': 'sample-case',
    'category': 'work',
    'status': 'investigating',
    'created_at': snapshotDate,
    'description': 'Review attendance and scheduling records for the completed weekend shift.',
  };

  @override
  Future<List<Map<String, dynamic>>> list(
    bool admin, {
    required int limit,
    required int offset,
  }) async => [row];

  @override
  Future<AdminDisputeQueuePage> adminQueue({
    required String? search,
    required String? category,
    required String? status,
    required AdminDisputeSort sort,
    required int limit,
    required int offset,
  }) async => fixtureAdminDisputePage([row], limit: limit, offset: offset);

  @override
  Future<Map<String, dynamic>> details(String id, bool admin) async => row;

  @override
  Future<List<Map<String, dynamic>>> history(String id, bool admin) async => [];

  @override
  Future<List<Map<String, dynamic>>> evidence(String id, bool admin) async => [
    {
      'mime_type': 'application/pdf',
      'original_name': caseEvidence,
      'submitted_at': snapshotDate,
      'size_bytes': 24000,
      'storage_path': 'test-only/sample.pdf',
    },
  ];

  @override
  Future<List<Map<String, dynamic>>> evidenceHistory(
    String id,
    bool admin,
  ) async => [];

  @override
  Never noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CandidateProfile implements ApplicantProfileRepository {
  @override
  Future<Map<String, dynamic>> load(String applicationId) async => {
    'application_id': applicationId,
    'profile': {
      'headline': 'Retail and event operations',
      'bio': 'Coordinates customer queues and supports store operations during weekend shifts.',
    },
    'skills': [
      {'skill_name': 'Customer service', 'proficiency': 'advanced'},
    ],
  };
}

Future<Widget> _page(String name) async {
  switch (name) {
    case 'users':
      return AdminUsersPage(
        directoryRepository: _Accounts(),
        accountGateway: _AccountDetail(),
      );
    case 'account':
      return UserAccountDetailsDialog(
        userId: 'sample-account',
        gateway: _AccountDetail(),
      );
    case 'companies':
      return CompanyManagementPage(gateway: _Companies());
    case 'company':
      return CompanyManagementPage(
        companyId: 'sample-company',
        gateway: _Companies(),
      );
    case 'moderation':
      return JobModerationPage(gateway: _Moderation());
    case 'moderation-detail':
      return JobModerationPage(jobId: 'sample-job', gateway: _Moderation());
    case 'reports':
      return UserReportsPage(admin: true, gateway: _Reports());
    case 'report':
      return UserReportsPage(
        admin: true,
        reportId: 'sample-report',
        gateway: _Reports(),
      );
    case 'disputes':
      return DisputePage(
        admin: true,
        role: 'administrator',
        gateway: _Disputes(),
      );
    case 'dispute':
      return DisputePage(
        admin: true,
        role: 'administrator',
        disputeId: 'sample-case',
        gateway: _Disputes(),
      );
    case 'verification':
      return CompanyReviewPage(gateway: verification.ReviewFixture(2));
    case 'verification-detail':
      return CompanyReviewDetails(
        request: {...verification.request(0), 'company_name': companyName},
        gateway: verification.ReviewFixture(2),
      );
    case 'workers':
      final source = CandidateSource();
      source.jobs = (_) async => complete([
        {'job_id': uid(3), 'company_id': source.company, 'title': jobTitle},
      ]);
      source.applicants = (_) async =>
          complete([hired(4, 5, syntheticWorker), hired(6, 7, 'Tan Jia Wei')]);
      source.assignments = (_) async =>
          complete([workerShift(9, 4, 5, 3, verified: true)]);
      final repo = CompanyWorkersRepository(source);
      addTearDown(() async {
        repo.dispose();
        await source.changes.close();
      });
      return CompanyWorkersPage(repository: repo);
    case 'work':
      final source = FakeSource()..userId = uid(1);
      final candidates = CandidateSource();
      source.companyRead = (_) async => [
        {
          ...shift(10),
          'job_title': jobTitle,
          'workplace_location': 'Shah Alam, Selangor',
          'attendance_as_of': '2026-11-04T08:00:00Z',
        },
        {
          ...shift(11),
          'job_title': jobTitle,
          'workplace_location': 'Shah Alam, Selangor',
          'attendance_as_of': '2026-11-05T03:00:00Z',
          'assignment_status': 'active',
          'check_in_at': '2026-11-05T01:00:00Z',
        },
        {
          ...shift(12),
          'job_title': jobTitle,
          'workplace_location': 'Shah Alam, Selangor',
          'attendance_as_of': '2026-11-05T10:00:00Z',
          'assignment_status': 'awaiting_verification',
          'verification_status': 'pending_review',
          'check_in_at': '2026-11-05T01:00:00Z',
          'check_out_at': '2026-11-05T09:00:00Z',
        },
      ];
      final repo = WorkAttendanceRepository(source);
      addTearDown(() async {
        repo.dispose();
        await source.changes.close();
        await candidates.changes.close();
      });
      return WorkVerificationPage(
        repository: repo,
        companyId: uid(2),
        loadAccess: candidates.access,
        overview: true,
      );
    case 'applicant':
      final source = TestEmployerApplicantsSource()
        ..rows = [
          {
            ...applicantRow('sample-application'),
            'applicant_name': syntheticWorker,
            'cover_note': 'I am available for weekend shifts.',
            'resume_id': 'sample-resume',
          },
        ];
      final repo = EmployerApplicantsRepository(source, 'real-job-id');
      // Load within the widget test so the dialog uses the same authorized projection.
      await repo.load();
      addTearDown(() async {
        repo.dispose();
        await source.changes.close();
      });
      return Scaffold(
        body: Center(
          child: ApplicantProfileButton(
            applicationId: 'sample-application',
            jobTitle: jobTitle,
            applicant: repo.applicants.first,
            applicantsRepository: repo,
            repository: _CandidateProfile(),
          ),
        ),
      );
    case 'security':
      return const ProfilePage(initialSection: MyAccountSection.security);
    case 'documents':
      return const DocumentSubmissionPage();
    default:
      throw ArgumentError.value(name);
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
    await Supabase.initialize(
      url: 'http://127.0.0.1:1',
      publishableKey: 'fixture-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      realtimeClientOptions: offlineRealtimeOptions,
      httpClient: MockClient((req) async {
        final data = switch (req.url.path) {
          '/rest/v1/administrator_profiles' => {
            'can_manage_user_accounts': true,
          },
          '/functions/v1/admin-invitations' => {
            'isAdmin': true,
            'canInviteAdmins': false,
            'canManageAdminPermissions': false,
          },
          '/rest/v1/users' => {
            'name': 'Siti Nadia Ismail',
            'role': 'employer',
            'status': 'active',
            'verification_status': 'pending',
            'created_at': snapshotDate,
          },
          '/rest/v1/verification_requests' => [
            {
              'request_id': 'sample-request',
              'status': 'rejected',
              'submitted_at': snapshotDate,
              'review_comment':
                  'Please provide the full registration document.',
            },
          ],
          _ => throw StateError(
            'Unexpected offline fixture request to ${req.url.path}',
          ),
        };
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json'},
          request: req,
        );
      }),
    );
    await Supabase.instance.client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'eyJhbGciOiJub25lIn0.eyJyb2xlIjoiYXV0aGVudGljYXRlZCJ9.',
        'token_type': 'bearer',
        'user': {'id': 'fixture-account', 'email': 'admin@example.invalid'},
      }),
    );
    for (final (family, asset) in [
      ('Outfit', 'assets/fonts/Outfit-Variable.ttf'),
      ('DM Mono', 'assets/fonts/DMMono-Regular.ttf'),
      (
        'packages/lucide_icons_flutter/Lucide',
        'packages/lucide_icons_flutter/assets/lucide.ttf',
      ),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
    var directory = File(Platform.resolvedExecutable).parent;
    for (var depth = 0; depth < 9; depth++) {
      final icon = File(
        '${directory.path}/artifacts/material_fonts/materialicons-regular.otf',
      );
      if (await icon.exists()) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(ByteData.sublistView(await icon.readAsBytes())),
            ))
            .load();
        break;
      }
      directory = directory.parent;
    }
  });
  tearDownAll(() async {
    await Supabase.instance.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          null,
        );
  });

  Future<GlobalKey> mount(
    WidgetTester tester,
    Widget child,
    Size size,
    double scale,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final boundary = GlobalKey();
    final router = GoRouter(
      routes: [
        GoRoute(path: AppRoutes.home, builder: (_, _) => child),
        GoRoute(
          path: AppRoutes.adminCompanies,
          builder: (_, _) => CompanyManagementPage(gateway: _Companies()),
        ),
        GoRoute(
          path: AppRoutes.adminCompanyDetails,
          builder: (_, state) => CompanyManagementPage(
            companyId: state.pathParameters['companyId'],
            gateway: _Companies(),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp.router(
          routerConfig: router,
          theme: JobMateTheme.light(),
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return boundary;
  }

  for (final (screen, label) in [
    ('users', 'User management'),
    ('account', syntheticWorker),
    ('companies', 'Company management'),
    ('company', 'Company directory'),
    ('moderation', 'Job Moderation'),
    ('moderation-detail', jobTitle),
    ('reports', 'Report queue'),
    ('report', reportHeadline),
    ('disputes', 'Dispute queue'),
    ('dispute', 'Supporting evidence'),
    ('verification', 'Company Verification'),
    ('verification-detail', companyName),
    ('workers', syntheticWorker),
    ('work', jobTitle),
    ('applicant', 'Applicant Profile'),
    ('security', 'Change password'),
    ('documents', 'Company Supporting Document'),
  ]) {
    for (final size in [const Size(1440, 1000), const Size(390, 844)]) {
      testWidgets('Final polish $screen at $size', (tester) async {
        final boundary = await mount(tester, await _page(screen), size, 1.0);
        if (screen == 'applicant') {
          await tester.tap(find.text('View applicant profile'));
          await tester.pumpAndSettle();
        }
        if (screen == 'work') {
          expect(find.text('1 upcoming'), findsOneWidget);
          expect(find.text('1 on shift'), findsOneWidget);
          expect(find.text('1 pending review'), findsOneWidget);
        }
        if (screen == 'documents') {
          expect(
            find.text('Your documents are awaiting review.'),
            findsOneWidget,
          );
          expect(find.text('Choose PDF'), findsNothing);
          expect(find.text('Submit for review'), findsNothing);
          expect(
            find.text('Please provide the full registration document.'),
            findsOneWidget,
          );
        }
        if (screen == 'dispute') {
          final detailScroll = find
              .descendant(
                of: find.byType(DisputePage),
                matching: find.byType(Scrollable),
              )
              .first;
          await tester.scrollUntilVisible(
            find.text(label),
            200,
            scrollable: detailScroll,
          );
          expect(find.text(caseEvidence), findsOneWidget);
        }
        if (screen == 'disputes') {
          expect(find.text('View dispute'), findsOneWidget);
        }
        expect(find.text(label), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final width = size.width.toInt();
          final height = size.height.toInt();
          final file = File(
            'build/final-polish/current/$screen-$width-$height.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(png!.buffer.asUint8List());
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 300));
      });
    }
  }

  for (final width in [
    320.0,
    360.0,
    390.0,
    600.0,
    768.0,
    840.0,
    1024.0,
    1280.0,
    1440.0,
    1920.0,
  ]) {
    testWidgets('Account actions remain accessible at $width with large text', (
      tester,
    ) async {
      await mount(
        tester,
        await _page('users'),
        Size(width, width < 600 ? 540 : 480),
        2.0,
      );
      final action = find.widgetWithText(FilledButton, 'View account details');
      await tester.scrollUntilVisible(
        action,
        160,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('admin-accounts-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(UserAccountDetailsDialog),
          matching: find.text(syntheticWorker),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Privacy opens with the privacy article before terms', (
    tester,
  ) async {
    await mount(
      tester,
      const TermsAndPrivacyPage(initialSection: PolicySection.privacy),
      const Size(390, 844),
      1.6,
    );
    final privacy = find.text('Privacy Policy').last;
    final terms = find.text('Terms of Service').last;
    expect(
      tester.getTopLeft(privacy).dy,
      lessThan(tester.getTopLeft(terms).dy),
    );
  });

  testWidgets(
    'Compact company directory opens the focused detail and returns',
    (tester) async {
      await mount(tester, await _page('companies'), const Size(320, 640), 1.6);
      final company = find.text(companyName);
      await tester.ensureVisible(company);
      await tester.tap(company);
      await tester.pumpAndSettle();
      expect(find.text('Company directory'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Company accounts (1)'),
        160,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('company-details-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Company accounts (1)'), findsOneWidget);
      await tester.tap(find.text('Company directory'));
      await tester.pumpAndSettle();
      expect(find.text('Company management'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
