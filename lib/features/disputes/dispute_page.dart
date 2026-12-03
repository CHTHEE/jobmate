import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../admin/admin_queue_notice.dart';
import '../admin/company_management_page.dart';
import '../admin/company_management_gateway.dart';
import '../admin/user_account_details_dialog.dart';
import '../admin/user_management_gateway.dart';
import '../chat/mediation_messages.dart';
import 'admin_dispute_queue_list.dart';
import 'dispute_gateway.dart';
import 'dispute_mediation_actions.dart';
import 'dispute_presentation.dart';
import 'dispute_submit_dialog.dart';
import 'dispute_system_records.dart';
import 'dispute_system_records_source.dart';

Future<void> showDisputeDetailsModal(
  BuildContext context, {
  required String disputeId,
  required DisputeGateway gateway,
  required String role,
  bool admin = false,
  bool structuredFinalization = structuredDisputeFinalizationEnabled,
  bool relatedCases = relatedCasesEnabled,
  bool historicalClassification = historicalClassificationEnabled,
  bool groupedList = groupedDisputeListEnabled,
  Stream<void>? changes,
  VoidCallback? onChanged,
  CompanyManagementGateway? companyGateway,
  UserManagementGateway? userGateway,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) {
    final compact = MediaQuery.sizeOf(dialogContext).width < 600;
    final page = DisputePage(
      admin: admin,
      disputeId: disputeId,
      gateway: gateway,
      role: role,
      embedded: true,
      structuredFinalization: structuredFinalization,
      relatedCases: relatedCases,
      historicalClassification: historicalClassification,
      groupedList: groupedList,
      changes: changes,
      onChanged: onChanged,
      companyGateway: companyGateway,
      userGateway: userGateway,
    );
    if (compact) return Dialog.fullscreen(child: page);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 920,
        height: MediaQuery.sizeOf(dialogContext).height * .9,
        child: page,
      ),
    );
  },
);

Future<void> showDisputeSubmissionSuccess(
  BuildContext context, {
  required String disputeId,
  required DisputeGateway gateway,
  required String role,
}) async {
  final client = gateway is SupabaseDisputeGateway ? gateway.client : null;
  final actor = client?.auth.currentUser?.id;
  final open = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(
        Icons.check_circle_outline,
        color: Theme.of(dialogContext).colorScheme.primary,
      ),
      title: const Text('Dispute submitted successfully'),
      content: const Text('Your dispute has been submitted for review.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Done'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('View dispute'),
        ),
      ],
    ),
  );
  if (open != true ||
      !context.mounted ||
      client?.auth.currentUser?.id != actor) {
    return;
  }
  await showDisputeDetailsModal(
    context,
    disputeId: disputeId,
    gateway: gateway,
    role: role,
  );
}

enum _CaseSection { overview, systemRecords, evidence, investigation }

class DisputePage extends StatefulWidget {
  const DisputePage({
    super.key,
    required this.admin,
    this.disputeId,
    this.gateway,
    this.role,
    this.structuredFinalization = structuredDisputeFinalizationEnabled,
    this.relatedCases = relatedCasesEnabled,
    this.historicalClassification = historicalClassificationEnabled,
    this.groupedList = groupedDisputeListEnabled,
    this.embedded = false,
    this.changes,
    this.onChanged,
    this.companyGateway,
    this.userGateway,
  });
  final bool admin;
  final String? disputeId;
  final DisputeGateway? gateway;
  final String? role;
  final bool structuredFinalization;
  final bool relatedCases;
  final bool historicalClassification;
  final bool groupedList;
  final bool embedded;
  final Stream<void>? changes;
  final VoidCallback? onChanged;
  final CompanyManagementGateway? companyGateway;
  final UserManagementGateway? userGateway;
  @override
  State<DisputePage> createState() => _DisputePageState();
}

class _DisputePageState extends State<DisputePage> with WidgetsBindingObserver {
  static const pageSize = 20;
  static const _readTimeout = Duration(seconds: 20);
  final TextEditingController _searchController = TextEditingController();
  Timer? _queueSearchDebounce;
  int _queueCriteriaRevision = 0;
  final _queueScroll = ScrollController(keepScrollOffset: false);
  late DisputeGateway gateway;
  String role = 'job_seeker';
  String accountStatus = 'active';
  bool loading = true,
      evidenceBusy = false,
      incidentBusy = false,
      relatedCasesBusy = false,
      historicalClassificationBusy = false,
      terminalBusy = false,
      hasMore = false;
  int offset = 0;
  int totalCount = 0;
  int totalDisputeCount = 0;
  String? categoryFilter;
  String? statusFilter;
  String _appliedSearch = '';
  AdminDisputeSort _sort = AdminDisputeSort.attention;
  WorkspaceView? _queueView;
  bool _queueInitialized = false;
  double? _restoreQueueOffset;
  bool get _isAdminQueue => widget.admin && widget.disputeId == null;
  String? error;
  List<Map<String, dynamic>> rows = [],
      history = [],
      evidence = [],
      evidenceEvents = [];
  List<Map<String, dynamic>> relatedCaseRows = [];
  Map<String, dynamic>? detail;
  Map<String, dynamic>? incidentCase;
  Map<String, dynamic>? historicalClassificationResult;
  String? incidentCaseError;
  String? relatedCasesError;
  Timer? _refreshTimer;
  Timer? _changeDebounce;
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<void>? _changesSubscription;
  RealtimeChannel? _changeChannel;
  Completer<void>? _queuedReconcile;
  bool _detailsOpen = false;
  _CaseSection _section = _CaseSection.overview;
  String? _actor;
  bool _loadInFlight = false;
  bool _showPendingCaseHeader = false;
  bool _reloadAfterLoad = false;
  bool _modalSessionEnded = false;
  String get root =>
      widget.admin ? AppRoutes.adminDisputes : AppRoutes.disputes;

