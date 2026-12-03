import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'features/admin/admin_accounts_repository.dart';
import 'features/admin/admin_permissions_page.dart';
import 'features/admin/admin_users_page.dart';
import 'features/admin/company_review_page.dart';
import 'features/admin/company_management_page.dart';
import 'features/admin/company_management_gateway.dart';
import 'features/admin/user_reports_page.dart';
import 'features/admin/job_moderation_page.dart';
import 'features/admin/invite_admin_page.dart';
import 'features/disputes/dispute_page.dart';
import 'features/evaluations/soft_skill_evaluation_page.dart';
import 'features/auth/auth_gate.dart';
import 'features/auth/sign_up_page.dart';
import 'features/auth/terms_privacy_page.dart';
import 'features/auth/verify_email_page.dart';
import 'features/company/create_company_page.dart';
import 'features/jobs/job_form_route.dart';
import 'features/applications/module2_repository.dart';
import 'features/applications/module2_widgets.dart';
import 'features/applications/browse_jobs_page.dart';
import 'features/applications/job_details_page.dart';
import 'features/applications/applications_page.dart';
import 'features/demo_work/phase3_store.dart';
import 'features/recommendations/recommendations_page.dart';
import 'features/recommendations/supabase_recommendation_explanation_source.dart';
import 'features/attendance/attendance_pages.dart';
import 'features/work_attendance/company_workers_page.dart';
import 'features/work_attendance/work_attendance_routes.dart';
import 'features/work_attendance/work_verification_routes.dart';
import 'features/chat/chat_routes.dart';
import 'features/chat/mediation_messages.dart';
import 'features/chat/workforce_chat_source.dart';
import 'features/chat/debug/chat_runtime_controller.dart';
import 'features/chat/debug/chat_runtime_page.dart';
import 'features/location/location_pages.dart';
import 'features/location/nearby_jobs_page.dart';
import 'features/phase4/phase4_store.dart';
import 'features/phase4/evaluation_pages.dart';
import 'features/phase4/reputation_page.dart';
import 'features/payments/payment_routes.dart';
import 'features/phase4/admin_preview_pages.dart';
import 'features/phase4/account_settings_page.dart';
import 'features/jobs/job_postings_page.dart';
import 'features/profile/change_password_page.dart';
import 'features/profile/document_submission_page.dart';
import 'features/profile/profile_page.dart';
import 'features/profile/people_profile_gateway.dart';
import 'features/profile/public_people_profile_page.dart';
import 'features/profile/verify_password_page.dart';
import 'features/notifications/notifications_page.dart';
import 'shared/navigation/app_routes.dart';
import 'shared/navigation/app_page.dart';
import 'shared/navigation/workspace_session.dart';
import 'shared/navigation/workspace_branches.dart';
import 'shared/navigation/workspace_destinations.dart';
import 'shared/theme/jobmate_theme.dart';
import 'shared/widgets/jobmate_scroll_behavior.dart';
import 'shared/widgets/app_startup.dart';
import 'shared/widgets/app_workspace.dart' show WorkspaceSidebarHost;

late final _AuthRouterRefresh _authRouterRefresh;
late final GoRouter _appRouter;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(AppStartup(initialize: _initializeApp, builder: (_) => const MyApp()));
}

Future<void> _initializeApp() async {
  try {
    await dotenv.load(fileName: '.env');
  } on FileNotFoundError {
    throw const AppStartupException(
      'The local .env configuration file could not be loaded. Restore it and restart the app.',
    );
  } on EmptyEnvFileError {
    throw const AppStartupException(
      'The local .env configuration file is empty. Restore the configuration and retry.',
    );
  }

  final supabaseUrl = dotenv.env['SUPABASE_URL'] ?? '';
  final supabaseKey = dotenv.env['SUPABASE_PUBLISHABLE_KEY'] ?? '';

  if (supabaseUrl.isEmpty || supabaseKey.isEmpty) {
    throw const AppStartupException(
      'Missing SUPABASE_URL or SUPABASE_PUBLISHABLE_KEY in .env. Check the configuration and retry.',
    );
  }

  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseKey);

  workspaceSession(Supabase.instance.client)
      .addListener(Module2Repository.session.resetWorkspaceReads);
  _authRouterRefresh = _AuthRouterRefresh();
  _appRouter = createAppRouter(refreshListenable: _authRouterRefresh);
}

