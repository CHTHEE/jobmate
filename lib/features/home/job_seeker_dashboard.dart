import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../applications/job_marketplace_format.dart';
import '../applications/module2_repository.dart';
import '../applications/module2_widgets.dart';
import '../applications/my_applications_repository.dart';
import '../jobs/job_display.dart';
import '../phase4/reputation_gateway.dart';
import '../profile/job_seeker_profile_sections.dart';
import '../recommendations/estimated_match_badge.dart';
import '../recommendations/job_matching.dart';
import '../work_attendance/work_attendance_lifecycle.dart';
import '../work_attendance/work_attendance_repository.dart';
import '../work_attendance/work_shift_ui.dart';

/// The dashboard owns these read repositories for the lifetime of one account.
class JobSeekerDashboardData {
  JobSeekerDashboardData({
    required this.applications,
    required this.jobs,
    required this.work,
    required this.loadProfile,
    required this.loadReputation,
  });

  factory JobSeekerDashboardData.forClient(SupabaseClient client) =>
      JobSeekerDashboardData(
        applications: MyApplicationsRepository(
          SupabaseMyApplicationsSource(client),
          verifyCompleteness: true,
        ),
        jobs: PublishedJobsRepository(
          SupabasePublishedJobsSource(client),
          requirePublished: true,
        ),
        work: WorkAttendanceRepository(SupabaseWorkAttendanceSource(client)),
        loadProfile: (id) =>
            SupabaseJobSeekerProfileRepository(client)
                .load(id, matchingOnly: true),
        loadReputation: SupabaseReputationGateway(client).workerSummary,
      );

  final MyApplicationsRepository applications;
  final PublishedJobsRepository jobs;
  final WorkAttendanceRepository work;
  final Future<JobSeekerProfileData> Function(String) loadProfile;
  final Future<Map<String, dynamic>> Function() loadReputation;

  void dispose() {
    applications.dispose();
    jobs.dispose();
    work.dispose();
  }
}

class JobSeekerDashboard extends StatefulWidget {
  const JobSeekerDashboard({
    super.key,
    required this.name,
    required this.email,
    required this.phone,
    required this.photo,
    required this.onProfile,
    this.emailVerified = false,
    this.onAccountSecurity,
    this.refreshingProfile = false,
    this.client,
    this.createData,
    this.now,
  });

  final String name, email, phone, photo;
  final bool emailVerified;
  final VoidCallback onProfile;
  final VoidCallback? onAccountSecurity;
  final bool refreshingProfile;
  final SupabaseClient? client;
  final JobSeekerDashboardData Function()? createData;
  final DateTime Function()? now;

  @override
  State<JobSeekerDashboard> createState() => _JobSeekerDashboardState();
}

