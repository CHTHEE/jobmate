import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/widgets/design_primitives.dart';
import '../payments/payment_setup_reminder.dart';
import '../profile/resume_repository.dart';
import '../profile/resume_upload.dart';
import '../profile/resume_widgets.dart';
import 'job_application_repository.dart';
import 'job_marketplace_format.dart' show marketplaceDate;
import 'module2_repository.dart';
import 'module2_widgets.dart';

class JobApplicationForm extends StatefulWidget {
  const JobApplicationForm({
    super.key,
    required this.job,
    required this.repository,
    required this.gateway,
    this.onSubmitted,
    this.checkAvailability,
    this.resumeGateway,
    this.pickResume,
    this.initialResumeId,
    this.onVisitResume,
    this.paymentSetupReminder,
  });
  final BrowseJob job;
  final Module2Repository repository;
  final JobApplicationGateway gateway;
  final ValueChanged<String>? onSubmitted;
  final String? Function()? checkAvailability;
  final ResumeGateway? resumeGateway;
  final Future<XFile?> Function()? pickResume;
  final String? initialResumeId;
  final ValueChanged<String?>? onVisitResume;
  final PaymentSetupReminder? paymentSetupReminder;
  @override
  State<JobApplicationForm> createState() => _JobApplicationFormState();
}

class _JobApplicationFormState extends State<JobApplicationForm> {
  late final draftKey =
      'application:${widget.gateway.actorId}:${widget.job.id}';
  late final note = TextEditingController(
    text: widget.repository.noteDraft(draftKey),
  );
  late final StreamSubscription<String?> subscription;
  late final resumeGateway =
      widget.resumeGateway ??
      switch (widget.gateway) {
        SupabaseJobApplicationGateway(:final resumes) => resumes,
        _ => null,
      };
  final upload = ResumeUploadDraft();
  List<ResumeFile> resumes = [];
  late String? selectedResume = widget.initialResumeId;
  String? applicationId, error, resumeError, uploadFeedback, pendingAttachment;
  bool uploadFailed = false, confirmingClose = false;
  bool choosingResume = false;
  bool loading = true, busy = false, leaving = false, invalidSession = false;
  bool checkingPaymentSetup = false, sendingApplication = false;
  String? uploadActivity;
  ({String name, int size})? savingDocument;
  bool get locked => busy || leaving || uploadActivity != null;
  bool get canSubmit =>
      !locked && !loading && resumeError == null && upload.file == null;
  bool get dirty =>
      note.text.trim().isNotEmpty ||
      selectedResume != null ||
      upload.file != null;
  String? get unavailable => widget.checkAvailability == null
      ? widget.job.unavailable()
      : widget.checkAvailability!();

  @override
  void initState() {
    super.initState();
    subscription = widget.gateway.accountChanges.listen(
      (actor) => checkSession(reportedChange: actor != widget.gateway.actorId),
    );
    loadResumes();
  }

  bool checkSession({bool reportedChange = false}) {
    if (!mounted || invalidSession) return false;
    try {
      if (reportedChange) throw StateError('Application session changed.');
      widget.gateway.checkSession();
      return true;
    } catch (_) {
      widget.repository.clearNoteDraft(draftKey);
      note.clear();
      setState(() {
        invalidSession = true;
        selectedResume = null;
        pendingAttachment = null;
        upload.clear();
        uploadActivity = null;
        savingDocument = null;
        uploadFeedback = null;
        resumes = [];
        applicationId = null;
        busy = false;
        checkingPaymentSetup = false;
        sendingApplication = false;
        loading = false;
        error = 'Your account changed. Close this form and reopen it after signing in.';
      });
      return false;
    }
  }

  Future<void> loadResumes() async {
    if (!checkSession()) return;
    setState(() {
      loading = true;
      resumeError = null;
    });
    try {
      final files = await widget.gateway.listResumes();
      if (!checkSession()) return;
      setState(() {
        resumes = files;
        final requested = pendingAttachment ?? selectedResume;
        selectedResume = files.any((file) => file.id == requested)
            ? requested
            : null;
        if (pendingAttachment != null) {
          uploadFailed = selectedResume == null;
          uploadFeedback = uploadFailed
              ? 'Resume saved to My Resume. The new PDF is unavailable to attach.'
              : 'Resume saved to My Resume and selected for this application.';
        }
        pendingAttachment = null;
      });
    } catch (failure) {
      if (checkSession()) {
        setState(() => resumeError = jobApplicationError(failure));
      }
    } finally {
      if (mounted && !invalidSession) setState(() => loading = false);
    }
  }

