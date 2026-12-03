import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/widgets/loading_overlay.dart';
import '../../shared/widgets/mobile_back_action.dart';
import 'resume_repository.dart';
import 'resume_upload.dart';
import 'resume_widgets.dart';

class ResumePage extends StatefulWidget {
  const ResumePage({
    super.key,
    this.gateway,
    this.pickFile,
    this.openUrl,
    this.registerExitGuard,
  });

  final ResumeGateway? gateway;
  final Future<XFile?> Function()? pickFile;
  final Future<bool> Function(Uri)? openUrl;
  final ValueChanged<Future<bool> Function()?>? registerExitGuard;

  @override
  State<ResumePage> createState() => _ResumePageState();
}

class _ResumePageState extends State<ResumePage> {
  late final _gateway =
      widget.gateway ?? SupabaseResumeGateway(Supabase.instance.client);
  final _draft = ResumeUploadDraft();
  StreamSubscription<String?>? _accountChanges;
  List<ResumeFile> _files = [];
  bool _loading = true, _working = false, _allowed = false, _initial = true;
  bool _confirmingExit = false, _sessionEnded = false, _leaving = false;
  String? _loadError, _feedback;
  bool _feedbackError = false;
  String _message = 'Loading resume…';
  bool get _busy => _loading || _working || _confirmingExit || _leaving;

  @override
  void initState() {
    super.initState();
    final gateway = _gateway;
    if (gateway is SupabaseResumeGateway) {
      _accountChanges = gateway.accountChanges.listen(
        (actor) => _sessionIsValid(reportedChange: actor != gateway.actorId),
      );
    }
    widget.registerExitGuard?.call(_confirmExit);
    _load();
  }

  bool _sessionIsValid({bool reportedChange = false}) {
    if (!mounted || _sessionEnded) return false;
    try {
      if (reportedChange) throw StateError('Resume session ended.');
      _gateway.checkSession();
      return true;
    } catch (_) {
      setState(() {
        _sessionEnded = true;
        _allowed = false;
        _files = [];
        _draft.clear();
        _loading = false;
        _initial = false;
        _working = false;
        _feedback = null;
        _loadError = 'Your account changed. Reopen My Resume after signing in.';
      });
      return false;
    }
  }

  void _checkSession() {
    if (!_sessionIsValid()) throw StateError('Resume session ended.');
  }