  @override
  void dispose() {
    _queueScroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    _authSubscription?.cancel();
    _stopChanges();
    _searchController.dispose();
    _queueSearchDebounce?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    gateway =
        widget.gateway ?? SupabaseDisputeGateway(Supabase.instance.client);
    if (gateway case final SupabaseDisputeGateway source) {
      final client = source.client;
      _actor = client.auth.currentUser?.id;
      _authSubscription = client.auth.onAuthStateChange.listen((event) {
        final nextActor = event.session?.user.id;
        if (nextActor == _actor) return;
        _stopChanges();
        _queueSearchDebounce?.cancel();
        _actor = nextActor;
        _modalSessionEnded = widget.embedded;
        gateway = SupabaseDisputeGateway(client);
        if (!mounted) return;
        _queueView?.fields = null;
        setState(() {
          rows = [];
          detail = null;
          history = [];
          evidence = [];
          evidenceEvents = [];
          relatedCaseRows = [];
          incidentCase = null;
          historicalClassificationResult = null;
          offset = 0;
          totalCount = 0;
          totalDisputeCount = 0;
          hasMore = false;
          categoryFilter = null;
          statusFilter = null;
          _appliedSearch = '';
          _searchController.clear();
          _sort = AdminDisputeSort.attention;
          _restoreQueueOffset = null;
          loading = nextActor != null && !_modalSessionEnded;
          error = _modalSessionEnded
              ? 'Your account changed. Close and reopen Dispute Details.'
              : nextActor == null
              ? 'Sign in to view disputes.'
              : null;
        });
        if (nextActor != null && !_modalSessionEnded) {
          if (_loadInFlight) {
            _reloadAfterLoad = true;
          } else {
            unawaited(_load());
          }
        }
      });
    }
    if (!_isAdminQueue) _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted &&
          WorkspaceBranch.isVisible(context) &&
          ModalRoute.isCurrentOf(context) != false &&
          !_loadInFlight &&
          !evidenceBusy &&
          !incidentBusy &&
          !relatedCasesBusy &&
          !historicalClassificationBusy &&
          !terminalBusy) {
        unawaited(_load(quietly: true));
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isAdminQueue) return;
    if (_queueInitialized) {
      if (widget.changes == null && gateway is SupabaseDisputeGateway) {
        if (!WorkspaceBranch.isActive(context)) {
          _stopChanges();
        } else if (_changeChannel == null && !loading && error == null) {
          _listenForChanges();
        }
      }
      return;
    }
    _queueInitialized = true;
    _queueView = WorkspaceViewScope.of(context);
    if (_queueView?.fields case (
      final String search,
      final String? category,
      final String? status,
      final AdminDisputeSort sort,
      final int pageOffset,
      final double scrollOffset,
    )) {
      _appliedSearch = search;
      _searchController.text = search;
      categoryFilter = category;
      statusFilter = status;
      _sort = sort;
      offset = pageOffset;
      _restoreQueueOffset = scrollOffset;
    }
    _queueScroll.addListener(() {
      if (!loading && error == null) _rememberQueueView();
    });
    unawaited(_load());
  }

  void _rememberQueueView() {
    _queueView?.fields = (
      _appliedSearch,
      categoryFilter,
      statusFilter,
      _sort,
      offset,
      _restoreQueueOffset ??
          (_queueScroll.hasClients ? _queueScroll.offset : 0.0),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        WorkspaceBranch.isVisible(context) &&
        ModalRoute.isCurrentOf(context) != false &&
        !_loadInFlight &&
        !evidenceBusy) {
      unawaited(_load(quietly: true));
    }
  }

  @override
  void didUpdateWidget(covariant DisputePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.disputeId != widget.disputeId ||
        oldWidget.admin != widget.admin ||
        oldWidget.structuredFinalization != widget.structuredFinalization ||
        oldWidget.relatedCases != widget.relatedCases ||
        oldWidget.historicalClassification != widget.historicalClassification ||
        oldWidget.groupedList != widget.groupedList ||
        oldWidget.embedded != widget.embedded) {
      if (oldWidget.disputeId != widget.disputeId) {
        _section = _CaseSection.overview;
        historicalClassificationResult = null;
        detail = null;
        history = [];
        evidence = [];
        evidenceEvents = [];
        incidentCase = null;
        relatedCaseRows = [];
      }
      _stopChanges();
      if (_loadInFlight) {
        _reloadAfterLoad = true;
      } else {
        _load();
      }
    }
  }

  Future<void> _reconcile() async {
    if (_loadInFlight) {
      return (_queuedReconcile ??= Completer<void>()).future;
    }
    await _load(quietly: true);
  }

  void _stopChanges() {
    _changeDebounce?.cancel();
    _queuedReconcile?.complete();
    _queuedReconcile = null;
    unawaited(_changesSubscription?.cancel());
    _changesSubscription = null;
    final channel = _changeChannel;
    _changeChannel = null;
    if (channel != null && gateway is SupabaseDisputeGateway) {
      unawaited(
        (gateway as SupabaseDisputeGateway).client
            .removeChannel(channel)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  void _listenForChanges() {
    if ((!widget.admin && widget.disputeId == null) ||
        _changeChannel != null ||
        _changesSubscription != null) {
      return;
    }
    final actor = _actor;
    final id = widget.disputeId;
    final activeGateway = gateway;
    void invalidate() {
      if (!mounted ||
          !identical(gateway, activeGateway) ||
          actor != _actor ||
          id != widget.disputeId) {
        return;
      }
      _changeDebounce?.cancel();
      _changeDebounce = Timer(const Duration(milliseconds: 250), () {
        if (mounted && WorkspaceBranch.isVisible(context)) {
          unawaited(_reconcile());
        }
      });
    }

    if (widget.changes case final changes?) {
      _changesSubscription = changes.listen((_) => invalidate());
      return;
    }
    if (!mediationMessagesEnabled ||
        activeGateway is! SupabaseDisputeGateway ||
        actor == null ||
        (_isAdminQueue && !WorkspaceBranch.isActive(context))) {
      return;
    }
    final channel = activeGateway.client.channel(
      'dispute-read-${const Uuid().v4()}',
    );
    _changeChannel = channel;
    // Events only invalidate. Visible records always come from the existing authorized RPCs.
    for (final event in [
      PostgresChangeEvent.insert,
      PostgresChangeEvent.update,
    ]) {
      channel.onPostgresChanges(
        event: event,
        schema: 'public',
        table: disputeInvalidationsTable,
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: id == null ? 'kind' : 'scope_id',
          value: id ?? 'dispute',
        ),
        callback: (payload) {
          if (identical(_changeChannel, channel) &&
              payload.newRecord['kind'] == 'dispute') {
            invalidate();
          }
        },
      );
    }
    channel.subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed &&
          identical(_changeChannel, channel)) {
        invalidate();
      }
    });
  }

  Future<void> _load({bool quietly = false}) async {
    if (_loadInFlight || _modalSessionEnded) return;
    _loadInFlight = true;
    final gateway = this.gateway;
    final requestedId = widget.disputeId;
    final requestedAdmin = widget.admin;
    final grouped = widget.groupedList;
    final criteriaRevision = _queueCriteriaRevision;
    final search = _appliedSearch;
    final category = categoryFilter;
    final status = statusFilter;
    final sort = _sort;
    bool current() =>
        mounted &&
        identical(gateway, this.gateway) &&
        requestedId == widget.disputeId &&
        requestedAdmin == widget.admin &&
        grouped == widget.groupedList &&
        criteriaRevision == _queueCriteriaRevision;
    setState(() {
      _showPendingCaseHeader = false;
      if (!quietly) {
        loading = true;
        error = null;
      }
    });
    try {
      var nextRole = widget.role;
      var nextStatus = 'active';
      if (nextRole == null || gateway is SupabaseDisputeGateway) {
        final client = gateway is SupabaseDisputeGateway
            ? gateway.client
            : Supabase.instance.client;
        final id = client.auth.currentUser?.id;
        if (id == null) throw StateError('Sign in to view disputes.');
        final profile = await loadWorkspaceAccount(client)
            .timeout(_readTimeout);
        if (profile == null || client.auth.currentUser?.id != id) {
          throw StateError('Your account changed.');
        }
        nextRole = profile.role;
        nextStatus = profile.status;
      }
      if (!current()) return;
      final id = requestedId;
      final useAdminQueue = id == null && requestedAdmin;
      final useGroupedList = useAdminQueue && grouped;
      Future<List<Map<String, dynamic>>> loadAdminQueuePage(int pageOffset) =>
          gateway
              .adminQueue(
                grouped: useGroupedList,
                search: search.isEmpty ? null : search,
                category: category,
                status: status,
                sort: sort,
                limit: useGroupedList ? pageSize : pageSize + 1,
                offset: pageOffset,
              )
              .timeout(_readTimeout);
      var resolvedOffset = offset;
      var nextRows = id == null
          ? useAdminQueue
                ? await loadAdminQueuePage(resolvedOffset)
                : await gateway
                      .list(
                        requestedAdmin,
                        limit: pageSize + 1,
                        offset: resolvedOffset,
                      )
                      .timeout(_readTimeout)
          : <Map<String, dynamic>>[];
      if (useAdminQueue && nextRows.isEmpty && resolvedOffset > 0) {
        if (!current()) return;
        final firstPage = await loadAdminQueuePage(0);
        if (!current()) return;
        if (!useGroupedList || firstPage.isEmpty) {
          resolvedOffset = 0;
          nextRows = firstPage;
        } else {
          final availableCount = firstPage.first['total_count'] as int;
          final lastPageOffset = ((availableCount - 1) ~/ pageSize) * pageSize;
          resolvedOffset = lastPageOffset;
          nextRows = lastPageOffset == 0
              ? firstPage
              : await loadAdminQueuePage(lastPageOffset);
          if (nextRows.isEmpty) {
            resolvedOffset = 0;
            nextRows = firstPage;
          }
        }
      }
      final nextDetail = id == null
          ? null
          : await gateway.details(id, requestedAdmin).timeout(_readTimeout);
      if (!current()) return;
      final panelRows = <List<Map<String, dynamic>>>[[], [], []];
      (Map<String, dynamic>?, String?) incident = (null, null);
      (List<Map<String, dynamic>>, String?) related = ([], null);
      if (id != null && nextDetail != null) {
        if (loading || detail == null) {
          setState(() {
            detail = nextDetail;
            role = nextRole!;
            accountStatus = nextStatus;
            loading = true;
            _showPendingCaseHeader = true;
          });
        }
        Future<void> readIncident() async {
          try {
            incident = (await gateway.incidentCase(id), null);
          } catch (_) {
            incident = (null, 'Unable to load the Incident Case.');
          }
        }

        Future<void> readRelated() async {
          try {
            related = (await gateway.relatedCases(id), null);
          } catch (error) {
            related = ([], _relatedCaseReadError(error));
          }
        }

        await Future.wait<void>([
          Future.wait([
            gateway.history(id, requestedAdmin),
            gateway.evidence(id, requestedAdmin),
            gateway.evidenceHistory(id, requestedAdmin),
          ]).then((panels) => panelRows.setAll(0, panels)),
          if (requestedAdmin &&
              (widget.groupedList ||
                  widget.structuredFinalization ||
                  widget.historicalClassification ||
                  mediationMessagesEnabled))
            readIncident(),
          if (requestedAdmin && widget.relatedCases) readRelated(),
        ]).timeout(_readTimeout);
      }
      if (!current()) return;
      setState(() {
        error = null;
        role = nextRole!;
        accountStatus = nextStatus;
        offset = resolvedOffset;
        rows = useGroupedList ? nextRows : nextRows.take(pageSize).toList();
        totalCount = useGroupedList && nextRows.isNotEmpty
            ? nextRows.first['total_count'] as int
            : useGroupedList
            ? 0
            : resolvedOffset +
                  rows.length +
                  (nextRows.length > pageSize ? 1 : 0);
        totalDisputeCount = useGroupedList && nextRows.isNotEmpty
            ? nextRows.first['total_dispute_count'] as int
            : useGroupedList
            ? 0
            : totalCount;
        hasMore = useGroupedList
            ? resolvedOffset + nextRows.length < totalCount
            : nextRows.length > pageSize;
        detail = nextDetail;
        history = panelRows[0];
        evidence = panelRows[1];
        evidenceEvents = panelRows[2];
        incidentCase = incident.$1;
        incidentCaseError = incident.$2;
        relatedCaseRows = related.$1;
        relatedCasesError = related.$2;
      });
      _listenForChanges();
      if (_isAdminQueue) {
        _rememberQueueView();
        if (_restoreQueueOffset case final savedOffset?) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!current() || !_queueScroll.hasClients) return;
            _restoreQueueOffset = null;
            _queueScroll.jumpTo(
              savedOffset.clamp(0.0, _queueScroll.position.maxScrollExtent),
            );
          });
        }
      }
    } catch (failure) {
      if (current()) {
        final denied =
            workspaceAccessDenied(failure) ||
            failure is StateError ||
            failure is PostgrestException && failure.code == 'P0001';
        if (denied) _stopChanges();
        if (quietly && !denied && (rows.isNotEmpty || detail != null)) return;
        setState(() {
          rows = [];
          detail = null;
          history = [];
          evidence = [];
          evidenceEvents = [];
          incidentCase = null;
          relatedCaseRows = [];
          historicalClassificationResult = null;
          error = 'Unable to load disputes. Check your access and try again.';
        });
      }
    } finally {
      _loadInFlight = false;
      if (current()) setState(() => loading = false);
      final queued = _queuedReconcile;
      _queuedReconcile = null;
      if (mounted && (_reloadAfterLoad || queued != null)) {
        final quietly = !_reloadAfterLoad;
        _reloadAfterLoad = false;
        final refresh = _load(quietly: quietly);
        queued?.complete(refresh);
        unawaited(refresh);
      } else {
        queued?.complete();
      }
    }
  }

  bool _caseCurrent(String id, DisputeGateway source) =>
      mounted &&
      !_modalSessionEnded &&
      id == widget.disputeId &&
      identical(gateway, source);

  Future<T> _runCaseAction<T>(
    String id,
    DisputeGateway source,
    Future<T> Function() action,
  ) async {
    if (!_caseCurrent(id, source)) {
      throw StateError('Your session or dispute changed.');
    }
    final value = await action();
    if (!_caseCurrent(id, source)) {
      throw StateError('Your session or dispute changed.');
    }
    return value;
  }

  Future<void> _edit({String? action}) async {
    final activeGateway = gateway;
    final id = widget.disputeId;
    bool current() =>
        mounted &&
        !_modalSessionEnded &&
        identical(gateway, activeGateway) &&
        id == widget.disputeId;
    if (action == null) {
      final disputeId = await showDisputeSubmitDialog(
        context,
        gateway: activeGateway,
      );
      if (disputeId != null && mounted && current()) {
        await Future.wait<void>([
          showDisputeSubmissionSuccess(
            context,
            disputeId: disputeId,
            gateway: activeGateway,
            role: role,
          ),
          _reconcile(),
        ]);
      }
      return;
    }
    if (const {'resolve', 'reject'}.contains(action)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Resolve and Reject require Structured Finalization. No legacy terminal action was sent.',
            ),
          ),
        );
      }
      return;
    }
    if (id == null) return;
    final request = history.reversed
        .where((event) => event['action'] == 'request_information')
        .firstOrNull;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DisputeNoteDialog(
        action: action,
        informationRequest: request?['note'] as String?,
        save: (note) async {
          if (!current()) throw StateError('Your session or dispute changed.');
          await activeGateway.action(id, action, note);
          if (!current()) throw StateError('Your session or dispute changed.');
        },
      ),
    );
    if (saved == true && mounted && current()) {
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Dispute saved.')));
      await _reconcile();
    }
  }

  String _finalizationError(Object error) {
    if (error is PostgrestException &&
        const {'PGRST202', '42883'}.contains(error.code)) {
      return 'Structured finalization is unavailable on this database. Contact support.';
    }
    if (error is PostgrestException &&
        const {'42501', '28000'}.contains(error.code)) {
      return 'You are not authorized to finalize this dispute. Refresh and try again.';
    }
    return 'Unable to finalize this dispute. Check the finding and try again.';
  }

  String _incidentLinkError(Object error) {
    if (error is PostgrestException &&
        const {'42501', '28000'}.contains(error.code)) {
      return 'You are not authorized to link this dispute to an incident.';
    }
    return 'Unable to link this dispute. Check the incident and try again.';
  }

  Future<void> _finalize(String terminalAction) async {
    final id = widget.disputeId;
    final activeGateway = gateway;
    bool current() =>
        mounted &&
        !_modalSessionEnded &&
        id == widget.disputeId &&
        identical(gateway, activeGateway);
    if (id == null) return;
    var reason = '';
    DisputeFindingOutcome? outcome;
    var busy = false;
    String? dialogError;
    final allowedOutcomes = DisputeFindingOutcome.values
        .where((value) => terminalAction != 'reject' || value.allowedForReject)
        .toList(growable: false);
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => PopScope(
          canPop: !busy,
          child: AlertDialog(
            constraints: const BoxConstraints(maxWidth: 600, minWidth: 520),
            title: Text(
              terminalAction == 'reject'
                  ? 'Reject dispute with finding'
                  : 'Resolve dispute with finding',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<DisputeFindingOutcome>(
                    initialValue: outcome,
                    decoration: const InputDecoration(
                      labelText: 'Final outcome',
                    ),
                    items: [
                      for (final value in allowedOutcomes)
                        DropdownMenuItem(
                          value: value,
                          child: Text(value.label),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => update(() {
                            outcome = value;
                            dialogError = null;
                          }),
                  ),
                  const SizedBox(height: 12),
                  _DialogTextField(
                    enabled: !busy,
                    maxLines: 4,
                    maxLength: 2000,
                    labelText: 'Finding reason',
                    onChanged: (value) {
                      reason = value;
                      if (dialogError != null) update(() => dialogError = null);
                    },
                  ),
                  if (terminalAction == 'reject')
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Rejected cases may only be recorded as no violation or inconclusive.',
                      ),
                    ),
                  if (dialogError != null)
                    Text(
                      dialogError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('submit-dispute-finding'),
                onPressed: busy
                    ? null
                    : () async {
                        final selectedOutcome = outcome;
                        if (!current()) {
                          update(
                            () => dialogError = 'Your session or dispute changed. Close this dialog.',
                          );
                          return;
                        }
                        if (selectedOutcome == null || reason.trim().isEmpty) {
                          update(
                            () => dialogError =
                                'Select a final outcome and enter a reason.',
                          );
                          return;
                        }
                        update(() {
                          busy = true;
                          dialogError = null;
                        });
                        try {
                          await activeGateway.finalize(
                            id,
                            selectedOutcome,
                            reason,
                            terminalAction,
                          );
                          if (context.mounted) {
                            Navigator.pop(context, current());
                          }
                        } catch (error) {
                          if (context.mounted) {
                            update(() {
                              busy = false;
                              dialogError = _finalizationError(error);
                            });
                          }
                        }
                      },
                child: Text(
                  busy
                      ? 'Saving…'
                      : terminalAction == 'reject'
                      ? 'Reject dispute'
                      : 'Resolve dispute',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && mounted && current()) {
      widget.onChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            terminalAction == 'reject'
                ? 'Dispute rejected with a final finding.'
                : 'Dispute resolved with a final finding.',
          ),
        ),
      );
      await _reconcile();
    }
  }

  bool _incidentManagementLocked(Map<String, dynamic>? currentCase) {
    final status = detail?['status'] as String?;
    final incidentId = currentCase?['incident_id'] as String?;
    final effectiveOutcome = currentCase?['effective_outcome'] as String?;
    return const {'resolved', 'rejected'}.contains(status) &&
        incidentId != null &&
        incidentId.isNotEmpty &&
        effectiveOutcome != null &&
        effectiveOutcome.isNotEmpty;
  }

  Future<void> _refreshIncidentCase() async {
    final id = widget.disputeId;
    final source = gateway;
    if (incidentBusy || id == null) return;
    setState(() {
      incidentBusy = true;
      incidentCaseError = null;
    });
    try {
      final currentCase = await source.incidentCase(id);
      if (!_caseCurrent(id, source)) return;
      setState(() => incidentCase = currentCase);
    } catch (_) {
      if (_caseCurrent(id, source)) {
        setState(() => incidentCaseError = 'Unable to load the Incident Case.');
      }
    } finally {
      if (mounted) setState(() => incidentBusy = false);
    }
  }

  Future<void> _manageIncident() async {
    final id = widget.disputeId;
    final source = gateway;
    if (incidentBusy || id == null || _incidentManagementLocked(incidentCase)) {
      return;
    }
    setState(() => incidentBusy = true);
    try {
      final linkedIncidentId = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _IncidentLinkDialog(
          errorMessage: _incidentLinkError,
          onSave: (incidentId, reason) => _runCaseAction(
            id,
            source,
            () =>
                source.linkIncident(id, incidentId: incidentId, reason: reason),
          ),
        ),
      );
      if (linkedIncidentId == null || !_caseCurrent(id, source)) return;

      final verifiedCase = await source.incidentCase(id);
      if (!mounted || !_caseCurrent(id, source)) return;
      if (verifiedCase['incident_id'] != linkedIncidentId) {
        throw StateError('The incident link could not be verified.');
      }
      setState(() {
        incidentCase = verifiedCase;
        incidentCaseError = null;
      });
      widget.onChanged?.call();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Incident Case updated.')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_incidentLinkError(error))));
      }
    } finally {
      if (mounted) setState(() => incidentBusy = false);
    }
  }

  Future<void> _prepareStructuredFinalization(String action) async {
    final id = widget.disputeId;
    final source = gateway;
    if (terminalBusy || id == null || detail?['status'] != 'investigating') {
      return;
    }
    setState(() => terminalBusy = true);
    try {
      final currentCase = await source.incidentCase(id);
      if (!mounted || !_caseCurrent(id, source)) return;
      final currentIncidentId = currentCase['incident_id'] as String?;
      setState(() {
        incidentCase = currentCase;
        incidentCaseError = null;
      });
      if (currentIncidentId == null || currentIncidentId.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Link this Dispute from Incident Case before finalizing.',
            ),
          ),
        );
        return;
      }
      await _finalize(action);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_finalizationError(error))));
      }
    } finally {
      if (mounted) setState(() => terminalBusy = false);
    }
  }

  void _terminalAction(String action) {
    if (!widget.structuredFinalization) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Structured Finalization is disabled for this build. Resolve and Reject are unavailable.',
          ),
        ),
      );
      return;
    }
    _prepareStructuredFinalization(action);
  }

  Widget _incidentCaseSection() {
    final currentCase = incidentCase;
    final incidentId = currentCase?['incident_id'] as String?;
    final linked = incidentId != null && incidentId.isNotEmpty;
    final locked = _incidentManagementLocked(currentCase);

    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Incident Case',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            SelectableText(linked ? 'Incident ID: $incidentId' : 'Not linked'),
            if (incidentCaseError != null) ...[
              const SizedBox(height: 8),
              Text(
                incidentCaseError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(
                onPressed: incidentBusy ? null : _refreshIncidentCase,
                child: const Text('Retry Incident Case'),
              ),
            ],
            if (locked) ...[
              const SizedBox(height: 8),
              const Text(
                'This finalized case is read-only. Incident corrections require the separately reviewed Correction workflow.',
              ),
            ] else if (widget.admin) ...[
              if (detail?['status'] == 'investigating' && !linked) ...[
                const SizedBox(height: 8),
                const Text(
                  'Resolve and Reject are disabled until Incident Case linking is completed.',
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: incidentBusy ? null : _manageIncident,
                icon: const Icon(Icons.account_tree_outlined),
                label: Text(
                  incidentBusy ? 'Updating Incident…' : 'Manage Incident',
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Create a distinct Incident or enter an existing Incident UUID. Never group reports only because they share an Assignment.',
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _historicalClassificationError(Object error) {
    if (error is PostgrestException) {
      final message = error.message.toLowerCase();
      if (error.code == '23505' || message.contains('already classified')) {
        return 'This historical report is already classified.';
      }
      if (message.contains('pending incident appeal')) {
        return 'A pending Appeal must be reviewed before classification.';
      }
      if (message.contains('link the historical report')) {
        return 'Link this historical report to an Incident before classification.';
      }
      if (message.contains('outcome differs from this incident')) {
        return 'The selected outcome conflicts with the Incident finding. Review the Incident identity and outcome.';
      }
      if (const {'42501', '28000'}.contains(error.code)) {
        return 'You are not authorized to classify this historical report.';
      }
      if (error.code == '23514') {
        return 'This report is not currently eligible for historical classification.';
      }
    }
    return 'Unable to classify this historical report. Check the connection and try again.';
  }

  Future<void> _classifyHistoricalFinding() async {
    final id = widget.disputeId;
    final source = gateway;
    if (historicalClassificationBusy || id == null) return;
    final originalStatus = detail?['status'] as String?;
    if (!const {'resolved', 'rejected'}.contains(originalStatus)) return;
    setState(() => historicalClassificationBusy = true);
    try {
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _HistoricalFindingDialog(
          terminalStatus: originalStatus!,
          errorMessage: _historicalClassificationError,
          onSave: (outcome, reason) => _runCaseAction(
            id,
            source,
            () => source.classifyHistoricalFinding(id, outcome, reason),
          ),
        ),
      );
      if (result == null || !_caseCurrent(id, source)) return;
      if (result['preserved_status'] != originalStatus) {
        throw StateError('Historical classification changed terminal status.');
      }
      historicalClassificationResult = result;
      await _reconcile();
      if (!mounted || !_caseCurrent(id, source)) return;
      if (detail?['status'] != originalStatus) {
        throw StateError('Historical classification changed terminal status.');
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Historical finding recorded.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_historicalClassificationError(error))),
        );
      }
    } finally {
      if (mounted) setState(() => historicalClassificationBusy = false);
    }
  }

  Widget _historicalFindingSection() {
    final status = detail?['status'] as String?;
    final incidentId = incidentCase?['incident_id'] as String?;
    final linked = incidentId != null && incidentId.isNotEmpty;
    final appealPending = incidentCase?['appeal_pending'] == true;
    final result = historicalClassificationResult;
    final disabled =
        historicalClassificationBusy ||
        !linked ||
        appealPending ||
        result != null;

    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Historical Finding Review',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Record an evidence-based structured decision for this historical report. This does not change its resolved or rejected status and does not attest Trust Score coverage.',
            ),
            const SizedBox(height: 8),
            if (!linked)
              const Text(
                'No Incident is linked. Complete Incident Case linking first.',
              )
            else if (appealPending)
              const Text(
                'A pending Appeal must be reviewed before historical classification.',
              )
            else if (result != null)
              Text(
                'Recorded outcome: ${result['outcome']}. Preserved status: ${result['preserved_status']}.',
              )
            else
              Text(
                'Incident linked: $incidentId. Report-level eligibility will be validated by the server.',
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: disabled ? null : _classifyHistoricalFinding,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(
                historicalClassificationBusy
                    ? 'Reviewing…'
                    : 'Review Historical Finding',
              ),
            ),
            if (result == null && linked && !appealPending)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'An existing report decision or conflicting Incident finding will be rejected by the backend.',
                ),
              ),
            if (status != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Current terminal status: $status'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _refreshRelatedCases() async {
    if (relatedCasesBusy || widget.disputeId == null) return;
    setState(() {
      relatedCasesBusy = true;
      relatedCasesError = null;
    });
    try {
      final rows = await gateway.relatedCases(widget.disputeId!);
      if (!mounted) return;
      setState(() => relatedCaseRows = rows);
    } catch (error) {
      if (mounted) {
        setState(() => relatedCasesError = _relatedCaseReadError(error));
      }
    } finally {
      if (mounted) setState(() => relatedCasesBusy = false);
    }
  }

  String _relatedCaseError(Object error) {
    if (error is PostgrestException) {
      if (error.code == '23505') return 'These Incidents are already related.';
      if (error.code == '23514') {
        return 'The selected Incident is incompatible or belongs to another Related Case group.';
      }
      if (error.code == '42501') {
        return 'You are not authorized to manage every affected case.';
      }
    }
    return 'Unable to update Related Cases. Refresh and try again.';
  }

  String _relatedCaseReadError(Object error) {
    if (error is PostgrestException) {
      if (const {'42501', '28000'}.contains(error.code)) {
        return 'You are not authorized to view every case in this Related Group.';
      }
      if (error.code == 'PGRST202') {
        return 'Related cases are temporarily unavailable. Try again or contact support.';
      }
    }
    if (error is FormatException) {
      return 'Related Cases returned an incompatible response. Retry after verifying the backend version.';
    }
    return 'Unable to reach Related Cases. Check the connection and retry.';
  }

  Future<void> _addRelatedCase() async {
    final id = widget.disputeId;
    final source = gateway;
    if (relatedCasesBusy || id == null) return;
    setState(() => relatedCasesBusy = true);
    List<Map<String, dynamic>> candidates;
    try {
      candidates = await source.relatedCaseCandidates(id);
    } catch (error) {
      if (mounted) {
        setState(() => relatedCasesError = _relatedCaseReadError(error));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_relatedCaseReadError(error))));
      }
      if (mounted) setState(() => relatedCasesBusy = false);
      return;
    }
    if (!mounted || !_caseCurrent(id, source)) return;
    setState(() => relatedCasesBusy = false);
    final linked = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AddRelatedCaseDialog(
        candidates: candidates,
        errorMessage: _relatedCaseError,
        onSave: (incidentId, reason) => _runCaseAction(
          id,
          source,
          () => source.linkRelatedCase(
            id,
            targetIncidentId: incidentId,
            reason: reason,
          ),
        ),
      ),
    );
    if (linked == true && mounted && _caseCurrent(id, source)) {
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Related Case added.')));
      await _refreshRelatedCases();
    }
  }

  Future<void> _removeRelatedCase(Map<String, dynamic> related) async {
    final id = widget.disputeId;
    final source = gateway;
    if (relatedCasesBusy || id == null) return;
    final incidentId = related['incident_id'] as String?;
    if (incidentId == null || incidentId.isEmpty) return;
    final removed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RemoveRelatedCaseDialog(
        incidentId: incidentId,
        errorMessage: _relatedCaseError,
        onSave: (reason) => _runCaseAction(
          id,
          source,
          () => source.removeRelatedCase(
            id,
            targetIncidentId: incidentId,
            reason: reason,
          ),
        ),
      ),
    );
    if (removed == true && mounted && _caseCurrent(id, source)) {
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Related Case removed.')));
      await _refreshRelatedCases();
    }
  }

  Widget _relatedCasesSection() => Card.outlined(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Related Cases', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'Cross-category references only. Incident identity, findings and Trust Score evidence remain separate.',
          ),
          if (relatedCasesError != null) ...[
            const SizedBox(height: 8),
            Text(
              relatedCasesError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton(
              onPressed: relatedCasesBusy ? null : _refreshRelatedCases,
              child: const Text('Retry Related Cases'),
            ),
          ] else if (relatedCasesBusy) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LoadingProgress(label: 'Loading dispute options'),
            ),
          ] else if (relatedCaseRows.isEmpty) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('No related cases.'),
            ),
          ] else
            for (final related in relatedCaseRows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${related['category']} Incident'),
                subtitle: Text(
                  '${related['incident_id']}\nStatuses: ${_relatedStatuses(related['statuses'])}',
                ),
                isThreeLine: true,
                trailing: IconButton(
                  tooltip: 'Remove Related Case',
                  onPressed: relatedCasesBusy || relatedCasesError != null
                      ? null
                      : () => _removeRelatedCase(related),
                  icon: const Icon(Icons.link_off_outlined),
                ),
              ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: relatedCasesBusy || relatedCasesError != null
                ? null
                : _addRelatedCase,
            icon: const Icon(Icons.add_link_outlined),
            label: const Text('Add Related Case'),
          ),
        ],
      ),
    ),
  );

  String _relatedStatuses(Object? value) {
    if (value is List) {
      if (value.isEmpty) return 'None reported';
      return value.map((item) => '$item').join(', ');
    }
    return 'Unknown';
  }

  Future<void> _uploadEvidence() async {
    final id = widget.disputeId;
    final activeGateway = gateway;
    bool current() =>
        mounted &&
        !_modalSessionEnded &&
        id == widget.disputeId &&
        identical(gateway, activeGateway);
    if (evidenceBusy || id == null) return;
    const types = XTypeGroup(
      label: 'Dispute evidence',
      extensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      mimeTypes: ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'],
    );
    setState(() => evidenceBusy = true);
    try {
      final file = await openFile(acceptedTypeGroups: [types]);
      if (file == null || !current()) return;
      final bytes = await file.readAsBytes();
      if (!current()) return;
      await activeGateway.uploadEvidence(
        id,
        const Uuid().v4(),
        file.name,
        bytes,
      );
      if (!mounted || !current()) return;
      widget.onChanged?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Evidence submitted.')));
      await _reconcile();
    } on FormatException catch (exception) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(exception.message)));
      }
    } catch (_) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to submit evidence.')),
        );
      }
    } finally {
      if (mounted) setState(() => evidenceBusy = false);
    }
  }

  Future<void> _openEvidence(String path) async {
    try {
      final url = await gateway.evidenceUrl(path);
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw StateError('Unable to open evidence.');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to open this evidence.')),
        );
      }
    }
  }

  void _applyQueueFilters({
    bool filtersChanged = false,
    AdminDisputeSort? sort,
  }) {
    _queueSearchDebounce?.cancel();
    if (!mounted || _modalSessionEnded) return;
    final search = _searchController.text.trim();
    if (!filtersChanged &&
        search == _appliedSearch &&
        (sort == null || sort == _sort)) {
      return;
    }
    setState(() {
      _appliedSearch = search;
      _sort = sort ?? _sort;
      _queueCriteriaRevision++;
      offset = 0;
      _restoreQueueOffset = 0;
      loading = true;
      error = null;
    });
    if (_loadInFlight) {
      _reloadAfterLoad = true;
    } else {
      unawaited(_load());
    }
    _rememberQueueView();
  }

  void _queueSearchChanged(String _) {
    _queueSearchDebounce?.cancel();
    setState(() {});
    _queueSearchDebounce = Timer(
      const Duration(milliseconds: 300),
      _applyQueueFilters,
    );
  }

  void _clearQueueFilters() {
    categoryFilter = null;
    statusFilter = null;
    _applyQueueFilters(filtersChanged: true);
  }

  void _clearQueueSearch() {
    _searchController.clear();
    setState(() {});
    _applyQueueFilters();
  }

  Widget _queueFilter({
    required String label,
    required String? value,
    required String all,
    required Map<String, String> options,
    required ValueChanged<String?> onChanged,
  }) => SizedBox(
    width: 220,
    child: DropdownButtonFormField<String>(
      key: ValueKey((label, value)),
      initialValue: value ?? '',
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: '', child: Text(all)),
        for (final option in options.entries)
          DropdownMenuItem(
            value: option.key,
            child: Text(option.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        onChanged(value == '' ? null : value);
        _applyQueueFilters(filtersChanged: true);
      },
    ),
  );

  Widget _queueControls() => ExpandableFilterBar(
    search: TextField(
      controller: _searchController,
      textInputAction: TextInputAction.search,
      maxLength: 100,
      decoration: InputDecoration(
        labelText: widget.groupedList
            ? 'Search Dispute, Incident or Related Group ID'
            : 'Search dispute type, status or ID',
        counterText: '',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _searchController.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear dispute search',
                onPressed: _clearQueueSearch,
                icon: const Icon(Icons.clear),
              ),
      ),
      onChanged: _queueSearchChanged,
      onSubmitted: (_) => _applyQueueFilters(),
    ),
    activeCount: [
      categoryFilter,
      statusFilter,
    ].where((value) => value != null).length,
    onClear: categoryFilter != null || statusFilter != null
        ? _clearQueueFilters
        : null,
    filters: [
      _queueFilter(
        label: 'Dispute type',
        value: categoryFilter,
        all: 'All dispute types',
        options: const {
          'recruitment': 'Recruitment',
          'work': 'Work and attendance',
          'payment': 'Payment',
        },
        onChanged: (value) => categoryFilter = value,
      ),
      _queueFilter(
        label: 'Status',
        value: statusFilter,
        all: 'All statuses',
        options: {
          for (final status in const [
            'open',
            'investigating',
            'pending_information',
            'resolved',
            'rejected',
          ])
            status: disputeStatusLabel(status),
        },
        onChanged: (value) => statusFilter = value,
      ),
    ],
  );

  Widget _queueResultControls(String resultCount) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(resultCount, style: Theme.of(context).textTheme.bodySmall),
      Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: DropdownButtonFormField<AdminDisputeSort>(
              key: ValueKey(_sort),
              initialValue: _sort,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Sort by',
                isDense: true,
              ),
              items: [
                for (final sort in AdminDisputeSort.values)
                  DropdownMenuItem(value: sort, child: Text(sort.label)),
              ],
              onChanged: (sort) => _applyQueueFilters(sort: sort),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _adminQueue() {
    final filtered =
        _appliedSearch.isNotEmpty ||
        categoryFilter != null ||
        statusFilter != null;
    return ListView(
      key: const PageStorageKey('admin-dispute-queue-scroll'),
      controller: _queueScroll,
      children: [
        const PageHeading(
          title: 'Dispute queue',
          description: 'Review submitted cases and track their progress.',
        ),
        _queueControls(),
        const SizedBox(height: 8),
        _queueResultControls(
          loading
              ? 'Loading results…'
              : error != null
              ? 'Results unavailable'
              : widget.groupedList && rows.isNotEmpty
              ? 'Showing rows ${offset + 1}–${offset + rows.length} of '
                    '$totalCount · $totalDisputeCount disputes in results'
              : widget.groupedList
              ? '0 disputes in results'
              : '${rows.length} ${rows.length == 1 ? 'dispute' : 'disputes'} shown on this page',
        ),
        const SizedBox(height: 8),
        if (loading)
          const LoadingProgress(label: 'Loading disputes')
        else if (error != null)
          AdminQueueNotice(
            icon: Icons.error_outline,
            title: 'Unable to load disputes',
            description: error!,
            action: TextButton(onPressed: _load, child: const Text('Retry')),
          )
        else ...[
          if (rows.isEmpty)
            AdminQueueNotice(
              icon: Icons.inbox_outlined,
              title: filtered ? 'No matching disputes.' : 'No disputes found.',
              description: filtered
                  ? 'Clear the search and filters to see other cases.'
                  : 'Submitted disputes will appear here.',
              action: filtered
                  ? TextButton(
                      onPressed: () {
                        _searchController.clear();
                        _clearQueueFilters();
                      },
                      child: const Text('Reset search and filters'),
                    )
                  : null,
            )
          else ...[
            AdminDisputeQueueList(
              rows: rows,
              grouped: widget.groupedList,
              onOpen: _openDispute,
            ),
          ],
          if (offset > 0 || hasMore)
            ResponsivePagination(
              page: offset ~/ pageSize + 1,
              onPrevious: offset == 0 || _loadInFlight
                  ? null
                  : () {
                      offset -= pageSize;
                      unawaited(_load());
                    },
              onNext: !hasMore || _loadInFlight
                  ? null
                  : () {
                      offset += pageSize;
                      unawaited(_load());
                    },
            ),
        ],
      ],
    );
  }

  Future<void> _openDispute(Map<String, dynamic> row) async {
    if (_detailsOpen) return;
    final id = row['dispute_id'] as String;
    final activeGateway = gateway;
    var changed = false;
    _detailsOpen = true;
    try {
      await showDisputeDetailsModal(
        context,
        disputeId: id,
        gateway: activeGateway,
        role: role,
        admin: widget.admin,
        structuredFinalization: widget.structuredFinalization,
        relatedCases: widget.relatedCases,
        historicalClassification: widget.historicalClassification,
        groupedList: widget.groupedList,
        onChanged: () => changed = true,
        companyGateway: widget.companyGateway,
        userGateway: widget.userGateway,
      );
    } finally {
      _detailsOpen = false;
    }
    if (mounted && changed && identical(gateway, activeGateway)) {
      await _reconcile();
    }
  }

  Widget _disputeList() => Card.outlined(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final actionWidth =
            156.0 * scale.clamp(1.0, double.infinity).toDouble();
        final wide =
            constraints.maxWidth >= 780 * scale && constraints.maxWidth >= 780;
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                'Disputes on this page (${rows.length})',
                style: theme.textTheme.titleSmall,
              ),
            ),
            const Divider(height: 1),
            if (wide) ...[
              ColoredBox(
                color: theme.colorScheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: _disputeTableColumns(
                    actionWidth: actionWidth,
                    category: Text(
                      'Dispute type',
                      style: theme.textTheme.labelLarge,
                    ),
                    submitted: Text(
                      'Submitted',
                      style: theme.textTheme.labelLarge,
                    ),
                    status: Text('Status', style: theme.textTheme.labelLarge),
                    action: Text('Action', style: theme.textTheme.labelLarge),
                  ),
                ),
              ),
              const Divider(height: 1),
            ],
            for (final (index, row) in rows.indexed) ...[
              _disputeRow(row, wide: wide, actionWidth: actionWidth),
              if (index < rows.length - 1) const Divider(height: 1),
            ],
          ],
        );
      },
    ),
  );

  Widget _disputeTableColumns({
    required double actionWidth,
    required Widget category,
    required Widget submitted,
    required Widget status,
    required Widget action,
  }) => Row(
    children: [
      Expanded(flex: 4, child: category),
      const SizedBox(width: 16),
      Expanded(flex: 4, child: submitted),
      const SizedBox(width: 16),
      Expanded(
        flex: 3,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: status,
        ),
      ),
      const SizedBox(width: 12),
      SizedBox(
        width: actionWidth,
        child: Align(alignment: AlignmentDirectional.centerEnd, child: action),
      ),
    ],
  );

  Widget _disputeRow(
    Map<String, dynamic> row, {
    required bool wide,
    required double actionWidth,
  }) {
    final theme = Theme.of(context);
    final category = disputeCategoryLabel(row['category']);
    final submitted = disputeDateTime(row['created_at']);
    final badge = DisputeStatusBadge(row['status'] as String?);
    final action = TextButton.icon(
      onPressed: () => _openDispute(row),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: const Text('View dispute', maxLines: 1, softWrap: false),
    );
    final identity = Row(
      children: [
        Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.gavel_outlined,
            size: 21,
            color: theme.colorScheme.onSecondaryContainer,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(category, style: theme.textTheme.titleSmall)),
      ],
    );
    return InkWell(
      onTap: () => _openDispute(row),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: wide
            ? _disputeTableColumns(
                actionWidth: actionWidth,
                category: identity,
                submitted: Text(submitted, style: theme.textTheme.bodyMedium),
                status: badge,
                action: action,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  identity,
                  const SizedBox(height: 8),
                  Text(
                    'Submitted $submitted',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 4,
                    children: [badge, action],
                  ),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = detail?['status'] as String?;
    final terminal = status == 'resolved' || status == 'rejected';
    final decision = terminal
        ? history
              .where(
                (event) =>
                    event['new_status'] == status &&
                    const {'resolve', 'reject'}.contains(event['action']),
              )
              .firstOrNull
        : null;
    final currentIncidentId = incidentCase?['incident_id'] as String?;
    final tabbed = widget.admin && widget.embedded;
    final overview = !tabbed || _section == _CaseSection.overview;
    final investigation = !tabbed || _section == _CaseSection.investigation;
    final activity = !tabbed || _section == _CaseSection.evidence;
    final systemRecords = tabbed && _section == _CaseSection.systemRecords;
    final workerId = detail?['worker_id'];
    final companyId = detail?['company_id'];
    final production = gateway is SupabaseDisputeGateway;
    final showCompany =
        companyId is String &&
        companyId.isNotEmpty &&
        (production || widget.companyGateway != null);
    final showWorker =
        workerId is String &&
        workerId.isNotEmpty &&
        (production || widget.userGateway != null);
    final informationEvents = history.where(_isInformationEvent).toList();
    final latestInformationEvent = informationEvents.lastOrNull;
    final incidentLinked =
        currentIncidentId != null && currentIncidentId.isNotEmpty;
    final structuredFinalizationReady =
        widget.structuredFinalization && incidentLinked;
    final canAddEvidence =
        !widget.admin &&
        const {
          'open',
          'investigating',
          'pending_information',
        }.contains(status) &&
        (accountStatus == 'active' || status == 'pending_information');
    final caseHeading = PageHeading(
      title: disputeCategoryLabel(detail?['category']),
      description: 'Submitted ${disputeDateTime(detail?['created_at'])}',
      actions: [DisputeStatusBadge(status)],
    );
    final caseDescription = _DisputeSection(
      title: 'Submitted description',
      icon: Icons.description_outlined,
      child: Text('${detail?['description'] ?? ''}'),
    );
    final pageBody = Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: widget.disputeId == null ? 1360 : 1000,
        ),
        child: Padding(
          padding: ResponsiveLayout.pagePadding(context),
          child: _isAdminQueue
              ? _adminQueue()
              : loading
              ? _showPendingCaseHeader
                    ? ListView(
                        children: [
                          caseHeading,
                          const SizedBox(height: 16),
                          caseDescription,
                          const SizedBox(height: 16),
                          const LoadingStatus(
                            label: 'Loading case history and evidence',
                          ),
                        ],
                      )
                    : const LoadingStatus(label: 'Loading dispute details')
              : error != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error!),
                    if (!_modalSessionEnded)
                      TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                )
              : ListView(
                  children: [
                    if (widget.disputeId == null) ...[
                      PageHeading(
                        title: 'My Disputes',
                        description: 'Track submitted cases, review updates and provide requested information.',
                        actions: [
                          if (accountStatus == 'active')
                            FilledButton.icon(
                              onPressed: () => _edit(),
                              icon: const Icon(Icons.add),
                              label: const Text('Submit dispute'),
                            ),
                        ],
                      ),
                      if (rows.isEmpty)
                        const WorkspaceCard(
                          title: 'No disputes yet',
                          child: Text(
                            'Submitted disputes and their progress will appear here.',
                          ),
                        ),
                      if (rows.isNotEmpty) _disputeList(),
                      if (offset > 0 || hasMore)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: ResponsivePagination(
                            page: offset ~/ pageSize + 1,
                            onPrevious: offset == 0 || _loadInFlight
                                ? null
                                : () {
                                    offset -= pageSize;
                                    unawaited(_load());
                                  },
                            onNext: !hasMore || _loadInFlight
                                ? null
                                : () {
                                    offset += pageSize;
                                    unawaited(_load());
                                  },
                          ),
                        ),
                    ] else ...[
                      caseHeading,
                      if (tabbed) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final (section, label) in const [
                              (_CaseSection.overview, 'Overview'),
                              (_CaseSection.systemRecords, 'System records'),
                              (_CaseSection.evidence, 'Evidence & activity'),
                              (
                                _CaseSection.investigation,
                                'Investigation & resolution',
                              ),
                            ])
                              ChoiceChip(
                                label: Text(label),
                                selected: _section == section,
                                onSelected: (_) =>
                                    setState(() => _section = section),
                              ),
                          ],
                        ),
                      ],
                      if (!widget.embedded)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: () => context.go(root),
                            icon: const Icon(Icons.arrow_back),
                            label: const Text('All disputes'),
                          ),
                        ),
                      const SizedBox(height: 16),
                      if (systemRecords && detail != null)
                        DisputeSystemRecords(
                          key: ValueKey((widget.disputeId, _actor)),
                          disputeId: widget.disputeId!,
                          category: detail?['category'] as String?,
                          source: gateway is DisputeSystemRecordsSource
                              ? gateway as DisputeSystemRecordsSource
                              : null,
                          onEvidence: () =>
                              setState(() => _section = _CaseSection.evidence),
                          onMediation: mediationMessagesEnabled && production
                              ? () => setState(
                                  () => _section = _CaseSection.investigation,
                                )
                              : null,
                        ),
                      if (overview &&
                          widget.admin &&
                          (showCompany || showWorker)) ...[
                        _DisputeSection(
                          title: 'Involved parties',
                          icon: Icons.people_outline,
                          child: Wrap(
                            spacing: 12,
                            children: [
                              if (showCompany)
                                TextButton.icon(
                                  onPressed: () => showDialog<void>(
                                    context: context,
                                    builder: (_) => CompanyManagementPage(
                                      companyId: companyId,
                                      gateway: widget.companyGateway,
                                      dialogMode: true,
                                      readOnly: true,
                                    ),
                                  ),
                                  icon: const Icon(Icons.business_outlined),
                                  label: const Text('Open company profile'),
                                ),
                              if (showWorker)
                                TextButton.icon(
                                  onPressed: () => showDialog<void>(
                                    context: context,
                                    builder: (_) => UserAccountDetailsDialog(
                                      userId: workerId,
                                      gateway:
                                          widget.userGateway ??
                                          SupabaseUserManagementGateway(
                                            Supabase.instance.client,
                                          ),
                                      canManage: false,
                                      sectioned: true,
                                    ),
                                  ),
                                  icon: const Icon(Icons.person_outline),
                                  label: const Text('Open worker profile'),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (overview) ...[
                        _DisputeSection(
                          title: 'Case progress',
                          icon: Icons.route_outlined,
                          child: DisputeProgress(
                            status: status,
                            history: history,
                          ),
                        ),
                        const SizedBox(height: 16),
                        caseDescription,
                      ],
                      if (tabbed && investigation) ...[
                        const SizedBox(height: 16),
                        _DisputeSection(
                          title: 'Investigation status',
                          icon: Icons.route_outlined,
                          child: DisputeProgress(
                            status: status,
                            history: history,
                          ),
                        ),
                        if (latestInformationEvent != null) ...[
                          const SizedBox(height: 12),
                          _DisputeSection(
                            title: 'Latest information exchange',
                            icon: Icons.forum_outlined,
                            child: DisputeActivityTimeline(
                              events: [latestInformationEvent],
                            ),
                          ),
                        ],
                      ],
                      if (widget.admin &&
                          (overview || investigation) &&
                          const {'open', 'investigating'}.contains(status)) ...[
                        const SizedBox(height: 16),
                        _DisputeSection(
                          title: investigation && tabbed
                              ? 'Case actions'
                              : 'Administrative actions',
                          icon: Icons.rule_outlined,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (status == 'open')
                                FilledButton(
                                  onPressed: () => _edit(action: 'investigate'),
                                  child: const Text('Start investigation'),
                                ),
                              if (widget.admin &&
                                  status == 'investigating') ...[
                                OutlinedButton(
                                  onPressed: () =>
                                      _edit(action: 'request_information'),
                                  child: const Text('Request information'),
                                ),
                                if (tabbed &&
                                    investigation &&
                                    !mediationMessagesEnabled)
                                  const Text(
                                    'Dispute group chat is unavailable. Use Request information to record a question for the involved parties.',
                                  ),
                                if (widget.structuredFinalization) ...[
                                  FilledButton(
                                    onPressed:
                                        terminalBusy ||
                                            !structuredFinalizationReady
                                        ? null
                                        : () => _terminalAction('resolve'),
                                    child: const Text('Resolve'),
                                  ),
                                  OutlinedButton(
                                    onPressed:
                                        terminalBusy ||
                                            !structuredFinalizationReady
                                        ? null
                                        : () => _terminalAction('reject'),
                                    child: const Text('Reject'),
                                  ),
                                  if (!incidentLinked)
                                    Text(
                                      incidentCaseError ?? 'Link an Incident Case in Investigation & resolution before finalizing.',
                                    ),
                                  if (tabbed && overview && !incidentLinked)
                                    TextButton(
                                      onPressed: () => setState(
                                        () => _section =
                                            _CaseSection.investigation,
                                      ),
                                      child: const Text('Open Incident Case'),
                                    ),
                                ] else
                                  const Text(
                                    'Structured finalization is disabled in this build. Resolve and Reject are unavailable.',
                                  ),
                                if (terminalBusy)
                                  const Text('Checking incident…'),
                              ],
                            ],
                          ),
                        ),
                      ],
                      if (widget.admin &&
                          investigation &&
                          mediationMessagesEnabled &&
                          detail != null &&
                          widget.disputeId != null)
                        if (gateway case SupabaseDisputeGateway(:final client))
                          _DisputeSection(
                            title: 'Group mediation',
                            icon: Icons.forum_outlined,
                            child: DisputeMediationActions(
                              key: ValueKey((
                                actor: _actor,
                                dispute: widget.disputeId,
                                incident: currentIncidentId,
                                status: status,
                              )),
                              client: client,
                              disputeId: widget.disputeId!,
                            ),
                          ),
                      if (investigation &&
                          widget.admin &&
                          (widget.groupedList ||
                              widget.structuredFinalization)) ...[
                        const SizedBox(height: 16),
                        _incidentCaseSection(),
                        const SizedBox(height: 12),
                      ],
                      if (investigation &&
                          widget.admin &&
                          widget.historicalClassification &&
                          const {'resolved', 'rejected'}.contains(status)) ...[
                        const SizedBox(height: 4),
                        _historicalFindingSection(),
                        const SizedBox(height: 12),
                      ],
                      if (investigation &&
                          widget.admin &&
                          widget.relatedCases) ...[
                        const SizedBox(height: 4),
                        _relatedCasesSection(),
                        const SizedBox(height: 12),
                      ],
                      if (widget.admin &&
                          (overview || investigation) &&
                          status == 'pending_information')
                        const Text(
                          'An involved party must submit the requested information before this case returns to review.',
                        ),
                      if (!widget.admin && status == 'pending_information')
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FilledButton(
                            onPressed: () =>
                                _edit(action: 'respond_information'),
                            child: const Text('Submit information'),
                          ),
                        ),
                      if (activity) ...[
                        if (informationEvents.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _DisputeSection(
                            title: 'Requests for information',
                            icon: Icons.help_outline,
                            child: DisputeActivityTimeline(
                              events: informationEvents,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        _DisputeSection(
                          title: 'Supporting evidence',
                          icon: Icons.attach_file,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (evidence.isEmpty)
                                const Text('No evidence submitted.'),
                              for (final item in evidence)
                                OperationalRow(
                                  leading: Icon(
                                    item['mime_type'] == 'application/pdf'
                                        ? Icons.picture_as_pdf_outlined
                                        : Icons.image_outlined,
                                    size: 20,
                                  ),
                                  title: '${item['original_name']}',
                                  summary:
                                      '${_evidenceType(item['mime_type'])} · ${item['size_bytes']} bytes · ${disputeDateTime(item['submitted_at'])}',
                                  onOpen: () => _openEvidence(
                                    item['storage_path'] as String,
                                  ),
                                ),
                              if (canAddEvidence)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: TextButton.icon(
                                    onPressed: evidenceBusy
                                        ? null
                                        : _uploadEvidence,
                                    icon: const Icon(
                                      Icons.attach_file,
                                      size: 20,
                                    ),
                                    label: Text(
                                      evidenceBusy
                                          ? 'Uploading…'
                                          : 'Add evidence',
                                    ),
                                  ),
                                ),
                              if (evidenceEvents.isNotEmpty) ...[
                                const Divider(),
                                Text(
                                  'Evidence submission history',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 8),
                                DisputeActivityTimeline(
                                  events: evidenceEvents,
                                  evidence: true,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        _DisputeSection(
                          title: widget.admin
                              ? 'Investigation history'
                              : 'Dispute history',
                          icon: Icons.history,
                          child: DisputeActivityTimeline(
                            events: widget.admin
                                ? history
                                      .where(
                                        (event) =>
                                            !_isInformationEvent(event) &&
                                            !identical(event, decision),
                                      )
                                      .toList()
                                : history,
                          ),
                        ),
                      ],
                      if (investigation && terminal) ...[
                        const SizedBox(height: 16),
                        _DisputeSection(
                          title: 'Resolution details',
                          icon: Icons.gavel_outlined,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(disputeStatusLabel(status)),
                              if (decision?['created_at'] != null)
                                Text(disputeDateTime(decision!['created_at'])),
                              if (decision?['note'] case final String note
                                  when widget.admin && note.trim().isNotEmpty)
                                Text(note),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
        ),
      ),
    );
    if (widget.embedded) {
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(24, 8, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Dispute details',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close dispute details',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: pageBody),
            ],
          ),
        ),
      );
    }
    return AppWorkspace(
      title: widget.admin ? 'Dispute management' : 'My disputes',
      path: root,
      role: widget.admin ? 'administrator' : role,
      loadingLabel: loading && rows.isEmpty && detail == null
          ? (widget.disputeId == null
                ? 'Loading disputes'
                : 'Loading dispute details')
          : null,
      child: pageBody,
    );
  }
}

