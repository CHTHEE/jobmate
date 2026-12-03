import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../evaluations/radar_chart.dart';
import '../evaluations/rating_display.dart';
import 'admin_activity_gateway.dart';
import 'admin_activity_sections.dart';
import 'admin_profile_image_gateway.dart';
import 'admin_record_presentation.dart';
import 'admin_scoring_gateway.dart';
import 'admin_trust_eligibility_gateway.dart';
import 'company_internal_trust_details.dart';
import 'company_details_dialog.dart';
import 'company_management_gateway.dart';
import 'user_account_details_dialog.dart';
import 'user_management_gateway.dart';

class CompanyManagementPage extends StatefulWidget {
  const CompanyManagementPage({
    super.key,
    this.companyId,
    this.gateway,
    this.scoringGateway,
    this.activityGateway,
    this.profileImageGateway,
    this.trustEligibilityGateway,
    this.scoringSessionSource,
    this.scoringEnabledForTesting,
    this.dialogMode = false,
    this.readOnly = false,
    this.onCompanyChanged,
  }) : assert(!dialogMode || companyId != null);
  final String? companyId;
  final bool dialogMode;
  final bool readOnly;
  final VoidCallback? onCompanyChanged;
  final CompanyManagementGateway? gateway;
  final AdminScoringGateway? scoringGateway;
  final AdminActivityGateway? activityGateway;
  final AdminProfileImageGateway? profileImageGateway;
  final AdminTrustEligibilityGateway? trustEligibilityGateway;
  final AdminScoringSessionSource? scoringSessionSource;

  /// Test-only override for the explicit compile-time feature switch.
  final bool? scoringEnabledForTesting;

  @override
  State<CompanyManagementPage> createState() => _CompanyManagementPageState();
}

