import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../jobs/application_deadline.dart';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/widgets/app_workspace.dart';
import '../jobs/job_display.dart';
import 'module2_repository.dart';
import 'browse_job_card.dart' show EmploymentTypeBadge;
import '../../shared/widgets/loading_feedback.dart';
import 'module2_widgets.dart';
import 'job_details_presentation.dart';
import 'job_marketplace_format.dart';
import 'published_company_logo.dart';
import 'job_application_form.dart';
import 'my_applications_repository.dart';
import '../company/company_profile_sections.dart';

class JobFacts extends StatelessWidget {
  const JobFacts(this.job, {super.key});
  final BrowseJob job;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    runSpacing: 8,
    children: [
      for (final key in ['location', 'employment_type', 'work_arrangement'])
        Chip(label: Text(jobLabel(job.text(key)))),
      Text('Vacancies: ${job.text('vacancies')}'),
      Text('Deadline: ${jobDate(job.fields['application_deadline'])}'),
      if (marketplaceSalary(job) case final salary
          when salary != salaryNotDisclosed)
        Text('Salary: $salary')
      else
        const Text(salaryNotDisclosed),
    ],
  );
}

class JobDetailsPage extends StatefulWidget {
  const JobDetailsPage({
    super.key,
    required this.jobId,
    this.repository,
    this.openApply = false,
    this.origin = JobDetailsOrigin.browseJobs,
  });
  static const applyIntent = 'open-job-application';
  static const nearbyJobsIntent = 'nearby-job-details';

  static JobDetailsOrigin originFor(Object? extra) => switch (extra) {
    nearbyJobsIntent => JobDetailsOrigin.nearbyJobs,
    applyIntent => JobDetailsOrigin.recommendations,
    _ =>
      JobDetailsOrigin.values
              .where((origin) => origin.name == extra)
              .firstOrNull ??
          JobDetailsOrigin.browseJobs,
  };
  final String jobId;
  final Module2Repository? repository;
  final bool openApply;
  final JobDetailsOrigin origin;
  @override
  State<JobDetailsPage> createState() => _JobDetailsPageState();
}

