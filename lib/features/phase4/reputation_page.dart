import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import 'phase4_store.dart';
import 'reputation_gateway.dart';
import 'reputation_invalidation.dart';
import 'reputation_summary.dart';

class ReputationPage extends StatelessWidget {
  const ReputationPage({
    super.key,
    this.employer = false,
    this.store,
    this.gateway,
  });

  final bool employer;
  // Kept for source compatibility with the old preview route; reputation is
  // now loaded only from server-verified aggregate RPCs.
  final Phase4Store? store;
  final ReputationGateway? gateway;

  @override
  Widget build(BuildContext context) => AppWorkspace(
    title: employer ? 'Company Reputation' : 'My Reputation',
    path: employer ? AppRoutes.employerReputation : AppRoutes.reputation,
    role: employer ? 'employer' : 'job_seeker',
    child: WorkspaceContent(
      maxWidth: 1280,
      child: ReputationContent(
        employer: employer,
        store: store,
        gateway: gateway,
        showPageHeading: true,
      ),
    ),
  );
}

/// Embedded in the real Job Seeker profile and also used on the role pages.
class ReputationContent extends StatefulWidget {
  const ReputationContent({
    super.key,
    this.employer = false,
    this.store,
    this.interactive = true,
    this.showPageHeading = false,
    this.gateway,
    this.sessionSource,
    this.invalidationSource,
    this.active = true,
    this.refreshToken = 0,
    this.workerLayout,
    this.onViewFull,
  });

  final bool employer;
  final Phase4Store? store;
  final bool interactive;
  final bool showPageHeading;
  final ReputationGateway? gateway;
  final ReputationSessionSource? sessionSource;
  final ReputationInvalidationSource? invalidationSource;
  final bool active;
  final int refreshToken;
  final Widget Function(Widget compact, Widget full)? workerLayout;
  final VoidCallback? onViewFull;

  @override
  State<ReputationContent> createState() => _ReputationContentState();
}

