import 'dart:async';

import '../../shared/widgets/responsive_layout.dart';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/theme/jobmate_theme.dart';
import 'employer_applicant_card.dart';
import '../disputes/dispute_context_action.dart';
import '../disputes/dispute_submission_context.dart';
import '../jobs/employer_job_card.dart' show postingStatusLabel;
import '../jobs/job_preview.dart';
import '../chat/chat_application_button.dart';
import 'employer_applicants_repository.dart';
import 'employer_applicant_profile.dart';
import 'module2_widgets.dart';
import 'my_application_presentation.dart';
import 'my_applications_repository.dart';
import 'employer_status_change_form.dart';
import 'employer_resume_button.dart';
import 'applicant_unseen_controller.dart';

class EmployerApplicantsPage extends StatefulWidget {
  const EmployerApplicantsPage({
    super.key,
    required this.source,
    String? jobId,
    this.applicantUnseen,
  }) : jobId = jobId == '' ? null : jobId;
  final EmployerApplicantsSource source;
  final String? jobId;
  final ApplicantUnseenController? applicantUnseen;
  @override
  State<EmployerApplicantsPage> createState() => _EmployerApplicantsPageState();
}

class _EmployerApplicantsPageState extends State<EmployerApplicantsPage>
    with WidgetsBindingObserver {
  late EmployerApplicantsRepository repo;
  final search = TextEditingController();
  String tab = 'All', status = '', sort = 'Newest';
  ApplicantDisplayScope? _attemptedScope;
  final _attemptedIds = <String>{};
  bool _acknowledging = false;
  bool _acknowledgmentFailed = false;
  Timer? _refreshTimer;

  void initialize() {
    final source = widget.source;
    repo = EmployerApplicantsRepository(
      source,
      widget.jobId,
      applicantUnseen:
          widget.applicantUnseen ??
          (source is SupabaseEmployerApplicantsSource
              ? source.applicantUnseen
              : null),
    );
    final current = repo;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(current, repo)) current.load();
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    initialize();
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted &&
          ModalRoute.isCurrentOf(context) != false &&
          !repo.loading &&
          !repo.updating) {
        unawaited(repo.load(quietly: true));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !repo.updating) {
      unawaited(repo.load(quietly: true));
    }
  }

  @override
  void didUpdateWidget(covariant EmployerApplicantsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jobId != widget.jobId ||
        oldWidget.source != widget.source ||
        oldWidget.applicantUnseen != widget.applicantUnseen) {
      repo.dispose();
      search.clear();
      tab = 'All';
      status = '';
      sort = 'Newest';
      initialize();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    repo.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> navigate(String path) async {
    if (path == AppRoutes.home) {
      context.go(path);
      return;
    }
    await context.push<void>(path);
    if (mounted) await repo.load();
  }

  Future<void> _viewOffer(JobApplicant applicant) async {
    final repository = repo;
    final actor = repository.source.userId;
    final session = repository.sessionToken;
    final companyId = repository.context?.access.company?['company_id'];
    JobApplicant? outstandingOffer() =>
        mounted &&
            identical(repo, repository) &&
            repository.active &&
            repository.source.userId == actor &&
            identical(repository.sessionToken, session) &&
            repository.context?.access.allowed == true &&
            repository.job != null &&
            repository.context?.access.company?['company_id'] == companyId
        ? repository.applicants
              .where(
                (row) =>
                    row.id == applicant.id &&
                    row.status == MyApplicationStatus.offered,
              )
              .firstOrNull
        : null;
    bool canRevise() =>
        outstandingOffer() != null &&
        !repository.updating &&
        canOfferForJob(
          repository.job!,
          versionedOffersEnabled: repository.compensationOffersEnabled,
          reissue: true,
        );

    Future<EmployerOfferSnapshot?>? read;
    final revise = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => ListenableBuilder(
          listenable: repository,
          builder: (context, _) => FutureBuilder(
            future: read ??= repository.viewOffer(applicant),
            builder: (context, result) {
              final current = outstandingOffer();
              final loaded = result.connectionState == ConnectionState.done;
              final snapshot = loaded ? result.data : null;
              final denied =
                  result.hasError && workspaceAccessDenied(result.error!);
              final status = snapshot?.status ?? current?.status;
              return AlertDialog(
                constraints: const BoxConstraints(minWidth: 480, maxWidth: 520),
                title: const Text('View Offer'),
                scrollable: true,
                content: current == null || denied
                    ? const Text('This offer is no longer available.')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            current.name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(repository.job!['title'] as String),
                          const SizedBox(height: 12),
                          MyApplicationStatusBadge(status!),
                          if (status == MyApplicationStatus.offered) ...[
                            const SizedBox(height: 8),
                            const Text('Awaiting the applicant’s response.'),
                          ],
                          const SizedBox(height: 12),
                          if (!loaded)
                            const LoadingProgress(
                              label: 'Loading issued compensation',
                            )
                          else if (result.hasError) ...[
                            const Text(
                              'Could not load the issued compensation.',
                            ),
                            TextButton(
                              onPressed: () {
                                final nextRead = repository.viewOffer(
                                  applicant,
                                );
                                setDialogState(() {
                                  read = nextRead;
                                });
                              },
                              child: const Text('Retry'),
                            ),
                          ] else if (snapshot?.terms case final terms?)
                            ApplicationCompensationCard(
                              terms: terms,
                              embedded: true,
                            )
                          else if (status == MyApplicationStatus.offered)
                            const Text(
                              'Sent compensation terms are unavailable in this view.',
                            ),
                        ],
                      ),
                actions: [
                  if (loaded &&
                      !result.hasError &&
                      status == MyApplicationStatus.offered &&
                      canRevise())
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('Close'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text(
                              'Revise Offer',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Close'),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || !identical(repo, repository) || revise != true) return;
    if (!canRevise()) return;
    await moduleModal<void>(
      context,
      EmployerStatusChangeForm(
        repository: repository,
        applicant: outstandingOffer()!,
        next: MyApplicationStatus.offered,
      ),
    );
  }

  void clear() => setState(() {
    search.clear();
    status = '';
    tab = 'All';
    sort = 'Newest';
  });

  Future<void> _changeStatus(
    JobApplicant applicant,
    MyApplicationStatus next,
  ) => moduleModal<void>(
    context,
    EmployerStatusChangeForm(
      repository: repo,
      applicant: applicant,
      next: next,
    ),
  );

  List<JobApplicant> _filteredRows() =>
      repo.search(query: search.text, tab: tab, status: status, sort: sort);

  void _acknowledgeAfterFrame(List<JobApplicant> rows) {
    final currentRepo = repo;
    final scope = currentRepo.displayScope;
    final unseen = currentRepo.applicantUnseen;
    if (scope == null || unseen == null || _acknowledging || rows.isEmpty) {
      return;
    }
    if (!identical(_attemptedScope, scope)) {
      _attemptedScope = scope;
      _attemptedIds.clear();
      _acknowledgmentFailed = false;
    }
    if (_acknowledgmentFailed) return;
    final displayed = rows.map((row) => row.id).toSet();
    final pending = displayed.difference(_attemptedIds);
    if (pending.isEmpty) return;

    _acknowledging = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      bool isCurrentDisplay() =>
          mounted &&
          identical(repo, currentRepo) &&
          identical(repo.displayScope, scope) &&
          ModalRoute.isCurrentOf(context) != false &&
          setEquals(displayed, _filteredRows().map((row) => row.id).toSet());

      var displayChanged = false;
      try {
        if (!isCurrentDisplay()) return;
        await unseen.acknowledgeDisplayed(
          scope,
          pending.toList(),
          isCurrentDisplay: () {
            displayChanged = !isCurrentDisplay();
            return !displayChanged;
          },
          onBatchSent: _attemptedIds.addAll,
        );
      } catch (_) {
        // Receipt failures never block applicant actions. A fresh list load
        // creates a new scope and can safely retry an uncertain receipt.
        _acknowledgmentFailed = !displayChanged;
      } finally {
        if (mounted) setState(() => _acknowledging = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: repo,
    builder: (context, _) {
      final job = repo.job, company = repo.context?.access.company;
      final rows = _filteredRows();
      if (ModalRoute.isCurrentOf(context) != false) {
        _acknowledgeAfterFrame(rows);
      }
      final counts = {
        'All': repo.applicants.length,
        'Active': repo.applicants
            .where((applicant) => !applicant.status.completed)
            .length,
        'Completed': repo.applicants
            .where((applicant) => applicant.status.completed)
            .length,
      };
      return AppWorkspace(
        title: 'View Applicants',
        path: AppRoutes.applicants,
        role: 'employer',
        focused: widget.jobId != null,
        backFallback: AppRoutes.jobPostings,
        onNavigate: navigate,
        navigationLocked: repo.updating,
        loadingLabel: repo.loading ? 'Loading applicants' : null,
        child: WorkspaceContent(
          maxWidth: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => moduleBack(context, AppRoutes.jobPostings),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('Back to My Job Postings'),
                ),
              ),
              const PageHeading(
                title: 'View Applicants',
                description: 'Review applications for your job postings.',
              ),
              if (repo.error != null)
                ModuleState(
                  title: 'Unable to load applicants',
                  message: repo.error!,
                  action: repo.load,
                  actionLabel: 'Retry',
                )
              else ...[
                if (widget.jobId == null) ...[
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Job posting',
                        ),
                        hint: const Text('Select a job'),
                        items: [
                          for (final post in repo.context?.jobs ?? const [])
                            DropdownMenuItem(
                              value: post['job_id'] as String,
                              child: Text(
                                '${post['title']} (${postingStatusLabel(post['status'] as String)})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (id) {
                          if (id == null) return;
                          context.go(
                            Uri(
                              path: AppRoutes.applicants,
                              queryParameters: {'posting': id},
                            ).toString(),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const ModuleState(
                    title: 'Select a job to view applicants',
                    message: 'Choose a posting above or open View Applicants from My Job Postings.',
                  ),
                ] else if (job == null)
                  const ModuleState(
                    title: 'Job unavailable',
                    message: 'This job is unavailable or you no longer have company access.',
                  )
                else ...[
                  WorkspaceCard(
                    variant: WorkspaceCardVariant.summary,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LayoutBuilder(
                          builder: (context, box) {
                            final status = job['status'] as String;
                            final badge = WorkspaceStatus(
                              status,
                              label: postingStatusLabel(status),
                            );
                            final textTheme = Theme.of(context).textTheme;
                            final trailing =
                                box.maxWidth >=
                                340 *
                                    MediaQuery.textScalerOf(context).scale(14) /
                                    14;
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const ApplicationIconTile(Icons.work_outline),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        job['title'] as String,
                                        style: textTheme.titleMedium,
                                      ),
                                      if (company?['company_name']
                                          case final String name)
                                        Text(name, style: textTheme.bodyMedium),
                                      if (!trailing) badge,
                                    ],
                                  ),
                                ),
                                if (trailing) ...[
                                  const SizedBox(width: 12),
                                  badge,
                                ],
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) => JobPreview(
                                  job: job,
                                  company: company!['company_name'] as String,
                                  logo: repo.context?.access.logo,
                                ),
                              ),
                              icon: const Icon(
                                Icons.visibility_outlined,
                                size: 17,
                              ),
                              label: const Text('View Job'),
                            ),
                            if (['draft', 'published'].contains(job['status']))
                              TextButton.icon(
                                onPressed: () => navigate(
                                  '${AppRoutes.jobPostings}/${widget.jobId}/edit',
                                ),
                                icon: const Icon(Icons.edit_outlined, size: 17),
                                label: const Text('Edit Job'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  ApplicantSummaryFilters(
                    counts: counts,
                    selected: tab,
                    onSelected: (value) => setState(() => tab = value),
                  ),
                  const SizedBox(height: 14),
                  ExpandableFilterBar(
                    search: TextField(
                      controller: search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Search applicant name',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                    activeCount: [
                      status.isNotEmpty,
                      sort != 'Newest',
                      tab != 'All',
                    ].where((active) => active).length,
                    onClear: clear,
                    filters: [
                      ModuleSelect(
                        label: 'Sort',
                        value: sort,
                        options: {
                          for (final value in ['Newest', 'Oldest', 'Name'])
                            value: value,
                        },
                        onChanged: (value) => setState(() => sort = value),
                      ),
                      ModuleSelect(
                        label: 'Application status',
                        value: status,
                        options: {
                          '': 'All statuses',
                          for (final state in MyApplicationStatus.values)
                            state.name:
                                '${state.label}: ${repo.applicants.where((applicant) => applicant.status == state).length}',
                        },
                        onChanged: (value) => setState(() => status = value),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${rows.length} matching ${rows.length == 1 ? 'application' : 'applications'}',
                    style: const TextStyle(color: JobMateTheme.body),
                  ),
                  const SizedBox(height: 14),
                  if (rows.isEmpty)
                    ModuleState(
                      title: repo.applicants.isEmpty
                          ? 'No applicants yet'
                          : 'No matching applicants',
                      message: repo.applicants.isEmpty
                          ? 'Applications for this job will appear here.'
                          : 'Try changing the filters.',
                    ),
                  ResponsiveGrid(
                    equalRowHeight: true,
                    minItemWidth: 440,
                    maxColumns: 2,
                    children: [
                      for (final applicant in rows)
                        EmployerApplicantCard(
                          key: ValueKey(applicant.id),
                          applicant: applicant,
                          jobTitle: job['title'] as String,
                          updating: repo.updating,
                          moreAction: DisputeContextAction(
                            role: 'employer',
                            enabled: !repo.updating,
                            contextData: DisputeSubmissionContext(
                              category: 'recruitment',
                              relatedId: applicant.id,
                              jobTitle: job['title'] as String,
                              workerName: applicant.name,
                              recordLabel:
                                  'Application status: ${applicant.status.label}',
                            ),
                            onSubmitted: () => repo.load(quietly: true),
                            additionalAction:
                                applicant.employerNext.contains(
                                  MyApplicationStatus.rejected,
                                )
                                ? PopupMenuItem(
                                    value: 'reject',
                                    onTap: () => _changeStatus(
                                      applicant,
                                      MyApplicationStatus.rejected,
                                    ),
                                    child: const ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(Icons.person_off_outlined),
                                      title: Text('Reject'),
                                    ),
                                  )
                                : null,
                          ),
                          offerAvailable: canOfferForJob(
                            job,
                            versionedOffersEnabled:
                                repo.compensationOffersEnabled,
                            reissue: false,
                          ),
                          onViewOffer: () => _viewOffer(applicant),
                          profileAction: ApplicantProfileButton(
                            compact: true,
                            applicationId: applicant.id,
                            applicant: applicant,
                            jobTitle: job['title'] as String,
                            applicantsRepository: repo,
                          ),
                          resumeAction: applicant.resumeId == null
                              ? null
                              : EmployerResumeButton(
                                  key: ValueKey(
                                    'resume:${applicant.id}:${applicant.resumeId}',
                                  ),
                                  repository: repo,
                                  applicant: applicant,
                                ),
                          messageAction: ChatApplicationButton(
                            compact: true,
                            key: ValueKey('chat:${applicant.id}'),
                            applicationId: applicant.id,
                            employer: true,
                            enabled: !repo.updating,
                          ),
                          onTransition: (next) =>
                              _changeStatus(applicant, next),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      );
    },
  );
}