String _evidenceType(Object? mimeType) => switch (mimeType) {
  'application/pdf' => 'PDF',
  'image/jpeg' => 'JPEG',
  'image/png' => 'PNG',
  'image/webp' => 'WebP',
  _ => 'Attachment',
};

bool _isInformationEvent(Map<String, dynamic> event) => const {
  'request_information',
  'respond_information',
}.contains(event['action']);

class _DisputeSection extends StatelessWidget {
  const _DisputeSection({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card.outlined(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    ),
  );
}

class _IncidentLinkDialog extends StatefulWidget {
  const _IncidentLinkDialog({required this.onSave, required this.errorMessage});

  final Future<String> Function(String? incidentId, String reason) onSave;
  final String Function(Object error) errorMessage;

  @override
  State<_IncidentLinkDialog> createState() => _IncidentLinkDialogState();
}

class _IncidentLinkDialogState extends State<_IncidentLinkDialog> {
  String? _mode;
  String _incidentId = '';
  String _reason = '';
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    final existingIncident = _mode == 'existing';
    if (_mode == null ||
        _reason.trim().isEmpty ||
        (existingIncident && _incidentId.trim().isEmpty)) {
      setState(() {
        _error = 'Choose an incident option and complete the required fields.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final linkedIncidentId = await widget.onSave(
        existingIncident ? _incidentId.trim() : null,
        _reason.trim(),
      );
      if (mounted) Navigator.pop(context, linkedIncidentId);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = widget.errorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints(minWidth: 520, maxWidth: 600),
    title: const Text('Manage Incident Case'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Choose explicitly. Disputes must not be grouped only because they share an Assignment.',
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              selected: _mode == 'new',
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('Create New Incident'),
              subtitle: const Text(
                'Use for a distinct real-world event after reviewing the case.',
              ),
              onTap: _busy
                  ? null
                  : () => setState(() {
                      _mode = 'new';
                      _error = null;
                    }),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              selected: _mode == 'existing',
              leading: const Icon(Icons.link_outlined),
              title: const Text('Select Existing Incident'),
              subtitle: const Text(
                'Manual UUID entry is required; no authorized Incident directory is available.',
              ),
              onTap: _busy
                  ? null
                  : () => setState(() {
                      _mode = 'existing';
                      _error = null;
                    }),
            ),
          ),
          if (_mode == 'existing') ...[
            const SizedBox(height: 12),
            _DialogTextField(
              enabled: !_busy,
              maxLines: 1,
              maxLength: 36,
              labelText: 'Existing Incident UUID',
              onChanged: (value) => _incidentId = value,
            ),
          ],
          const SizedBox(height: 12),
          _DialogTextField(
            enabled: !_busy,
            maxLines: 4,
            maxLength: 2000,
            labelText: 'Link reason',
            onChanged: (value) => _reason = value,
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Saving…' : 'Save Incident Link'),
      ),
    ],
  );
}

