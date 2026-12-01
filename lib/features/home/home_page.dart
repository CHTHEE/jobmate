import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_overlay.dart';
import '../../shared/widgets/app_workspace.dart';
import 'dashboard_content.dart';
import '../company/company_membership_selection.dart';
import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_destinations.dart';
import '../../shared/navigation/workspace_session.dart';

class HomePage extends StatefulWidget {
  final String email;

  const HomePage({super.key, required this.email});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _isLoadingOut = false;
  bool _canInviteAdmins = false;
  bool _checkingAdminAccess = false;
  bool _canManageAdminPermissions = false;
  String _accountRole = '';
  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _company;
  String _memberRole = '';
  bool _loading = true;
  String? _loadError;
  String? _companyError;
  int _accountLoad = 0;

  @override
  void initState() {
    super.initState();
    _checkAdminAccess(showMessage: false);
    _loadAccountRole();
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
    return LoadingOverlay(
      isLoading: _isLoadingOut,
      message: 'Logging out...',
      child: AppWorkspace(
        title: 'Dashboard',
        path: AppRoutes.home,
        role: _accountRole,
        accountName: _profile?['name'] as String?,
        accountAvatarUrl: _profile?['profile_image_url'] as String?,
        onSignOut: _handleLogout,
        onNavigate: _openSection,
        navigationLocked: _isLoadingOut,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : WorkspaceContent(
                scrollKey: const PageStorageKey('home-dashboard-scroll'),
                maxWidth:
                    _accountRole == 'job_seeker' || _accountRole == 'employer'
                    ? double.infinity
                    : 960,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                    else if (_profile != null)
                      DashboardContent(
                        seekerClient: _accountRole == 'job_seeker'
                            ? Supabase.instance.client
                            : null,
                        employerClient: _accountRole == 'employer'
                            ? Supabase.instance.client
                            : null,
                        profile: _profile!,
                        email: widget.email,
                        company: _company,
                        companyError: _companyError,
                        memberRole: _memberRole,
                        onProfile: () => _openSection(AppRoutes.profile),
                        onCompany: _openCompanyPage,
                        onVerification: () =>
                            _openSection(AppRoutes.documentSubmission),
                        onRetry: _loadAccountRole,
                      ),
                    const SizedBox(height: 20),
                    if (_accountRole == 'administrator')
                      WorkspaceCard(
                        title: 'Administrator access',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            OutlinedButton(
                              onPressed: _isLoadingOut || _checkingAdminAccess
                                  ? null
                                  : () => _checkAdminAccess(),
                              child: Text(
                                _checkingAdminAccess
                                    ? 'Checking access...'
                                    : 'Check admin access',
                              ),
                            ),
                            if (_canInviteAdmins) ...[
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: _isLoadingOut
                                    ? null
                                    : () async {
                                        await context.push<void>(
                                          AppRoutes.inviteAdmin,
                                        );
                                        if (mounted) {
                                          await _checkAdminAccess(
                                            showMessage: false,
                                          );
                                        }
                                      },
                                child: const Text('Invite administrator'),
                              ),
                              if (_canManageAdminPermissions) ...[
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  onPressed: _isLoadingOut
                                      ? null
                                      : () async {
                                          await context.push<void>(
                                            AppRoutes.adminPermissions,
                                          );
                                          if (mounted) {
                                            await _checkAdminAccess(
                                              showMessage: false,
                                            );
                                          }
                                        },
                                  child: const Text('Manage admin permissions'),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  Future<void> _checkAdminAccess({bool showMessage = true}) async {
    if (_checkingAdminAccess) return;

    final userId = Supabase.instance.client.auth.currentUser?.id;

    setState(() {
      _checkingAdminAccess = true;
      _canInviteAdmins = false;
      _canManageAdminPermissions = false;
    });

    try {
      final response = await Supabase.instance.client.functions.invoke(
        'admin-invitations',
        body: {'action': 'check_access'},
      );

      if (!mounted) return;

      if (Supabase.instance.client.auth.currentUser?.id != userId) {
        return;
      }

      final data = response.data;

      if (data is! Map ||
          data['canInviteAdmins'] is! bool ||
          data['canManageAdminPermissions'] is! bool) {
        throw const FormatException('Unexpected access response.');
      }

      setState(() {
        _canInviteAdmins = data['canInviteAdmins'] == true;
        _canManageAdminPermissions = data['canManageAdminPermissions'] == true;
      });

      if (showMessage) {
        _showMessage(data.toString());
      }
    } on FunctionException catch (error) {
      if (!mounted) return;

      final details = error.details;
      final message = details is Map
          ? (details['error'] ?? 'Unable to check access.').toString()
          : 'Request failed (${error.status}).';

      if (showMessage) {
        _showMessage(message);
      }
    } catch (_) {
      if (showMessage) {
        _showMessage('Unable to check administrator access.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _checkingAdminAccess = false;
        });
      }
    }
  }

  Future<void> _loadAccountRole() async {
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
      final profile = await client
          .from('users')
          .select(
            'role, name, phone_num, status, verification_status, profile_image_url',
          )
          .eq('user_id', userId)
          .single();
      if (!current()) return;
      final role = profile['role'];
      if (role is! String) {
        throw const FormatException('Unexpected account role.');
      }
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
      if (memory.observeAccess('account', (role, profile['status']))) return;
      if (role == 'employer') {
        final changed = memory.observeAccess('home-company', (
          company?['company_id'],
          memberRole,
          company?['verification_status'],
        ));
        if (changed) return;
      }
      setState(() {
        _profile = profile;
        _accountRole = role;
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

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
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