  void checkUploadSession() {
    if (!checkSession()) throw StateError('Application session ended.');
    resumeGateway!.checkSession();
  }

  Future<void> editResume({required bool saving}) async {
    final gateway = resumeGateway;
    if (gateway == null ||
        locked ||
        loading ||
        resumeError != null ||
        !checkSession()) {
      return;
    }
    final draft = upload.file;
    if (saving ? draft == null : upload.retryRequired) return;
    setState(() {
      uploadActivity = saving ? 'Saving resume' : 'Reading PDF';
      savingDocument = saving && draft != null
          ? (name: draft.name, size: draft.bytes.length)
          : null;
      uploadFeedback = null;
    });
    try {
      if (saving) {
        final id = await upload.save(gateway, checkUploadSession);
        checkUploadSession();
        setState(() {
          pendingAttachment = id;
          uploadFailed = false;
          uploadFeedback =
              'Resume saved to My Resume. Checking the application attachment.';
        });
        await loadResumes();
      } else {
        await upload.choose(checkUploadSession, pickFile: widget.pickResume);
      }
    } catch (failure) {
      if (checkSession()) {
        setState(() {
          uploadFailed = true;
          uploadFeedback = resumeUploadError(failure, saving: saving);
        });
      }
    } finally {
      if (mounted && !invalidSession) {
        setState(() {
          uploadActivity = null;
          savingDocument = null;
        });
      }
    }
  }

  Future<void> submit() async {
    if (!canSubmit || applicationId != null || !checkSession()) {
      return;
    }
    if (note.text.length > 1000) {
      setState(() => error = 'Keep the cover note within 1,000 characters.');
      return;
    }
    if (selectedResume != null && !resumes.any((r) => r.id == selectedResume)) {
      setState(() => error = 'Choose an available resume.');
      return;
    }
    final reason = unavailable;
    if (reason != null) {
      setState(() => error = reason);
      return;
    }
    final reminder = _eligiblePaymentReminder();
    setState(() {
      busy = true;
      checkingPaymentSetup = reminder != null;
      error = null;
    });
    try {
      if (reminder != null) {
        FocusScope.of(context).unfocus();
        final paused = await reminder.pauseForSetupIfNeeded(
          context,
          stage: PaymentSetupStage.application,
          actor: widget.gateway.actorId,
          isCurrent: () => !invalidSession && unavailable == null,
          onReminderShown: () => setState(() => checkingPaymentSetup = false),
        );
        if (!checkSession() || paused) return;
        if (unavailable case final reason?) {
          setState(() => error = reason);
          return;
        }
      }
      setState(() {
        checkingPaymentSetup = false;
        sendingApplication = true;
      });
      final id = await widget.gateway.submit(
        widget.job.id,
        resumeId: selectedResume,
        coverNote: note.text,
      );
      if (!checkSession()) return;
      widget.repository.clearNoteDraft(draftKey);
      setState(() => applicationId = id);
      widget.onSubmitted?.call(id);
    } catch (failure) {
      if (checkSession()) setState(() => error = jobApplicationError(failure));
    } finally {
      if (mounted && !invalidSession) {
        setState(() {
          busy = false;
          checkingPaymentSetup = false;
          sendingApplication = false;
        });
      }
    }
  }

  PaymentSetupReminder? _eligiblePaymentReminder() {
    final job = widget.job.fields;
    final minimum = num.tryParse('${job['salary_min']}');
    final maximum = num.tryParse('${job['salary_max']}');
    if (!hasSettlementPaymentTerms(
      employmentType: job['employment_type'],
      salaryPeriod: job['salary_period'],
      hasSalaryBounds:
          minimum != null &&
          maximum != null &&
          minimum.isFinite &&
          maximum.isFinite &&
          minimum >= 0 &&
          maximum >= minimum,
    )) {
      return null;
    }
    if (widget.paymentSetupReminder case final reminder?) return reminder;
    return switch (widget.gateway) {
      SupabaseJobApplicationGateway(:final client) =>
        PaymentSetupReminder.forClient(client),
      _ => null,
    };
  }