class _HistoricalFindingDialog extends StatefulWidget {
  const _HistoricalFindingDialog({
    required this.terminalStatus,
    required this.onSave,
    required this.errorMessage,
  });

  final String terminalStatus;
  final Future<Map<String, dynamic>> Function(
    DisputeFindingOutcome outcome,
    String reason,
  )
  onSave;
  final String Function(Object error) errorMessage;

  @override
  State<_HistoricalFindingDialog> createState() =>
      _HistoricalFindingDialogState();
}

class _HistoricalFindingDialogState extends State<_HistoricalFindingDialog> {
  DisputeFindingOutcome? _outcome;
  String _reason = '';
  bool _busy = false;
  String? _error;

  Future<void> _confirmAndSave() async {
    if (_outcome == null || _reason.trim().isEmpty) {
      setState(() {
        _error = 'Select an outcome and provide an evidence-based reason.';
      });
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Confirm historical finding'),
        content: Text(
          'This writes a historical structured decision. The Dispute will remain ${widget.terminalStatus}, and Trust Score coverage will not be attested automatically.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm classification'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.onSave(_outcome!, _reason.trim());
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = widget.errorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints(minWidth: 520, maxWidth: 600),
    title: const Text('Review Historical Finding'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Choose the outcome supported by the reviewed evidence. A terminal status does not imply either party was at fault.',
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<DisputeFindingOutcome>(
            initialValue: _outcome,
            decoration: const InputDecoration(labelText: 'Historical outcome'),
            items: [
              for (final value in DisputeFindingOutcome.values)
                DropdownMenuItem(value: value, child: Text(value.label)),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _outcome = value;
                    _error = null;
                  }),
          ),
          const SizedBox(height: 12),
          _DialogTextField(
            enabled: !_busy,
            maxLines: 5,
            maxLength: 2000,
            labelText: 'Evidence-based reason',
            onChanged: (value) => _reason = value,
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _confirmAndSave,
        child: Text(_busy ? 'Saving…' : 'Continue'),
      ),
    ],
  );
}

class _AddRelatedCaseDialog extends StatefulWidget {
  const _AddRelatedCaseDialog({
    required this.candidates,
    required this.onSave,
    required this.errorMessage,
  });