class _ReputationContentState extends State<ReputationContent>
    with WidgetsBindingObserver {
  late ReputationGateway _gateway;
  ReputationSessionSource? _sessionSource;
  StreamSubscription<String?>? _sessionSubscription;
  ReputationInvalidationSource? _invalidationSource;
  StreamSubscription<void>? _invalidationSubscription;
  Timer? _debounce;
  String? _actorId;
  bool _sessionInvalid = false;
  int _requestGeneration = 0;
  Object? _summary;
  bool _loadFailed = false;
  bool _loading = false;
  bool _refreshQueued = false;
  bool _visible = false;

  bool get _refreshEligibility =>
      companyTrustReputationEligibilityEnabled && !widget.employer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _configure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncVisibility();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncVisibility();
  }

  void _configure() {
    _stopInvalidations();
    unawaited(_sessionSubscription?.cancel());
    _sessionSubscription = null;
    _sessionInvalid = false;
    _summary = null;
    _loading = false;
    _loadFailed = false;
    _visible = false;
    final injectedGateway = widget.gateway;
    final injectedSession = widget.sessionSource;
    if (injectedGateway == null) {
      final client = Supabase.instance.client;
      _gateway = SupabaseReputationGateway(client);
      _sessionSource =
          injectedSession ?? SupabaseReputationSessionSource(client);
      _invalidationSource =
          widget.invalidationSource ??
          SupabaseReputationInvalidationSource(client);
    } else {
      _gateway = injectedGateway;
      _sessionSource = injectedSession;
      _invalidationSource = widget.invalidationSource;
    }
    final source = _sessionSource;
    _actorId = source?.currentUserId;
    if (source != null) {
      if (_actorId == null) _sessionInvalid = true;
      _sessionSubscription = source.userIdChanges.listen((userId) {
        if (userId != _actorId) _invalidateSession();
      }, onError: (Object error, StackTrace stack) => _invalidateSession());
    }
  }

  void _invalidateSession() {
    if (!mounted || _sessionInvalid) return;
    _stopInvalidations();
    setState(() {
      _sessionInvalid = true;
      _summary = null;
      _requestGeneration++;
    });
  }

  bool _current(int generation) =>
      mounted &&
      generation == _requestGeneration &&
      !_sessionInvalid &&
      (_sessionSource == null || _sessionSource!.currentUserId == _actorId);

  void _syncVisibility() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final visible =
        widget.active &&
        WorkspaceBranch.isVisible(context) &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    if (_visible == visible || _sessionInvalid) return;
    _visible = visible;
    if (!visible) {
      _stopInvalidations();
      return;
    }
    if (_actorId case final actor?) {
      _invalidationSubscription = _invalidationSource
          ?.changes(actor, employer: widget.employer)
          .listen((_) => _queueRefresh(), onError: (Object _) {});
    }
    _refresh();
  }

  void _stopInvalidations() {
    _debounce?.cancel();
    _debounce = null;
    _refreshQueued = false;
    unawaited(_invalidationSubscription?.cancel());
    _invalidationSubscription = null;
  }

  void _queueRefresh() {
    if (!_visible || _sessionInvalid) return;
    _debounce ??= Timer(const Duration(milliseconds: 200), () {
      _debounce = null;
      _refresh();
    });
  }

  Future<void> _refresh() async {
    if (!_visible || _sessionInvalid) return;
    _debounce?.cancel();
    _debounce = null;
    if (_loading) {
      _refreshQueued = true;
      return;
    }
    final generation = _requestGeneration;
    if (!_current(generation)) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final summary = await _load(generation);
      if (_current(generation)) setState(() => _summary = summary);
    } catch (error) {
      if (!_current(generation)) return;
      setState(() {
        if (workspaceAccessDenied(error) || error is StateError) {
          _summary = null;
        }
        _loadFailed = true;
      });
    } finally {
      if (_current(generation)) {
        setState(() => _loading = false);
        if (_refreshQueued) {
          _refreshQueued = false;
          unawaited(_refresh());
        }
      }
    }
  }

  Future<Object> _load(int generation) async {
    final gateway = _gateway;
    Object result;
    if (widget.employer) {
      result = await gateway.companySummaries();
    } else {
      final summary = await gateway.workerSummary();
      if (!_current(generation)) return summary;
      var criteria = const <Map<String, dynamic>>[];
      var recentEvaluations = const <Map<String, dynamic>>[];
      var additionalSkills = const <Map<String, dynamic>>[];
      int? eligibleApplicationCount;
      int? excludedApplicationCount;
      var criteriaUnavailable = false;
      var historyUnavailable = false;
      if (gateway is ReputationCriteriaGateway) {
        try {
          final data = await (gateway as ReputationCriteriaGateway)
              .workerPublishedData();
          criteria = data.criteria;
          recentEvaluations = data.recentEvaluations;
          additionalSkills = data.additionalSkills;
          eligibleApplicationCount = data.eligibleApplicationCount;
          excludedApplicationCount = data.excludedApplicationCount;
          historyUnavailable = data.historyUnavailable;
        } catch (error) {
          if (workspaceAccessDenied(error) || error is StateError) rethrow;
          criteriaUnavailable = true;
        }
      }
      final eligibilityCounts = <String, int>{};
      if (eligibleApplicationCount != null) {
        eligibilityCounts['eligible_application_count'] =
            eligibleApplicationCount;
      }
      if (excludedApplicationCount != null) {
        eligibilityCounts['excluded_application_count'] =
            excludedApplicationCount;
      }
      result = {
        ...summary,
        'criteria_averages': criteria,
        'recent_evaluations': recentEvaluations,
        'additional_skill_averages': additionalSkills,
        if (criteriaUnavailable) 'criteria_unavailable': true,
        if (historyUnavailable) 'recent_evaluations_unavailable': true,
        ...eligibilityCounts,
      };
    }
    return result;
  }

  @override
  void didUpdateWidget(covariant ReputationContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.employer != widget.employer ||
        oldWidget.gateway != widget.gateway ||
        oldWidget.sessionSource != widget.sessionSource ||
        oldWidget.invalidationSource != widget.invalidationSource) {
      _requestGeneration++;
      _configure();
      _syncVisibility();
    } else if (oldWidget.active != widget.active) {
      _syncVisibility();
    } else if (oldWidget.refreshToken != widget.refreshToken) {
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopInvalidations();
    _requestGeneration++;
    unawaited(_sessionSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final breakdownFailed =
        summary is Map &&
        (summary['criteria_unavailable'] == true ||
            summary['recent_evaluations_unavailable'] == true);
    final canShowRetry =
        _current(_requestGeneration) && (_loadFailed || breakdownFailed);
    final retry = Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        onPressed: widget.interactive && !_loading ? _refresh : null,
        icon: const Icon(Icons.refresh),
        label: const Text('Retry'),
      ),
    );
    Widget body;
    if (_sessionInvalid || !_current(_requestGeneration)) {
      body = WorkspaceCard(
        title: 'Reputation unavailable',
        child: const Text(
          'Your account changed or signed out. Reopen Reputation after signing in.',
        ),
      );
    } else if (summary == null && !_loadFailed) {
      body = const PageLoading(label: 'Loading reputation');
    } else if (summary == null) {
      body = WorkspaceCard(
        title: 'Reputation unavailable',
        child: const Text('We could not load the verified summary. Try again.'),
      );
    } else if (widget.employer) {
      body = _companyContent((summary as List).cast<Map<String, dynamic>>());
    } else {
      body = WorkerReputationSummary(row: summary as Map<String, dynamic>);
    }
    final full = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showPageHeading)
          PageHeading(
            title: widget.employer ? 'Company Reputation' : 'My Reputation',
            description: widget.employer
                ? 'Published worker feedback for the companies you manage.'
                : 'Published company feedback and your verified work.',
          ),
        body,
        if (canShowRetry) retry,
        if (widget.interactive &&
            _current(_requestGeneration) &&
            summary != null)
          Wrap(
            spacing: 12,
            children: [
              if (!widget.employer)
                TextButton.icon(
                  onPressed: () {
                    final route = widget.employer
                        ? AppRoutes.employerSoftSkillEvaluations
                        : AppRoutes.softSkillEvaluations;
                    context.go('$route?view=received');
                  },
                  icon: const Icon(Icons.rate_review_outlined),
                  label: const Text('View all received evaluations'),
                ),
              TextButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('How ratings are calculated'),
                    content: SingleChildScrollView(
                      child: Text(
                        'Reputation uses eligible received evaluations published after both sides submit. Each rated application has equal weight. '
                        'Only observed core skills count. Additional criteria and Not Observed responses are excluded from the core rating. '
                        'Unresolved disputes can exclude evaluations and verified shifts. Attendance and punctuality are not scored. '
                        'Company feedback belongs to the company and is not assigned to individual members.'
                        '${_refreshEligibility ? ' Company Trust can exclude published evaluations from the aggregate while preserving them in history.' : ''}',
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
                icon: const Icon(Icons.info_outline),
                label: const Text('How ratings work'),
              ),
            ],
          ),
      ],
    );
    final layout = widget.workerLayout;
    if (widget.employer || layout == null) return full;
    final compact = _current(_requestGeneration) && summary != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CompactWorkerReputationSummary(
                row: summary as Map<String, dynamic>,
                onViewFull: widget.interactive ? widget.onViewFull : null,
              ),
              if (canShowRetry) retry,
            ],
          )
        : full;
    return layout(compact, full);
  }

  Widget _companyContent(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) {
      return const WorkspaceCard(
        title: 'Company Reputation',
        child: Text('No Company is currently available to this account.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows) ...[
          CompanyReputationSummary(row: row),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}