@visibleForTesting
GoRouter createAppRouter({
  Listenable? refreshListenable,
  bool? webChromeForTesting,
}) {
  configureAppNavigation();
  final buildRecommendations = createRecommendationsDestination(
    Supabase.instance.client,
  );
  final resumeExitGuards = <LocalKey, Future<bool> Function()>{};
  final routes = <RouteBase>[
    if (kDebugMode)
      _appRoute(chatRuntimeAcceptancePath, (_, _) => const ChatRuntimePage()),
    _appRoute(
      AppRoutes.settings,
      (_, _) => const Module2Gate(
        role: 'job_seeker',
        child: ProfilePage(initialSection: MyAccountSection.security),
      ),
    ),
    _appRoute(
      AppRoutes.employerSettings,
      (_, _) => const Module2Gate(
        role: 'employer',
        child: ProfilePage(initialSection: MyAccountSection.security),
      ),
    ),
    _appRoute(
      AppRoutes.adminSettings,
      (_, _) => const AdminPreviewGate(
        child: ProfilePage(initialSection: MyAccountSection.security),
      ),
    ),
    _appRoute(
      AppRoutes.profilePreview,
      (_, _) =>
          const Module2Gate(role: 'job_seeker', child: ExtendedProfilePage()),
    ),
    _appRoute(
      AppRoutes.companyPreview,
      (_, _) => const Module2Gate(
        role: 'employer',
        child: ExtendedProfilePage(employer: true),
      ),
    ),
    _appRoute(
      AppRoutes.evaluations,
      (_, _) => const Module2Gate(role: 'job_seeker', child: EvaluationsPage()),
    ),
    _appRoute(
      '${AppRoutes.evaluations}/:assignmentId/rate',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: EvaluationFormPage(
          assignmentId: state.pathParameters['assignmentId']!,
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.evaluations}/:assignmentId',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: EvaluationDetailPage(
          assignmentId: state.pathParameters['assignmentId']!,
        ),
      ),
    ),
    _appRoute(
      AppRoutes.employerEvaluations,
      (_, _) => const Module2Gate(
        role: 'employer',
        child: EvaluationsPage(employer: true),
      ),
    ),
    _appRoute(
      '${AppRoutes.employerEvaluations}/:assignmentId/rate',
      (_, state) => Module2Gate(
        role: 'employer',
        child: EvaluationFormPage(
          employer: true,
          assignmentId: state.pathParameters['assignmentId']!,
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.employerEvaluations}/:assignmentId',
      (_, state) => Module2Gate(
        role: 'employer',
        child: EvaluationDetailPage(
          employer: true,
          assignmentId: state.pathParameters['assignmentId']!,
        ),
      ),
    ),
    _appRoute(
      AppRoutes.softSkillEvaluations,
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: SoftSkillEvaluationsPage(
          employer: false,
          showReceived: state.uri.queryParameters['view'] == 'received',
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.softSkillEvaluations}/:applicationId/rate',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: SoftSkillEvaluationsPage(
          employer: false,
          applicationId: state.pathParameters['applicationId']!,
        ),
      ),
    ),
    _appRoute(
      AppRoutes.employerSoftSkillEvaluations,
      (_, state) => Module2Gate(
        role: 'employer',
        child: SoftSkillEvaluationsPage(
          employer: true,
          showReceived: state.uri.queryParameters['view'] == 'received',
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.employerSoftSkillEvaluations}/:applicationId/rate',
      (_, state) => Module2Gate(
        role: 'employer',
        child: SoftSkillEvaluationsPage(
          employer: true,
          applicationId: state.pathParameters['applicationId']!,
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.reputation,
      redirect: (_, _) => AppRoutes.profileReputation,
    ),
    _appRoute(
      AppRoutes.employerReputation,
      (_, _) => const Module2Gate(
        role: 'employer',
        child: ReputationPage(employer: true),
      ),
    ),
    // The legacy external-payment entry now opens the Sandbox workspace.
    GoRoute(
      path: AppRoutes.recordPayment,
      redirect: (_, _) => AppRoutes.employerPayments,
    ),
    sandboxPaymentRoute(AppRoutes.paymentReturn, returnFromCheckout: true),
    for (final entry in <(String, String)>[
      (AppRoutes.payments, 'job_seeker'),
      (AppRoutes.employerPayments, 'employer'),
      (AppRoutes.adminPayments, 'administrator'),
    ]) ...[
      sandboxPaymentRoute(entry.$1, role: entry.$2),
      sandboxPaymentRoute(
        '${entry.$1}/assignments/:assignmentId',
        role: entry.$2,
      ),
      sandboxPaymentRoute(
        '${entry.$1}/settlements/:applicationId',
        role: entry.$2,
      ),
      sandboxPaymentRoute('${entry.$1}/:paymentId', role: entry.$2),
    ],
    _appRoute(
      AppRoutes.adminPreview,
      (_, _) => const AdminPreviewGate(child: AdminPreviewPage()),
    ),
    GoRoute(
      path: AppRoutes.adminDemoAccounts,
      redirect: (_, _) => AppRoutes.adminUsers,
    ),
    _appRoute(
      AppRoutes.adminDemoJobs,
      (_, _) =>
          const AdminPreviewGate(child: AdminPreviewPage(section: 'Jobs')),
    ),
    _appRoute(
      AppRoutes.adminDemoDisputes,
      (_, _) =>
          const AdminPreviewGate(child: AdminPreviewPage(section: 'Disputes')),
    ),
    for (final route in [
      (AppRoutes.disputes, false),
      (AppRoutes.adminDisputes, true),
    ]) ...[
      _appRoute(route.$1, (_, _) => DisputePage(admin: route.$2)),
      _appRoute(
        '${route.$1}/:disputeId',
        (_, state) => DisputePage(
          admin: route.$2,
          disputeId: state.pathParameters['disputeId'],
        ),
      ),
    ],
    _appRoute(
      '${AppRoutes.adminDemoDisputes}/:disputeId',
      (_, state) => AdminPreviewGate(
        child: DisputeDetailPage(disputeId: state.pathParameters['disputeId']!),
      ),
    ),
    _appRoute(
      AppRoutes.adminDemoReports,
      (_, _) =>
          const AdminPreviewGate(child: AdminPreviewPage(section: 'Reports')),
    ),
    _appRoute(
      AppRoutes.adminReports,
      (_, _) => const UserReportsPage(admin: true),
    ),
    _appRoute(
      '${AppRoutes.adminReports}/:reportId',
      (_, state) => UserReportsPage(
        admin: true,
        reportId: state.pathParameters['reportId'],
      ),
    ),
    _appRoute(AppRoutes.userReports, (_, _) => const UserReportsPage()),
    _appRoute(
      '${AppRoutes.userReports}/:reportId',
      (_, state) => UserReportsPage(reportId: state.pathParameters['reportId']),
    ),
    _appRoute(AppRoutes.recommendations, (_, _) => buildRecommendations()),
    workAttendanceRoute(history: true),
    workAttendanceRoute(),
    workVerificationRoute(),
    workAttendanceRoute(evidence: true),
    workVerificationRoute(evidence: true),
    workAttendanceRoute(report: true),
    workVerificationRoute(report: true),
    _appRoute(
      AppRoutes.workEvidence,
      (_, _) => const Module2Gate(role: 'job_seeker', child: EvidencePage()),
    ),
    _appRoute(
      AppRoutes.attendance,
      (_, _) => const Module2Gate(role: 'job_seeker', child: AttendancePage()),
    ),
    _appRoute(
      '${AppRoutes.attendance}/:recordId/report',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: AttendanceDetailPage(
          recordId: state.pathParameters['recordId']!,
          report: true,
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.attendance}/:recordId',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: AttendanceDetailPage(
          recordId: state.pathParameters['recordId']!,
        ),
      ),
    ),
    _appRoute(
      AppRoutes.attendanceReview,
      (_, _) => const Module2Gate(
        role: 'employer',
        child: AttendanceListPage(employer: true),
      ),
    ),
    _appRoute(
      AppRoutes.workers,
      (_, _) =>
          const Module2Gate(role: 'employer', child: CompanyWorkersPage()),
    ),
    _appRoute(
      '${AppRoutes.attendanceReview}/:recordId/report',
      (_, state) => Module2Gate(
        role: 'employer',
        child: AttendanceDetailPage(
          recordId: state.pathParameters['recordId']!,
          employer: true,
          report: true,
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.attendanceReview}/:recordId',
      (_, state) => Module2Gate(
        role: 'employer',
        child: AttendanceDetailPage(
          recordId: state.pathParameters['recordId']!,
          employer: true,
        ),
      ),
    ),
    if (workforceGroupChatEnabled) ...[
      chatRoute(AppRoutes.workforceMessages, workforce: true),
      chatRoute(
        '${AppRoutes.workforceMessages}/:conversationId',
        workforce: true,
      ),
      chatRoute(
        AppRoutes.employerWorkforceMessages,
        workforce: true,
        employer: true,
      ),
      chatRoute(
        '${AppRoutes.employerWorkforceMessages}/:conversationId',
        workforce: true,
        employer: true,
      ),
    ],
    chatRoute(AppRoutes.messages),
    chatRoute('${AppRoutes.messages}/:conversationId'),
    chatRoute(AppRoutes.employerMessages, employer: true),
    chatRoute('${AppRoutes.employerMessages}/:conversationId', employer: true),
    if (mediationMessagesEnabled) ...[
      chatRoute(AppRoutes.adminMessages, administrator: true),
      chatRoute(
        '${AppRoutes.adminMessages}/:conversationId',
        administrator: true,
      ),
    ],
    ...nearbyJobsRoutes(),
    _appRoute(
      AppRoutes.jobLocationDemo,
      (_, _) =>
          const Module2Gate(role: 'employer', child: JobLocationDemoPage()),
    ),
    legacyJobSearchRoute(),
    _appRoute(
      AppRoutes.browseJobs,
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: BrowseJobsPage(
          initialKeyword:
              state.uri.queryParameters[AppRoutes.jobKeywordParameter] ?? '',
          keywordRequest: state.extra,
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.browseJobs}/:jobId',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: JobDetailsPage(
          jobId: state.pathParameters['jobId']!,
          openApply: state.extra == JobDetailsPage.applyIntent,
          origin: JobDetailsPage.originFor(state.extra),
        ),
      ),
    ),
    _appRoute(
      AppRoutes.applications,
      (_, _) =>
          const Module2Gate(role: 'job_seeker', child: ApplicationsPage()),
    ),
    _appRoute(
      '${AppRoutes.applications}/:applicationId',
      (_, state) => Module2Gate(
        role: 'job_seeker',
        child: ApplicationDetailsPage(
          applicationId: state.pathParameters['applicationId']!,
        ),
      ),
    ),
    _appRoute(
      AppRoutes.applicants,
      (_, state) => Module2Gate(
        role: 'employer',
        child: ApplicationsPage(
          employer: true,
          postingId: state.uri.queryParameters['posting'],
        ),
      ),
    ),
    _appRoute(
      '${AppRoutes.applicants}/:applicationId',
      (_, state) => Module2Gate(
        role: 'employer',
        child: ApplicationDetailsPage(
          employer: true,
          applicationId: state.pathParameters['applicationId']!,
        ),
      ),
    ),
    _appRoute(AppRoutes.home, (context, state) => const AuthGate()),
    _appRoute(AppRoutes.signUp, (context, state) => const SignUpPage()),
    _appRoute(
      AppRoutes.verifyEmail,
      (context, state) => VerifyEmailPage(
        email: AppRoutes.pendingAuthEmail,
        startWithCooldown: AppRoutes.pendingEmailCooldown,
      ),
    ),
    _appRoute(
      AppRoutes.forgotPassword,
      (context, state) => VerifyPasswordPage(
        isForgorPassword: true,
        initialEmail: AppRoutes.pendingAuthEmail,
      ),
    ),
    _appRoute(
      AppRoutes.verifyPassword,
      (context, state) => const VerifyPasswordPage(),
    ),
    _appRoute(
      AppRoutes.changePassword,
      (context, state) => ChangePasswordPage(
        expectedUserId: Supabase.instance.client.auth.currentUser?.id ?? '',
      ),
    ),
    _appRoute(
      AppRoutes.terms,
      (context, state) =>
          const TermsAndPrivacyPage(initialSection: PolicySection.terms),
    ),
    _appRoute(
      AppRoutes.privacy,
      (context, state) =>
          const TermsAndPrivacyPage(initialSection: PolicySection.privacy),
    ),
    _appRoute(
      AppRoutes.jobPostings,
      (context, state) => JobPostingsPage(
        initialStatus: state.uri.queryParameters['status'] ?? 'all',
      ),
    ),
    jobFormRoute(AppRoutes.createJob),
    jobFormRoute('${AppRoutes.jobPostings}/:jobId/edit'),
    _appRoute(
      AppRoutes.profile,
      (context, state) => ProfilePage(
        initialSection: myAccountSectionFromName(
          state.uri.queryParameters[AppRoutes.profileSectionParameter],
        ),
      ),
    ),
    _appRoute(
      AppRoutes.publicPeopleProfile,
      (_, state) => PublicPeopleProfilePage(
        userId: state.pathParameters['userId']!,
        gateway: SupabasePeopleProfileGateway(Supabase.instance.client),
      ),
    ),
    _appRoute(AppRoutes.company, (context, state) => const CreateCompanyPage()),
    _appRoute(
      AppRoutes.documentSubmission,
      (context, state) => DocumentSubmissionPage(
        registerResumeExitGuard: (guard) {
          if (guard == null) {
            resumeExitGuards.remove(state.pageKey);
          } else {
            resumeExitGuards[state.pageKey] = guard;
          }
        },
      ),
      onExit: (_, state) async =>
          await resumeExitGuards[state.pageKey]?.call() ?? true,
    ),
    _appRoute(
      AppRoutes.inviteAdmin,
      (context, state) => const InviteAdminPage(),
    ),
    _appRoute(
      AppRoutes.adminPermissions,
      (context, state) => const AdminPermissionsPage(),
    ),
    _appRoute(
      AppRoutes.adminUsers,
      (context, state) => const Module2Gate(
        role: 'administrator',
        workspacePath: AppRoutes.adminUsers,
        child: AdminUsersPage(),
      ),
    ),
    _appRoute(
      AppRoutes.companyReviews,
      (context, state) => const CompanyReviewPage(),
    ),
    _appRoute(
      AppRoutes.adminCompanies,
      (context, state) => const Module2Gate(
        role: 'administrator',
        workspacePath: AppRoutes.adminCompanies,
        child: CompanyManagementPage(),
      ),
    ),
    _appRoute(
      AppRoutes.adminCompanyDetails,
      (context, state) =>
          CompanyManagementPage(companyId: state.pathParameters['companyId']),
    ),
    _appRoute(
      AppRoutes.adminJobModeration,
      (_, state) => JobModerationPage(
        startFlagged: state.uri.queryParameters['status'] == 'flagged',
      ),
    ),
    _appRoute(
      AppRoutes.adminJobModerationDetails,
      (_, state) => JobModerationPage(jobId: state.pathParameters['jobId']),
    ),
    _appRoute(
      AppRoutes.notifications,
      (context, state) => const NotificationsPage(),
    ),
  ];
  final workspaceRoutes = routes
      .whereType<GoRoute>()
      .where(
        (route) => _workspaceBranchPaths.contains(
          _workspaceDetailBranches[route.path] ?? route.path,
        ),
      )
      .toList();
  final client = Supabase.instance.client;
  final memory = workspaceSession(client);
  Future<void> prefetchDestination(String path) async {
    final account = recentWorkspaceAccount(client);
    if (account?.role != 'administrator' || account?.status != 'active') return;
    // Only these two directories have small, reusable first-page reads.
    switch (path) {
      case AppRoutes.adminUsers:
        await memory.read(
          adminUserDirectoryKey(null, null, ''),
          () => SupabaseAdminAccountsRepository(client).fetchPage(
            role: null,
            status: null,
            search: '',
            limit: adminUserDirectoryPageSize,
            offset: 0,
          ),
          freshFor: workspaceFreshness,
        );
      case AppRoutes.adminCompanies:
        await memory.read(
          adminCompanyDirectoryKey('', null, null),
          () => SupabaseCompanyManagementGateway(client)
              .list(
                search: '',
                limit: adminCompanyDirectoryPageSize + 1,
                offset: 0,
              )
              .timeout(const Duration(seconds: 20)),
          freshFor: workspaceFreshness,
        );
    }
  }

  final branches = <String, List<RouteBase>>{};
  for (final route in workspaceRoutes) {
    final branchPath = _workspaceDetailBranches[route.path] ?? route.path;
    (branches[branchPath] ??= []).add(
      GoRoute(
        path: route.path,
        onExit: route.onExit,
        redirect: route.redirect,
        pageBuilder: (context, state) {
          final page = route.pageBuilder!(context, state);
          final content = switch (page) {
            NoTransitionPage<void>(:final child) => child,
            MaterialPage<void>(:final child) => child,
            _ => null,
          };
          return content == null
              ? page
              : appPage(
                  state,
                  SessionWorkspacePage(
                    memory: memory,
                    path: branchPath,
                    child: content,
                  ),
                );
        },
      ),
    );
  }
  final branchPaths = branches.keys.toList();
  return GoRouter(
    initialLocation: AppRoutes.home,
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final isSignedIn = client.auth.currentSession != null;
      final path = state.uri.path;
      const publicPaths = {
        AppRoutes.home,
        AppRoutes.signUp,
        AppRoutes.verifyEmail,
        AppRoutes.forgotPassword,
        AppRoutes.terms,
        AppRoutes.privacy,
      };
      const guestOnlyPaths = {AppRoutes.signUp, AppRoutes.verifyEmail};
      if (!isSignedIn && !publicPaths.contains(path)) return AppRoutes.home;
      if (isSignedIn && guestOnlyPaths.contains(path)) return AppRoutes.home;
      return null;
    },
    routes: [
      StatefulShellRoute(
        pageBuilder: (context, state, shell) => NoTransitionPage<void>(
          key: state.pageKey,
          child: WorkspaceSidebarHost(
            memory: memory,
            path: state.uri.path,
            webChromeForTesting: webChromeForTesting,
            accountLoader: (force) =>
                loadWorkspaceAccount(client, reuseFresh: !force),
            prefetchDestination: prefetchDestination,
            child: shell,
          ),
        ),
        navigatorContainerBuilder: (context, shell, children) =>
            WorkspaceBranches(
              index: shell.currentIndex,
              animateContent: kIsWeb,
              liveOnly: {
                for (var i = 0; i < branchPaths.length; i++)
                  if (!_retainedWorkspacePaths.contains(branchPaths[i])) i,
              },
              transitionGroups: {
                for (var i = 0; i < branchPaths.length; i++)
                  i: ?workspaceTransitionGroups[branchPaths[i]],
              },
              children: children,
            ),
        branches: [
          for (final routes in branches.values)
            StatefulShellBranch(routes: routes),
        ],
      ),
      ...routes.where((route) => !workspaceRoutes.contains(route)),
    ],
  );
}