  Future<void> _load() async {
    if (!_sessionIsValid()) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final account = await _gateway.loadAccount();
      _checkSession();
      if (account['role'] != 'job_seeker' || account['status'] != 'active') {
        setState(() {
          _allowed = false;
          _files = [];
          _draft.clear();
          _feedback = null;
        });
        throw StateError(
          'An active Job Seeker account is required to manage a resume.',
        );
      }
      final files = await _gateway.list();
      _checkSession();
      setState(() {
        _files = files;
        _allowed = true;
      });
    } catch (error) {
      if (_sessionIsValid()) {
        setState(
          () => _loadError = error is StateError
              ? error.message.toString()
              : 'Resume management is unavailable. Please retry.',
        );
      }
    } finally {
      if (mounted && !_sessionEnded) {
        setState(() {
          _loading = false;
          _initial = false;
        });
      }
    }
  }

  Future<void> _edit({required bool saving}) async {
    if (_busy || !_allowed || _loadError != null || !_sessionIsValid()) return;
    if (saving ? _draft.file == null : _draft.retryRequired) return;
    setState(() {
      _working = true;
      _feedback = null;
      _message = saving ? 'Saving resume…' : 'Reading PDF…';
    });
    try {
      if (saving) {
        await _draft.save(_gateway, _checkSession);
        _checkSession();
        setState(() {
          _feedback = 'Resume saved. No administrator approval is required.';
          _feedbackError = false;
        });
        await _load();
      } else {
        await _draft.choose(_checkSession, pickFile: widget.pickFile);
      }
    } catch (error) {
      if (_sessionIsValid()) {
        setState(() {
          _feedback = resumeUploadError(error, saving: saving);
          _feedbackError = true;
        });
      }
    } finally {
      if (mounted && !_sessionEnded) setState(() => _working = false);
    }
  }

  Future<bool> _confirmExit() async {
    if (!mounted || _leaving) return true;
    if (_working || _confirmingExit) return false;
    if (_draft.file == null) return true;
    setState(() => _confirmingExit = true);
    final leave = await confirmDiscardChanges(context, true);
    if (!mounted) return leave;
    setState(() {
      _confirmingExit = false;
      if (leave) _draft.clear();
    });
    return leave;
  }

  Future<void> _back() async {
    if (!await _confirmExit() || !mounted || _leaving) return;
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await returnToPage(context, AppRoutes.profile);
      if (mounted) setState(() => _leaving = false);
    });
  }

  @override
  void dispose() {
    widget.registerExitGuard?.call(null);
    _accountChanges?.cancel();
    super.dispose();
  }

  Widget _chooseButton({required String label, bool primary = false}) {
    final action = _busy || _draft.retryRequired
        ? null
        : () => _edit(saving: false);
    if (primary) {
      return FilledButton.icon(
        onPressed: action,
        icon: const Icon(Icons.upload_file_outlined),
        label: Text(label),
      );
    }
    return OutlinedButton(onPressed: action, child: Text(label));
  }

  Widget _document(ResumeFile file, {bool current = false}) =>
      ResumeDocumentCard(
        file: file,
        actions: [
          ViewPersonalResumeButton(
            key: ValueKey(file.id),
            file: file,
            gateway: _gateway,
            checkSession: _checkSession,
            enabled: !_busy,
            openUrl: widget.openUrl,
          ),
          if (current && _draft.file == null)
            _chooseButton(label: 'Replace Resume'),
        ],
      );

  Widget _empty(BuildContext context) {
    final theme = Theme.of(context);
    final supportingStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return WorkspaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        children: [
          const ResumeDocumentIcon(upload: true),
          const SizedBox(height: 12),
          Text(
            'Upload your resume',
            style: theme.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'Keep a PDF ready to attach when you apply for jobs.',
            textAlign: TextAlign.center,
          ),
          if (_draft.file == null) ...[
            const SizedBox(height: 16),
            _chooseButton(label: 'Choose PDF', primary: true),
          ],
          const SizedBox(height: 12),
          Text(
            resumeRequirements,
            style: theme.textTheme.labelMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'Optional. You can replace your resume later.',
            style: supportingStyle,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'No administrator review is required.',
                  style: supportingStyle,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _selection(ResumeUpload selected) => WorkspaceCard(
    title: 'Selected PDF',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Selected: ${selected.name}'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: _busy ? null : () => _edit(saving: true),
              child: Text(
                _draft.retryRequired ? 'Retry same resume' : 'Save resume',
              ),
            ),
            _chooseButton(label: 'Replace selected PDF'),
            if (!_draft.retryRequired)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _draft.clear();
                        _feedback = null;
                      }),
                child: const Text('Cancel selection'),
              ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working && _draft.file == null && !_confirmingExit,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: LoadingOverlay(
      isLoading: _working,
      message: _message,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: IconButton(
            tooltip: 'Back',
            onPressed: _working || _leaving ? null : _back,
            icon: const Icon(Icons.arrow_back),
          ),
          title: const Text('My Resume'),
        ),
        body: _initial
            ? const PageLoading(label: 'Loading resume')
            : SafeArea(
                child: WorkspaceContent(
                  centered: true,
                  maxWidth: 640,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_files.isNotEmpty) ...[
                        Text(
                          'Manage the PDF you can attach to job applications.',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        const Text('No administrator review is required.'),
                        const SizedBox(height: 20),
                      ],
                      if (_loading && !_working)
                        const LoadingStatus(label: 'Refreshing resume'),
                      if (_loadError case final error?) ...[
                        _status(error, error: true),
                        if (!_sessionEnded)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: OutlinedButton(
                              onPressed: _busy ? null : _load,
                              child: const Text('Retry'),
                            ),
                          ),
                      ],
                      if (_feedback case final feedback?) ...[
                        _status(feedback, error: _feedbackError),
                        const SizedBox(height: 12),
                      ],
                      if (_allowed && _loadError == null) ...[
                        if (_files.isEmpty)
                          _empty(context)
                        else ...[
                          Text(
                            'Current Resume',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          _document(_files.first, current: true),
                          const SizedBox(height: 8),
                          const Text(resumeRequirements),
                        ],
                        if (_draft.file case final selected?) ...[
                          const SizedBox(height: 16),
                          _selection(selected),
                        ],
                        if (_files.length > 1) ...[
                          const SizedBox(height: 24),
                          Text(
                            'Previous resumes',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          for (final file in _files.skip(1)) ...[
                            const SizedBox(height: 8),
                            _document(file),
                          ],
                        ],
                      ],
                    ],
                  ),
                ),
              ),
      ),
    ),
  );

  Widget _status(String message, {required bool error}) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: TextStyle(
        color: error
            ? Theme.of(context).colorScheme.error
            : Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}
