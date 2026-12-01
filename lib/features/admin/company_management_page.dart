import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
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
  });
  final String? companyId;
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
    _view = WorkspaceViewScope.of(context);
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
      _searchController.text.trim(), _verificationStatus,
      _restrictionStatus, _selectedCompanyId,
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
        unawaited(_loadCompanyActivity(_selectedCompanyId!));
        unawaited(_loadCompanyTrust(_selectedCompanyId!));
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
    final generation = ++_requestGeneration;
    final search = _search;
    final verification = _verificationStatus;
    final restriction = _restrictionStatus;
    final key = adminCompanyDirectoryKey(search, verification, restriction);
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
      // Directory access is read-only for every active Admin. Keep its
      // initial load independent from optional restriction permissions.
      final restrictionAccess = _loadRestrictionPermission();
      Future<List<Map<String, dynamic>>> fetch() => _gateway
          .list(
            limit: _pageSize + 1,
            offset: 0,
            search: search,
            verificationStatus: verification,
            restrictionStatus: restriction,
          )
          .timeout(const Duration(seconds: 20));
      final client = widget.gateway == null && widget.companyId == null
          ? Supabase.instance.client
          : null;
      final memory = client == null ? null : workspaceSession(client);
      final cached = memory?.peek<List<Map<String, dynamic>>>(key);
      if (reuseFresh && cached != null && client != null) {
        if (WorkspaceBranch.isHosted(context) &&
            memory?.peek<List<Map<String, dynamic>>>(
              key, maxAge: workspaceFreshness,
            ) != null) {
          setState(() {
            _visibleDirectoryKey = key;
            _companies = cached.take(_pageSize).toList();
            _hasMore = cached.length > _pageSize;
          });
        }
        if (!await verifyWorkspaceRole(client, 'administrator')) {
          throw const AuthException('Administrator access required.');
        }
        if (!mounted || generation != _requestGeneration || !_sessionIsCurrent) {
          return;
        }
        setState(() {
          _visibleDirectoryKey = key;
          _companies = cached.take(_pageSize).toList();
          _hasMore = cached.length > _pageSize;
        });
      }
      final rows = memory == null
          ? await fetch()
          : await memory.read(
              key, fetch,
              freshFor: reuseFresh ? workspaceFreshness : Duration.zero,
            );
      if (!mounted || generation != _requestGeneration) return;
      final companies = rows.take(_pageSize).toList();
      final requested = _selectedCompanyId;
      final selected =
          widget.companyId ??
          requested ??
          (companies.isEmpty
              ? null
              : companies.first['company_id']?.toString());
      final preserveDetails = keepDetails && requested == selected &&
          selected != null && _company != null;
      setState(() {
        _visibleDirectoryKey = key;
        _companies = companies;
        _hasMore = rows.length > _pageSize;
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
        await _loadCompanyDetails(
          selected, silent: preserveDetails, restrictionAccess: restrictionAccess,
        );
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
          if (_selectedCompanyId != null && _company == null) {
            _detailsError =
                'We could not load company details. Please try again.';
          }
        });
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _loading = false;
          if (_company == null) _detailsLoading = false;
        });
      }
    }
  }

  @override
  void refreshOnReturn() {
    if (widget.gateway != null || widget.companyId != null ||
        _companies.length > _pageSize || _loading || _loadingMore || _busy) {
      return;
    }
    final key = adminCompanyDirectoryKey(_search, _verificationStatus, _restrictionStatus);
    if (workspaceSession(Supabase.instance.client)
          .peek<List<Map<String, dynamic>>>(key, maxAge: workspaceFreshness) == null) {
      unawaited(_load(keepDetails: true));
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
    Future<bool>? restrictionAccess,
  }) async {
    if (_scoringSessionInvalid) return;
    final generation = ++_detailGeneration;
    bool isCurrent() =>
        mounted &&
        generation == _detailGeneration &&
        !_scoringSessionInvalid &&
        _selectedCompanyId == companyId &&
        (_scoringSessionSource == null ||
            _scoringSessionSource!.currentUserId == _scoringActorId);
    setState(() {
      _detailsLoading = !silent;
      _detailsError = null;
    });
    try {
      final canManage = await (restrictionAccess ??
          _gateway.canManageRestrictions().timeout(
            const Duration(seconds: 10),
            onTimeout: () => false,
          ));
      if (!isCurrent()) return;
      final company = canManage
          ? await _gateway
                .managementDetails(companyId)
                .timeout(const Duration(seconds: 20))
          : await _gateway
                .details(companyId)
                .timeout(const Duration(seconds: 20));
      if (!isCurrent()) return;
      final history = canManage
          ? await _gateway
                .history(companyId)
                .timeout(const Duration(seconds: 20))
          : <Map<String, dynamic>>[];
      if (!isCurrent()) return;
      setState(() {
        _company = company;
        _history = history;
        _canManageRestrictions = canManage;
        _detailsError = null;
      });
      if (_scoringEnabled && !silent) {
        unawaited(_loadCompanyReputation(companyId));
        unawaited(_loadCompanyActivity(companyId));
        unawaited(_loadCompanyTrust(companyId));
      }
    } catch (error) {
      if (isCurrent()) {
        setState(() {
          if (!silent || workspaceAccessDenied(error) || error is StateError) {
            _company = null;
            _history = [];
            _clearCompanyScoring();
          }
          _detailsError = 'We could not load company details. Please retry.';
        });
      }
    } finally {
      if (isCurrent()) {
        setState(() => _detailsLoading = false);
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

  Future<void> _loadCompanyTrust(String companyId) async {
    final gateway = _trustEligibilityGateway;
    if (gateway == null || _scoringSessionInvalid) return;
    final generation = ++_trustGeneration;
    setState(() {
      _trustLoading = true;
      _trustAccessDenied = false;
      _canAssessCompanyTrust = false;
      _companyTrust = null;
      _companyTrustHistory = const [];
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
        canAssess = await gateway.canAssessCompanyTrust();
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
    } on PostgrestException catch (error) {
      if (mounted &&
          generation == _trustGeneration &&
          _selectedCompanyId == companyId &&
          _sessionIsCurrent) {
        setState(() {
          if (error.code == '42501') {
            _trustAccessDenied = true;
          } else {
            _trustError = 'Company Internal Trust is temporarily unavailable.';
          }
        });
      }
    } catch (_) {
      if (mounted &&
          generation == _trustGeneration &&
          _selectedCompanyId == companyId &&
          _sessionIsCurrent) {
        setState(() {
          _trustError = 'Company Internal Trust is temporarily unavailable.';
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
        !_canAssessCompanyTrust ||
        _trustAssessmentBusy ||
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
        !_canAssessCompanyTrust ||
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
      final unchanged = assessmentId == _companyTrust?.assessmentId;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            unchanged
                ? 'Current evidence was already assessed. History was not duplicated.'
                : 'Company Trust assessment recorded.',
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

  Future<bool> _loadRestrictionPermission() async {
    try {
      final canManage = await _gateway.canManageRestrictions().timeout(
        const Duration(seconds: 10),
        onTimeout: () => false,
      );
      if (mounted && !_scoringSessionInvalid) {
        setState(() => _canManageRestrictions = canManage);
      }
      return canManage;
    } catch (error) {
      debugPrint('Company restriction permission lookup failed: $error');
      if (mounted) setState(() => _canManageRestrictions = false);
      return false;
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            restricted ? 'Company restored.' : 'Company restricted.',
          ),
        ),
      );
      await _load();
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
                                  IconButton(
                                    tooltip: 'Refresh companies',
                                    onPressed: _loading ? null : _load,
                                    icon: const Icon(Icons.refresh),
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
                                child: Center(
                                  child: CircularProgressIndicator(),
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
                                        onPressed: _loadingMore || !_sessionIsCurrent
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
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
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
                                  ? const Center(
                                      child: CircularProgressIndicator(),
                                    )
                                  : _details(),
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
                    : () => _loadCompanyDetails(_selectedCompanyId!))
              : (_loading ? null : _load),
          child: const Text('Retry'),
        ),
      ],
    ),
  );

  Widget _details() {
    final item = _company;
    if (item == null) {
      if (_selectedCompanyId == null) {
        return const Center(
          child: Text('Select a company to view its details.'),
        );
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
    final restricted = item['restriction_status'] == 'restricted';
    final members = (item['members'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    return ListView(
      key: const ValueKey('company-details-scroll'),
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            AdminRecordAvatar(name: _value(item['company_name']), radius: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                _value(item['company_name']),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card.outlined(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Overview',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                _info(
                  'Operational status',
                  _status(item['restriction_status']),
                ),
                _info(
                  'Verification status',
                  _status(item['verification_status']),
                ),
                _info('Description', _value(item['company_description'])),
                _info('Industry', _value(item['industry'])),
                _info('Location', _value(item['location'])),
                _info('Created', _date(item['created_at'])),
              ],
            ),
          ),
        ),
        if (_scoringEnabled) ...[
          const SizedBox(height: 16),
          _companyReputationSection(),
          const SizedBox(height: 16),
          _companyTrustSection(),
          const SizedBox(height: 16),
          _companyActivitySection(item['created_by']?.toString()),
        ],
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
              title:
                  '${_status(row['action'])} · ${_date(row['performed_at'])}',
              fields: [
                ('Reason', _value(row['reason'])),
                ('Administrator', _value(row['actor_name'])),
              ],
            ),
        ],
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
                child: CircularProgressIndicator(strokeWidth: 2),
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

  String _companyTrustStateExplanation(AdminCompanyTrustScore trust) =>
      switch (trust.state) {
        'never_assessed' => 'No reviewed assessment has been persisted. The factor summary is a current shadow calculation only.',
        'available_evidence_unassessed' =>
          'Current V2 evidence is sufficient, but no reviewed V2 assessment has been persisted.',
        'insufficient_history' => 'A reviewed assessment exists, but both moderation and matured Dispute evidence are not yet available.',
        'insufficient_moderation_evidence' =>
          'At least one terminal moderation review is required.',
        'moderation_coverage_incomplete' =>
          'Terminal moderation reviews cover less than 80% of published and historical closed Jobs.',
        'insufficient_matured_engagements' =>
          'At least three distinct closed Company engagements are required.',
        'dispute_evidence_unresolved' =>
          'Dispute evidence is pending, inconclusive, or cannot be safely attributed to a matured engagement.',
        'dispute_coverage_incomplete' =>
          'A reviewed coverage attestation for the current Company Dispute evidence is required.',
        'verification_required' =>
          'The Company must be verified before a score can be available.',
        'valid' => 'The persisted assessment matches the current evidence.',
        'reassessment_pending' => 'New or pending evidence requires review. The previous persisted score remains provisional.',
        'invalidated' => 'Authoritative evidence changed incompatibly. The prior score is no longer available.',
        _ => 'Company Trust is unavailable.',
      };

  Widget _companyTrustFactor(String key, Map<String, dynamic> factor) {
    final moderation = key == 'moderation';
    final score = factor['score'];
    final scoreText = score == null
        ? 'Unavailable'
        : '${(score as num).toStringAsFixed(2)} / 100';
    final details = moderation
        ? factor.containsKey('population_count')
              ? 'Score: $scoreText; ${factor['cleared_count']} cleared and '
                    '${factor['restricted_count']} restricted across '
                    '${factor['terminal_reviewed_count']} terminal reviews; '
                    '${factor['coverage_percent'] ?? 'Unavailable'}% coverage of '
                    '${factor['population_count']} eligible postings; '
                    '${factor['pending_count']} pending and '
                    '${factor['unreviewed_count']} unreviewed'
              : 'Score: $scoreText; ${factor['cleared_count']} cleared, '
                    '${factor['restricted_count']} restricted across '
                    '${factor['denominator']} reviewed postings; '
                    '${factor['pending_count']} pending'
        : factor.containsKey('matured_engagement_count')
        ? 'Score: $scoreText; ${factor['fault_affected_engagement_count']} '
              'fault-affected engagements across '
              '${factor['matured_engagement_count']} matured engagements; '
              '${factor['pending_count']} pending, '
              '${factor['unattributable_count']} unattributable; coverage '
              '${factor['coverage_complete'] == true ? 'complete' : 'incomplete'}'
        : 'Score: $scoreText; ${factor['employer_fault_count']} '
              'employer-fault findings across ${factor['denominator']} '
              'matured incidents; ${factor['pending_count']} pending';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(
        moderation ? 'Moderation compliance (M)' : 'Dispute accountability (D)',
      ),
      subtitle: Text(details),
    );
  }

  String _eligibilityPreview(AdminCompanyTrustScore trust) {
    if (!trust.isAvailable) {
      return 'Preview only: unavailable or invalidated Trust does not exclude evaluations under the prepared policy. Existing Reputation remains unchanged.';
    }
    return trust.trustScore! < 50
        ? 'Preview only: this score would fall below the proposed 50-point eligibility threshold.'
        : 'Preview only: this score would meet the proposed 50-point eligibility threshold.';
  }

  bool _companyTrustHasPendingEvidence(AdminCompanyTrustScore trust) => trust
      .factorScores
      .values
      .whereType<Map>()
      .any((factor) => (factor['pending_count'] as num? ?? 0) > 0);

  Widget _companyTrustSection() {
    final trust = _companyTrust;
    final pendingEvidence = trust == null
        ? false
        : _companyTrustHasPendingEvidence(trust);
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Internal Trust Score',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Provisional internal assessment - Not certified - Separate from Company Reputation',
            ),
            const SizedBox(height: 8),
            if (_scoringSessionInvalid)
              const Text(
                'Internal Trust was cleared because the administrator account changed.',
              )
            else if (_trustLoading)
              const SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (_trustAccessDenied)
              const Text(
                'You do not have permission to view Company Internal Trust.',
              )
            else if (trust != null) ...[
              Text(
                trust.isAvailable
                    ? '${trust.trustScore!.toStringAsFixed(2)} / 100'
                    : 'Unavailable - ${adminRecordLabel(trust.state)}',
              ),
              if (trust.isAvailable)
                LinearProgressIndicator(
                  value: trust.trustScore!.toDouble() / 100,
                ),
              const SizedBox(height: 8),
              Text(_companyTrustStateExplanation(trust)),
              Text(
                trust.assessedAt == null
                    ? 'Assessment recorded: Not yet persisted'
                    : 'Assessment recorded: ${adminRecordDate(context, trust.assessedAt)}',
              ),
              Text(
                trust.isV2
                    ? 'Assessment contract: Company Trust V2 shadow'
                    : 'Assessment contract: Company Trust V1',
              ),
              if (trust.factorScores.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Score Breakdown'),
                  subtitle: const Text(
                    'Calculation, evidence and provisional status',
                  ),
                  children: [
                    const ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text('Provisional calculation'),
                      subtitle: Text(
                        'Candidate formula: 0.50M + 0.50D. This assessment is not certified.',
                      ),
                    ),
                    for (final entry in trust.factorScores.entries)
                      _companyTrustFactor(
                        entry.key,
                        Map<String, dynamic>.from(entry.value as Map),
                      ),
                  ],
                ),
              Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Evaluation eligibility preview'),
                      const SizedBox(height: 4),
                      Text(_eligibilityPreview(trust)),
                      const SizedBox(height: 4),
                      const Text(
                        'Eligibility activation is disabled. This preview does not change evaluations or Reputation.',
                      ),
                    ],
                  ),
                ),
              ),
              if (_canAssessCompanyTrust) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _trustAssessmentBusy || pendingEvidence
                      ? null
                      : _assessCompanyTrust,
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(
                    _trustAssessmentBusy
                        ? 'Recording...'
                        : pendingEvidence
                        ? 'Resolve pending evidence before assessment'
                        : trust.assessmentId == null
                        ? 'Record reviewed assessment'
                        : 'Reassess current evidence',
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Superadmin only. A review reason is required and the server rechecks conflicts and evidence.',
                ),
              ],
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  'Assessment history (${_companyTrustHistory.length})',
                ),
                subtitle: _trustHistoryError == null
                    ? const Text('Persisted reviewed assessments')
                    : Text(_trustHistoryError!),
                children: [
                  if (_companyTrustHistory.isEmpty &&
                      _trustHistoryError == null)
                    const ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('No persisted assessments.'),
                    ),
                  for (final assessment in _companyTrustHistory)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        assessment.trustScore == null
                            ? 'Unavailable - ${adminRecordLabel(assessment.state)}'
                            : '${assessment.trustScore!.toStringAsFixed(2)} / 100 - ${adminRecordLabel(assessment.state)}',
                      ),
                      subtitle: Text(
                        '${adminRecordDate(context, assessment.assessedAt)} · '
                        '${assessment.formulaVersion == 'company-trust-m-d-v2-shadow' ? 'V2 shadow' : 'V1'}\n'
                        'Reason: ${assessment.reason}',
                      ),
                      isThreeLine: true,
                    ),
                ],
              ),
            ] else ...[
              Text(_trustError ?? 'Company Internal Trust is unavailable.'),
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

  Widget _companyActivitySection(String? companyCreatorId) {
    if (_activityLoading) {
      return const Card.outlined(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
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
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: const Text('View rating breakdown'),
      children: [
        if (radarCriteria.length >= 3)
          EvaluationRadarChart(
            presentation: RadarChartPresentation.compact,
            criteria: radarCriteria,
          ),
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
  Widget build(BuildContext context) => AppWorkspace(
    title: 'Company Management',
    titleWidget: const SizedBox.shrink(),
    path: widget.companyId == null
        ? AppRoutes.adminCompanies
        : '${AppRoutes.adminCompanies}/${widget.companyId}',
    role: 'administrator',
    focused: widget.companyId != null,
    backFallback: AppRoutes.adminCompanies,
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
                      ? const Center(child: CircularProgressIndicator())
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
    title: const Text('Record Company Trust assessment'),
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