class _JobSeekerDashboardState extends State<JobSeekerDashboard>
    with RefreshOnWorkspaceReturn<JobSeekerDashboard> {
  JobSeekerDashboardData? _data;
  late final String? _actor;
  StreamSubscription<String?>? _accounts;
  bool _sessionChanged = false;
  bool _loadingProfile = false, _loadingReputation = false;
  JobSeekerProfileData? _profile;
  Map<String, dynamic>? _reputation;

  @override
  void initState() {
    super.initState();
    final client = widget.client;
    final data = _data =
        widget.createData?.call() ??
        (client == null ? null : JobSeekerDashboardData.forClient(client));
    _actor = data?.applications.source.userId;
    if (data == null || _actor == null) return;
    _accounts = data.applications.source.accountChanges.listen((actor) {
      if (!mounted || actor == _actor || _sessionChanged) return;
      setState(() {
        _sessionChanged = true;
        _profile = null;
        _reputation = null;
      });
    });
    unawaited(data.applications.load(reuseFresh: true));
    unawaited(_loadRecommendations(reuseFresh: true));
    _loadWork();
    _loadReputation();
  }

  @override
  void didUpdateWidget(covariant JobSeekerDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshingProfile && !widget.refreshingProfile) {
      unawaited(_loadRecommendations(reuseFresh: true));
    }
  }

  bool get _current =>
      mounted &&
      !_sessionChanged &&
      _actor != null &&
      _data?.applications.source.userId == _actor;

  @override
  void refreshOnReturn() {
    final client = widget.client;
    if (client == null || !_current || _loadingProfile) return;
    final snapshot = SupabaseJobSeekerProfileRepository.cachedMatchingProfile(
      client,
    );
    if (snapshot == null) {
      unawaited(_loadRecommendations(reuseFresh: true));
    } else if (!identical(_profile, snapshot)) {
      setState(() => _profile = snapshot);
    }
  }

  void _loadApplications() {
    if (_current) unawaited(_data!.applications.load());
  }

  Future<void> _loadRecommendations({bool reuseFresh = false}) async {
    if (!_current || _loadingProfile) return;
    final data = _data!;
    setState(() => _loadingProfile = true);
    unawaited(data.jobs.load(reuseFresh: reuseFresh));
    JobSeekerProfileData? profile;
    try {
      profile = await data.loadProfile(_actor!);
    } catch (_) {
      // A missing profile response leaves the recommendation preview unavailable.
    }
    if (!_current) return;
    setState(() {
      _profile = profile;
      _loadingProfile = false;
    });
  }

  void _loadWork() {
    if (_current && !_data!.work.worker.loading) {
      unawaited(_data!.work.loadWorkerAssignments());
    }
  }

  Future<void> _loadReputation() async {
    if (!_current || _loadingReputation) return;
    setState(() => _loadingReputation = true);
    Map<String, dynamic>? reputation;
    try {
      reputation = await _data!.loadReputation();
    } catch (_) {
      // Keep the existing reputation destination available.
    }
    if (!_current) return;
    setState(() {
      _reputation = reputation;
      _loadingReputation = false;
    });
  }

  @override
  void dispose() {
    unawaited(_accounts?.cancel());
    _data?.dispose();
    super.dispose();
  }

  Future<void> _open(
    String path, {
    VoidCallback? onReturn,
    Object? extra,
  }) async {
    final location = Uri.parse(path).path;
    if (location == AppRoutes.browseJobs ||
        location == AppRoutes.applications) {
      context.go(path, extra: extra);
      return;
    }
    await context.push<void>(path, extra: extra);
    if (_current) onReturn?.call();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data != null && !_current) {
      return const Text(
        'Sign in with an active Job Seeker account to view your dashboard.',
      );
    }
    return ResponsiveContent(
      widthPolicy: ContentWidth.fluid,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeading(
            eyebrow: widget.name.trim().isEmpty ? null : widget.name.trim(),
            title: 'Your working day',
            description: 'Track your applications and upcoming work.',
          ),
          _profileCompletion(context),
          if (data != null)
            ListenableBuilder(
              listenable: Listenable.merge([
                data.applications,
                data.jobs,
                data.work,
              ]),
              builder: (context, _) =>
                  _current ? _sections(context, data) : const SizedBox.shrink(),
            ),
        ],
      ),
    );
  }

  Widget _profileCompletion(BuildContext context) {
    final profile = _profile;
    if (widget.refreshingProfile || _loadingProfile || profile == null) {
      return const SizedBox.shrink();
    }
    final bio = profile['about']?.firstOrNull?['bio'];
    final verifiedEmail =
        widget.emailVerified && widget.email.trim().isNotEmpty;
    final checks = [
      ('Add your full name', widget.name.trim().isNotEmpty),
      ('Verify your email', verifiedEmail),
      ('Add a phone number', widget.phone.trim().isNotEmpty),
      ('Add a profile photo', widget.photo.trim().isNotEmpty),
      ('Add an About Me bio', bio is String && bio.trim().isNotEmpty),
    ];
    final completed = checks.where((check) => check.$2).length;
    if (completed == checks.length) return const SizedBox.shrink();
    return _DashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Complete your profile',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${completed * 100 ~/ checks.length}%',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: JobMateTheme.darkTeal),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: completed / checks.length,
            minHeight: 8,
            borderRadius: BorderRadius.circular(8),
            backgroundColor: JobMateTheme.divider,
          ),
          const SizedBox(height: 10),
          ResponsiveGrid(
            minItemWidth: 235,
            maxColumns: 2,
            spacing: 6,
            children: [
              for (final (label, done) in checks)
                Row(
                  children: [
                    Icon(
                      !done
                          ? Icons.radio_button_unchecked
                          : Icons.check_circle_outline,
                      size: 18,
                      color: !done ? JobMateTheme.body : JobMateTheme.darkTeal,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: JobMateTheme.body,
                          decoration: !done ? null : TextDecoration.lineThrough,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: widget.onProfile,
              label: const Text('Edit profile'),
              icon: const Icon(Icons.chevron_right, size: 18),
              iconAlignment: IconAlignment.end,
            ),
          ),
          if (!verifiedEmail && widget.onAccountSecurity != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: widget.onAccountSecurity,
                child: const Text('Account & security'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sections(BuildContext context, JobSeekerDashboardData data) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 24),
      _applicationStats(context, data.applications),
      const SizedBox(height: 24),
      _heading(
        context,
        'Recent applications',
        'View all',
        () => _open(AppRoutes.applications, onReturn: _loadApplications),
      ),
      _recentApplications(context, data.applications),
      const SizedBox(height: 24),
      ResponsiveGrid(
        minItemWidth: 360,
        maxColumns: 2,
        spacing: 20,
        equalRowHeight: true,
        children: [
          _DashboardCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                _heading(
                  context,
                  'My work',
                  'View all',
                  () => _open(AppRoutes.workAttendance, onReturn: _loadWork),
                ),
                _work(context, data.work),
              ],
            ),
          ),
          _DashboardCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                _heading(
                  context,
                  'My reputation',
                  'View details',
                  () => _open(
                    AppRoutes.profileReputation,
                    onReturn: _loadReputation,
                  ),
                ),
                _reputationContent(context),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: JobMateTheme.space24),
      _recommendationBanner(context),
      const SizedBox(height: JobMateTheme.space16),
      Text(
        'Recommended for you',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: JobMateTheme.space8),
      _recommendations(context, data),
    ],
  );

  Widget _heading(
    BuildContext context,
    String title,
    String action,
    VoidCallback onPressed,
  ) => Row(
    children: [
      Expanded(
        flex: 3,
        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
      ),
      const SizedBox(width: 8),
      Flexible(
        flex: 2,
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            onPressed: onPressed,
            child: Text(action, textAlign: TextAlign.end),
          ),
        ),
      ),
    ],
  );

  Widget _recommendationBanner(BuildContext context) {
    final action = OutlinedButton.icon(
      onPressed: () =>
          _open(AppRoutes.recommendations, onReturn: _loadApplications),
      style: OutlinedButton.styleFrom(foregroundColor: JobMateTheme.primary),
      iconAlignment: IconAlignment.end,
      icon: const Icon(Icons.chevron_right, size: 18),
      label: const Text('View all matches'),
    );
    final message = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Discover jobs matched to you',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        const Text(
          'Explore opportunities based on your skills, experience and preferences.',
          style: TextStyle(color: JobMateTheme.secondary),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: JobMateTheme.teal50,
        border: Border.all(color: JobMateTheme.teal200),
        borderRadius: BorderRadius.circular(JobMateTheme.cardRadius),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inline =
              constraints.maxWidth >=
              640 * (MediaQuery.textScalerOf(context).scale(14) / 14);
          final headline = Row(
            crossAxisAlignment: inline
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              const _DashboardIcon(
                Icons.explore_outlined,
                background: JobMateTheme.teal100,
                color: JobMateTheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(child: message),
              if (inline) ...[const SizedBox(width: 16), action],
            ],
          );
          return inline
              ? headline
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [headline, const SizedBox(height: 8), action],
                );
        },
      ),
    );
  }

  Widget _applicationStats(
    BuildContext context,
    MyApplicationsRepository applications,
  ) {
    if (!applications.loaded) {
      return WorkspaceCard(
        title: 'Application statistics',
        child: _applicationState(applications),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final counts = <MyApplicationStatus, int>{};
    for (final application in applications.applications) {
      counts.update(
        application.status,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          applications.complete
              ? 'Current application statuses'
              : 'Current statuses from loaded applications',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) => ResponsiveGrid(
            minItemWidth: 108,
            maxColumns: 3,
            spacing: 12,
            equalRowHeight: true,
            children: [
              for (final (status, icon, tone) in [
                (
                  MyApplicationStatus.submitted,
                  Icons.description_outlined,
                  colors.primary,
                ),
                (
                  MyApplicationStatus.shortlisted,
                  Icons.bookmark_added_outlined,
                  colors.tertiary,
                ),
                (
                  MyApplicationStatus.interview,
                  Icons.event_available_outlined,
                  colors.secondary,
                ),
              ])
                _ApplicationMetric(
                  label: status.label,
                  count: counts[status] ?? 0,
                  icon: icon,
                  tone: tone,
                  spacious: constraints.maxWidth >= 840,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _applicationState(MyApplicationsRepository applications) =>
      _DashboardReadState(
        message: applications.loading
            ? 'Loading your applications...'
            : applications.error ?? 'Applications are unavailable.',
        loading: applications.loading,
        onRetry: applications.loading ? null : _loadApplications,
      );

  Widget _recommendations(BuildContext context, JobSeekerDashboardData data) {
    final applications = data.applications;
    final jobs = data.jobs;
    if (applications.loading || jobs.loading || _loadingProfile) {
      return const _DashboardCard(
        child: _DashboardReadState(
          message: 'Finding matching jobs...',
          loading: true,
        ),
      );
    }
    if (!applications.complete || !jobs.loaded || _profile == null) {
      return _DashboardCard(
        child: _DashboardReadState(
          message: !applications.complete
              ? 'Recommendations are unavailable because your application history could not be verified.'
              : 'Recommendations could not be loaded.',
          onRetry: !applications.complete
              ? _loadApplications
              : _loadRecommendations,
        ),
      );
    }
    final matches = filterMatches(
      matchJobs(
        jobs.jobs,
        _profile!,
        appliedJobIds: applications.applications
            .map((row) => row.jobId)
            .toSet(),
        now: widget.now?.call() ?? DateTime.now(),
      ),
    ).take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!jobs.catalogueComplete)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Only part of the published job catalogue could be verified.',
            ),
          ),
        if (matches.isEmpty)
          _DashboardCard(
            child: Text(
              jobs.catalogueComplete
                  ? 'No eligible matches right now.'
                  : 'No eligible matches in the jobs loaded.',
            ),
          )
        else
          ResponsiveGrid(
            minItemWidth: 336,
            maxColumns: 3,
            equalRowHeight: true,
            children: [for (final match in matches) _jobCard(context, match)],
          ),
      ],
    );
  }

  Widget _jobCard(BuildContext context, JobMatch match) {
    final job = match.job;
    final published = marketplaceDate(job.text('published_at'));
    final location = job.text('location');
    final arrangement = job.text('work_arrangement');
    return _DashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              EstimatedMatchBadge(
                score: match.score,
                limitedLabel: 'Limited evidence',
              ),
              Text(job.title, style: Theme.of(context).textTheme.titleMedium),
              _DashboardMetadata(Icons.business_outlined, job.company),
              if (job.text('employment_type').isNotEmpty)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(jobLabel(job.text('employment_type'))),
                ),
              if (location.isNotEmpty || arrangement.isNotEmpty)
                _DashboardMetadata(
                  Icons.place_outlined,
                  location.isNotEmpty ? location : jobLabel(arrangement),
                ),
              Text(
                marketplaceSalary(job),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (published != 'Not set')
                _DashboardMetadata(
                  Icons.schedule_outlined,
                  'Posted $published',
                ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 6),
              const Divider(height: 14),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => _open(
                    '${AppRoutes.browseJobs}/${Uri.encodeComponent(job.id)}',
                    extra: JobDetailsOrigin.dashboard.name,
                    onReturn: _loadApplications,
                  ),
                  label: const Text('View Job'),
                  icon: const Icon(Icons.chevron_right, size: 18),
                  iconAlignment: IconAlignment.end,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _recentApplications(
    BuildContext context,
    MyApplicationsRepository applications,
  ) {
    if (!applications.loaded) {
      return _DashboardCard(child: _applicationState(applications));
    }
    final recent = applications.search().take(3).toList();
    if (recent.isEmpty) {
      return _DashboardCard(
        child: _DashboardReadState(
          message: applications.complete
              ? 'You have no applications yet.'
              : 'No applications in the available results.',
          onRetry: () =>
              _open(AppRoutes.browseJobs, onReturn: _loadApplications),
          action: 'Browse Jobs',
        ),
      );
    }
    return _DashboardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < recent.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _RecentApplicationRow(
              application: recent[i],
              onTap: () => _open(
                '${AppRoutes.applications}/${Uri.encodeComponent(recent[i].id)}',
                onReturn: _loadApplications,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _work(BuildContext context, WorkAttendanceRepository work) {
    final state = work.worker;
    final shift =
        nextUpcomingShift(state.rows) ??
        state.rows
            .where(
              (row) =>
                  AttendanceLifecycle.of(row) == AttendanceLifecycle.onShift,
            )
            .firstOrNull;
    return state.loading || state.error != null
        ? _DashboardReadState(
            message: state.loading ? 'Loading your shifts...' : state.error!,
            loading: state.loading,
            onRetry: state.loading ? null : _loadWork,
          )
        : shift == null
        ? Text(
            state.rows.isNotEmpty &&
                    state.rows.every((row) => row.attendanceAsOf == null)
                ? 'Upcoming shift timing is unavailable. Open My Work for your assignments.'
                : 'No upcoming shifts.',
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _DashboardIcon(Icons.event_available_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isUpcomingShift(shift))
                      Text(
                        'Next upcoming shift',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    Text(
                      shift.jobTitle,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    _DashboardMetadata(
                      Icons.calendar_today_outlined,
                      shiftDateLabel(shift.scheduledStart),
                    ),
                    _DashboardMetadata(
                      Icons.schedule_outlined,
                      shiftTimeRange(shift.scheduledStart, shift.scheduledEnd),
                    ),
                    const SizedBox(height: 8),
                    AttendanceStatusBadge(
                      label: AttendanceLifecycle.of(shift).label,
                      tone: AttendanceTone.information,
                    ),
                  ],
                ),
              ),
            ],
          );
  }

  Widget _reputationContent(BuildContext context) {
    final row = _reputation;
    if (_loadingReputation || row == null) {
      return _DashboardReadState(
        message: _loadingReputation
            ? 'Loading your reputation...'
            : 'Reputation summary is unavailable.',
        loading: _loadingReputation,
        onRetry: _loadingReputation ? null : _loadReputation,
      );
    }
    final average = row['core_average'] as num?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (average == null)
                    for (var i = 0; i < 5; i++)
                      const Icon(
                        Icons.star_border,
                        size: 17,
                        color: JobMateTheme.body,
                      )
                  else
                    const Icon(
                      Icons.star_rounded,
                      color: JobMateTheme.darkTeal,
                    ),
                ],
              ),
            ),
            Text(
              average == null
                  ? 'No ratings yet'
                  : '${average.toStringAsFixed(2)} / 5 Core average',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '${row['rated_application_count']} Core-rated applications · ${row['published_application_count']} released evaluations',
        ),
        const Divider(height: 22),
        Row(
          children: [
            const _DashboardIcon(Icons.check_circle_outline),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${row['verified_completed_shift_count']}',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: JobMateTheme.darkTeal,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const TextSpan(text: ' verified completed shifts'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ApplicationMetric extends StatelessWidget {
  const _ApplicationMetric({
    required this.label,
    required this.count,
    required this.icon,
    required this.tone,
    required this.spacious,
  });

  final String label;
  final int count;
  final IconData icon;
  final Color tone;
  final bool spacious;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label: $count',
      excludeSemantics: true,
      child: Container(
        key: ValueKey('dashboard-application-$label'),
        constraints: BoxConstraints(minHeight: spacious ? 108 : 0),
        padding: EdgeInsets.all(spacious ? 18 : 10),
        decoration: BoxDecoration(
          color: JobMateTheme.surface,
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(JobMateTheme.cardRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: spacious ? 8 : 3,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(icon, size: spacious ? 23 : 17, color: tone),
                Text(
                  '$count',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontFamily: 'Outfit',
                    fontSize: spacious ? 30 : 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: spacious ? 15 : 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardIcon extends StatelessWidget {
  const _DashboardIcon(
    this.icon, {
    this.background = JobMateTheme.teal100,
    this.color = JobMateTheme.darkTeal,
  });

  final IconData icon;
  final Color background, color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Icon(icon, color: color, size: 20),
    ),
  );
}

class _DashboardMetadata extends StatelessWidget {
  const _DashboardMetadata(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 16, color: JobMateTheme.body),
      const SizedBox(width: 6),
      Expanded(
        child: Text(label, style: Theme.of(context).textTheme.bodySmall),
      ),
    ],
  );
}

class _RecentApplicationRow extends StatelessWidget {
  const _RecentApplicationRow({required this.application, required this.onTap});

  final MyJobApplication application;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final inline =
          constraints.maxWidth >=
          480 * (MediaQuery.textScalerOf(context).scale(14) / 14);
      final status = Column(
        crossAxisAlignment: inline
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          MyApplicationStatusBadge(application.status),
          Text(
            marketplaceDate(application.appliedAt.toLocal()),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              const _DashboardIcon(
                Icons.business_outlined,
                background: JobMateTheme.background,
                color: JobMateTheme.body,
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      application.jobTitle,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      application.companyName,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (!inline) ...[const SizedBox(height: 4), status],
                  ],
                ),
              ),
              if (inline) ...[
                const SizedBox(width: 12),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: status,
                  ),
                ),
              ],
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      );
    },
  );
}

class _DashboardReadState extends StatelessWidget {
  const _DashboardReadState({
    required this.message,
    this.loading = false,
    this.onRetry,
    this.action = 'Retry',
  });

  final String message, action;
  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 10,
    runSpacing: 6,
    children: [
      if (loading)
        const SizedBox.square(
          dimension: 16,
          child: LoadingIndicator(compact: true),
        ),
      Semantics(liveRegion: true, child: Text(message)),
      if (onRetry != null) TextButton(onPressed: onRetry, child: Text(action)),
    ],
  );
}

class _DashboardCard extends StatelessWidget {
  const _DashboardCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(JobMateTheme.space16),
      child: child,
    ),
  );
}