// Detail URLs use an existing branch so the workspace chrome stays mounted.
const _workspaceDetailBranches = {
  AppRoutes.publicPeopleProfile: AppRoutes.home,
  '${AppRoutes.messages}/:conversationId': AppRoutes.messages,
  '${AppRoutes.employerMessages}/:conversationId': AppRoutes.employerMessages,
  '${AppRoutes.workforceMessages}/:conversationId': AppRoutes.workforceMessages,
  '${AppRoutes.employerWorkforceMessages}/:conversationId':
      AppRoutes.employerWorkforceMessages,
};

// Other destinations keep their existing entry/exit lifecycle inside the shell.
const _retainedWorkspacePaths = {
  AppRoutes.home,
  AppRoutes.browseJobs,
  AppRoutes.applications,
  AppRoutes.jobPostings,
  AppRoutes.workers,
  AppRoutes.adminUsers,
  AppRoutes.adminCompanies,
  AppRoutes.adminJobModeration,
};

final _workspaceBranchPaths = {
  if (workforceGroupChatEnabled) ...{
    AppRoutes.workforceMessages,
    AppRoutes.employerWorkforceMessages,
  },
  for (final role in ['administrator', 'employer', 'job_seeker'])
    ...workspaceDestinations(role).values
        .expand((items) => items.map((item) => item.$1)),
  AppRoutes.adminPermissions,
  AppRoutes.profile,
  AppRoutes.settings,
  AppRoutes.employerSettings,
  AppRoutes.adminSettings,
  AppRoutes.employerReputation,
  AppRoutes.notifications,
};

