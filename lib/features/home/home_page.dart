import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/widgets/loading_overlay.dart';
import '../../shared/widgets/app_workspace.dart';
import 'dashboard_content.dart';
import '../company/company_membership_selection.dart';
import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_destinations.dart';
import '../../shared/navigation/workspace_session.dart';

class HomePage extends StatefulWidget {
  final String email;

  final WorkspaceAccount account;

  const HomePage({super.key, required this.email, required this.account});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _isLoadingOut = false;
  late WorkspaceAccount _account = widget.account;
  Map<String, dynamic>? _company;
  String _memberRole = '';
  bool _loading = true;
  bool _loaded = false;
  String? _loadError;
  String? _companyError;
  int _accountLoad = 0;

  @override
  void initState() {
    super.initState();
    _loadAccountRole(initial: widget.account);
  }

  Future<void> _openSection(String path) async {
    if (path == AppRoutes.home) return;
    if (isWorkspaceRootPath(path)) {
      context.go(path);
      return;
    }
    await context.push<void>(path);
    if (!mounted) return;
    await _loadAccountRole();
  }

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    return LoadingOverlay(
      isLoading: _isLoadingOut,
      message: 'Logging out...',
      child: AppWorkspace(
        title: 'Dashboard',
        path: AppRoutes.home,
        role: _account.role,
        accountName: _account.name,
        accountAvatarUrl: _account.avatarUrl ?? '',
        onSignOut: _handleLogout,
        onNavigate: _openSection,
        navigationLocked: _isLoadingOut,
        child: _loading && !_loaded
            ? const PageLoading(label: 'Loading dashboard')
            : WorkspaceContent(
                scrollKey: const PageStorageKey('home-dashboard-scroll'),
                maxWidth:
                    _account.role == 'job_seeker' || _account.role == 'employer'
                    ? double.infinity
                    : 960,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_loading && _account.role == 'job_seeker')
                      const LoadingProgress(label: 'Refreshing dashboard'),
                    if (_loadError != null)
                      WorkspaceCard(
                        title: 'Workspace unavailable',
                        child: Column(
                          children: [
                            Text(_loadError!),
                            const SizedBox(height: 16),
                            OutlinedButton(
                              onPressed: _loadAccountRole,
                              child: const Text('Try again'),
                            ),
                          ],
                        ),
                      )
                    else
                      DashboardContent(
                        seekerClient: _account.role == 'job_seeker'
                            ? Supabase.instance.client
                            : null,
                        employerClient: _account.role == 'employer'
                            ? Supabase.instance.client
                            : null,
                        profile: {
                          'role': _account.role,
                          'name': _account.name,
                          'phone_num': _account.phone,
                          'status': _account.status,
                          'verification_status': _account.verificationStatus,
                          'profile_image_url': _account.avatarUrl,
                        },
                        email: widget.email,
                        emailVerified:
                            user?.id == _account.id &&
                            user?.emailConfirmedAt != null,
                        company: _company,
                        companyError: _companyError,
                        refreshingAccount: _loading,
                        memberRole: _memberRole,
                        onProfile: () => _openSection(AppRoutes.profile),
                        onAccountSecurity: () =>
                            _openSection(AppRoutes.settings),
                        onCompany: _openCompanyPage,
                        onVerification: () =>
                            _openSection(AppRoutes.documentSubmission),
                        onRetry: _loading ? null : _loadAccountRole,
                      ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
      ),
    );
  }

  Future<void> _loadAccountRole({WorkspaceAccount? initial}) async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    final memory = workspaceSession(client);
    final revision = memory.revision;
    final request = ++_accountLoad;
    bool current() =>
        mounted &&
        request == _accountLoad &&
        client.auth.currentUser?.id == userId &&
        memory.revision == revision;
    setState(() {
      _loading = true;
      _loadError = null;
      _companyError = null;
    });
    try {
      final account = initial ?? await loadWorkspaceAccount(client);
      if (!current()) return;
      if (account == null || account.id != userId) {
        throw StateError('The signed-in account has changed.');
      }
      final role = account.role;
      Map<String, dynamic>? company;
      String memberRole = '';
      String? companyError;
      if (role == 'employer') {
        try {
          final memberships = await client
              .from('company_memberships')
              .select()
              .eq('user_id', userId);
          final membership = selectCompanyProfileMembership(memberships);
          if (membership != null) {
            memberRole = membership['member_role'] as String? ?? '';
            company = await client
                .from('companies')
                .select(
                  'company_id, company_name, industry, location, verification_status',
                )
                .eq('company_id', membership['company_id'])
                .single();
          }
        } catch (_) {
          companyError = 'Unable to load company information. Retry or open Company profile from navigation.';
        }
      }
      if (!current()) return;
      if (role == 'employer') {
        final changed = memory.observeAccess('home-company', (
          company?['company_id'],
          memberRole,
          company?['verification_status'],
        ));
        if (changed) return;
      }
      setState(() {
        _account = account;
        _loaded = true;
        _company = company;
        _memberRole = memberRole;
        _companyError = companyError;
      });
    } catch (error) {
      debugPrint('Dashboard load failed: $error');
      if (current()) {
        setState(
          () => _loadError =
              'Your profile could not be loaded. Please try again.',
        );
      }
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _openCompanyPage() async {
    await _openSection(AppRoutes.company);
  }

  Future<void> _handleLogout() async {
    if (_isLoadingOut) return;

    setState(() {
      _isLoadingOut = true;
    });

    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to log out. Please try again.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingOut = false;
        });
      }
    }
  }
}
