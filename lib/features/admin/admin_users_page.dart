import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_memory.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../evaluations/radar_chart.dart';
import '../phase4/reputation_gateway.dart'
    show companyTrustReputationEligibilityEnabled;
import 'admin_scoring_gateway.dart' show adminScoringEnabled;
import 'admin_trust_eligibility_gateway.dart';
import 'user_account_details_dialog.dart';
import 'admin_accounts_repository.dart';
import 'admin_profile_image_gateway.dart';
import 'admin_record_presentation.dart';
import 'user_management_gateway.dart';

class AdminUsersPage extends StatefulWidget {
  const AdminUsersPage({
    super.key,
    this.directoryRepository,
    this.accountGateway,
    this.profileImageGateway,
    this.trustEligibilityGateway,
  });

  final AdminAccountsRepository? directoryRepository;
  final UserManagementGateway? accountGateway;
  final AdminProfileImageGateway? profileImageGateway;
  final AdminTrustEligibilityGateway? trustEligibilityGateway;

  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage>
    with RefreshOnWorkspaceReturn<AdminUsersPage> {
  static const _pageSize = adminUserDirectoryPageSize;
  final _supabase = Supabase.instance.client;
  final _actorId = Supabase.instance.client.auth.currentUser?.id;
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  late final AdminAccountsRepository _directory =
      widget.directoryRepository ?? SupabaseAdminAccountsRepository(_supabase);
  late final UserManagementGateway _accountGateway =
      widget.accountGateway ?? SupabaseUserManagementGateway(_supabase);
  late final AdminProfileImageGateway? _profileImageGateway =
      widget.profileImageGateway ??
      (widget.directoryRepository == null
          ? SupabaseAdminProfileImageGateway(_supabase)
          : null);

  // Reuse the same eligible breakdown as the account details dialog. Do not
  // bypass injected repositories by issuing production RPCs in widget tests.
  late final AdminTrustEligibilityGateway? _trustEligibilityGateway =
      widget.trustEligibilityGateway ??
      (widget.directoryRepository == null
          ? SupabaseAdminTrustEligibilityGateway(_supabase)
          : null);
  int _radarRevision = 0;

  List<Map<String, dynamic>> _users = [];
  final _profileImages = ValueNotifier<Map<String, String?>>(const {});
  String? _selectedUserId;
  Timer? _searchDebounce;
  StreamSubscription<AuthState>? _authSubscription;
  int _requestGeneration = 0;
  int _totalCount = 0;
  int _nextOffset = 0;
  String _search = '';
  String _role = 'all';
  String _status = 'all';
  bool _loading = false;
  bool _loadingMore = false;
  bool _permissionLoaded = false;
  bool _checkingPermission = false;
  bool _canManageAccounts = false;
  bool _hasMore = false;
  String? _error;
  String? _pageError;
  WorkspaceView? _view;

  @override
  void initState() {
    super.initState();
    _view = WorkspaceViewScope.of(context);
    final previous = _view?.fields;
    if (previous is (String, String, String, String?)) {
      _search = _searchController.text = previous.$1;
      _role = previous.$2;
      _status = previous.$3;
      _selectedUserId = previous.$4;
    }
    _scrollController.addListener(_onScroll);
    if (_actorId != null) {
      _authSubscription = _supabase.auth.onAuthStateChange.listen((event) {
        if (!mounted || event.session?.user.id == _actorId) return;
        _searchDebounce?.cancel();
        setState(() {
          _requestGeneration++;
          _users = [];
          _profileImages.value = const {};
          _selectedUserId = null;
          _totalCount = 0;
          _nextOffset = 0;
          _hasMore = false;
          _loading = false;
          _loadingMore = false;
          _canManageAccounts = false;
          _error = 'Reopen User Management with your current account.';
        });
      });
    }
    _loadAccountManagementPermission();
    _loadUsers(reuseFresh: true);
  }

  @override
  void dispose() {
    _view?.fields = (
      _searchController.text.trim(),
      _role,
      _status,
      _selectedUserId,
    );
    _searchDebounce?.cancel();
    unawaited(_authSubscription?.cancel());
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _searchController.dispose();
    _profileImages.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _loading ||
        _loadingMore ||
        !_hasMore ||
        _pageError != null ||
        (_searchDebounce?.isActive ?? false)) {
      return;
    }
    if (_scrollController.position.extentAfter < 200) {
      _loadUsers(loadMore: true);
    }
  }