@visibleForTesting
Widget Function() createRecommendationsDestination(SupabaseClient client) {
  const enabled = bool.fromEnvironment(
    'JOBMATE_RECOMMENDATION_AI_NOTES',
    defaultValue: true,
  );
  if (!enabled) {
    return () =>
        const Module2Gate(role: 'job_seeker', child: RecommendationsPage());
  }
  final source = SupabaseRecommendationExplanationSource(client);
  return () => Module2Gate(
    role: 'job_seeker',
    child: RecommendationsPage(explanationSource: source),
  );
}

GoRoute _appRoute(
  String path,
  Widget Function(BuildContext, GoRouterState) buildPage, {
  ExitCallback? onExit,
}) {
  return GoRoute(
    path: path,
    onExit: onExit,
    pageBuilder: (context, state) => appPage(state, buildPage(context, state)),
  );
}

class _AuthRouterRefresh extends ChangeNotifier {
  String? _demoUserId = Supabase.instance.client.auth.currentUser?.id;
  late final StreamSubscription<AuthState> _subscription;

  _AuthRouterRefresh() {
    _subscription = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != _demoUserId) {
        Module2Repository.session.reset();
        Phase3Store.session.reset();
        Phase4Store.session.reset();
        _demoUserId = userId;
      }
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'JobMate',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const JobMateScrollBehavior(),
      theme: JobMateTheme.light(),
      routerConfig: _appRouter,
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  int _counter = 0;