class _CompanyManagementPageState extends State<CompanyManagementPage>
    with RefreshOnWorkspaceReturn<CompanyManagementPage> {
  static const _pageSize = adminCompanyDirectoryPageSize;
  final _searchController = TextEditingController();
  late final CompanyManagementGateway _gateway =
      widget.gateway ??
      SupabaseCompanyManagementGateway(Supabase.instance.client);
  List<Map<String, dynamic>> _companies = [], _history = [];
  Map<String, dynamic>? _company;
  final _listController = ScrollController();
  String? _selectedCompanyId;
  Timer? _searchDebounce;
  int _requestGeneration = 0;
  int _detailGeneration = 0;
  String _search = '';
  String? _verificationStatus;
  String? _restrictionStatus;
  int _filterRevision = 0;
  WorkspaceView? _view;
  Object? _visibleDirectoryKey;
  bool _directoryLoadFailed = false;
  bool _loading = false, _loadingMore = false, _detailsLoading = false;
  bool _detailsRefreshing = false;
  bool _busy = false, _hasMore = false;
  bool _canManageRestrictions = false;
  String? _error;
  String? _detailsError;
  AdminScoringGateway? _scoringGateway;
  AdminActivityGateway? _activityGateway;
  AdminProfileImageGateway? _profileImageGateway;
  AdminTrustEligibilityGateway? _trustEligibilityGateway;
  AdminScoringSessionSource? _scoringSessionSource;
  StreamSubscription<String?>? _scoringSessionSubscription;
  String? _scoringActorId;
  int _scoringGeneration = 0;
  bool _scoringLoading = false;
  bool _scoringSessionInvalid = false;
  AdminCompanyReputation? _companyReputation;
  String? _companyReputationError;
  AdminCompanyActivity? _companyActivity;
  Map<String, String?> _companyProfileImages = const {};
  AdminCompanyTrustScore? _companyTrust;
  List<AdminCompanyTrustAssessment> _companyTrustHistory = const [];
  int _activityGeneration = 0;
  int _trustGeneration = 0;
  bool _activityLoading = false;
  bool _trustLoading = false;
  bool _trustAccessDenied = false;
  bool _canAssessCompanyTrust = false;
  bool _trustAssessmentBusy = false;
  String? _activityError;
  String? _trustError;
  String? _trustHistoryError;

  bool get _scoringEnabled =>
      widget.scoringEnabledForTesting ?? adminScoringEnabled;
  bool get _sessionIsCurrent =>
      !_scoringSessionInvalid &&
      (_scoringSessionSource == null ||
          _scoringSessionSource!.currentUserId == _scoringActorId);

  @override
  void initState() {
    super.initState();
    _selectedCompanyId = widget.companyId;
    _view = widget.dialogMode ? null : WorkspaceViewScope.of(context);
    final previous = _view?.fields;
    if (previous is (String, String?, String?, String?)) {
      _search = _searchController.text = previous.$1;
      _verificationStatus = previous.$2;
      _restrictionStatus = previous.$3;
      _selectedCompanyId ??= previous.$4;
    }
    _detailsLoading = _selectedCompanyId != null;
    _listController.addListener(_onListScroll);
    _configureScoring();
    _load(reuseFresh: true);
  }

  @override
  void dispose() {
    _view?.fields = (
      _searchController.text.trim(),
      _verificationStatus,
      _restrictionStatus,
      _selectedCompanyId,
    );
    _searchDebounce?.cancel();
    _searchController.dispose();
    _listController
      ..removeListener(_onListScroll)
      ..dispose();
    _scoringGeneration++;
    unawaited(_scoringSessionSubscription?.cancel());
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CompanyManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.companyId != widget.companyId ||
        oldWidget.scoringGateway != widget.scoringGateway ||
        oldWidget.activityGateway != widget.activityGateway ||
        oldWidget.profileImageGateway != widget.profileImageGateway ||
        oldWidget.trustEligibilityGateway != widget.trustEligibilityGateway ||
        oldWidget.scoringSessionSource != widget.scoringSessionSource ||
        oldWidget.scoringEnabledForTesting != widget.scoringEnabledForTesting) {
      _clearCompanyScoring();
      _configureScoring();
      if (oldWidget.companyId == widget.companyId &&
          _scoringEnabled &&
          _selectedCompanyId != null) {
        unawaited(_loadCompanyReputation(_selectedCompanyId!));
        if (widget.companyId != null) {
          unawaited(_loadCompanyActivity(_selectedCompanyId!));
          unawaited(_loadCompanyTrust(_selectedCompanyId!));
        }
      }
    }
    if (oldWidget.companyId != widget.companyId) {
      _selectedCompanyId = widget.companyId;
      _load();
    }
  }

  void _configureScoring() {
    unawaited(_scoringSessionSubscription?.cancel());
    _scoringSessionSubscription = null;
    _scoringSessionInvalid = false;
    _scoringSessionSource = widget.scoringSessionSource;
    _scoringGateway = _scoringEnabled ? widget.scoringGateway : null;
    _activityGateway = _scoringEnabled ? widget.activityGateway : null;
    _profileImageGateway = _scoringEnabled ? widget.profileImageGateway : null;
    _trustEligibilityGateway = _scoringEnabled
        ? widget.trustEligibilityGateway
        : null;
    if (widget.gateway == null) {
      final client = Supabase.instance.client;
      _scoringSessionSource ??= SupabaseAdminScoringSessionSource(client);
      if (_scoringEnabled) {
        _scoringGateway ??= SupabaseAdminScoringGateway(client);
        _activityGateway ??= SupabaseAdminActivityGateway(client);
        _profileImageGateway ??= SupabaseAdminProfileImageGateway(client);
        _trustEligibilityGateway ??= SupabaseAdminTrustEligibilityGateway(
          client,
        );
      }
    }
    final session = _scoringSessionSource;
    _scoringActorId = session?.currentUserId;
    if (session == null) return;
    if (_scoringActorId == null) _scoringSessionInvalid = true;
    _scoringSessionSubscription = session.userIdChanges.listen((userId) {
      if (userId != _scoringActorId) _invalidateScoringSession();
    }, onError: (_, _) => _invalidateScoringSession());
  }

  void _clearCompanyScoring() {
    _scoringGeneration++;
    _scoringLoading = false;
    _companyReputation = null;
    _companyReputationError = null;
    _activityGeneration++;
    _trustGeneration++;
    _activityLoading = false;
    _trustLoading = false;
    _trustAccessDenied = false;
    _canAssessCompanyTrust = false;
    _trustAssessmentBusy = false;
    _companyActivity = null;
    _companyProfileImages = const {};
    _companyTrust = null;
    _companyTrustHistory = const [];
    _activityError = null;
    _trustError = null;
    _trustHistoryError = null;
  }

  void _invalidateScoringSession() {
    if (!mounted || _scoringSessionInvalid) return;
    _searchDebounce?.cancel();
    setState(() {
      _scoringSessionInvalid = true;
      _clearCompanyScoring();
      _requestGeneration++;
      _detailGeneration++;
      _companies = [];
      _company = null;
      _history = [];
      _selectedCompanyId = null;
      _canManageRestrictions = false;
      _hasMore = false;
      _loading = _loadingMore = _detailsLoading = false;
      _detailsRefreshing = false;
      _error = 'Reopen Company Management with your current account.';
    });
  }

  void _onListScroll() {
    if (!_listController.hasClients || _loading || _loadingMore || !_hasMore) {
      return;
    }
    if (_listController.position.extentAfter < 220) _loadMore();
  }

  Future<void> _load({
    bool reuseFresh = false,
    bool keepDetails = false,
  }) async {
    if (_scoringSessionInvalid) return;
    if (widget.companyId case final id?) {
      await _loadCompanyDetails(id);
      return;
    }
    final generation = ++_requestGeneration;
    final search = _search;
    final verification = _verificationStatus;
    final restriction = _restrictionStatus;
    final key = adminCompanyDirectoryKey(search, verification, restriction);
    final window =
        keepDetails &&
            _visibleDirectoryKey == key &&
            _companies.length > _pageSize
        ? _companies.length
        : _pageSize;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _directoryLoadFailed = false;
      _detailsLoading = _company == null && _selectedCompanyId != null;
      if (_visibleDirectoryKey != key) {
        _companies = [];
        _hasMore = false;
      }
    });
    try {
      Future<List<Map<String, dynamic>>> fetch() async {
        final rows = <Map<String, dynamic>>[];
        while (rows.length <= window) {
          final limit = (window + 1 - rows.length).clamp(1, 101);
          final batch = await _gateway
              .list(
                limit: limit,
                offset: rows.length,
                search: search,
                verificationStatus: verification,
                restrictionStatus: restriction,
              )
              .timeout(const Duration(seconds: 20));
          rows.addAll(batch);
          if (batch.length < limit ||
              !mounted ||
              generation != _requestGeneration) {
            break;
          }
        }
        return rows;
      }

      final client = widget.gateway == null && window == _pageSize
          ? Supabase.instance.client
          : null;
      final memory = client == null ? null : workspaceSession(client);
      if (reuseFresh &&
          client != null &&
          memory?.peek<List<Map<String, dynamic>>>(key) != null) {
        if (!await verifyWorkspaceRole(client, 'administrator')) {
          throw const AuthException('Administrator access required.');
        }
        if (!mounted ||
            generation != _requestGeneration ||
            !_sessionIsCurrent) {
          return;
        }
        // A mutation may have invalidated the entry during the access check.
        if (memory?.peek<List<Map<String, dynamic>>>(key) case final cached?) {
          setState(() {
            _visibleDirectoryKey = key;
            _companies = cached.take(_pageSize).toList();
            _hasMore = cached.length > _pageSize;
          });
        }
      }
      final rows = memory == null
          ? await fetch()
          : await memory.read(
              key,
              fetch,
              freshFor: reuseFresh ? workspaceFreshness : Duration.zero,
            );
      if (!mounted || generation != _requestGeneration) return;
      final companies = rows.take(window).toList();
      final requested = _selectedCompanyId;
      final selected =
          requested ??
          (companies.isEmpty
              ? null
              : companies.first['company_id']?.toString());
      final preserveDetails =
          keepDetails &&
          requested == selected &&
          selected != null &&
          _company != null;
      setState(() {
        _visibleDirectoryKey = key;
        _companies = companies;
        _hasMore = rows.length > window;
        _selectedCompanyId = selected;
        if (!preserveDetails) {
          _company = null;
          _history = [];
          _clearCompanyScoring();
          _detailsError = null;
          _detailsLoading = selected != null;
        }
      });
      if (selected != null) {
        unawaited(_loadCompanyDetails(selected, silent: preserveDetails));
      }
    } catch (error) {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _directoryLoadFailed = true;
          if (workspaceAccessDenied(error) || error is StateError) {
            _companies = [];
            _hasMore = false;
            _company = null;
            _history = [];
            _selectedCompanyId = null;
            _clearCompanyScoring();
          }
          _error = 'We could not load company information. Please try again.';
          if (!_detailsRefreshing) {
            _detailsLoading = false;
            if (_selectedCompanyId != null && _company == null) {
              _detailsError =
                  'We could not load company details. Please try again.';
            }
          }
        });
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Duration? get workspaceRefreshInterval =>
      widget.gateway == null ? workspaceFreshness : null;

  @override
  void refreshOnReturn() {
    if (widget.gateway != null ||
        _busy ||
        _trustAssessmentBusy ||
        _loading ||
        _loadingMore ||
        _detailsRefreshing ||
        (_searchDebounce?.isActive ?? false)) {
      return;
    }
    if (widget.companyId == null) {
      unawaited(_load(keepDetails: true));
    } else if (_selectedCompanyId case final id?) {
      unawaited(_loadCompanyDetails(id, silent: _company != null));
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final generation = _requestGeneration;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final rows = await _gateway
          .list(
            limit: _pageSize + 1,
            offset: _companies.length,
            search: _search,
            verificationStatus: _verificationStatus,
            restrictionStatus: _restrictionStatus,
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        final seen = _companies.map((item) => item['company_id']).toSet();
        _companies.addAll(
          rows
              .take(_pageSize)
              .where((item) => !seen.contains(item['company_id'])),
        );
        _hasMore = rows.length > _pageSize;
      });
    } catch (_) {
      if (mounted && generation == _requestGeneration) {
        setState(
          () => _error = 'We could not load more companies. Please retry.',
        );
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _requestGeneration++;
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _search = value.trim();
        if (widget.companyId == null) _selectedCompanyId = null;
      });
      _load();
    });
  }

  Future<void> _applyFilters(String? verification, String? restriction) async {
    setState(() {
      _verificationStatus = verification;
      _restrictionStatus = restriction;
      _filterRevision++;
      if (widget.companyId == null) _selectedCompanyId = null;
    });
    await _load();
  }

  Future<void> _loadCompanyDetails(
    String companyId, {
    bool silent = false,
  }) async {
    if (_scoringSessionInvalid) return;
    final fullDetails = widget.companyId != null;
    final generation = ++_detailGeneration;
    var protectedReadDenied = false;
    bool isCurrent() =>
        mounted &&
        generation == _detailGeneration &&
        !_scoringSessionInvalid &&
        _selectedCompanyId == companyId &&
        (_scoringSessionSource == null ||
            _scoringSessionSource!.currentUserId == _scoringActorId);
    void discardDetails() {
      _company = null;
      _history = [];
      _canManageRestrictions = false;
      _clearCompanyScoring();
    }

    const timeout = Duration(seconds: 20);
    Future<T> loadProtected<T>(Future<T> Function() fetch) async {
      try {
        return await fetch().timeout(timeout);
      } catch (error) {
        if (isCurrent() &&
            (workspaceAccessDenied(error) || error is StateError)) {
          // Clear any displayed record immediately, even if the other read
          // is still pending.
          protectedReadDenied = true;
          setState(discardDetails);
        }
        rethrow;
      }
    }

    setState(() {
      _detailsRefreshing = true;
      _detailsLoading = !silent;
      _detailsError = null;
      if (!silent) {
        _company = null;
        _canManageRestrictions = false;
        _history = [];
        _clearCompanyScoring();
      }
    });
    try {
      final canManage =
          fullDetails &&
          !widget.readOnly &&
          await _gateway.canManageRestrictions().timeout(
            const Duration(seconds: 10),
            onTimeout: () => false,
          );
      if (!isCurrent()) return;
      if (!canManage && silent && _canManageRestrictions) {
        setState(discardDetails);
      }
      Future<void> readCompany() async {
        final company = await loadProtected(
          () => canManage
              ? _gateway.managementDetails(companyId)
              : _gateway.details(companyId),
        );
        if (!isCurrent() || protectedReadDenied) return;
        setState(() {
          _company = company;
          _canManageRestrictions = canManage;
          _detailsLoading = false;
        });
        if (_scoringEnabled && (!silent || _companyReputation == null)) {
          unawaited(_loadCompanyReputation(companyId));
        }
        if (_scoringEnabled && fullDetails && !silent) {
          unawaited(_loadCompanyActivity(companyId));
        }
        if (fullDetails && _scoringEnabled) {
          unawaited(_loadCompanyTrust(companyId, silent: silent));
        }
      }

      Future<void> readHistory() async {
        try {
          final history = await loadProtected(
            () => _gateway.history(companyId),
          );
          if (isCurrent() && !protectedReadDenied) {
            setState(() => _history = history);
          }
        } catch (error) {
          if (workspaceAccessDenied(error) || error is StateError) rethrow;
          if (isCurrent()) {
            setState(
              () => _detailsError =
                  'Restriction history is unavailable. Please retry.',
            );
          }
        }
      }

      await Future.wait<void>([
        readCompany(),
        if (canManage) readHistory(),
      ], eagerError: true);
    } catch (error) {
      if (isCurrent()) {
        setState(() {
          if (!silent || workspaceAccessDenied(error) || error is StateError) {
            discardDetails();
          }
          _detailsError = 'We could not load company details. Please retry.';
        });
      }
    } finally {
      if (mounted && generation == _detailGeneration) {
        setState(() {
          _detailsRefreshing = false;
          if (isCurrent()) _detailsLoading = false;
        });
      }
    }
  }

  void _selectCompany(Map<String, dynamic> item) {
    final id = item['company_id']?.toString();
    if (id == null || id.isEmpty || id == _selectedCompanyId) return;
    setState(() {
      _selectedCompanyId = id;
      _company = null;
      _history = [];
      _clearCompanyScoring();
      _detailsError = null;
    });
    _loadCompanyDetails(id);
  }

  Future<void> _loadCompanyReputation(String companyId) async {
    final gateway = _scoringGateway;
    if (gateway == null || _scoringSessionInvalid) return;
    final generation = ++_scoringGeneration;
    final actorId = _scoringActorId;
    setState(() {
      _scoringLoading = true;
      _companyReputation = null;
      _companyReputationError = null;
    });
    AdminCompanyReputation? score;
    String? error;
    try {
      score = await gateway.companyReputation(companyId);
    } on AdminReputationAccessDenied catch (denial) {
      error = denial.targetUnavailable
          ? 'Company Reputation is unavailable for this company.'
          : 'You do not have permission to view Company Reputation.';
    } on FormatException {
      error = 'Company Reputation returned an invalid response.';
    } on StateError {
      error = 'Company Reputation was cleared because the administrator account changed.';
    } catch (_) {
      error = 'Company Reputation is unavailable.';
    }
    if (!mounted ||
        generation != _scoringGeneration ||
        _scoringSessionInvalid ||
        _selectedCompanyId != companyId ||
        (_scoringSessionSource != null &&
            (_scoringSessionSource!.currentUserId == null ||
                _scoringSessionSource!.currentUserId != actorId))) {
      return;
    }
    setState(() {
      _scoringLoading = false;
      _companyReputation = score;
      _companyReputationError = error;
    });
  }

  Future<void> _loadCompanyActivity(String companyId) async {
    final gateway = _activityGateway;
    if (gateway == null || _scoringSessionInvalid) return;
    final generation = ++_activityGeneration;
    setState(() {
      _activityLoading = true;
      _companyActivity = null;
      _companyProfileImages = const {};
      _activityError = null;
    });
    try {
      final activity = await gateway.companyActivity(companyId);
      var profileImages = const <String, String?>{};
      final profileImageGateway = _profileImageGateway;
      if (profileImageGateway != null) {
        try {
          profileImages = await profileImageGateway.profileImages([
            ...activity.members.map((row) => row['user_id']?.toString() ?? ''),
            ...activity.workforce.map(
              (row) => row['worker_id']?.toString() ?? '',
            ),
          ]);
        } catch (_) {
          // Company activity remains available with safe initial fallbacks.
        }
      }
      if (!mounted ||
          generation != _activityGeneration ||
          _selectedCompanyId != companyId ||
          !_sessionIsCurrent) {
        return;
      }
      setState(() {
        _companyActivity = activity;
        _companyProfileImages = profileImages;
      });
    } catch (_) {
      if (mounted &&
          generation == _activityGeneration &&
          _selectedCompanyId == companyId &&
          _sessionIsCurrent) {
        setState(() {
          _activityError = 'Extended company activity is unavailable until its read contract is deployed.';
        });
      }
    } finally {
      if (mounted &&
          generation == _activityGeneration &&
          _selectedCompanyId == companyId) {
        setState(() => _activityLoading = false);
      }
    }
  }

  Future<void> _loadCompanyTrust(
    String companyId, {
    bool silent = false,
  }) async {
    final gateway = _trustEligibilityGateway;
    if (gateway == null ||
        _scoringSessionInvalid ||
        (_trustLoading && silent)) {
      return;
    }
    final generation = ++_trustGeneration;
    setState(() {
      _trustLoading = true;
      _trustAccessDenied = false;
      if (!silent) {
        _canAssessCompanyTrust = false;
        _companyTrust = null;
        _companyTrustHistory = const [];
      }
      _trustError = null;
      _trustHistoryError = null;
    });
    try {
      final trust = await gateway.companyTrust(companyId);
      if (!mounted ||
          generation != _trustGeneration ||
          _selectedCompanyId != companyId ||
          !_sessionIsCurrent) {
        return;
      }
      List<AdminCompanyTrustAssessment> history = const [];
      String? historyError;
      try {
        history = await gateway.companyTrustHistory(companyId);
      } catch (_) {
        historyError = 'Assessment history is temporarily unavailable.';
      }
      if (!mounted ||
          generation != _trustGeneration ||
          _selectedCompanyId != companyId ||
          !_sessionIsCurrent) {
        return;
      }
      var canAssess = false;
      try {
        if (!widget.readOnly) canAssess = await gateway.canAssessCompanyTrust();
      } catch (_) {
        // The assessment control stays hidden unless caller authority is
        // positively confirmed by the existing caller-scoped backend RPC.
      }
      if (!mounted ||
          generation != _trustGeneration ||
          _selectedCompanyId != companyId ||
          !_sessionIsCurrent) {
        return;
      }
      setState(() {
        _companyTrust = trust;
        _companyTrustHistory = history;
        _trustHistoryError = historyError;
        _canAssessCompanyTrust = canAssess;
      });
    } catch (error) {
      if (mounted &&
          generation == _trustGeneration &&
          _selectedCompanyId == companyId &&
          _sessionIsCurrent) {
        setState(() {
          if (workspaceAccessDenied(error)) {
            _trustAccessDenied = true;
            _canAssessCompanyTrust = false;
            _companyTrust = null;
            _companyTrustHistory = const [];
          } else {
            _trustError = 'Company Internal Trust is temporarily unavailable.';
          }
        });
      }
    } finally {
      if (mounted &&
          generation == _trustGeneration &&
          _selectedCompanyId == companyId) {
        setState(() => _trustLoading = false);
      }
    }
  }

  Future<void> _assessCompanyTrust() async {
    final companyId = _selectedCompanyId;
    final gateway = _trustEligibilityGateway;
    if (companyId == null ||
        gateway == null ||
        !_canReassessTrust ||
        !_sessionIsCurrent) {
      return;
    }
    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CompanyTrustAssessmentReasonDialog(),
    );
    if (reason == null ||
        !mounted ||
        companyId != _selectedCompanyId ||
        !_canReassessTrust ||
        !_sessionIsCurrent) {
      return;
    }
    setState(() {
      _trustAssessmentBusy = true;
      _trustError = null;
    });
    try {
      final assessmentId = await gateway.assessCompanyTrust(companyId, reason);
      if (!mounted || companyId != _selectedCompanyId || !_sessionIsCurrent) {
        return;
      }
      widget.onCompanyChanged?.call();
      final unchanged = assessmentId == _companyTrust?.assessmentId;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            unchanged
                ? 'Current evidence was already assessed.'
                : 'Trust reassessment complete.',
          ),
        ),
      );
      await _loadCompanyTrust(companyId);
    } on PostgrestException catch (error) {
      if (mounted && companyId == _selectedCompanyId && _sessionIsCurrent) {
        setState(() {
          _trustError = switch (error.code) {
            '42501' => 'The assessment was denied. Check Superadmin access and company conflict restrictions.',
            '55000' => 'The assessment was not recorded because evidence is pending authoritative review.',
            _ =>
              'The assessment was not confirmed. Refresh before trying again.',
          };
        });
      }
    } catch (_) {
      if (mounted && companyId == _selectedCompanyId && _sessionIsCurrent) {
        setState(() {
          _trustError =
              'The assessment was not confirmed. Refresh before trying again.';
        });
      }
    } finally {
      if (mounted) setState(() => _trustAssessmentBusy = false);
    }
  }

  Future<void> _changeRestriction() async {
    final company = _company;
    final companyId = _selectedCompanyId;
    if (company == null ||
        companyId == null ||
        _busy ||
        !_canManageRestrictions) {
      return;
    }
    final restricted = company['restriction_status'] == 'restricted';
    final action = restricted ? 'restore' : 'restrict';
    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _RestrictionReasonDialog(action: action),
    );
    if (reason == null ||
        !mounted ||
        !identical(company, _company) ||
        !_sessionIsCurrent ||
        !_canManageRestrictions) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _gateway.setRestriction(companyId, action, reason);
      if (!mounted || !_sessionIsCurrent) return;
      widget.onCompanyChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            restricted ? 'Company restored.' : 'Company restricted.',
          ),
        ),
      );
      await _loadCompanyDetails(companyId, silent: true);
    } catch (_) {
      if (mounted && _sessionIsCurrent) {
        setState(
          () => _detailsError = 'The Company action was not confirmed. Reload and check its current status.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _value(Object? value) => value?.toString().trim().isNotEmpty == true
      ? value.toString()
      : 'Not provided';

  Widget _companyListRow(Map<String, dynamic> item, {required bool split}) {
    final id = item['company_id']?.toString();
    final count = item['member_count'];
    final memberSummary = count == null
        ? 'Member count unavailable'
        : '$count ${count.toString() == '1' ? 'member' : 'members'}';
    return OperationalRow(
      title: _value(item['company_name']),
      summary: '${_status(item['verification_status'])} · $memberSummary',
      leading: AdminRecordAvatar(name: _value(item['company_name'])),
      status: OperationalStatus(
        _status(item['restriction_status']),
        item['restriction_status'],
      ),
      selected: split && id == _selectedCompanyId,
      onOpen: id == null || id.isEmpty
          ? null
          : () {
              if (split || GoRouter.maybeOf(context) == null) {
                _selectCompany(item);
              } else {
                context.push<void>(
                  '${AppRoutes.adminCompanies}/${Uri.encodeComponent(id)}',
                );
              }
            },
    );
  }

  Widget _directory() => LayoutBuilder(
    builder: (context, constraints) => ResponsiveContent(
      maxWidth: double.infinity,
      child: SingleChildScrollView(
        child: SizedBox(
          height: constraints.maxHeight.clamp(610.0, double.infinity),
          child: Padding(
            padding: ResponsiveLayout.pagePadding(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PageHeading(
                  title: 'Company management',
                  description:
                      'Browse company profiles and administrative status.',
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, panes) {
                      final scale =
                          MediaQuery.textScalerOf(context).scale(14) / 14;
                      final split = panes.maxWidth >= 760 * scale;
                      final list = Card.outlined(
                        key: const PageStorageKey('admin-company-scroll'),
                        child: ListView(
                          key: const ValueKey('admin-company-list'),
                          controller: _listController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Companies (${_companies.length})',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                              child: ExpandableFilterBar(
                                search: TextField(
                                  controller: _searchController,
                                  onChanged: _onSearchChanged,
                                  decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: 'Search company name',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                                activeCount: [
                                  _verificationStatus,
                                  _restrictionStatus,
                                ].where((value) => value != null).length,
                                onClear: () => _applyFilters(null, null),
                                filters: [
                                  _CompanyDirectoryFilters(
                                    key: ValueKey(_filterRevision),
                                    verificationStatus: _verificationStatus,
                                    restrictionStatus: _restrictionStatus,
                                    onApply: _applyFilters,
                                  ),
                                ],
                              ),
                            ),
                            const Divider(height: 1),
                            if (_companies.isEmpty && _loading)
                              const Padding(
                                padding: EdgeInsets.all(16),
                                child: LoadingStatus(
                                  label: 'Loading companies',
                                ),
                              )
                            else if (_companies.isEmpty && _error == null)
                              const Padding(
                                padding: EdgeInsets.all(16),
                                child: Center(
                                  child: Text('No companies found.'),
                                ),
                              )
                            else ...[
                              for (final item in _companies) ...[
                                _companyListRow(item, split: split),
                                const Divider(height: 1),
                              ],
                              if (_error != null)
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    children: [
                                      Text(
                                        _error!,
                                        textAlign: TextAlign.center,
                                      ),
                                      TextButton(
                                        onPressed:
                                            _loadingMore || !_sessionIsCurrent
                                            ? null
                                            : _directoryLoadFailed
                                            ? _load
                                            : _loadMore,
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                )
                              else if (_loadingMore)
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: LoadingIndicator(
                                        compact: true,
                                        label: 'Loading more companies',
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      );
                      final detail = Card.outlined(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Padding(
                              padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
                              child: Text('Company details'),
                            ),
                            const Divider(height: 1),
                            Expanded(
                              child: _detailsLoading
                                  ? const LoadingStatus(
                                      label: 'Loading company details',
                                    )
                                  : _companySummary(),
                            ),
                          ],
                        ),
                      );
                      if (!split) {
                        if (GoRouter.maybeOf(context) != null) return list;
                        return Column(
                          children: [
                            Expanded(flex: 5, child: list),
                            const SizedBox(height: 12),
                            Expanded(flex: 6, child: detail),
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 5, child: list),
                          const SizedBox(width: 12),
                          Expanded(flex: 6, child: detail),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _errorPanel({bool details = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      children: [
        Text(
          (details ? _detailsError : _error)!,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        TextButton(
          onPressed: details
              ? (_detailsLoading || _selectedCompanyId == null
                    ? null
                    : () => _loadCompanyDetails(
                        _selectedCompanyId!,
                        silent: _company != null,
                      ))
              : (_loading ? null : _load),
          child: const Text('Retry'),
        ),
      ],
    ),
  );

  Widget _emptyCompanyDetails() {
    if (_selectedCompanyId == null) {
      return const Center(child: Text('Select a company to view its details.'));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _detailsError ?? 'Company details are unavailable.',
              textAlign: TextAlign.center,
            ),
            TextButton(
              onPressed: _detailsLoading || _selectedCompanyId == null
                  ? null
                  : () => _loadCompanyDetails(_selectedCompanyId!),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _companyOverview(Map<String, dynamic> item) => Card.outlined(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Overview', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _info('Operational status', _status(item['restriction_status'])),
          _info('Verification status', _status(item['verification_status'])),
          _info('Description', _value(item['company_description'])),
          _info('Industry', _value(item['industry'])),
          _info('Location', _value(item['location'])),
          _info('Created', _date(item['created_at'])),
        ],
      ),
    ),
  );

  List<Widget> _companyMembers(Map<String, dynamic> item) {
    final members = (item['members'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    return [
      if (!_scoringEnabled || _companyActivity == null) ...[
        const SizedBox(height: 16),
        Text(
          'Company accounts (${members.length})',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        const Text(
          'These are recorded company account associations, not hired workers.',
        ),
        const SizedBox(height: 8),
        if (members.isEmpty) const Text('No memberships are recorded.'),
        for (final member in members)
          _companyAccount(member, item['created_by']),
      ],
    ];
  }

  List<Widget> _companyAdministration(Map<String, dynamic> item) {
    final restricted = item['restriction_status'] == 'restricted';
    return [
      const SizedBox(height: 24),
      Text(
        'Administrative status',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      Text('Company verification · ${_status(item['verification_status'])}'),
      Text('Operational status · ${_status(item['restriction_status'])}'),
      if (_canManageRestrictions) ...[
        if (restricted)
          _info('Restriction reason', _value(item['restriction_reason'])),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: _busy ? null : _changeRestriction,
            icon: Icon(restricted ? Icons.lock_open : Icons.block),
            label: Text(
              _busy
                  ? 'Saving…'
                  : restricted
                  ? 'Restore company'
                  : 'Restrict company',
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Restriction history and Admin audit',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        if (_history.isEmpty)
          const Text('No restriction actions have been recorded.'),
        for (final row in _history)
          OperationalHistoryItem(
            title: '${_status(row['action'])} · ${_date(row['performed_at'])}',
            fields: [
              ('Reason', _value(row['reason'])),
              ('Administrator', _value(row['actor_name'])),
            ],
          ),
      ],
    ];
  }

  Widget _details() {
    final item = _company;
    if (item == null) return _emptyCompanyDetails();
    return ListView(
      key: const ValueKey('company-details-scroll'),
      padding: const EdgeInsets.all(20),
      children: [
        _companyIdentity(item),
        const SizedBox(height: 16),
        _companyOverview(item),
        if (_scoringEnabled) ...[
          const SizedBox(height: 16),
          _companyReputationSection(),
          const SizedBox(height: 16),
          _companyTrustSection(),
          const SizedBox(height: 16),
          _companyActivitySection(item['created_by']?.toString()),
        ],
        ..._companyMembers(item),
        ..._companyAdministration(item),
        if (_detailsError != null) _errorPanel(details: true),
      ],
    );
  }

  Widget _companyIdentity(Map<String, dynamic> item) => Row(
    children: [
      AdminRecordAvatar(name: _value(item['company_name']), radius: 28),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _value(item['company_name']),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(_value(item['industry'])),
          ],
        ),
      ),
    ],
  );

  Widget _companySummary() {
    final item = _sessionIsCurrent ? _company : null;
    if (item == null) return _emptyCompanyDetails();
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _companyIdentity(item),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _sessionIsCurrent && !_busy ? _openCompanyDetails : null,
          icon: const Icon(Icons.open_in_new),
          label: const Text('View company details'),
        ),
      ],
    );
    return ListView(
      key: const ValueKey('company-summary-scroll'),
      padding: const EdgeInsets.all(JobMateTheme.space16),
      children: [
        LayoutBuilder(
          builder: (context, box) {
            if (!_scoringEnabled) return identity;
            final radar = _companyReputationPreview();
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            if (box.maxWidth < 510 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [identity, const SizedBox(height: 16), radar],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: identity),
                const SizedBox(width: 12),
                Expanded(flex: 6, child: radar),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 12),
        _info('Company ID', _value(item['company_id'] ?? _selectedCompanyId)),
        _info('Operational status', _status(item['restriction_status'])),
        _info('Verification status', _status(item['verification_status'])),
        _info('Industry', _value(item['industry'])),
        _info('Location', _value(item['location'])),
        _info('Created', _date(item['created_at'])),
        if (_detailsError != null) _errorPanel(details: true),
      ],
    );
  }

  Widget _companyReputationPreview() {
    final score = _companyReputation;
    final criteria = score == null
        ? const <RadarChartCriterion>[]
        : _companyReputationRadarCriteria(score.criteriaAverages);
    final observed = criteria.any((c) => c.score != null && !c.notObserved);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Company Reputation',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        if (_scoringSessionInvalid)
          const Text('Reopen with your current account.')
        else if (_scoringLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_companyReputationError != null) ...[
          Text(_companyReputationError!),
          TextButton(
            onPressed: _selectedCompanyId == null
                ? null
                : () => _loadCompanyReputation(_selectedCompanyId!),
            child: const Text('Retry'),
          ),
        ] else if (score == null)
          const Text('Company Reputation is unavailable.')
        else ...[
          Text(
            score.coreAverage == null
                ? 'No released core ratings'
                : '${score.coreAverage!.toStringAsFixed(1)} / 5',
          ),
          if (observed && criteria.length >= 3)
            EvaluationRadarChart(
              presentation: RadarChartPresentation.compact,
              criteria: criteria,
              height: 200,
              showLegend: false,
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Not enough comparable ratings for a radar chart.'),
            ),
        ],
      ],
    );
  }

  Future<void> _openCompanyDetails() async {
    final id = _selectedCompanyId;
    if (id == null || !_sessionIsCurrent) return;
    var changed = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CompanyManagementPage(
        companyId: id,
        dialogMode: true,
        gateway: widget.gateway,
        scoringGateway: widget.scoringGateway,
        activityGateway: widget.activityGateway,
        profileImageGateway: widget.profileImageGateway,
        trustEligibilityGateway: widget.trustEligibilityGateway,
        scoringSessionSource: widget.scoringSessionSource,
        scoringEnabledForTesting: widget.scoringEnabledForTesting,
        onCompanyChanged: () => changed = true,
      ),
    );
    if (mounted && changed && _sessionIsCurrent && id == _selectedCompanyId) {
      await _load(keepDetails: true);
      if (mounted && _sessionIsCurrent && id == _selectedCompanyId) {
        await _loadCompanyDetails(id, silent: true);
      }
    }
  }

  Widget _companyDetailsDialog() {
    final item = _sessionIsCurrent ? _company : null;
    return CompanyDetailsDialog(
      showManagement: !widget.readOnly,
      companyName: item != null
          ? _value(item['company_name'])
          : 'Company details',
      loading: _detailsLoading,
      busy: _busy || _trustAssessmentBusy,
      unavailable: item != null
          ? null
          : !_sessionIsCurrent
          ? const Center(child: Text('Reopen with your current account.'))
          : _emptyCompanyDetails(),
      overview: item == null
          ? const <Widget>[]
          : [
              _companyOverview(item),
              if (_scoringEnabled) ...[
                const SizedBox(height: 12),
                _companyActivitySection(item['created_by']?.toString()),
              ],
              ..._companyMembers(item),
            ],
      reputation: item == null || !_scoringEnabled
          ? null
          : [
              _companyReputationSection(),
              const SizedBox(height: 12),
              _companyTrustSection(),
            ],
      management: item == null || widget.readOnly
          ? const <Widget>[]
          : [
              ..._companyAdministration(item),
              if (_detailsError != null) _errorPanel(details: true),
            ],
    );
  }

  Widget _companyAccount(Map<String, dynamic> row, Object? creator) {
    final name = _value(row['name']);
    final id = row['user_id'];
    final canOpen = widget.gateway == null && id is String && id.isNotEmpty;
    final details = [
      _status(row['member_role']),
      if (row['account_status'] != null) _status(row['account_status']),
      if (id != null && id == creator) 'Company creator',
    ];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: AdminRecordAvatar(
        name: name,
        imageUrl: row['profile_image_url']?.toString(),
      ),
      title: Text(name),
      subtitle: Text(details.join(' · ')),
      trailing: canOpen ? const Icon(Icons.chevron_right) : null,
      onTap: canOpen
          ? () => showDialog<void>(
              context: context,
              builder: (_) => UserAccountDetailsDialog(
                userId: id,
                profileImageUrl: row['profile_image_url']?.toString(),
                gateway: SupabaseUserManagementGateway(
                  Supabase.instance.client,
                ),
                canManage: false,
              ),
            )
          : null,
    );
  }

  Widget _companyReputationSection() {
    final score = _companyReputation;
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Company Reputation',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_scoringSessionInvalid)
              const Text(
                'Company Reputation was cleared because the administrator account changed.',
              )
            else if (_scoringLoading)
              const SizedBox(
                height: 20,
                width: 20,
                child: LoadingIndicator(compact: true),
              )
            else ...[
              if (score != null) ...[
                Text(
                  score.coreAverage == null
                      ? 'Rating: Unavailable (no released ratings)'
                      : 'Rating: ${score.coreAverage!.toStringAsFixed(1)} / 5',
                ),
                Text(
                  '${score.publishedApplicationCount} applications with published evaluations',
                ),
                Text(
                  '${score.ratedApplicationCount} applications with observed core ratings',
                ),
                if (score.publishedApplicationCount > 0 &&
                    score.criteriaAverages.isEmpty)
                  const Text(
                    'Published evaluations contain no observed criterion ratings.',
                  ),
                if (score.criteriaAverages.isNotEmpty)
                  _companyRatingBreakdown(score.criteriaAverages),
                if (score.publishedApplicationCount > 0)
                  const Text(
                    'Published evaluation history is listed in Company activity below.',
                  ),
              ],
              if (_companyReputationError != null) ...[
                Text(_companyReputationError!),
                TextButton.icon(
                  onPressed: _selectedCompanyId == null
                      ? null
                      : () => _loadCompanyReputation(_selectedCompanyId!),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry Company Reputation'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  bool _companyTrustHasPendingEvidence(AdminCompanyTrustScore trust) => trust
      .factorScores
      .values
      .whereType<Map>()
      .any((factor) => (factor['pending_count'] as num? ?? 0) > 0);

  bool get _trustMatchesEvidence {
    final trust = _companyTrust;
    if (trust == null || trust.assessmentId == null) return false;
    return trust.state == 'valid' ||
        _companyTrustHistory.any(
          (assessment) =>
              assessment.assessmentId == trust.assessmentId &&
              assessment.state == 'valid',
        );
  }

  bool get _canReassessTrust {
    final trust = _companyTrust;
    return _canAssessCompanyTrust &&
        !_trustLoading &&
        !_trustAssessmentBusy &&
        !_trustMatchesEvidence &&
        trust != null &&
        trust.state != 'dispute_evidence_unresolved' &&
        !_companyTrustHasPendingEvidence(trust);
  }

  Widget _companyTrustSection() {
    final trust = _companyTrust;
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space20),
        child: !_scoringSessionInvalid && !_trustAccessDenied && trust != null
            ? CompanyInternalTrustDetails(
                trust: trust,
                history: _companyTrustHistory,
                historyError: _trustHistoryError,
                reassessment: _canAssessCompanyTrust || _trustError != null
                    ? _companyTrustReassessment(trust)
                    : null,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Internal Trust Score',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: JobMateTheme.space8),
                  if (_scoringSessionInvalid)
                    const Text(
                      'Your session changed. Reopen the company details to view Trust.',
                    )
                  else if (_trustLoading)
                    const LoadingProgress(label: 'Loading company trust')
                  else if (_trustAccessDenied)
                    const Text(
                      'You do not have permission to view Company Internal Trust.',
                    )
                  else ...[
                    Text(
                      _trustError ?? 'Company Internal Trust is unavailable.',
                    ),
                    TextButton.icon(
                      onPressed: _selectedCompanyId == null
                          ? null
                          : () => _loadCompanyTrust(_selectedCompanyId!),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry Internal Trust'),
                    ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _companyTrustReassessment(AdminCompanyTrustScore trust) {
    final theme = Theme.of(context);
    final pending =
        _companyTrustHasPendingEvidence(trust) ||
        trust.state == 'dispute_evidence_unresolved';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_canAssessCompanyTrust) ...[
          OutlinedButton.icon(
            onPressed: _canReassessTrust ? _assessCompanyTrust : null,
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(
              _trustAssessmentBusy ? 'Reassessing…' : 'Reassess trust score',
            ),
          ),
          const SizedBox(height: JobMateTheme.space4),
          Text(
            _trustMatchesEvidence
                ? 'Current evidence has already been assessed.'
                : pending
                ? 'Resolve pending evidence before reassessing.'
                : 'Superadmin fallback · A review reason is required.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (_trustError case final message?)
          Padding(
            padding: const EdgeInsets.only(top: JobMateTheme.space8),
            child: Text(
              message,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }

  Widget _companyActivitySection(String? companyCreatorId) {
    if (_activityLoading) {
      return const Card.outlined(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: LoadingStatus(label: 'Loading company activity'),
        ),
      );
    }
    final activity = _companyActivity;
    if (activity != null) {
      return Card.outlined(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: AdminCompanyActivitySections(
            activity: activity,
            companyCreatorId: companyCreatorId,
            profileImages: _companyProfileImages,
            onOpenAccount: widget.gateway == null
                ? _openActivityCompanyAccount
                : null,
          ),
        ),
      );
    }
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Company activity',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              _activityError ?? 'Company activity is unavailable until its read contract is deployed.',
            ),
            TextButton.icon(
              onPressed: _selectedCompanyId == null
                  ? null
                  : () => _loadCompanyActivity(_selectedCompanyId!),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry activity'),
            ),
          ],
        ),
      ),
    );
  }

  void _openActivityCompanyAccount(Map<String, dynamic> row) {
    final userId = row['user_id'];
    if (userId is! String || userId.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (_) => UserAccountDetailsDialog(
        userId: userId,
        profileImageUrl:
            _companyProfileImages[userId] ??
            row['profile_image_url']?.toString(),
        gateway: SupabaseUserManagementGateway(Supabase.instance.client),
        canManage: false,
      ),
    );
  }

  Widget _companyRatingBreakdown(List<AdminReputationCriterion> criteria) {
    final radarCriteria = _companyReputationRadarCriteria(criteria);
    return ExpansionTile(
      key: const PageStorageKey('company-rating-breakdown'),
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: const Text('View rating breakdown'),
      children: [
        if (radarCriteria.length >= 3)
          EvaluationRadarChart(
            presentation: RadarChartPresentation.compact,
            criteria: radarCriteria,
            showLegend: true,
          )
        else
          for (final criterion in criteria)
            RatingBreakdownRow(
              label: '${criterion.label} (${criterion.count})',
              rating: criterion.average,
            ),
      ],
    );
  }

  List<RadarChartCriterion> _companyReputationRadarCriteria(
    List<AdminReputationCriterion> criteria,
  ) {
    final averages = {
      for (final criterion in criteria) criterion.id: criterion,
    };
    final labels = <String, String>{};
    for (final evaluation in _companyActivity?.evaluations ?? const []) {
      final ratings = evaluation['ratings'];
      if (ratings is! List) continue;
      for (final value in ratings.whereType<Map>()) {
        final id = value['skill_id'];
        final label = value['label'];
        if (id is String &&
            id.isNotEmpty &&
            label is String &&
            label.isNotEmpty) {
          labels[id] = label;
        }
      }
    }
    for (final criterion in criteria) {
      labels.putIfAbsent(criterion.id, () => criterion.label);
    }
    final result = [
      for (final entry in labels.entries)
        RadarChartCriterion(
          id: entry.key,
          label: entry.value,
          score: averages[entry.key]?.average.toDouble(),
          notObserved: averages[entry.key] == null,
        ),
    ]..sort((left, right) => left.label.compareTo(right.label));
    return List.unmodifiable(result);
  }

  Widget _info(String label, String value) => WorkspaceInfo(label, value);

  String _status(Object? value) {
    if (value == null || value.toString().isEmpty) return 'Not provided';
    return value
        .toString()
        .replaceAll('_', ' ')
        .split(' ')
        .map(
          (part) => part.isEmpty
              ? part
              : '${part[0].toUpperCase()}${part.substring(1)}',
        )
        .join(' ');
  }

  String _date(Object? value) => adminRecordDate(context, value);

  @override
  Widget build(BuildContext context) => widget.dialogMode
      ? _companyDetailsDialog()
      : AppWorkspace(
          title: 'Company Management',
          titleWidget: const SizedBox.shrink(),
          path: widget.companyId == null
              ? AppRoutes.adminCompanies
              : '${AppRoutes.adminCompanies}/${widget.companyId}',
          role: 'administrator',
          focused: widget.companyId != null,
          backFallback: AppRoutes.adminCompanies,
          loadingLabel:
              widget.companyId != null &&
                  _company == null &&
                  (_loading || _detailsLoading)
              ? 'Loading company details'
              : null,
          loadingLeading: widget.companyId != null
              ? TextButton.icon(
                  onPressed: () => context.canPop()
                      ? context.pop()
                      : context.go(AppRoutes.adminCompanies),
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Company directory'),
                )
              : null,
          child: widget.companyId == null
              ? _directory()
              : ResponsiveContent(
                  maxWidth: 960,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: () => context.canPop()
                              ? context.pop()
                              : context.go(AppRoutes.adminCompanies),
                          icon: const Icon(Icons.arrow_back),
                          label: const Text('Company directory'),
                        ),
                      ),
                      Expanded(
                        child: _detailsLoading
                            ? const LoadingStatus(
                                label: 'Loading company details',
                              )
                            : _details(),
                      ),
                    ],
                  ),
                ),
        );
}

class _CompanyTrustAssessmentReasonDialog extends StatefulWidget {
  const _CompanyTrustAssessmentReasonDialog();

  @override
  State<_CompanyTrustAssessmentReasonDialog> createState() =>
      _CompanyTrustAssessmentReasonDialogState();
}

class _CompanyTrustAssessmentReasonDialogState
    extends State<_CompanyTrustAssessmentReasonDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reassess trust score'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This stores a provisional reviewed assessment of current evidence. It does not activate Reputation eligibility.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 2000,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'Required review reason',
              alignLabelWithHint: true,
            ),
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
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final reason = _controller.text.trim();
          if (reason.isEmpty) {
            setState(() => _error = 'Enter a review reason.');
            return;
          }
          if (reason.length > 2000) {
            setState(() => _error = 'Reason must be 2000 characters or fewer.');
            return;
          }
          Navigator.pop(context, reason);
        },
        child: const Text('Record assessment'),
      ),
    ],
  );
}

class _RestrictionReasonDialog extends StatefulWidget {
  const _RestrictionReasonDialog({required this.action});
  final String action;
  @override
  State<_RestrictionReasonDialog> createState() =>
      _RestrictionReasonDialogState();
}

class _RestrictionReasonDialogState extends State<_RestrictionReasonDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _discardConfirm = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _cancel() {
    if (_controller.text.trim().isNotEmpty && !_discardConfirm) {
      setState(() {
        _discardConfirm = true;
        _error = 'Discard the reason or keep editing.';
      });
    } else if (_discardConfirm) {
      setState(() {
        _discardConfirm = false;
        _error = null;
      });
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.action == 'restrict' ? 'Restrict company' : 'Restore company',
    ),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.action == 'restrict'
                ? 'This records a company restriction. It may not yet block all company activity across JobMate.'
                : 'Restoration returns the Company to operational status. Historical records remain unchanged.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            maxLength: 2000,
            minLines: 3,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'Required reason',
              alignLabelWithHint: true,
            ),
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
      if (_discardConfirm)
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Discard'),
        ),
      TextButton(
        onPressed: _discardConfirm
            ? () => setState(() {
                _discardConfirm = false;
                _error = null;
              })
            : _cancel,
        child: Text(_discardConfirm ? 'Keep editing' : 'Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final reason = _controller.text.trim();
          if (reason.isEmpty) {
            setState(() => _error = 'Enter a reason.');
            return;
          }
          if (reason.length > 2000) {
            setState(() => _error = 'Reason must be 2000 characters or fewer.');
            return;
          }
          Navigator.pop(context, reason);
        },
        child: Text(widget.action == 'restrict' ? 'Restrict' : 'Restore'),
      ),
    ],
  );
}