  void finish({String? route, bool keepDraft = false}) {
    if (leaving) return;
    if (!keepDraft) widget.repository.clearNoteDraft(draftKey);
    setState(() => leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(route);
      }
    });
  }

  Future<void> close() async {
    if (locked || confirmingClose) return;
    if (applicationId == null && dirty && !invalidSession) {
      confirmingClose = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard application draft?'),
          content: const Text(
            'Your cover note and resume selection will be discarded.',
          ),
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
      confirmingClose = false;
      if (discard != true || !mounted || locked) return;
    }
    finish();
  }

  Widget resumeChangeButton({required bool replacing}) {
    final action =
        locked || loading || resumeError != null || upload.retryRequired
        ? null
        : () => editResume(saving: false);
    if (replacing) {
      return OutlinedButton.icon(
        onPressed: action,
        icon: const Icon(Icons.upload_file_outlined),
        label: const Text('Replace Resume'),
      );
    }
    return FilledButton.tonalIcon(
      onPressed: action,
      icon: const Icon(Icons.upload_outlined),
      label: const Text('Upload Resume'),
    );
  }

  Widget selectedDocument(String name, int size) => ResumeDocumentCard.selected(
    name: name,
    size: size,
    status: savingDocument != null
        ? (loading ? 'Checking attachment' : 'Saving resume')
        : uploadFeedback != null && uploadFailed
        ? 'Upload needs attention'
        : 'Ready to upload',
    actions: [
      FilledButton.tonal(
        onPressed: locked ? null : () => editResume(saving: true),
        child: ActionButtonLabel(
          label: savingDocument != null
              ? 'Saving PDF…'
              : upload.retryRequired
              ? 'Retry same resume'
              : 'Save and attach',
          loading: savingDocument != null,
        ),
      ),
      if (!upload.retryRequired || savingDocument != null)
        TextButton(
          onPressed: locked
              ? null
              : () => setState(() {
                  upload.clear();
                  uploadFeedback = null;
                }),
          child: const Text('Cancel selection'),
        ),
    ],
  );

  void selectResume(String? id) {
    if (locked || loading || !checkSession()) return;
    setState(() {
      selectedResume = id;
      choosingResume = false;
      uploadFeedback = null;
    });
  }

  Widget savedDocument(BuildContext context, ResumeFile current) {
    final theme = Theme.of(context);
    final attached = selectedResume == current.id;
    final enabled = !locked && !loading;
    final date = current.uploadedAt;
    return ResumeDocumentCard(
      file: current,
      uploadDateLabel: date == null ? null : marketplaceDate(date.toLocal()),
      actions: [
        if (resumeGateway case final gateway?)
          ViewPersonalResumeButton(
            key: ValueKey(current.id),
            file: current,
            gateway: gateway,
            checkSession: checkUploadSession,
            enabled: enabled,
            showIcon: true,
          ),
        if (resumeGateway != null) resumeChangeButton(replacing: true),
      ],
      attachment: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: attached,
            onChanged: enabled
                ? (value) => selectResume(value == true ? current.id : null)
                : null,
            title: const Text('Attach this resume to my application'),
            subtitle: Text(
              attached
                  ? 'This resume will be included in your application.'
                  : 'This application will be submitted without a resume.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: attached
                    ? JobMateTheme.success
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (resumes.length > 1) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                expanded: choosingResume,
                child: TextButton.icon(
                  onPressed: enabled
                      ? () => setState(() => choosingResume = !choosingResume)
                      : null,
                  icon: Icon(
                    choosingResume ? Icons.expand_less : Icons.expand_more,
                  ),
                  label: const Text('Choose a different resume'),
                ),
              ),
            ),
            if (choosingResume)
              for (final version in resumes)
                if (version.id != current.id)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(version.name),
                    subtitle: version.uploadedAt == null
                        ? null
                        : Text(
                            'Uploaded ${marketplaceDate(version.uploadedAt!.toLocal())}',
                          ),
                    onTap: enabled ? () => selectResume(version.id) : null,
                  ),
          ],
        ],
      ),
    );
  }

  List<Widget> resumeSection(BuildContext context) {
    final theme = Theme.of(context);
    final current =
        resumes.where((file) => file.id == selectedResume).firstOrNull ??
        resumes.firstOrNull;
    final selected = switch (upload.file) {
      final file? => (name: file.name, size: file.bytes.length),
      null => savingDocument,
    };
    return [
      Text('Resume (Optional)', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      if (selected == null)
        if (uploadActivity case final activity?)
          LoadingStatus(label: activity)
        else if (loading)
          const LoadingStatus(label: 'Loading resume options'),
      if (resumeError case final failure?) ...[
        Semantics(
          liveRegion: true,
          child: Text('Unable to load resumes: $failure'),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: locked ? null : loadResumes,
            child: const Text('Retry resumes'),
          ),
        ),
      ] else if (selected != null)
        selectedDocument(selected.name, selected.size)
      else if (current != null)
        savedDocument(context, current)
      else if (!loading)
        WorkspaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const ResumeDocumentIcon(upload: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'No resume uploaded',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'A resume helps employers review your qualifications.',
              ),
              const SizedBox(height: 4),
              const Text('You can submit this application without a resume.'),
              if (resumeGateway != null) ...[
                const SizedBox(height: 8),
                resumeChangeButton(replacing: false),
              ],
            ],
          ),
        ),
      if (resumeError == null &&
          (!loading || current != null || selected != null)) ...[
        const SizedBox(height: 8),
        Text(resumeRequirements, style: theme.textTheme.bodySmall),
        if (resumeGateway != null && selected == null)
          Text(
            current == null
                ? 'Uploading or replacing a PDF updates your saved resume in My Resume.'
                : 'Replacing a resume updates My Resume.',
            style: theme.textTheme.bodySmall,
          ),
        if (selected == null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: locked || loading
                  ? null
                  : () {
                      if (!checkSession()) return;
                      widget.onVisitResume?.call(selectedResume);
                      finish(
                        route: AppRoutes.documentSubmission,
                        keepDraft: true,
                      );
                    },
              child: const Text('Visit My Resume'),
            ),
          ),
      ],
      if (uploadFeedback case final feedback? when savingDocument == null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            liveRegion: true,
            child: Text(
              feedback,
              style: TextStyle(
                color: uploadFailed
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
              ),
            ),
          ),
        ),
    ];
  }

  @override
  void dispose() {
    subscription.cancel();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop:
        leaving ||
        (!locked && (applicationId != null || !dirty || invalidSession)),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) close();
    },
    child: ModalBody(
      onClose: close,
      closeEnabled: !locked,
      title: invalidSession
          ? 'Session changed'
          : applicationId != null
          ? 'Application submitted'
          : 'Apply to ${widget.job.title}',
      actions: [
        TextButton(
          onPressed: locked ? null : close,
          child: Text(
            applicationId != null || invalidSession ? 'Done' : 'Cancel',
          ),
        ),
        if (applicationId != null)
          FilledButton(
            onPressed: () => finish(route: AppRoutes.applications),
            child: const Text('My Applications'),
          )
        else if (!invalidSession)
          FilledButton(
            onPressed: !canSubmit || unavailable != null ? null : submit,
            child: ActionButtonLabel(
              label: checkingPaymentSetup
                  ? 'Checking payment setup…'
                  : sendingApplication
                  ? 'Submitting…'
                  : 'Submit application',
              loading: checkingPaymentSetup || sendingApplication,
            ),
          ),
      ],
      children: [
        if (!invalidSession)
          Text(
            widget.job.company,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        const SizedBox(height: 16),
        if (applicationId != null) ...[
          const Text(
            'Your application has been submitted successfully. You can follow its progress in My Applications.',
          ),
        ] else if (!invalidSession) ...[
          if (unavailable case final reason? when reason != error) Text(reason),
          ...resumeSection(context),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            enabled: !busy && !leaving,
            maxLength: 1000,
            minLines: 3,
            maxLines: 6,
            onChanged: (value) {
              if (!checkSession()) return;
              widget.repository.keepNoteDraft(draftKey, value);
              setState(() {});
            },
            decoration: const InputDecoration(
              labelText: 'Cover Note (Optional)',
              floatingLabelBehavior: FloatingLabelBehavior.always,
              hintText: 'Briefly introduce yourself and explain why you are interested in this position...',
              alignLabelWithHint: true,
            ),
          ),
        ],
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ),
  );
}