  void _incrementCounter() {
    setState(() {
      // This call to setState tells the Flutter framework that something has
      // changed in this State, which causes it to rerun the build method below
      // so that the display can reflect the updated values. If we changed
      // _counter without calling setState(), then the build method would not be
      // called again, and so nothing would appear to happen.
      _counter++;
    });
  }

  @override
  Widget build(BuildContext context) {
    // This method is rerun every time setState is called, for instance as done
    // by the _incrementCounter method above.
    //
    // The Flutter framework has been optimized to make rerunning build methods
    // fast, so that you can just rebuild anything that needs updating rather
    // than having to individually change instances of widgets.
    return Scaffold(
      appBar: AppBar(
        // TRY THIS: Try changing the color here to a specific color (to
        // Colors.amber, perhaps?) and trigger a hot reload to see the AppBar
        // change color while the other colors stay the same.
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        // Here we take the value from the MyHomePage object that was created by
        // the App.build method, and use it to set our appbar title.
        title: Text(widget.title),
      ),
      body: Center(
        // Center is a layout widget. It takes a single child and positions it
        // in the middle of the parent.
        child: Column(
          // Column is also a layout widget. It takes a list of children and
          // arranges them vertically. By default, it sizes itself to fit its
          // children horizontally, and tries to be as tall as its parent.
          //
          // Column has various properties to control how it sizes itself and
          // how it positions its children. Here we use mainAxisAlignment to
          // center the children vertically; the main axis here is the vertical
          // axis because Columns are vertical (the cross axis would be
          // horizontal).
          //
          // TRY THIS: Invoke "debug painting" (choose the "Toggle Debug Paint"
          // action in the IDE, or press "p" in the console), to see the
          // wireframe for each widget.
          mainAxisAlignment: .center,
          children: [
            const Text('You have pushed the button this many times:'),
            Text(
              '$_counter',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _incrementCounter,
        tooltip: 'Increment',
        child: const Icon(Icons.add),
      ),
    );
  }
}