class _CompanyDirectoryFilters extends StatefulWidget {
  const _CompanyDirectoryFilters({
    super.key,
    required this.onApply,
    required this.verificationStatus,
    required this.restrictionStatus,
  });

  final void Function(String?, String?) onApply;
  final String? verificationStatus;
  final String? restrictionStatus;

  @override
  State<_CompanyDirectoryFilters> createState() =>
      _CompanyDirectoryFiltersState();
}

class _CompanyDirectoryFiltersState extends State<_CompanyDirectoryFilters> {
  late String _verification = widget.verificationStatus ?? 'all';
  late String _restriction = widget.restrictionStatus ?? 'all';

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DropdownButtonFormField<String>(
        key: const ValueKey('company-verification-filter'),
        initialValue: _verification,
        decoration: const InputDecoration(labelText: 'Verification status'),
        items: const [
          DropdownMenuItem(value: 'all', child: Text('All statuses')),
          DropdownMenuItem(value: 'pending', child: Text('Pending')),
          DropdownMenuItem(value: 'verified', child: Text('Verified')),
          DropdownMenuItem(value: 'rejected', child: Text('Rejected')),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _verification = value);
        },
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _restriction,
        decoration: const InputDecoration(labelText: 'Operational status'),
        items: const [
          DropdownMenuItem(value: 'all', child: Text('All statuses')),
          DropdownMenuItem(value: 'active', child: Text('Active')),
          DropdownMenuItem(value: 'restricted', child: Text('Restricted')),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _restriction = value);
        },
      ),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: FilledButton(
          onPressed: () => widget.onApply(
            _verification == 'all' ? null : _verification,
            _restriction == 'all' ? null : _restriction,
          ),
          child: const Text('Apply'),
        ),
      ),
    ],
  );
}
