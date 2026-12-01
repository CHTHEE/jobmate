import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/navigation/workspace_destinations.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../phase4/phase4_store.dart';
import 'admin_invitation_dialog.dart';
import 'admin_accounts_repository.dart';
import 'company_management_gateway.dart';
import 'job_moderation_gateway.dart';

typedef AdminDashboardSnapshot = ({
  Map<String, dynamic> permissions,
  int registeredUsers,
  int pendingCompanyReviews,
  int administratorAccounts,
});

abstract interface class AdminDashboardSource {
  String? get actorId;
  Stream<String?> get actorChanges;

  Future<AdminDashboardSnapshot?> load(String actorId);
}

class _SupabaseDashboardSource implements AdminDashboardSource {
  _SupabaseDashboardSource(this.client);

  final SupabaseClient client;

  @override
  String? get actorId => client.auth.currentSession?.user.id;

  @override
  Stream<String?> get actorChanges =>
      client.auth.onAuthStateChange.map((event) => event.session?.user.id);

  @override
  Future<AdminDashboardSnapshot?> load(String actor) async {
    final access = await client.functions.invoke(
      'admin-invitations',
      body: const {'action': 'check_access'},
    );
    final data = access.data;
    if (actorId != actor) return null;
    if (data is! Map || data['isAdmin'] is! bool) {
      throw const FormatException('Invalid admin access response');
    }
    final memory = workspaceSession(client);
    memory.observeAccess('administrator-active', data['isAdmin']);
    if (data['isAdmin'] != true) return null;
    final superadmin = data['canManageAdminPermissions'];
    final invite = data['canInviteAdmins'];
    if (superadmin is! bool || invite is! bool) {
      throw const FormatException('Invalid admin access response');
    }

    final profile = superadmin
        ? null
        : await client
              .from('administrator_profiles')
              .select()
              .eq('user_id', actor)
              .single();
    if (actorId != actor) return null;
    memory.observeAccess(
      'administrator-dashboard',
      (superadmin, invite, profile?['can_view_internal_trust_scores'],
        profile?['can_manage_company_restrictions'],
        profile?['can_manage_user_accounts'], profile?['can_review_companies'],
        profile?['can_manage_job_moderation'], profile?['can_manage_user_reports'],
        profile?['can_manage_disputes']),
    );
    final result = await client.rpc('get_admin_dashboard_summary');
    if (actorId != actor) return null;
    if (result is! List || result.length != 1 || result.single is! Map) {
      throw const FormatException('Invalid dashboard summary');
    }
    final row = result.single as Map;
    int count(String key) {
      final value = row[key];
      final count = value is int ? value : int.tryParse(value.toString());
      if (count == null || count < 0) {
        throw const FormatException('Invalid dashboard count');
      }
      return count;
    }

    return (
      permissions: {
        'can_invite_admins': invite,
        for (final key in const [
          'can_review_companies',
          'can_manage_job_moderation',
          'can_manage_user_reports',
          'can_manage_disputes',
        ])
          key: superadmin || profile?[key] == true,
      },
      registeredUsers: count('registered_users'),
      pendingCompanyReviews: count('pending_company_reviews'),
      administratorAccounts: count('administrator_accounts'),
    );
  }
}

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key, required this.email, this.source});

  final String email;
  final AdminDashboardSource? source;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage>
    with WidgetsBindingObserver {
  AdminDashboardSource? _source;
  StreamSubscription<String?>? _auth;
  Timer? _timer;
  AdminDashboardSnapshot? _snapshot;
  String? _actor;
  String? _error;
  var _revision = 0;
  var _loading = false;
  var _routeWasCurrent = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      _source =
          widget.source ?? _SupabaseDashboardSource(Supabase.instance.client);
    } catch (_) {
      // The auth client can be unavailable before initialization.
    }
    _actor = _source?.actorId;
    _auth = _source?.actorChanges.listen(
      _onActor,
      onError: (_, _) => _onActor(null),
    );
    unawaited(_load());
    _timer = Timer.periodic(
      const Duration(seconds: 90),
      (_) => _refreshVisible(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = WorkspaceBranch.isVisible(context);
    if (current && !_routeWasCurrent && _snapshot != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshVisible();
      });
    }
    _routeWasCurrent = current;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshVisible();
  }

  void _refreshVisible() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if ((lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        WorkspaceBranch.isVisible(context)) {
      unawaited(_load());
    }
  }

  void _onActor(String? actor) {
    if (!mounted || actor == _actor) return;
    setState(() {
      _actor = actor;
      _revision++;
      _snapshot = null;
      _loading = false;
      _error = null;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading) return;
    final actor = _actor;
    if (actor == null) {
      setState(() => _error = 'Sign in to view the administrator workspace.');
      return;
    }
    final revision = ++_revision;
    setState(() => _loading = true);
    try {
      final result = await _source!.load(actor);
      if (!mounted || revision != _revision || _source?.actorId != actor) {
        return;
      }
      setState(() {
        _snapshot = result;
        _error = result == null ? 'Administrator access is required.' : null;
      });
      final source = _source;
      if (result != null && source is _SupabaseDashboardSource) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _source?.actorId != actor || revision != _revision ||
              !WorkspaceBranch.isVisible(context)) return;
          _warmDirectories(
            source.client,
            canModerate: result.permissions['can_manage_job_moderation'] == true,
          );
        });
      }
    } catch (error) {
      if (!mounted || revision != _revision || _source?.actorId != actor) {
        return;
      }
      setState(() {
        if (workspaceAccessDenied(error)) _snapshot = null;
        _error = 'The administrator workspace could not be loaded.';
      });
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  void _warmDirectories(SupabaseClient client, {required bool canModerate}) {
    final memory = workspaceSession(client);
    unawaited(memory.warm('admin-directories', [
      () async {
        await memory.read(
          adminUserDirectoryKey(null, null, ''),
          () => SupabaseAdminAccountsRepository(client)
              .fetchPage(
                role: null,
                status: null,
                search: '',
                limit: adminUserDirectoryPageSize,
                offset: 0,
              )
              .timeout(const Duration(seconds: 20)),
          freshFor: workspaceFreshness,
        );
      },
      if (canModerate)
        () async {
          await memory.read(
            adminModerationFirstPageKey,
            () => SupabaseJobModerationGateway(client)
                .list(status: null, limit: adminModerationPageSize + 1, offset: 0)
                .timeout(const Duration(seconds: 20)),
            freshFor: workspaceFreshness,
          );
        },
      () async {
        await memory.read(
          adminCompanyDirectoryKey('', null, null),
          () => SupabaseCompanyManagementGateway(client)
              .list(limit: adminCompanyDirectoryPageSize + 1, offset: 0, search: '')
              .timeout(const Duration(seconds: 20)),
          freshFor: workspaceFreshness,
        );
      },
    ]));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _auth?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final permissions = snapshot?.permissions;
    final groups = adminWorkspaceDestinations(permissions);

    return AppWorkspace(
      title: 'Admin',
      path: AppRoutes.home,
      role: 'administrator',
      showAccountMenu: true,
      navigationGroups: groups,
      child: WorkspaceContent(
        scrollKey: const PageStorageKey('admin-dashboard-scroll'),
        maxWidth: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeading(
              title: 'Platform overview',
              description:
                  'Manage accounts, company verification and moderation.',
              actions: [
                OutlinedButton.icon(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh_outlined, size: 18),
                  label: const Text('Refresh dashboard'),
                ),
              ],
            ),
            if (_error != null) _buildError(),
            _buildOverview(snapshot),
            const SizedBox(height: JobMateTheme.space24),
            Text('Admin tools', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: JobMateTheme.space12),
            if (snapshot != null) _buildTools(permissions),
            const SizedBox(height: JobMateTheme.space24),
            if (!_loading && _error == null)
              ListenableBuilder(
                listenable: Phase4Store.session,
                builder: (context, _) => ExpansionTile(
                  title: const Text('Demonstration workspaces'),
                  subtitle: const Text(
                    'Sample records, separate from platform totals',
                  ),
                  children: [
                    StatGrid(
                      children: [
                        StatTile(
                          label: 'Job moderation',
                          value: '${Phase4Store.session.jobs.length}',
                          icon: Icons.work_outline,
                          note: 'DEMO posts',
                        ),
                        StatTile(
                          label: 'Open disputes',
                          value:
                              '${Phase4Store.session.disputes.where((d) => !d.state.terminal).length}',
                          icon: Icons.gavel_outlined,
                          note: 'DEMO cases',
                        ),
                        StatTile(
                          label: 'Review history',
                          value: '${Phase4Store.session.audit.length}',
                          icon: Icons.history,
                          note: 'DEMO local actions',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverview(AdminDashboardSnapshot? snapshot) => AdminPlatformMetrics(
    registeredUsers: snapshot?.registeredUsers,
    pendingReviews: snapshot?.pendingCompanyReviews,
    administrators: snapshot?.administratorAccounts,
    loading: _loading && snapshot == null,
  );

  Widget _buildTools(Map<String, dynamic>? permissions) {
    final actions = <Widget>[
      _ToolCard(
        icon: Icons.people_outline,
        title: 'User Management',
        description: 'Search Job Seeker and Employer accounts.',
        onTap: () => context.push<void>(AppRoutes.adminUsers),
      ),
      _ToolCard(
        icon: Icons.business_outlined,
        title: 'Company Management',
        description: 'Browse company profiles, accounts and status.',
        onTap: () => context.push<void>(AppRoutes.adminCompanies),
      ),
      if (permissions?['can_review_companies'] == true)
        _ToolCard(
          icon: Icons.fact_check_outlined,
          title: 'Company Verification',
          description: 'Review company documents and logo submissions.',
          onTap: () => context.push<void>(AppRoutes.companyReviews),
        ),
      if (permissions?['can_manage_job_moderation'] == true)
        _ToolCard(
          icon: Icons.work_outline,
          title: 'Job Moderation',
          description: 'Review job postings and moderation history.',
          onTap: () => context.push<void>(AppRoutes.adminJobModeration),
        ),
      if (permissions?['can_manage_user_reports'] == true)
        _ToolCard(
          icon: Icons.flag_outlined,
          title: 'User Reports',
          description: 'Review and respond to submitted reports.',
          onTap: () => context.push<void>(AppRoutes.adminReports),
        ),
      if (permissions?['can_manage_disputes'] == true)
        _ToolCard(
          icon: Icons.gavel_outlined,
          title: 'Disputes',
          description: 'Investigate eligible dispute cases.',
          onTap: () => context.push<void>(AppRoutes.adminDisputes),
        ),
      _ToolCard(
        icon: Icons.admin_panel_settings_outlined,
        title: 'Administrator Management',
        description: 'View administrator accounts and delegated access.',
        onTap: () => context.push<void>(AppRoutes.adminPermissions),
      ),
      if (permissions?['can_invite_admins'] == true)
        _ToolCard(
          icon: Icons.person_add_alt_1_outlined,
          title: 'Invite administrator',
          description: 'Invite an authorized person to the Admin team.',
          onTap: () => showAdminInvitationDialog(context),
        ),
    ];
    return ResponsiveGrid(minItemWidth: 360, maxColumns: 2, children: actions);
  }

  Widget _buildError() => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Card(
      color: const Color(0xFFFFF7ED),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.info_outline, color: Color(0xFFB45309)),
            const SizedBox(width: 12),
            Expanded(child: Text(_error!)),
            TextButton(
              onPressed: _loading ? null : _load,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _OverviewItem {
  const _OverviewItem({
    required this.title,
    required this.value,
    required this.detail,
  });

  final String title;
  final int? value;
  final String detail;
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.item, required this.loading});

  final _OverviewItem item;
  final bool loading;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: JobMateTheme.divider),
    ),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            loading
                ? '...'
                : item.value == null
                ? '--'
                : MaterialLocalizations.of(context).formatDecimal(item.value!),
            style: JobMateTheme.numberText.copyWith(fontSize: 32),
          ),
          const SizedBox(height: 4),
          Text(item.detail),
        ],
      ),
    ),
  );
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: JobMateTheme.divider),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(icon, size: 24, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(description),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    ),
  );
}

/// Presentation only; the dashboard retains authorization and metric loading.
class AdminPlatformMetrics extends StatelessWidget {
  const AdminPlatformMetrics({
    super.key,
    this.registeredUsers,
    this.pendingReviews,
    this.administrators,
    this.loading = false,
  });
  final int? registeredUsers, pendingReviews, administrators;
  final bool loading;
  @override
  Widget build(BuildContext context) {
    final cards = [
      _OverviewItem(
        title: 'Registered users',
        value: registeredUsers,
        detail: 'Job Seekers and Employers',
      ),
      _OverviewItem(
        title: 'Company reviews',
        value: pendingReviews,
        detail: 'Documents waiting for review',
      ),
      _OverviewItem(
        title: 'Admin accounts',
        value: administrators,
        detail: 'Administrator accounts',
      ),
    ];

    return ResponsiveGrid(
      minItemWidth: 240,
      equalRowHeight: true,
      children: [
        for (final item in cards) _OverviewCard(item: item, loading: loading),
      ],
    );
  }
}