class _JobDetailsPageState extends State<JobDetailsPage>
    with WidgetsBindingObserver {
  late final repo = (widget.repository ?? Module2Repository.session).browse;
  late final applications = MyApplicationsRepository(
    (widget.repository ?? Module2Repository.session).myApplications.source,
  );
  Listenable? _routerChanges;
  bool _wasCurrent = true, _applying = false;
  String? _applyRequestActor;
  String? _submittedId, _submittedActor;
  ({String jobId, String? actor, String? resumeId})? _resumeReturn;
  StreamSubscription<String?>? _resumeAccountChanges;
  VoidCallback? _resumeApplicationsListener;
  bool _resumeWasOpened = false;

  Future<void> _reload({bool reuseFresh = false}) async {
    await Future.wait([repo.load(reuseFresh: reuseFresh), applications.load()]);
  }

  void _routeChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = ModalRoute.of(context)?.isCurrent ?? true;
      final returning = _resumeReturn;
      if (returning != null) {
        final router = GoRouter.of(context);
        final top = router.state;
        if (top.uri.path == AppRoutes.documentSubmission) {
          _stopWaitingForResumeApplications();
          _resumeWasOpened = true;
        } else if (_resumeWasOpened) {
          _resumeWasOpened = false;
          if (top.pageKey == GoRouterState.of(context).pageKey) {
            unawaited(_reopenAfterResume(returning));
          } else {
            _clearResumeReturn();
            setState(() => _applying = false);
          }
        }
      } else if (current && !_wasCurrent) {
        applications.load();
      }
      _wasCurrent = current;
    });
  }

  void _clearResumeReturn() {
    _stopWaitingForResumeApplications();
    _resumeReturn = null;
    _resumeWasOpened = false;
    _resumeAccountChanges?.cancel();
    _resumeAccountChanges = null;
  }

  void _stopWaitingForResumeApplications() {
    if (_resumeApplicationsListener case final listener?) {
      applications.removeListener(listener);
      _resumeApplicationsListener = null;
    }
  }

  Future<void> _reopenAfterResume(
    ({String jobId, String? actor, String? resumeId}) returning,
  ) async {
    await applications.load();
    if (!mounted || _resumeReturn != returning || _resumeWasOpened) return;
    if (applications.loading) {
      // App resume can start an application-status read while My Resume is open.
      // load() returns early when the repository is already checking status.
      void onLoaded() {
        if (applications.loading) return;
        _stopWaitingForResumeApplications();
        _openResumeDraft(returning);
      }

      _resumeApplicationsListener = onLoaded;
      applications.addListener(onLoaded);
      return;
    }
    _openResumeDraft(returning);
  }

  void _openResumeDraft(
    ({String jobId, String? actor, String? resumeId}) returning,
  ) {
    if (!mounted || _resumeReturn != returning || _resumeWasOpened) return;
    _clearResumeReturn();
    setState(() => _applying = false);
    final current = repo.job(returning.jobId);
    if (current != null &&
        widget.jobId == returning.jobId &&
        repo.source.userId == returning.actor &&
        GoRouter.of(context).state.pageKey ==
            GoRouterState.of(context).pageKey) {
      unawaited(apply(current, initialResumeId: returning.resumeId));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final changes = GoRouter.maybeOf(context)?.routerDelegate;
    if (!identical(changes, _routerChanges)) {
      _routerChanges?.removeListener(_routeChanged);
      _routerChanges = changes;
      _routerChanges?.addListener(_routeChanged);
      _wasCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) applications.load();
  }

  Future<void> apply(BrowseJob job, {String? initialResumeId}) async {
    final currentJob = repo.job(job.id);
    if (currentJob == null ||
        _applying ||
        repo.loading ||
        repo.error != null ||
        repo.applicationUnavailable(currentJob) != null ||
        applications.loading ||
        !applications.loaded ||
        applications.error != null ||
        applications.search().any((a) => a.jobId == job.id) ||
        (_submittedId != null &&
            _submittedActor == applications.source.userId)) {
      return;
    }
    setState(() => _applying = true);
    final module = widget.repository ?? Module2Repository.session;
    final actor = repo.source.userId;
    final gateway = module.createApplicationGateway();
    var resumeId = initialResumeId;
    final route = await moduleModal<String>(
      context,
      JobApplicationForm(
        key: ValueKey((actor, job.id)),
        job: currentJob,
        repository: module,
        gateway: gateway,
        initialResumeId: resumeId,
        onVisitResume: (selected) => resumeId = selected,
        checkAvailability: () {
          final current = repo.job(job.id);
          return current == null || repo.loading || repo.error != null
              ? 'This job is unavailable. Refresh the job details before applying.'
              : repo.applicationUnavailable(current);
        },
        onSubmitted: (id) {
          if (!mounted ||
              widget.jobId != job.id ||
              actor != applications.source.userId) {
            return;
          }
          setState(() {
            _submittedId = id;
            _submittedActor = actor;
          });
          applications.load();
        },
      ),
      maxWidth: 560,
    );
    if (!mounted) return;
    if (route == AppRoutes.documentSubmission &&
        widget.jobId == job.id &&
        repo.source.userId == actor) {
      _resumeReturn = (jobId: job.id, actor: actor, resumeId: resumeId);
      _resumeAccountChanges = gateway.accountChanges.listen((account) {
        if (account != actor && mounted) {
          _clearResumeReturn();
          module.clearNoteDraft('application:$actor:${job.id}');
          setState(() => _applying = false);
        }
      });
      // Browser Back can restore a previous route without completing push().
      unawaited(context.push<void>(AppRoutes.documentSubmission));
      return;
    }
    setState(() => _applying = false);
    if (route != null && repo.source.userId == actor) {
      await context.push<void>(route);
    }
  }

  void refresh() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reload(reuseFresh: true);
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.openApply) _applyRequestActor = repo.source.userId;
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void didUpdateWidget(covariant JobDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jobId != widget.jobId) {
      _clearResumeReturn();
      _applying = false;
      _applyRequestActor = widget.openApply ? repo.source.userId : null;
      _submittedId = null;
      refresh();
    }
  }

  @override
  void dispose() {
    _clearResumeReturn();
    WidgetsBinding.instance.removeObserver(this);
    _routerChanges?.removeListener(_routeChanged);
    applications.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([repo, applications]),
      builder: (context, _) {
        final job = repo.job(widget.jobId);
        final unavailable = job == null
            ? null
            : repo.applicationUnavailable(job);
        final existing = applications
            .search()
            .where((a) => a.jobId == widget.jobId)
            .firstOrNull;
        final submittedId = _submittedActor == applications.source.userId
            ? _submittedId
            : null;
        final applicationId = existing?.id ?? submittedId;
        final checking =
            repo.loading ||
            applications.loading ||
            (!applications.loaded && applications.error == null);
        final requestedActor = _applyRequestActor;
        if (requestedActor != null && requestedActor != repo.source.userId) {
          _applyRequestActor = null;
        } else if (requestedActor != null &&
            repo.loaded &&
            !repo.loading &&
            repo.error == null &&
            applications.loaded &&
            requestedActor == applications.source.userId) {
          _applyRequestActor = null;
          if (job != null && applicationId == null && unavailable == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  requestedActor == repo.source.userId &&
                  widget.jobId == job.id &&
                  identical(repo.job(job.id), job) &&
                  (ModalRoute.of(context)?.isCurrent ?? true)) {
                apply(job);
              }
            });
          }
        }
        final origin = (GoRouter.maybeOf(context)?.canPop() ?? false)
            ? widget.origin
            : JobDetailsOrigin.browseJobs;
        return AppWorkspace(
          title: 'Job Details',
          leading: kIsWeb
              ? null
              : BackButton(
                  onPressed: () => moduleBack(context, AppRoutes.browseJobs),
                ),
          path: origin.path,
          role: 'job_seeker',
          actions: [
            IconButton(
              tooltip: 'Refresh job',
              onPressed: repo.loading || applications.loading || _applying
                  ? null
                  : _reload,
              icon: const Icon(Icons.refresh),
            ),
          ],
          loadingLabel:
              job == null &&
                  (repo.loading || (!repo.loaded && repo.error == null))
              ? 'Loading job details'
              : null,
          loadingLeading: TextButton.icon(
            onPressed: () => moduleBack(context, AppRoutes.browseJobs),
            icon: const Icon(Icons.arrow_back),
            label: Text('Back to ${origin.label}'),
          ),
          child: WorkspaceContent(
            maxWidth: 1280,
            centered: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => moduleBack(context, AppRoutes.browseJobs),
                    icon: const Icon(Icons.arrow_back),
                    label: Text('Back to ${origin.label}'),
                  ),
                ),
                if (repo.error != null && job == null)
                  ModuleState(
                    title: 'Unable to load job',
                    message: repo.error!,
                    action: repo.load,
                    actionLabel: 'Retry',
                  )
                else if (job == null)
                  const ModuleState(
                    title: 'Job unavailable',
                    message: 'This job is unavailable or no longer published.',
                  )
                else
                  JobDetailsLayout(
                    job: job,
                    header: JobDetailCard(
                      key: const ValueKey('job-detail-header'),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PublishedCompanyLogo(
                            job: job,
                            repository: repo,
                            size: 48,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [
                                Semantics(
                                  header: true,
                                  child: Text(
                                    job.title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall,
                                  ),
                                ),
                                Text(
                                  job.company,
                                  style: Theme.of(context).textTheme.bodyLarge,
                                ),
                                if (job
                                    .text('employment_type')
                                    .trim()
                                    .isNotEmpty)
                                  EmploymentTypeBadge(
                                    job.text('employment_type'),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: repo.saved(job.id)
                                ? 'Unsave Job (this session)'
                                : 'Save Job (this session)',
                            isSelected: repo.saved(job.id),
                            onPressed: () => repo.toggleSave(job.id),
                            icon: const Icon(Icons.bookmark_border),
                            selectedIcon: const Icon(Icons.bookmark),
                          ),
                        ],
                      ),
                    ),
                    application: JobDetailCard(
                      key: const ValueKey('job-detail-application'),
                      title: 'Application',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 10,
                        children: [
                          if (unavailable case final String reason)
                            Text(
                              reason,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          if (unavailable == expiredApplicationMessage)
                            const Text(noNewApplicationsMessage),
                          if (applicationId != null) ...[
                            JobApplicationBanner(existing?.status),
                            FilledButton(
                              onPressed: _applying
                                  ? null
                                  : () async {
                                      await context.push<void>(
                                        '${AppRoutes.applications}/$applicationId',
                                      );
                                      if (mounted) await applications.load();
                                    },
                              child: const Text('View Application'),
                            ),
                          ] else if (repo.error != null) ...[
                            const Text(
                              'Unable to verify this job. Refresh before applying.',
                            ),
                          ] else if (applications.error != null) ...[
                            const Text(
                              'Unable to check your application status. Refresh before applying.',
                            ),
                            TextButton(
                              onPressed: applications.loading
                                  ? null
                                  : applications.load,
                              child: const Text('Retry application status'),
                            ),
                          ] else
                            FilledButton(
                              onPressed:
                                  checking ||
                                      _applying ||
                                      applications.source.userId == null ||
                                      unavailable != null
                                  ? null
                                  : () => apply(job),
                              child: Text(
                                checking
                                    ? 'Checking application status…'
                                    : 'Apply Now',
                              ),
                            ),
                        ],
                      ),
                    ),
                    company: JobDetailCard(
                      title: 'About the Company',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            job.company,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          if (job.text('company_id').isNotEmpty)
                            PublicCompanyProfileButton(
                              companyId: job.text('company_id'),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ApplyDemoForm extends StatefulWidget {
  const ApplyDemoForm({super.key, required this.job, required this.repository});
  final BrowseJob job;
  final Module2Repository repository;
  @override
  State<ApplyDemoForm> createState() => _ApplyDemoFormState();
}

class _ApplyDemoFormState extends State<ApplyDemoForm> {
  late final draftKey = 'cover:${widget.job.id}';
  late final note = TextEditingController(
    text: widget.repository.noteDraft(draftKey),
  );
  bool busy = false, success = false, leaving = false;
  String? error;
  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  Future<void> close() async {
    if (busy) return;
    if (!success && note.text.trim().isNotEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard cover note?'),
          content: const Text('This demo note has not been saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    setState(() => leaving = true);
    widget.repository.clearNoteDraft(draftKey);
    // Rebuild PopScope before asking Navigator to close the modal.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> submit() async {
    if (busy || success) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.repository.submit(widget.job.id, note.text);
      widget.repository.clearNoteDraft(draftKey);
      if (mounted) setState(() => success = true);
    } on StateError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Could not update the demo. Your note is preserved; retry.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: leaving || (!busy && (success || note.text.trim().isEmpty)),
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) close();
    },
    child: ModalBody(
      title: success
          ? 'Demo application recorded'
          : 'Apply to ${widget.job.title}',
      actions: [
        TextButton(
          onPressed: busy ? null : close,
          child: Text(success ? 'Done' : 'Cancel'),
        ),
        if (!success)
          FilledButton(
            onPressed: busy ? null : submit,
            child: Text(
              busy
                  ? 'Saving demo…'
                  : error == null
                  ? 'Submit demo application'
                  : 'Retry demo submission',
            ),
          ),
      ],
      children: [
        const DemoNotice(),
        Text(widget.job.company),
        const SizedBox(height: 16),
        if (success)
          const Text(
            'Saved only in this session’s demo. No application was sent and no resume was uploaded. You can find it in My Applications.',
          )
        else ...[
          const Text(
            'Demo candidate (you) • Profile details are not connected. Resume missing: no file will be shared. A resume is not required for this preview.',
          ),
          const SizedBox(height: 20),
          TextField(
            controller: note,
            enabled: !busy,
            maxLength: 1000,
            minLines: 4,
            maxLines: 8,
            onChanged: (value) {
              widget.repository.keepNoteDraft(draftKey, value);
              setState(() {});
            },
            decoration: const InputDecoration(
              labelText: 'Cover note (optional)',
              alignLabelWithHint: true,
            ),
          ),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (busy) const LoadingProgress(label: 'Preparing job application'),
        ],
      ],
    ),
  );
}