  Future<void> _loadAccountManagementPermission() async {
    if (_checkingPermission) return;
    final actorId = _actorId;
    if (actorId == null || _supabase.auth.currentUser?.id != actorId) {
      if (mounted) setState(() => _permissionLoaded = true);
      return;
    }
    final memory = workspaceSession(_supabase);
    final revision = memory.revision;
    bool current() =>
        mounted &&
        _supabase.auth.currentUser?.id == actorId &&
        memory.revision == revision;
    setState(() {
      _checkingPermission = true;
      _permissionLoaded = false;
    });
    try {
      final profile = await loadWorkspaceAdminProfile(_supabase, actorId);
      if (!current()) return;
      final allowed =
          profile?['can_manage_user_accounts'] == true ||
          profile?['can_manage_admin_permissions'] == true;
      memory.observeAccess('admin-user-management', allowed);
      setState(() {
        _canManageAccounts = allowed;
        _permissionLoaded = true;
      });
    } catch (error) {
      debugPrint('User Management permission lookup failed: $error');
      if (current()) {
        // Permission lookup failures must never expose account controls.
        setState(() {
          _canManageAccounts = false;
          _permissionLoaded = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _checkingPermission = false;
          if (!current()) _canManageAccounts = false;
        });
      }
    }
  }

  Future<void> _loadUsers({
    bool loadMore = false,
    bool reuseFresh = false,
    bool keepPhotos = false,
    bool keepRadar = false,
    bool reconcile = false,
  }) async {
    if (_loading || _loadingMore || (loadMore && !_hasMore)) return;
    final generation = loadMore ? _requestGeneration : ++_requestGeneration;
    final offset = loadMore ? _nextOffset : 0;
    setState(() {
      if (loadMore) {
        _loadingMore = true;
        _pageError = null;
      } else {
        _loading = true;
        _error = null;
        _pageError = null;
      }
    });
    try {
      if (_actorId == null && widget.directoryRepository == null ||
          _actorId != null && _supabase.auth.currentUser?.id != _actorId) {
        throw const AuthException('Your signed-in account has changed.');
      }
      final role = _role == 'all' ? null : _role;
      final status = _status == 'all' ? null : _status;
      final search = _search;
      final key = adminUserDirectoryKey(role, status, search);
      Future<AdminAccountsPage> page(int from, int limit) => _directory
          .fetchPage(
            role: role,
            status: status,
            search: search,
            limit: limit,
            offset: from,
          )
          .timeout(workspaceFreshness);
      Future<AdminAccountsPage> fetch() async {
        if (!reconcile || _nextOffset <= _pageSize) {
          return page(offset, _pageSize);
        }
        // Revalidate the loaded window in bounded batches. Keep later pages
        // and the selected record available while the replacement is in flight.
        final count = _nextOffset;
        final rows = <Map<String, dynamic>>[];
        late AdminAccountsPage result;
        do {
          result = await page(rows.length, (count - rows.length).clamp(1, 100));
          rows.addAll(result.accounts);
        } while (rows.length < count &&
            result.hasMore &&
            result.accounts.isNotEmpty &&
            mounted &&
            generation == _requestGeneration);
        return AdminAccountsPage(
          accounts: rows,
          totalCount: result.totalCount,
          hasMore: result.hasMore,
        );
      }

      final memory =
          widget.directoryRepository == null &&
              !loadMore &&
              (!reconcile || _nextOffset <= _pageSize)
          ? workspaceSession(_supabase)
          : null;
      if (reuseFresh && memory?.peek<AdminAccountsPage>(key) != null) {
        if (!await verifyWorkspaceRole(_supabase, 'administrator')) {
          throw const AuthException('Administrator access required.');
        }
        if (!mounted || generation != _requestGeneration) return;
        // A mutation may have invalidated the entry during the access check.
        if (memory?.peek<AdminAccountsPage>(key) case final cached?) {
          setState(() {
            _users = List.of(cached.accounts);
            _totalCount = cached.totalCount;
          });
        }
      }
      final result = memory == null
          ? await fetch()
          : await memory.read(
              key,
              fetch,
              freshFor: reuseFresh ? workspaceFreshness : Duration.zero,
            );
      if (!mounted || generation != _requestGeneration) return;
      if (_actorId != null && _supabase.auth.currentUser?.id != _actorId) {
        throw const AuthException('Your signed-in account has changed.');
      }
      final seen = loadMore
          ? _users.map((user) => user['user_id']).toSet()
          : <Object?>{};
      final added = result.accounts
          .where((user) => seen.add(user['user_id']))
          .toList();
      setState(() {
        _users = [if (loadMore) ..._users, ...added];
        if (!loadMore) {
          if (!keepRadar) _radarRevision++;
          if (!keepPhotos) _profileImages.value = const {};
          if (!_users.any(
            (user) => user['user_id']?.toString() == _selectedUserId,
          )) {
            _selectedUserId = _users.isEmpty
                ? null
                : _users.first['user_id']?.toString();
          }
        }
        _totalCount = result.totalCount;
        _nextOffset = offset + result.accounts.length;
        _hasMore = result.hasMore && result.accounts.isNotEmpty;
      });
      unawaited(
        _loadProfileImages(
          keepPhotos
              ? added
                    .where(
                      (row) =>
                          !_profileImages.value.containsKey(row['user_id']),
                    )
                    .toList()
              : added,
          generation,
        ),
      );
    } on PostgrestException catch (error) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        if (workspaceAccessDenied(error)) _clearDirectory();
        final message = error.code == 'PGRST202'
            ? 'The user directory is temporarily unavailable. Please try again later.'
            : 'We could not load user accounts. Please try again.';
        if (loadMore) {
          _pageError = message;
        } else {
          _error = message;
        }
      });
    } catch (error) {
      debugPrint('Admin users load failed: $error');
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        if (workspaceAccessDenied(error)) {
          _clearDirectory();
        }
        final message = error is AuthException
            ? error.message
            : 'Unable to load user accounts. Please retry.';
        if (loadMore) {
          _pageError = message;
        } else {
          _error = message;
        }
      });
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
        if (loadMore || _hasMore) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // Fill an unusually tall viewport so the first page never needs
            // a manual button before it can be scrolled.
            if (mounted &&
                generation == _requestGeneration &&
                _scrollController.hasClients &&
                _scrollController.position.maxScrollExtent == 0) {
              _onScroll();
            }
          });
        }
      }
    }
  }

  @override
  bool get refreshBeforeBuild => true;

  @override
  Duration? get workspaceRefreshInterval =>
      widget.directoryRepository == null ? workspaceFreshness : null;

  @override
  void refreshOnReturn() {
    if (widget.directoryRepository != null ||
        (_searchDebounce?.isActive ?? false)) {
      return;
    }
    unawaited(_loadAccountManagementPermission());
    unawaited(_loadUsers(keepPhotos: true, keepRadar: true, reconcile: true));
  }

  void _clearDirectory() {
    _users = [];
    _profileImages.value = const {};
    _totalCount = _nextOffset = 0;
    _hasMore = false;
    _selectedUserId = null;
  }

  Future<void> _loadProfileImages(
    List<Map<String, dynamic>> accounts,
    int generation,
  ) async {
    final gateway = _profileImageGateway;
    if (gateway == null || accounts.isEmpty) return;
    try {
      final images = await gateway.profileImages(
        accounts.map((account) => account['user_id']).whereType<String>(),
      );
      if (!mounted ||
          generation != _requestGeneration ||
          _supabase.auth.currentUser?.id != _actorId ||
          images.isEmpty) {
        return;
      }
      setState(() {
        _profileImages.value = {..._profileImages.value, ...images};
      });
    } catch (_) {
      // Photo failures leave the directory and pagination usable.
    }
  }

  String? _photoFor(Map<String, dynamic> user, Map<String, String?> images) {
    final id = user['user_id'];
    return images.containsKey(id)
        ? images[id]
        : user['profile_image_url']?.toString();
  }

  void _changeFilter({String? role, String? status}) {
    _requestGeneration++;
    setState(() {
      if (role != null) _role = role;
      if (status != null) _status = status;
      _users = [];
      _profileImages.value = const {};
      _selectedUserId = null;
      _hasMore = false;
      _totalCount = 0;
      _loading = false;
      _loadingMore = false;
    });
    _loadUsers();
  }

  void _changeSearch(String value) {
    _searchDebounce?.cancel();
    _requestGeneration++;
    setState(() {
      _loading = false;
      _loadingMore = false;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _search = value.trim();
        _users = [];
        _profileImages.value = const {};
        _selectedUserId = null;
        _hasMore = false;
        _totalCount = 0;
      });
      _loadUsers();
    });
  }

  String _display(String? value) {
    if (value == null || value.isEmpty) return 'Not provided';
    return workspaceLabel(value);
  }

  Widget _buildUserCard(Map<String, dynamic> user) {
    final name = user['name'] as String? ?? 'Unnamed user';
    final selected = user['user_id']?.toString() == _selectedUserId;
    final imageUrl = _photoFor(user, _profileImages.value);

    return OperationalRow(
      title: name,
      summary: [
        _display(user['role']?.toString()),
        if (user['verification_status'] != null)
          'Verification: ${_display(user['verification_status']?.toString())}',
      ].join(' · '),
      leading: AdminRecordAvatar(name: name, imageUrl: imageUrl),
      status: OperationalStatus(
        _display(user['account_status']?.toString()),
        user['account_status'],
      ),
      selected: selected,
      onOpen: () =>
          setState(() => _selectedUserId = user['user_id']?.toString()),
    );
  }

  bool get _canKeepRadar =>
      adminScoringEnabled &&
      companyTrustReputationEligibilityEnabled &&
      _canManageAccounts &&
      _actorId != null &&
      _supabase.auth.currentUser?.id == _actorId &&
      _trustEligibilityGateway != null;

  Future<List<RadarChartCriterion>> _loadRadarCriteria(String userId) async {
    if (!_canKeepRadar || !_permissionLoaded) {
      throw StateError('Reputation access is unavailable.');
    }
    final memory = workspaceSession(_supabase);
    final revision = memory.revision;
    final breakdown = await _trustEligibilityGateway!.jobSeekerBreakdown(
      userId,
    );
    if (!mounted || !_canKeepRadar || memory.revision != revision) {
      throw StateError('Administrator access changed.');
    }
    return [
      for (final criterion in breakdown.criteria)
        _radarCriterion(
          criterion['skill_id'],
          criterion['label'],
          criterion['average'],
        ),
    ];
  }

  RadarChartCriterion _radarCriterion(
    Object? id,
    Object? label,
    Object? value,
  ) {
    if (id is! String ||
        label is! String ||
        (value != null &&
            (value is! num || !value.isFinite || value < 0 || value > 5))) {
      throw const FormatException('Invalid reputation criterion.');
    }
    return RadarChartCriterion(
      id: id,
      label: label,
      score: (value as num?)?.toDouble(),
    );
  }

  Widget _buildUserDetails({bool scroll = true}) {
    Map<String, dynamic>? selected;
    for (final user in _users) {
      if (user['user_id']?.toString() == _selectedUserId) selected = user;
    }
    final user = selected;
    if (user == null) {
      return const Center(
        child: Text('Select an account to view its details.'),
      );
    }
    final name = user['name']?.toString() ?? 'Unnamed user';
    final imageUrl = _photoFor(user, _profileImages.value);
    final userId = user['user_id'];
    final keepRadar =
        user['role'] == 'job_seeker' && userId is String && _canKeepRadar;
    final showRadar = keepRadar && _permissionLoaded;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (scroll) ...[
          Row(
            children: [
              AdminRecordAvatar(name: name, imageUrl: imageUrl, radius: 34),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(adminRecordLabel(user['role'])),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: JobMateTheme.space12),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: userId is String ? () => _showUserDetails(user) : null,
            icon: const Icon(Icons.open_in_new),
            label: const Text('View account details'),
          ),
        ),
      ],
    );
    final details = [
      LayoutBuilder(
        builder: (context, constraints) {
          if (!keepRadar) return summary;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final sideBySide = scroll && constraints.maxWidth >= 500 * scale;
          final radar = _UserRadarPreview(
            key: ValueKey((_actorId, userId, _radarRevision)),
            authorized: _permissionLoaded,
            load: () => _loadRadarCriteria(userId),
          );
          if (!sideBySide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                summary,
                if (showRadar) const SizedBox(height: JobMateTheme.space16),
                radar,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: summary),
              const SizedBox(width: JobMateTheme.space12),
              Expanded(flex: 6, child: radar),
            ],
          );
        },
      ),
      const SizedBox(height: JobMateTheme.space12),
      if (showRadar) const Divider(height: 1),
      if (showRadar) const SizedBox(height: JobMateTheme.space12),
      _detailRow('User ID', user['user_id']),
      _detailRow(
        'Account status',
        _display(user['account_status']?.toString()),
      ),
      _detailRow(
        'Verification status',
        _display(user['verification_status']?.toString()),
      ),
      _detailRow(
        'Joined',
        adminRecordDate(context, user['created_at'], time: false),
      ),
    ];
    const padding = EdgeInsets.all(JobMateTheme.space16);
    return scroll
        ? ListView(
            key: const ValueKey('admin-user-details-scroll'),
            padding: padding,
            children: details,
          )
        : Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: details,
            ),
          );
  }

  Widget _detailRow(String label, Object? value) =>
      WorkspaceInfo(label, value?.toString() ?? 'Not provided');

  Future<void> _showUserDetails(Map<String, dynamic> user) async {
    final router = GoRouter.maybeOf(context);
    final canManage = _permissionLoaded && _canManageAccounts;
    var changed = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder<Map<String, String?>>(
        valueListenable: _profileImages,
        builder: (_, images, _) => UserAccountDetailsDialog(
          userId: user['user_id'] as String,
          gateway: _accountGateway,
          sectioned: true,
          onAccountChanged: () => changed = true,
          canManage: canManage && _supabase.auth.currentUser?.id == _actorId,
          profileImageUrl: _supabase.auth.currentUser?.id == _actorId
              ? _photoFor(user, images)
              : null,
          onOpenCompany: router == null
              ? null
              : (id) {
                  router.push<void>(
                    '${AppRoutes.adminCompanies}/${Uri.encodeComponent(id)}',
                  );
                },
        ),
      ),
    );
    if (mounted && changed) {
      await _loadUsers(keepPhotos: true, reconcile: true);
    }
  }

  Widget _buildFilters(BuildContext context) {
    final roleSelector = DropdownButtonFormField<String>(
      key: ValueKey(('role', _role)),
      initialValue: _role,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Role'),
      items: const [
        DropdownMenuItem(value: 'all', child: Text('All users')),
        DropdownMenuItem(value: 'job_seeker', child: Text('Job seeker')),
        DropdownMenuItem(value: 'employer', child: Text('Employer')),
      ],
      onChanged: (value) {
        if (value != null) _changeFilter(role: value);
      },
    );
    final statusSelector = DropdownButtonFormField<String>(
      key: ValueKey(('status', _status)),
      initialValue: _status,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Account status'),
      items: const [
        DropdownMenuItem(value: 'all', child: Text('All statuses')),
        DropdownMenuItem(value: 'active', child: Text('Active')),
        DropdownMenuItem(value: 'suspended', child: Text('Suspended')),
        DropdownMenuItem(value: 'deactivated', child: Text('Deactivated')),
      ],
      onChanged: (value) {
        if (value != null) _changeFilter(status: value);
      },
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            480 * MediaQuery.textScalerOf(context).scale(14) / 14) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              roleSelector,
              const SizedBox(height: 10),
              statusSelector,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: roleSelector),
            const SizedBox(width: 12),
            Expanded(child: statusSelector),
          ],
        );
      },
    );
  }

  Widget _accountList({required bool split, Widget? heading}) => KeyedSubtree(
    key: const PageStorageKey('admin-accounts-scroll'),
    child: _accountRows(split: split, heading: heading),
  );

  Widget _accountListHeader(Widget? heading) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ?heading,
      Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _loading && _users.isEmpty
                  ? 'Accounts'
                  : 'Accounts ($_totalCount)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: JobMateTheme.space12),
            ExpandableFilterBar(
              search: TextField(
                controller: _searchController,
                onChanged: _changeSearch,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Search by name',
                ),
              ),
              activeCount: [
                _role,
                _status,
              ].where((value) => value != 'all').length,
              onClear: () => _changeFilter(role: 'all', status: 'all'),
              filters: [_buildFilters(context)],
            ),
          ],
        ),
      ),
      if (_loading && _users.isEmpty)
        const WorkspaceLoadingRows(label: 'Loading accounts'),
      if (_error case final error?)
        Padding(
          padding: const EdgeInsets.all(JobMateTheme.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(error),
              TextButton(
                onPressed: _loading ? null : _loadUsers,
                child: const Text('Retry'),
              ),
            ],
          ),
        )
      else if (_users.isEmpty && !_loading)
        const Padding(
          padding: EdgeInsets.all(JobMateTheme.space16),
          child: Text('No users match these filters.'),
        ),
    ],
  );

  Widget _accountRows({required bool split, Widget? heading}) =>
      ListView.builder(
        key: const ValueKey('admin-accounts-list'),
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: split
            ? EdgeInsets.zero
            : const EdgeInsets.only(bottom: JobMateTheme.space16),
        itemCount:
            1 + _users.length + ((_loadingMore || _pageError != null) ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) return _accountListHeader(heading);
          if (index <= _users.length) {
            final user = _users[index - 1];
            return Column(
              key: ValueKey(user['user_id']),
              children: [
                const Divider(height: 1),
                _buildUserCard(user),
                if (!split && user['user_id']?.toString() == _selectedUserId)
                  _buildUserDetails(scroll: false),
              ],
            );
          }
          return Padding(
            padding: const EdgeInsets.all(JobMateTheme.space16),
            child: _loadingMore
                ? const Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: LoadingIndicator(
                        key: ValueKey('admin-accounts-page-loading'),
                        compact: true,
                        label: 'Loading more accounts',
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_pageError!),
                      if (_hasMore)
                        TextButton(
                          onPressed: () => _loadUsers(loadMore: true),
                          child: const Text('Retry loading users'),
                        ),
                    ],
                  ),
          );
        },
      );

  @override
  Widget build(BuildContext context) => AppWorkspace(
    title: 'Users',
    titleWidget: const SizedBox.shrink(),
    path: AppRoutes.adminUsers,
    role: 'administrator',
    child: LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final split = box.maxWidth >= 840 * scale && box.maxHeight >= 480;
        const heading = PageHeading(
          title: 'User management',
          description: 'Find accounts and review their current access.',
        );
        return Padding(
          padding: ResponsiveLayout.pagePaddingForWidth(box.maxWidth),
          child: split
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    heading,
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 5,
                            child: Card.outlined(
                              clipBehavior: Clip.antiAlias,
                              child: _accountList(split: true),
                            ),
                          ),
                          const SizedBox(width: JobMateTheme.space12),
                          Expanded(
                            flex: 6,
                            child: Card.outlined(child: _buildUserDetails()),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : _accountList(split: false, heading: heading),
        );
      },
    ),
  );
}

