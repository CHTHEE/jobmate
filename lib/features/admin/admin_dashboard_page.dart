import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../../shared/navigation/workspace_destinations.dart';
import '../phase4/phase4_store.dart';
import 'admin_invitation_dialog.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key, required this.email});

  final String email;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  bool _loadingAccess = true;
  bool _isActiveAdmin = false;
  bool _canInviteAdmins = false;
  bool _canReviewCompanies = false;
  bool _canAccessUserDirectory = false;
  bool _canAccessCompanyDirectory = false;
  bool _canManageReports = false;
  bool _canManageJobs = false;
  bool _canManageDisputes = false;
  int? _registeredUsers;
  int? _pendingCompanyReviews;
  int? _administratorAccounts;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAccess();
  }

  Future<void> _openCompanyReviews() async {
    if (_loadingAccess || !_canReviewCompanies) return;
    await context.push<void>(AppRoutes.companyReviews);
    if (mounted) await _loadAccess();
  }

  Future<void> _loadAccess() async {
    final actorId = Supabase.instance.client.auth.currentUser?.id;
    if (actorId == null) {
      setState(() {
        _loadingAccess = false;
        _isActiveAdmin = false;
        _canInviteAdmins = false;
        _canReviewCompanies = false;
        _canAccessUserDirectory = false;
        _canAccessCompanyDirectory = false;
        _canManageReports = false;
        _canManageJobs = false;
        _canManageDisputes = false;
        _error = 'Sign in again to view administrator tools.';
      });
      return;
    }
    var checkingDatabase = false;

    setState(() {
      _loadingAccess = true;
      _isActiveAdmin = false;
      _canInviteAdmins = false;
      _canReviewCompanies = false;
      _canAccessUserDirectory = false;
      _canAccessCompanyDirectory = false;
      _canManageReports = false;
      _canManageJobs = false;
      _canManageDisputes = false;
      _error = null;
    });

    try {
      final result = await Supabase.instance.client.functions.invoke(
        'admin-invitations',
        body: {'action': 'check_access'},
      );

      if (!mounted ||
          Supabase.instance.client.auth.currentUser?.id != actorId) {
        return;
      }

      final data = result.data;
      if (data is! Map ||
          data['canInviteAdmins'] is! bool ||
          data['canManageAdminPermissions'] is! bool) {
        throw const FormatException('Unexpected administrator access data.');
      }

      checkingDatabase = true;
      final client = Supabase.instance.client;
      final ownPermissions = await client
          .from('administrator_profiles')
          .select('*')
          .eq('user_id', actorId)
          .single();
      final summaryData = await client.rpc('get_admin_dashboard_summary');

      if (!mounted || client.auth.currentUser?.id != actorId) return;
      if (summaryData is! List ||
          summaryData.isEmpty ||
          summaryData.first is! Map) {
        throw const FormatException('Unexpected dashboard summary data.');
      }
      final summary = Map<String, dynamic>.from(summaryData.first as Map);

      setState(() {
        _isActiveAdmin = data['isAdmin'] == true;
        _canInviteAdmins =
            data['canInviteAdmins'] == true ||
            data['canManageAdminPermissions'] == true;
        _canReviewCompanies =
            data['canManageAdminPermissions'] == true ||
            ownPermissions['can_review_companies'] == true;
        _canAccessUserDirectory = true;
        _canAccessCompanyDirectory = true;
        _canManageReports =
            data['canManageAdminPermissions'] == true ||
            ownPermissions['can_manage_user_reports'] == true;
        _canManageJobs =
            data['canManageAdminPermissions'] == true ||
            ownPermissions['can_manage_job_moderation'] == true;
        _canManageDisputes =
            data['canManageAdminPermissions'] == true ||
            ownPermissions['can_manage_disputes'] == true;
        _registeredUsers = _intValue(summary['registered_users']);
        _pendingCompanyReviews = _intValue(summary['pending_company_reviews']);
        _administratorAccounts = _intValue(summary['administrator_accounts']);
      });
    } catch (error) {
      debugPrint('Admin dashboard access check failed: $error');
      if (!mounted) return;
      setState(() {
        _error = checkingDatabase
            ? 'We could not load the administrator workspace. Please try again.'
            : 'We could not verify administrator access. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loadingAccess = false;
        });
      }
    }
  }

  int? _intValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  @override
  Widget build(BuildContext context) {
    final groups = workspaceDestinations('administrator');
    if (!_loadingAccess && _error == null) {
      groups['Admin tools'] = [
        if (_canReviewCompanies)
          (
            AppRoutes.companyReviews,
            'Company Verification',
            Icons.business_outlined,
          ),
        if (_isActiveAdmin)
          (
            AppRoutes.adminPermissions,
            'Administrator Management',
            Icons.admin_panel_settings_outlined,
          ),
      ];
    }
    return AppWorkspace(
      title: 'Admin',
      path: AppRoutes.home,
      role: 'administrator',
      showAccountMenu: true,
      navigationGroups: groups,
      child: WorkspaceContent(
        maxWidth: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeading(
              title: 'Platform overview',
              description: 'Manage accounts, review companies and keep JobMate running smoothly.',
              eyebrow: 'Platform operations',
              actions: [
                OutlinedButton.icon(
                  onPressed: _loadingAccess ? null : _loadAccess,
                  icon: const Icon(Icons.refresh_outlined, size: 18),
                  label: const Text('Refresh dashboard'),
                ),
              ],
            ),
            if (_error != null) _buildError(context),
            _buildOverview(context),
            const SizedBox(height: 24),
            if (!_loadingAccess && _error == null)
              BrandPanel(
                title: 'A clear view of your platform',
                description: 'User and company metrics are shown above. Use the Admin workspaces to review reports and job postings.',
                icon: Icons.admin_panel_settings_outlined,
              ),
            const SizedBox(height: 20),
            if (!_loadingAccess && _error == null)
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
            const SizedBox(height: 28),
            Text('Admin tools', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            _buildTools(context),
          ],
        ),
      ),
    );
  }

  Widget _buildOverview(BuildContext context) => AdminPlatformMetrics(
    registeredUsers: _registeredUsers,
    pendingReviews: _pendingCompanyReviews,
    administrators: _administratorAccounts,
    loading: _loadingAccess,
  );

  Widget _buildTools(BuildContext context) {
    final actions = <Widget>[];
    if (!_loadingAccess && _error == null) {
      actions.add(
        _ToolCard(
          icon: Icons.dashboard_customize_outlined,
          title: 'UI Sandbox (demo)',
          description: 'Preview missing account actions, job moderation, disputes and reports using fictional session data only.',
          onTap: () => context.push<void>(AppRoutes.adminPreview),
        ),
      );
      actions.add(
        _ToolCard(
          icon: Icons.account_circle_outlined,
          title: 'My Account',
          description:
              'Personal profile, security and notification preferences.',
          onTap: () => context.push<void>(AppRoutes.profile),
        ),
      );
    }
    if (_canInviteAdmins) {
      actions.add(
        _ToolCard(
          icon: Icons.person_add_alt_1_outlined,
          title: 'Invite administrator',
          description: 'Invite an unregistered person to join the admin team.',
          onTap: () => showAdminInvitationDialog(context),
        ),
      );
    }
    if (_canAccessUserDirectory) {
      actions.add(
        _ToolCard(
          icon: Icons.people_outline,
          title: 'User directory',
          description: 'Search Job Seeker and Employer accounts.',
          onTap: () => context.push<void>(AppRoutes.adminUsers),
        ),
      );
    }
    if (_canReviewCompanies) {
      actions.add(
        _ToolCard(
          icon: Icons.business_outlined,
          title: 'Company Verification',
          description: 'Review Company documents and proposed logo changes.',
          onTap: _openCompanyReviews,
        ),
      );
    }
    if (_canManageJobs) {
      actions.add(
        _ToolCard(
          icon: Icons.work_outline,
          title: 'Job Moderation',
          description: 'Review Job Postings and record moderation decisions.',
          onTap: () => context.push<void>(AppRoutes.adminJobModeration),
        ),
      );
    }
    if (_canAccessCompanyDirectory) {
      actions.add(
        _ToolCard(
          icon: Icons.business_outlined,
          title: 'Company directory',
          description:
              'Browse company profiles, membership and current status.',
          onTap: () => context.push<void>(AppRoutes.adminCompanies),
        ),
      );
    }
    if (_canManageReports) {
      actions.add(
        _ToolCard(
          icon: Icons.flag_outlined,
          title: 'User Reports',
          description: 'Review and respond to user-submitted reports.',
          onTap: () => context.push<void>(AppRoutes.adminReports),
        ),
      );
    }
    if (_canManageDisputes) {
      actions.add(
        _ToolCard(
          icon: Icons.gavel_outlined,
          title: 'Disputes',
          description: 'Investigate eligible dispute cases.',
          onTap: () => context.push<void>(AppRoutes.adminDisputes),
        ),
      );
    }
    if (_isActiveAdmin) {
      actions.add(
        _ToolCard(
          icon: Icons.admin_panel_settings_outlined,
          title: 'Administrator Management',
          description:
              'View administrators and manage access when you are authorized.',
          onTap: () => context.push<void>(AppRoutes.adminPermissions),
        ),
      );
    }

    if (_loadingAccess) {
      return const Center(child: CircularProgressIndicator());
    }
    if (actions.isEmpty) {
      return const Card.outlined(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Your account has no additional admin tools assigned. '
            'Contact the Superadmin if you need access.',
          ),
        ),
      );
    }

    return ResponsiveGrid(minItemWidth: 360, maxColumns: 2, children: actions);
  }

  Widget _buildError(BuildContext context) {
    return Padding(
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
              TextButton(onPressed: _loadAccess, child: const Text('Retry')),
            ],
          ),
        ),
      ),
    );
  }
}

