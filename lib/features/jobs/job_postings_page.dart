import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../../shared/theme/jobmate_theme.dart';
import 'job_postings_repository.dart';
import 'job_form_result.dart';
import 'job_form_route.dart';
import 'employer_job_card.dart';
import 'application_deadline.dart';
import '../company/company_logo.dart';
import '../applications/applicant_unseen_controller.dart';

class JobPostingsPage extends StatefulWidget {
  const JobPostingsPage({
    super.key,
    this.repository,
    this.applicantUnseen,
    this.initialStatus = 'all',
    this.now,
  });
  final JobPostingsRepository? repository;
  final ApplicantUnseenController? applicantUnseen;
  final String initialStatus;
  final DateTime Function()? now;
  @override
  State<JobPostingsPage> createState() => _JobPostingsPageState();
}

class _JobPostingsPageState extends State<JobPostingsPage>
    with RefreshOnWorkspaceReturn<JobPostingsPage> {
  static const _deadlinePassed = 'deadline_passed';
  late final repo =
      widget.repository ?? JobPostingsRepository(Supabase.instance.client);
  ApplicantUnseenController? get _applicantUnseen =>
      widget.applicantUnseen ??
      (widget.repository == null
          ? ApplicantUnseenController.session(repo.client)
          : null);
  JobAccess? access;
  List<Map<String, dynamic>> jobs = [];
  String filter = 'all';
  String query = '';
  final _searchController = TextEditingController();
  WorkspaceView? _view;
  int _loadRequest = 0;
  Object? _loadScope;
  bool _checkingCompanyAccess = false;
  String? error;
  bool loading = true, refreshing = false, busy = false;
  bool get actionsLocked => busy || refreshing;
  @override
  void initState() {
    super.initState();
    _view = WorkspaceViewScope.of(context);
    filter =
        ['all', 'draft', 'published', 'closed'].contains(widget.initialStatus)
        ? widget.initialStatus
        : 'all';
    final previous = _view?.fields;
    if (previous is (String, String, String)) {
      query = _searchController.text = previous.$1;
      if (previous.$3 == widget.initialStatus) filter = previous.$2;
    }
    load(reuseFresh: true);
  }

  @override
  void didUpdateWidget(covariant JobPostingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialStatus != widget.initialStatus) {
      filter = ['draft', 'published', 'closed'].contains(widget.initialStatus)
          ? widget.initialStatus
          : 'all';
    }
  }

  @override
  void dispose() {
    _view?.fields = (query, filter, widget.initialStatus);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> load({bool reuseFresh = false, bool revalidate = false}) async {
    final accountId = repo.client.auth.currentUser?.id;
    final memory = widget.repository == null
        ? workspaceSession(repo.client)
        : null;
    final revision = memory?.revision;
    final scope = (accountId, repo.companyContext, revision);
    if (refreshing &&
        _loadScope == scope &&
        (!revalidate || _checkingCompanyAccess)) {
      return;
    }
    _loadScope = scope;
    _checkingCompanyAccess = true;
    final request = ++_loadRequest;
    bool current() =>
        mounted &&
        request == _loadRequest &&
        repo.client.auth.currentUser?.id == accountId &&
        memory?.revision == revision;
    setState(() {
      refreshing = true;
      // Hide postings until the live company access check succeeds.
      loading = true;
      error = null;
    });
    try {
      final result = await repo.loadAccess(
        includeLogo: widget.repository != null,
      );
      if (!current()) return;
      _checkingCompanyAccess = false;
      final companyId = result.allowed
          ? result.company!['company_id'] as String
          : null;
      if (memory?.observeAccess('postings-company', companyId) == true) return;
      if (widget.repository == null) {
        _applicantUnseen?.enterWorkspace(
          accountId: accountId,
          companyId: result.allowed ? companyId : null,
        );
      }
      var records = <Map<String, dynamic>>[];
      if (companyId != null) {
        final key = employerPostingsKey(companyId);
        final cached = memory?.peek<List<Map<String, dynamic>>>(key);
        final logoPath = result.company?['logo_storage_path'];
        final previous = access;
        final logo =
            result.logo ??
            (memory != null &&
                    logoPath is String &&
                    logoPath.isNotEmpty &&
                    previous?.company?['company_id'] == companyId &&
                    previous?.company?['logo_storage_path'] == logoPath
                ? previous?.logo
                : null);
        setState(() {
          access = JobAccess(result.company, result.message, logo: logo);
          if (cached != null) {
            jobs = List.of(cached);
            loading = false;
          }
        });
        if (widget.repository == null &&
            logo == null &&
            logoPath is String &&
            logoPath.isNotEmpty) {
          unawaited(_loadCompanyLogo(companyId, logoPath, result, current));
        }
        records = memory == null
            ? await repo.list(companyId)
            : await memory.read(
                key,
                () => repo.list(companyId),
                freshFor: reuseFresh ? workspaceFreshness : Duration.zero,
              );
      }
      if (current()) {
        setState(() {
          if (!result.allowed) access = result;
          jobs = List.of(records);
        });
      }
    } catch (e) {
      if (current()) {
        setState(() {
          error = jobError(e);
          if (loading || workspaceAccessDenied(e) || e is StateError) {
            access = null;
            jobs = [];
          }
        });
      }
    } finally {
      if (mounted && request == _loadRequest) {
        _checkingCompanyAccess = false;
        setState(() {
          loading = false;
          refreshing = false;
          if (!current()) {
            jobs = [];
            access = null;
          }
        });
      }
    }
  }

  Future<void> _loadCompanyLogo(
    String companyId,
    String path,
    JobAccess result,
    bool Function() current,
  ) async {
    try {
      final (:logo) = await workspaceSession(repo.client).read(
        ('employer', 'posting-logo', companyId, path),
        () async => (logo: await repo.loadAccessLogo(result)),
        storeResult: false,
      );
      if (logo != null && current() && access?.company == result.company) {
        setState(() => access = JobAccess(result.company, null, logo: logo));
      }
    } catch (_) {
      // A missing or inaccessible logo must not block the directory.
    }
  }

  @override
  bool get refreshBeforeBuild => true;

  @override
  void refreshOnReturn() => load(reuseFresh: true, revalidate: true);

  bool _sameSession(String? actor) =>
      repo.signedIn && repo.client.auth.currentUser?.id == actor;

  Future<void> openJobForm(String path) async {
    final actor = repo.client.auth.currentUser?.id;
    final company = access?.company?['company_id'];
    final memory = workspaceSession(repo.client);
    final revision = memory.revision;
    final result = await openJobFormDialog(context, path);
    if (!mounted ||
        result == null ||
        !_sameSession(actor) ||
        revision != memory.revision ||
        company != access?.company?['company_id']) {
      return;
    }
    _applySavedJob(result);
  }

  void _applySavedJob(JobFormResult result) {
    final job = result.job;
    final index = jobs.indexWhere((row) => row['job_id'] == job['job_id']);
    setState(() {
      if (index >= 0) {
        jobs[index] = job;
      } else if (result.change == JobFormChange.created) {
        jobs.insert(0, job);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final unseen = _applicantUnseen;
    if (unseen == null) return _buildPostings(context, null);
    return ListenableBuilder(
      listenable: unseen,
      builder: (context, child) => _buildPostings(context, unseen),
    );
  }

  Widget _buildPostings(
    BuildContext context,
    ApplicantUnseenController? unseen,
  ) {
    final now = widget.now?.call() ?? DateTime.now();
    bool deadlinePassed(Map<String, dynamic> job) =>
        job['status'] == 'published' &&
        applicationDeadlineState(job['application_deadline'], now) ==
            ApplicationDeadlineState.expired;

    final counts = {
      'all': jobs.length,
      for (final status in ['published', 'draft', 'closed'])
        status: jobs.where((job) => job['status'] == status).length,
    };
    final expiredCount = jobs.where(deadlinePassed).length;
    final visible = jobs
        .where(
          (job) =>
              (filter == _deadlinePassed
                  ? deadlinePassed(job)
                  : filter == 'all' || job['status'] == filter) &&
              '${job['title'] ?? ''} ${job['department'] ?? ''} ${job['location'] ?? ''}'
                  .toLowerCase()
                  .contains(query.trim().toLowerCase()),
        )
        .toList();
    return AppWorkspace(
      title: 'My Job Postings',
      path: AppRoutes.jobPostings,
      role: 'employer',
      applicantUnseen: unseen,
      navigationLocked: busy,
      child: WorkspaceContent(
        scrollKey: const PageStorageKey('employer-postings-scroll'),
        maxWidth: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeading(
              title: 'My Job Postings',
              description: 'Manage job opportunities for your company.',
              actions: [
                OutlinedButton(
                  onPressed: actionsLocked ? null : load,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, ResponsiveLayout.actionHeight),
                  ),
                  child: const Text('Check for updates'),
                ),
                FilledButton.icon(
                  onPressed: access?.allowed == true && !actionsLocked
                      ? () => openJobForm(AppRoutes.createJob)
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, ResponsiveLayout.actionHeight),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Post Job'),
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: WorkspaceCard(
                  title: 'Unable to complete this request',
                  leading: const Icon(
                    Icons.error_outline,
                    color: JobMateTheme.error,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        error!,
                        style: const TextStyle(color: JobMateTheme.error),
                      ),
                      TextButton(
                        onPressed: actionsLocked ? null : load,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            if (loading)
              const WorkspaceLoadingRows(label: 'Loading job postings...'),
            if (!loading && access != null && !access!.allowed)
              WorkspaceCard(
                title: 'Job creation unavailable',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(access!.message!),
                    TextButton(
                      onPressed: actionsLocked
                          ? null
                          : () async {
                              await context.push<void>(AppRoutes.company);
                              if (mounted) await load();
                            },
                      child: const Text('Company profile'),
                    ),
                  ],
                ),
              ),
            if (!loading && access?.allowed == true) ...[
              CompanyIdentity(
                name: access!.company!['company_name'] as String,
                logo: access!.logo,
              ),
              const SizedBox(height: 16),
              PostingSummary(counts),
              const SizedBox(height: 16),
              ExpandableFilterBar(
                activeCount: filter == 'all' ? 0 : 1,
                onClear: busy ? null : () => setState(() => filter = 'all'),
                search: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => query = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search job title, department or location',
                    labelText: 'Search your postings',
                  ),
                ),
                filters: [
                  for (final value in [
                    'all',
                    'published',
                    'draft',
                    'closed',
                    _deadlinePassed,
                  ])
                    ChoiceChip(
                      label: Text(
                        value == _deadlinePassed
                            ? 'Deadline Passed ($expiredCount)'
                            : '${postingStatusLabel(value)} (${counts[value]})',
                      ),
                      selected: filter == value,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => filter = value),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (visible.isEmpty && error == null)
                WorkspaceCard(
                  title: jobs.isEmpty
                      ? 'No job postings yet'
                      : query.trim().isNotEmpty
                      ? 'No matching jobs'
                      : filter == _deadlinePassed
                      ? 'No postings with a passed deadline'
                      : 'No ${filter == 'all' ? '' : '$filter '}jobs',
                  leading: const Icon(
                    Icons.work_outline,
                    color: JobMateTheme.darkTeal,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        jobs.isEmpty
                            ? 'Post a job to start your first draft.'
                            : query.trim().isNotEmpty
                            ? 'Try a different search or status.'
                            : filter == _deadlinePassed
                            ? 'Published postings will appear here after their application deadline passes.'
                            : 'Your $filter jobs will appear here.',
                      ),
                      if (jobs.isEmpty)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => openJobForm(AppRoutes.createJob),
                          child: const Text('Post your first job'),
                        ),
                    ],
                  ),
                ),
              ResponsiveGrid(
                minItemWidth: 385,
                equalRowHeight: true,
                children: [
                  for (final job in visible)
                    EmployerJobCard(
                      key: ValueKey('employer-job-${job['job_id']}'),
                      job: job,
                      unseenApplicantCount:
                          unseen?.countFor(job['job_id'].toString()) ?? 0,
                      busy: actionsLocked,
                      onEdit: () => openJobForm(
                        '${AppRoutes.jobPostings}/${job['job_id']}/edit',
                      ),
                      onApplicants: () => context.push<void>(
                        Uri(
                          path: AppRoutes.applicants,
                          queryParameters: {
                            'posting': job['job_id'].toString(),
                          },
                        ).toString(),
                      ),
                    ),
                ],
              ),
            ],
            if (busy || (refreshing && !loading))
              const LoadingProgress(label: 'Updating job postings'),
          ],
        ),
      ),
    );
  }
}