/// A selected-user preview owns its request so photo updates, scrolling, and
/// unrelated rebuilds do not issue another RPC. A new user/session/revision
/// creates a new preview; an old request cannot update its replacement.
class _UserRadarPreview extends StatefulWidget {
  const _UserRadarPreview({
    super.key,
    required this.authorized,
    required this.load,
  });

  final bool authorized;
  final Future<List<RadarChartCriterion>> Function() load;

  @override
  State<_UserRadarPreview> createState() => _UserRadarPreviewState();
}

class _UserRadarPreviewState extends State<_UserRadarPreview> {
  Future<List<RadarChartCriterion>>? _request;

  @override
  void initState() {
    super.initState();
    if (widget.authorized) _request = widget.load();
  }

  @override
  void didUpdateWidget(covariant _UserRadarPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.authorized) _request ??= widget.load();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.authorized) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Soft skill profile', style: theme.textTheme.titleSmall),
        const SizedBox(height: JobMateTheme.space4),
        Text(
          'Eligible reputation ratings · out of 5',
          style: theme.textTheme.bodySmall,
        ),
        FutureBuilder<List<RadarChartCriterion>>(
          future: _request,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 196,
                child: Center(
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            }
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Soft skill ratings are unavailable.'),
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _request = widget.load();
                        });
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              );
            }
            final criteria = snapshot.data ?? const <RadarChartCriterion>[];
            final hasRatings = criteria.any(
              (item) => item.score != null && !item.notObserved,
            );
            if (criteria.length < 3 || !hasRatings) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  !hasRatings
                      ? 'No eligible soft skill ratings yet.'
                      : 'Not enough comparable ratings for a radar chart.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              );
            }
            return EvaluationRadarChart(
              criteria: criteria,
              presentation: RadarChartPresentation.compact,
              height: 220,
              showLegend: false,
            );
          },
        ),
      ],
    );
  }
}