  final List<Map<String, dynamic>> candidates;
  final Future<String> Function(String incidentId, String reason) onSave;
  final String Function(Object error) errorMessage;

  @override
  State<_AddRelatedCaseDialog> createState() => _AddRelatedCaseDialogState();
}

class _AddRelatedCaseDialogState extends State<_AddRelatedCaseDialog> {
  String? _incidentId;
  String _reason = '';
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (_incidentId == null || _reason.trim().isEmpty) {
      setState(() => _error = 'Select an Incident and provide a reason.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(_incidentId!, _reason.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = widget.errorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints(minWidth: 520, maxWidth: 600),
    title: const Text('Add Related Case'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.candidates.isEmpty)
            const Text(
              'No authorized compatible Incidents are available. Related Cases require the same Worker and Company.',
            )
          else
            DropdownButtonFormField<String>(
              initialValue: _incidentId,
              decoration: const InputDecoration(labelText: 'Related Incident'),
              items: [
                for (final candidate in widget.candidates)
                  DropdownMenuItem(
                    value: candidate['incident_id'] as String,
                    child: Text(
                      '${candidate['category']} · ${candidate['incident_id']}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _incidentId = value),
            ),
          const SizedBox(height: 12),
          _DialogTextField(
            enabled: !_busy && widget.candidates.isNotEmpty,
            maxLines: 4,
            maxLength: 2000,
            labelText: 'Relationship reason',
            onChanged: (value) => _reason = value,
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy || widget.candidates.isEmpty ? null : _save,
        child: Text(_busy ? 'Adding…' : 'Add Related Case'),
      ),
    ],
  );
}

class _RemoveRelatedCaseDialog extends StatefulWidget {
  const _RemoveRelatedCaseDialog({
    required this.incidentId,
    required this.onSave,
    required this.errorMessage,
  });

  final String incidentId;
  final Future<String> Function(String reason) onSave;
  final String Function(Object error) errorMessage;

  @override
  State<_RemoveRelatedCaseDialog> createState() =>
      _RemoveRelatedCaseDialogState();
}

class _RemoveRelatedCaseDialogState extends State<_RemoveRelatedCaseDialog> {
  String _reason = '';
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (_reason.trim().isEmpty) {
      setState(() => _error = 'Provide a reason for removing this relation.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(_reason.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = widget.errorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    constraints: const BoxConstraints(minWidth: 520, maxWidth: 600),
    title: const Text('Remove Related Case'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText('Incident ID: ${widget.incidentId}'),
          const SizedBox(height: 12),
          _DialogTextField(
            enabled: !_busy,
            maxLines: 4,
            maxLength: 2000,
            labelText: 'Removal reason',
            onChanged: (value) => _reason = value,
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Removing…' : 'Remove'),
      ),
    ],
  );
}

class _DisputeNoteDialog extends StatefulWidget {
  const _DisputeNoteDialog({
    required this.action,
    required this.save,
    this.informationRequest,
  });
  final String action;
  final Future<void> Function(String) save;
  final String? informationRequest;

  @override
  State<_DisputeNoteDialog> createState() => _DisputeNoteDialogState();
}

class _DisputeNoteDialogState extends State<_DisputeNoteDialog> {
  final _note = TextEditingController();
  bool _busy = false;
  String? _validationError, _serverError;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final note = _note.text.trim();
    if (widget.action != 'investigate' && note.isEmpty) {
      setState(() => _validationError = 'Enter the required information.');
      return;
    }
    if (note.runes.length > 2000) {
      setState(() => _validationError = 'Use 2,000 characters or fewer.');
      return;
    }
    setState(() {
      _busy = true;
      _validationError = _serverError = null;
    });
    try {
      await widget.save(note);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _serverError =
            error is StateError ||
                error is PostgrestException &&
                    const {'42501', '28000'}.contains(error.code)
            ? 'Access changed. Close this dialog and reopen the dispute.'
            : 'Could not save this action. Check the current dispute and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, label, submit) = switch (widget.action) {
      'investigate' => (
        'Start investigation',
        'Investigation note (optional)',
        'Start investigation',
      ),
      'request_information' => (
        'Request information',
        'Information needed',
        'Send request',
      ),
      _ => (
        'Submit requested information',
        'Your response',
        'Submit information',
      ),
    };
    final request = widget.informationRequest?.trim();
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 520,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.action == 'respond_information' &&
                  request != null &&
                  request.isNotEmpty) ...[
                Text(
                  'What was requested',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(request),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _note,
                enabled: !_busy,
                minLines: 3,
                maxLines: 6,
                maxLength: 2000,
                onChanged: (_) {
                  if (_validationError != null || _serverError != null) {
                    setState(() => _validationError = _serverError = null);
                  }
                },
                decoration: InputDecoration(
                  labelText: label,
                  errorText: _validationError,
                ),
              ),
              if (_serverError != null)
                Text(
                  _serverError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Saving…' : submit),
          ),
        ],
      ),
    );
  }
}

class _DialogTextField extends StatefulWidget {
  const _DialogTextField({
    required this.enabled,
    required this.maxLines,
    required this.maxLength,
    required this.labelText,
    required this.onChanged,
  });

  final bool enabled;
  final int maxLines;
  final int maxLength;
  final String labelText;
  final ValueChanged<String> onChanged;

  @override
  State<_DialogTextField> createState() => _DialogTextFieldState();
}

class _DialogTextFieldState extends State<_DialogTextField> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    enabled: widget.enabled,
    maxLines: widget.maxLines,
    maxLength: widget.maxLength,
    decoration: InputDecoration(labelText: widget.labelText),
    onChanged: widget.onChanged,
  );
}
