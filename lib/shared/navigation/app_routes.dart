/// Central route paths used by GoRouter and page navigation.
abstract final class AppRoutes {
  static const home = '/';
  static const signUp = '/sign-up';
  static const verifyEmail = '/verify-email';
  static const forgotPassword = '/forgot-password';
  static const verifyPassword = '/verify-password';
  static const changePassword = '/change-password';
  static const terms = '/terms';
  static const privacy = '/privacy';
  static const profile = '/profile';
  static const publicPeopleProfile = '/people/:userId';
  static String publicPeopleProfileLocation(String userId) =>
      Uri(pathSegments: ['', 'people', userId]).toString();
  static const profileSectionParameter = 'section';
  static const profileReputation = '$profile?section=reputation';
  static const company = '/company';
  static const jobPostings = '/job-postings';
  static const search = '/search';
  static const browseJobs = '/jobs';
  static const jobKeywordParameter = 'q';

  static String browseJobsLocation([String? keyword]) {
    final query = keyword?.trim() ?? '';
    return Uri(
      path: browseJobs,
      queryParameters: query.isEmpty ? null : {jobKeywordParameter: query},
    ).toString();
  }

  static const applications = '/applications';
  static const applicants = '/applicants';
  static const recommendations = '/recommendations';
  static const attendance = '/attendance';
  static const workAttendance = '/work-attendance';
  static const workVerification = '/work-verification';
  static const workAttendanceEvidence =
      '$workAttendance/:assignmentId/evidence';
  static const workVerificationEvidence =
      '$workVerification/:assignmentId/evidence';
  static const workAttendanceReport = '$workAttendance/:assignmentId/report';
  static const workVerificationReport =
      '$workVerification/:assignmentId/report';

  static String workReportLocation(
    String assignmentId, {
    required bool employer,
    bool fromHistory = false,
  }) => Uri(
    pathSegments: [
      '',
      (employer ? workVerification : workAttendance).substring(1),
      assignmentId,
      'report',
    ],
    queryParameters: !employer && fromHistory ? {'from': 'history'} : null,
  ).toString();
  static const attendanceHistory = '/attendance/history';
  static const workEvidence = '/attendance/evidence';
  static const attendanceReview = '/attendance-review';
  static const workers = '/workers';
  static const messages = '/messages';
  static const employerMessages = '/employer-messages';
  static const workforceMessages = '$messages/groups';
  static const employerWorkforceMessages = '$employerMessages/groups';
  static const nearbyJobs = '/nearby-jobs';
  static const jobLocationDemo = '/job-location-demo';
  static const settings = '/settings';
  static const employerSettings = '/employer-settings';
  static const adminSettings = '/admin-settings';
  static const profilePreview = '/profile-preview';
  static const companyPreview = '/company-preview';
  static const evaluations = '/evaluations';
  static const employerEvaluations = '/employer-evaluations';
  static const softSkillEvaluations = '/soft-skill-evaluations';
  static const employerSoftSkillEvaluations =
      '/employer-soft-skill-evaluations';
  static const reputation = '/reputation';
  static const employerReputation = '/employer-reputation';
  static const payments = '/payments';
  static const employerPayments = '/employer-payments';
  static const adminPayments = '/admin-payments';
  static const paymentReturn = '/payments/return';
  static const recordPayment = '/employer-payments/record';
  static const adminPreview = '/admin-preview';
  static const adminDemoAccounts = '/admin-preview/accounts';
  static const adminDemoJobs = '/admin-preview/jobs';
  static const adminDemoDisputes = '/admin-preview/disputes';
  static const disputes = '/disputes';
  static const adminDisputes = '/admin-disputes';
  static const adminMessages = '/admin-messages';
  static const adminDemoReports = '/admin-preview/reports';
  static const adminReports = '/admin-reports';
  static const userReports = '/my-reports';
  static const createJob = '/job-postings/create';
  static const documentSubmission = '/document-submission';
  static const inviteAdmin = '/invite-admin';
  static const adminPermissions = '/admin-permissions';
  static const adminUsers = '/admin-users';
  static const adminCompanies = '/admin-companies';
  static const adminCompanyDetails = '/admin-companies/:companyId';
  static const adminJobModeration = '/admin-job-moderation';
  static const adminJobModerationDetails = '/admin-job-moderation/:jobId';
  static const companyReviews = '/admin-company-reviews';
  static const notifications = '/notifications';

  /// Kept in memory so email addresses do not appear in the browser URL.
  static String pendingAuthEmail = '';
  static bool pendingEmailCooldown = true;
}

/// The workspace destination for an in-app push to the shared job detail route.
enum JobDetailsOrigin {
  browseJobs(AppRoutes.browseJobs, 'Browse Jobs'),
  nearbyJobs(AppRoutes.nearbyJobs, 'Nearby Jobs'),
  recommendations(AppRoutes.recommendations, 'For You'),
  dashboard(AppRoutes.home, 'Dashboard'),
  applications(AppRoutes.applications, 'My Applications');

  const JobDetailsOrigin(this.path, this.label);

  final String path, label;
}