class _OverviewItem {
  const _OverviewItem({
    required this.title,
    required this.value,
    required this.detail,
    required this.icon,
    required this.accent,
  });

  final String title;
  final String value;
  final String detail;
  final IconData icon;
  final Color accent;
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.item, required this.loading});

  final _OverviewItem item;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Card(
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
              loading ? '...' : item.value,
              style: JobMateTheme.numberText.copyWith(fontSize: 32),
            ),
            const SizedBox(height: 4),
            Text(item.detail),
          ],
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) {
    return Card(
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
              Icon(
                icon,
                size: 24,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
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
        value: registeredUsers?.toString() ?? (loading ? '...' : '--'),
        detail: 'Job Seekers and Employers',
        icon: Icons.people_outline,
        accent: JobMateTheme.darkTeal,
      ),
      _OverviewItem(
        title: 'Company reviews',
        value: pendingReviews?.toString() ?? (loading ? '...' : '--'),
        detail: 'Documents waiting for review',
        icon: Icons.business_outlined,
        accent: JobMateTheme.secondary,
      ),
      _OverviewItem(
        title: 'Admin accounts',
        value: administrators?.toString() ?? (loading ? '...' : '--'),
        detail: 'Administrator accounts',
        icon: Icons.admin_panel_settings_outlined,
        accent: JobMateTheme.secondary,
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
