import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/notifications/notifications_page.dart';
import '../../features/chat/chat_unread.dart';
import '../../features/applications/applicant_unseen_controller.dart';
import '../../features/search/universal_search_page.dart';
import '../navigation/app_routes.dart';
import '../navigation/workspace_branches.dart';
import '../navigation/workspace_memory.dart';
import '../navigation/workspace_session.dart';
import 'auth_style.dart';
import '../theme/jobmate_theme.dart';
import '../navigation/workspace_destinations.dart';
import 'responsive_layout.dart';
import 'mobile_back_action.dart';
import 'workspace_account_menu.dart';

const upcomingModules = <(String, IconData)>[];

/// A presentation shell around existing GoRouter pages; no auth or data writes.
class AppWorkspace extends StatelessWidget {
  const AppWorkspace({
    super.key,
    required this.title,
    required this.path,
    required this.role,
    required this.child,
    this.titleWidget,
    this.actions = const [],
    this.leading,
    this.onNavigate,
    this.navigationLocked = false,
    this.focused = false,
    this.backFallback = AppRoutes.home,
    this.navigationGroups,
    this.accountName,
    this.accountAvatarUrl,
    this.onSignOut,
    this.showAccountMenu = true,
    this.navigationActionCounts = const {},
    this.applicantUnseen,
  });
  final String title;
  final Widget? titleWidget;
  final String path;
  final String role;
  final Widget child;
  final List<Widget> actions;
  final Widget? leading;
  final ValueChanged<String>? onNavigate;
  final bool navigationLocked;

  /// Marks focused/detail routes. Admin routes keep primary tabs visible; other
  /// roles retain native Back behavior instead of primary tabs.
  final bool focused;
  final String backFallback;

  /// An Admin page may supply groups derived from its own server access read.
  /// Other Admin pages use the shell's access lookup.
  final Map<String, List<WorkspaceDestination>>? navigationGroups;
  final String? accountName;
  final String? accountAvatarUrl;
  final Future<void> Function()? onSignOut;
  final bool showAccountMenu;

  /// Optional counts supplied by the current authorized page, not fetched here.
  final Map<String, int> navigationActionCounts;
  final ApplicantUnseenController? applicantUnseen;

  ApplicantUnseenController? _employerApplicantUnseen() {
    if (role != 'employer') return null;
    if (applicantUnseen != null) return applicantUnseen;
    try {
      final supabase = Supabase.instance;
      return supabase.isInitialized
          ? ApplicantUnseenController.session(supabase.client)
          : null;
    } on AssertionError {
      // Standalone workspaces can be rendered without Supabase.
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if ((role == 'administrator' || role == 'admin') &&
        navigationGroups == null) {
      final shell = context.dependOnInheritedWidgetOfExactType<_SidebarScope>();
      if (shell != null) {
        return _buildWorkspace(
          context,
          adminWorkspaceDestinations(shell.permissions),
        );
      }
      return _AdminNavigationPermissions(
        builder: (permissions) =>
            _buildWorkspace(context, adminWorkspaceDestinations(permissions)),
      );
    }
    return _buildWorkspace(
      context,
      navigationGroups ?? workspaceDestinations(role),
    );
  }

  Widget _buildWorkspace(
    BuildContext context,
    Map<String, List<WorkspaceDestination>> groups,
  ) => Theme(
    data: JobMateTheme.apply(Theme.of(context)),
    child: LayoutBuilder(
      builder: (context, constraints) {
        // Platform chooses the navigation family; constraints choose its size.
        final sidebar =
            kIsWeb && ResponsiveLayout.usesSidebar(constraints.maxWidth);
        final all = groups.values.expand((items) => items).toList();
        final moreGroups = <String, List<WorkspaceDestination>>{};
        for (final group in groups.entries) {
          final visible = group.value
              .where(
                (item) =>
                    item.$1 != AppRoutes.home &&
                    item.$1 != AppRoutes.browseJobs,
              )
              .toList();
          if (visible.isNotEmpty) moreGroups[group.key] = visible;
        }
        final selected = selectedWorkspacePath(path, all);
        final primary = workspacePrimaryDestinations(role)
            .where((item) => all.any((entry) => entry.$1 == item.$1))
            .toList();
        final detail = focused || leading != null;
        final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        // Keep short landscape forms usable while the software keyboard is up.
        final keepAdminTabsOnDetails =
            role == 'administrator' || role == 'admin';
        final showBottomBar =
            !kIsWeb &&
            !keyboardOpen &&
            (!detail || keepAdminTabsOnDetails) &&
            primary.isNotEmpty;
        final headerActions = <Widget>[
          IconButton(
            tooltip: 'Search jobs and companies',
            onPressed: navigationLocked
                ? null
                : () => showJobMateSearchPanel(context),
            icon: const Icon(Icons.search),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: navigationLocked
                ? null
                : () => kIsWeb
                      ? showNotificationsPanel(context)
                      : context.push<void>(AppRoutes.notifications),
            icon: const Icon(Icons.notifications_none_outlined),
          ),
          ...actions,
        ];

        void navigate(String destination) {
          if (navigationLocked || destination == path) return;
          if (onNavigate != null) {
            onNavigate!(destination);
          } else {
            openWorkspaceDestination(context, destination);
          }
        }

        Widget navigation(
          BuildContext menuContext, {
          bool overlay = false,
          Widget? accountActions,
          bool moreSheet = false,
        }) => _WorkspaceMenu(
          actionCounts: navigationActionCounts,
          applicantUnseen: _employerApplicantUnseen(),
          groups: moreSheet ? moreGroups : groups,
          selected: selected,
          locked: navigationLocked,
          accountActions: accountActions,
          showMoreHeading: moreSheet,
          collapsible:
              role == 'employer' ||
              role == 'job_seeker' ||
              role == 'administrator' ||
              role == 'admin',
          onSelected: (destination) {
            if (navigationLocked) return;
            if (overlay) {
              if (kIsWeb) {
                Scaffold.of(menuContext).closeDrawer();
              } else {
                Navigator.of(menuContext).pop();
              }
            }
            navigate(destination);
          },
        );

        Future<void> signOut() async {
          final router = GoRouter.maybeOf(context);
          try {
            if (onSignOut != null) {
              await onSignOut!();
            } else {
              await Supabase.instance.client.auth.signOut(
                scope: SignOutScope.local,
              );
            }
            router?.go(AppRoutes.home);
          } catch (_) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Unable to sign out. Please retry.'),
              ),
            );
          }
        }

        final settingsPath = switch (role) {
          'employer' => AppRoutes.employerSettings,
          'administrator' || 'admin' => AppRoutes.adminSettings,
          _ => AppRoutes.settings,
        };

        Future<void> account() async {
          if (navigationLocked) return;
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            constraints: const BoxConstraints(maxWidth: 640),
            builder: (sheetContext) => ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * .8,
              ),
              child: SafeArea(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      leading: _MobileAccountAvatar(
                        name: accountName,
                        avatarUrl: accountAvatarUrl,
                      ),
                      title: Text(
                        accountName?.trim().isNotEmpty == true
                            ? accountName!.trim()
                            : 'Your account',
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.account_circle_outlined),
                      title: const Text('My Account'),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        navigate(AppRoutes.profile);
                      },
                    ),
                    if (role == 'employer')
                      ListTile(
                        leading: const Icon(Icons.stars_outlined),
                        title: const Text('Company Reputation'),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          navigate(AppRoutes.employerReputation);
                        },
                      ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          );
        }

        Future<void> more() async {
          if (navigationLocked) return;
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            constraints: const BoxConstraints(maxWidth: 640),
            builder: (sheetContext) => SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .8,
              child: navigation(
                sheetContext,
                overlay: true,
                moreSheet: true,
                accountActions: showAccountMenu
                    ? Column(
                        children: [
                          const Divider(),
                          ListTile(
                            leading: const Icon(Icons.logout),
                            title: const Text('Sign out'),
                            onTap: () {
                              Navigator.of(sheetContext).pop();
                              signOut();
                            },
                          ),
                        ],
                      )
                    : null,
              ),
            ),
          );
        }

        final primaryIndex = primary.indexWhere((item) => item.$1 == selected);
        final accountSelected =
            path == AppRoutes.profile ||
            path == settingsPath ||
            (role == 'employer' && path == AppRoutes.employerReputation);
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final tabWidth =
            constraints.maxWidth / (primary.length + (showAccountMenu ? 2 : 1));
        final tabSpace = tabWidth / textScale;
        final workspace = Scaffold(
          drawer: kIsWeb && !sidebar
              ? Drawer(
                  width: constraints.maxWidth < 360 ? 280 : 288,
                  child: Builder(
                    builder: (drawerContext) =>
                        navigation(drawerContext, overlay: true),
                  ),
                )
              : null,
          drawerEnableOpenDragGesture: !navigationLocked,
          bottomNavigationBar: showBottomBar
              ? NavigationBar(
                  key: const ValueKey('workspace-bottom-navigation'),
                  height: 80 + 32 * (textScale - 1).clamp(0.0, 2.0),
                  selectedIndex: primaryIndex >= 0
                      ? primaryIndex
                      : showAccountMenu && accountSelected
                      ? primary.length
                      : primary.length + (showAccountMenu ? 1 : 0),
                  onDestinationSelected: navigationLocked
                      ? null
                      : (index) {
                          if (showAccountMenu && index == primary.length) {
                            account();
                          } else if (index ==
                              primary.length + (showAccountMenu ? 1 : 0)) {
                            more();
                          } else {
                            navigate(primary[index].$1);
                          }
                        },
                  destinations: [
                    for (final item in primary)
                      NavigationDestination(
                        icon: Icon(
                          item.$1 == AppRoutes.browseJobs
                              ? Icons.work_outline
                              : item.$3,
                        ),
                        label: _primaryLabel(item.$1, tabSpace),
                        tooltip: _primaryLabel(item.$1),
                      ),
                    if (showAccountMenu)
                      NavigationDestination(
                        icon: _MobileAccountAvatar(
                          name: accountName,
                          avatarUrl: accountAvatarUrl,
                        ),
                        label: tabSpace < 46 ? 'Me' : 'Account',
                        tooltip: 'Account',
                      ),
                    const NavigationDestination(
                      icon: Icon(Icons.more_horiz),
                      label: 'More',
                    ),
                  ],
                )
              : null,
          appBar: AppBar(
            toolbarHeight: 56,
            shape: const Border(
              bottom: BorderSide(color: JobMateTheme.divider),
            ),
            automaticallyImplyLeading: false,
            leading: kIsWeb
                ? (sidebar
                      ? null
                      : Builder(
                          builder: (scaffoldContext) => IconButton(
                            tooltip: 'Open navigation menu',
                            onPressed: navigationLocked
                                ? null
                                : () =>
                                      Scaffold.of(scaffoldContext).openDrawer(),
                            icon: const Icon(Icons.menu),
                          ),
                        ))
                : (leading ??
                      (detail
                          ? IconButton(
                              tooltip: 'Back',
                              onPressed: navigationLocked
                                  ? null
                                  : () => returnToPage(context, backFallback),
                              icon: const Icon(Icons.arrow_back),
                            )
                          : null)),
            title: Tooltip(
              message: 'Go to dashboard',
              child: InkWell(
                onTap: navigationLocked ? null : () => navigate(AppRoutes.home),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: constraints.maxWidth >= 600
                      ? const SizedBox(
                          width: 146,
                          child: AuthWordmark(compact: true),
                        )
                      : const Icon(
                          Icons.work_outline_rounded,
                          color: AuthStyle.teal,
                        ),
                ),
              ),
            ),
            actions: [
              ...headerActions,
              if (!showBottomBar &&
                  showAccountMenu &&
                  (role == 'job_seeker' ||
                      role == 'employer' ||
                      role == 'administrator' ||
                      role == 'admin'))
                WorkspaceAccountMenu(
                  role: role,
                  name: accountName,
                  avatarUrl: accountAvatarUrl,
                  locked: navigationLocked,
                  onNavigate: navigate,
                  onSignOut: onSignOut,
                ),
              const SizedBox(width: 8),
            ],
          ),
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sidebar)
                SizedBox(
                  key: const ValueKey('workspace-sidebar'),
                  width: JobMateTheme.sidebarWidth,
                  child: _SidebarAnchor(path: path, child: navigation(context)),
                ),
              Expanded(child: SafeArea(child: child)),
            ],
          ),
        );
        if (!sidebar || (role != 'administrator' && role != 'admin')) {
          return workspace;
        }
        final theme = Theme.of(context);
        final contentInsets = const EdgeInsetsDirectional.fromSTEB(
          JobMateTheme.sidebarWidth + JobMateTheme.space16,
          0,
          JobMateTheme.space16,
          JobMateTheme.space16,
        ).resolve(Directionality.of(context));
        return Theme(
          data: theme.copyWith(
            snackBarTheme: theme.snackBarTheme.copyWith(
              behavior: SnackBarBehavior.floating,
              insetPadding: contentInsets,
            ),
          ),
          child: workspace,
        );
      },
    ),
  );
}

/// The desktop menu lives above the branch navigators. Each page keeps its
/// existing AppBar, drawer, actions and SafeArea, and supplies a menu anchor.
class WorkspaceSidebarHost extends StatefulWidget {
  const WorkspaceSidebarHost({
    super.key,
    required this.memory,
    required this.path,
    required this.child,
  });

  final WorkspaceMemory memory;
  final String path;
  final Widget child;

  @override
  State<WorkspaceSidebarHost> createState() => _WorkspaceSidebarHostState();
}

class _WorkspaceSidebarHostState extends State<WorkspaceSidebarHost> {
  final _link = LayerLink();
  final _placement = ValueNotifier<_SidebarPlacement?>(null);

  @override
  void dispose() {
    _placement.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.memory,
    builder: (context, _) {
      final revision = widget.memory.revision;
      return _AdminNavigationPermissions(
        enabled: widget.path.startsWith('/admin-'),
        location: widget.path,
        revision: revision,
        builder: (permissions) => _SidebarScope(
          link: _link,
          permissions: permissions,
          revision: revision,
          publish: (placement) {
            if (mounted &&
                placement.path == widget.path &&
                placement.revision == widget.memory.revision) {
              _placement.value = placement;
            }
          },
          detach: (anchor) {
            if (mounted && identical(_placement.value?.anchor, anchor)) {
              _placement.value = null;
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              if (kIsWeb)
                Positioned.fill(
                  child: ValueListenableBuilder<_SidebarPlacement?>(
                    valueListenable: _placement,
                    builder: (context, placement, _) {
                      if (placement == null || placement.revision != revision) {
                        return const SizedBox.shrink();
                      }
                      final hidden = placement.path != widget.path;
                      return Offstage(
                        offstage: hidden,
                        child: ExcludeFocus(
                          excluding: hidden,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: CompositedTransformFollower(
                              link: _link,
                              showWhenUnlinked: false,
                              child: SizedBox.fromSize(
                                size: placement.size,
                                child: Theme(
                                  data: JobMateTheme.apply(Theme.of(context)),
                                  child: _sidebarDecoration(placement.menu),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

typedef _SidebarPlacement = ({
  Object anchor,
  String path,
  int revision,
  Size size,
  Widget menu,
});

class _SidebarScope extends InheritedWidget {
  const _SidebarScope({
    required this.link,
    required this.permissions,
    required this.revision,
    required this.publish,
    required this.detach,
    required super.child,
  });
  final LayerLink link;
  final Map<String, dynamic>? permissions;
  final int revision;
  final ValueChanged<_SidebarPlacement> publish;
  final ValueChanged<Object> detach;

  @override
  bool updateShouldNotify(_SidebarScope oldWidget) =>
      permissions != oldWidget.permissions || revision != oldWidget.revision;
}

class _SidebarAnchor extends StatefulWidget {
  const _SidebarAnchor({required this.path, required this.child});

  final String path;
  final Widget child;

  @override
  State<_SidebarAnchor> createState() => _SidebarAnchorState();
}

class _SidebarAnchorState extends State<_SidebarAnchor> {
  final _anchor = Object();
  _SidebarScope? _shell;

  void _detach() {
    final shell = _shell;
    WidgetsBinding.instance.addPostFrameCallback((_) => shell?.detach(_anchor));
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = _shell = context
        .dependOnInheritedWidgetOfExactType<_SidebarScope>();
    if (shell == null) return _sidebarDecoration(widget.child);
    if (!WorkspaceBranch.isSelected(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _detach();
      return const SizedBox.expand();
    }
    return CompositedTransformTarget(
      link: shell.link,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final placement = (
            anchor: _anchor,
            path: widget.path,
            revision: shell.revision,
            size: constraints.biggest,
            menu: widget.child,
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) shell.publish(placement);
          });
          return const SizedBox.expand();
        },
      ),
    );
  }
}

Widget _sidebarDecoration(Widget child) => DecoratedBox(
  decoration: const BoxDecoration(
    border: Border(right: BorderSide(color: JobMateTheme.divider)),
  ),
  child: child,
);

/// Loads sidebar flags for the signed-in Admin. The invitation and
/// permission-management flags come from the protected Edge access check;
/// every protected route/RPC remains authorized by the backend.
class _AdminNavigationPermissions extends StatefulWidget {
  const _AdminNavigationPermissions({
    required this.builder,
    this.enabled = true,
    this.location,
    this.revision = 0,
  });

  final Widget Function(Map<String, dynamic>?) builder;
  final bool enabled;
  final String? location;
  final int revision;

  @override
  State<_AdminNavigationPermissions> createState() =>
      _AdminNavigationPermissionsState();
}

class _AdminNavigationPermissionsState
    extends State<_AdminNavigationPermissions>
    with WidgetsBindingObserver {
  String? _userId;
  Map<String, dynamic>? _permissions;
  StreamSubscription<AuthState>? _authSubscription;
  SupabaseClient? _client;
  DateTime? _lastCheck;
  bool _checking = false;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      final client = Supabase.instance.client;
      _client = client;
      _reload(force: true);
      _authSubscription = client.auth.onAuthStateChange.listen((_) {
        if (mounted) _reload(force: true);
      });
    } catch (_) {
      _userId = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _reload();
    }
  }

  @override
  void didUpdateWidget(covariant _AdminNavigationPermissions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision ||
        widget.location != oldWidget.location ||
        widget.enabled != oldWidget.enabled) {
      _permissions = null;
      _lastCheck = null;
      _checking = false;
      _generation++;
      _reload();
    }
  }

  Future<void> _reload({bool force = false}) async {
    final client = _client;
    if (client == null) return;
    final actor = client.auth.currentSession?.user.id;
    if (_userId != actor) {
      setState(() {
        _userId = actor;
        _permissions = null;
        _lastCheck = null;
        _checking = false;
        _generation++;
      });
    }
    if (!widget.enabled || actor == null || _checking) return;
    final lastCheck = _lastCheck;
    if (!force &&
        lastCheck != null &&
        DateTime.now().difference(lastCheck) < workspaceFreshness) {
      return;
    }
    _checking = true;
    final generation = ++_generation;
    final next = await _load(client, actor, generation);
    if (!_isCurrent(client, actor, generation)) return;
    setState(() {
      _checking = false;
      _lastCheck = next == null ? null : DateTime.now();
      _permissions = next;
    });
  }

  Future<Map<String, dynamic>?> _load(
    SupabaseClient client,
    String? userId,
    int generation,
  ) async {
    if (userId == null) return null;
    try {
      final access = await client.functions.invoke(
        'admin-invitations',
        body: const {'action': 'check_access'},
      );
      if (!_isCurrent(client, userId, generation)) return null;

      final accessData = access.data;
      if (accessData is Map && accessData['isAdmin'] is bool) {
        workspaceSession(client)
            .observeAccess('administrator-active', accessData['isAdmin']);
      }
      if (accessData is! Map ||
          accessData['isAdmin'] != true ||
          accessData['canInviteAdmins'] is! bool ||
          accessData['canManageAdminPermissions'] is! bool) {
        return null;
      }

      // `check_access` is authoritative for invitation and permission-management
      // navigation. The profile row supplies only the remaining sidebar flags.
      final permissions = <String, dynamic>{
        'can_invite_admins': accessData['canInviteAdmins'],
        'can_manage_admin_permissions': accessData['canManageAdminPermissions'],
      };
      try {
        final row = await client
            .from('administrator_profiles')
            .select('*')
            .eq('user_id', userId)
            .maybeSingle();
        if (!_isCurrent(client, userId, generation)) return null;
        if (row != null) {
          permissions.addAll(Map<String, dynamic>.from(row));
          // Never let a profile response override the Edge Function's current
          // authorization decision for either protected destination.
          permissions['can_invite_admins'] = accessData['canInviteAdmins'];
          permissions['can_manage_admin_permissions'] =
              accessData['canManageAdminPermissions'];
        }
      } catch (error) {
        debugPrint('Admin navigation profile lookup failed: $error');
      }
      // Superadmin identity comes from the server-authoritative access action.
      // It grants UI discoverability only; each backend endpoint still performs
      // its own active-account, target, and conflict authorization.
      if (accessData['canManageAdminPermissions'] == true) {
        permissions.addAll(const {
          'can_invite_admins': true,
          'can_review_companies': true,
          'can_manage_user_accounts': true,
          'can_manage_disputes': true,
          'can_manage_company_restrictions': true,
          'can_manage_user_reports': true,
          'can_manage_job_moderation': true,
        });
      }
      if (!_isCurrent(client, userId, generation)) return null;
      workspaceSession(client).observeAccess('administrator-navigation', (
        permissions['can_invite_admins'],
        permissions['can_manage_admin_permissions'],
        permissions['can_review_companies'],
        permissions['can_manage_user_accounts'],
        permissions['can_manage_disputes'],
        permissions['can_manage_company_restrictions'],
        permissions['can_manage_user_reports'],
        permissions['can_manage_job_moderation'],
        permissions['can_view_internal_trust_scores'],
        permissions['can_manage_other_admin_permissions'],
      ));
      return permissions;
    } catch (error) {
      debugPrint('Admin navigation permission lookup failed: $error');
      return null;
    }
  }

  bool _isCurrent(SupabaseClient client, String userId, int generation) =>
      mounted &&
      _generation == generation &&
      client.auth.currentUser?.id == userId;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_permissions);
}

String _primaryLabel(String path, [double space = double.infinity]) =>
    switch (path) {
      AppRoutes.home => 'Home',
      AppRoutes.browseJobs => 'Jobs',
      AppRoutes.jobPostings => 'Posts',
      AppRoutes.applications when space < 43 => 'Sent',
      AppRoutes.applications when space < 78 => 'Applied',
      AppRoutes.applications => 'Applications',
      AppRoutes.workVerification => 'Work',
      AppRoutes.adminUsers => 'Users',
      AppRoutes.adminCompanies => 'Companies',
      AppRoutes.adminPayments when space < 55 => 'Pay',
      AppRoutes.adminPayments => 'Payments',
      _ => 'Profile',
    };

/// One grouped menu shared by wide Web, narrow Web and the native More sheet.
class _WorkspaceMenu extends StatefulWidget {
  const _WorkspaceMenu({
    required this.groups,
    required this.selected,
    required this.locked,
    required this.onSelected,
    this.accountActions,
    this.showMoreHeading = false,
    this.collapsible = true,
    this.actionCounts = const {},
    this.applicantUnseen,
  });
  final Map<String, List<WorkspaceDestination>> groups;
  final String? selected;
  final bool locked;
  final ValueChanged<String> onSelected;
  final Widget? accountActions;
  final bool showMoreHeading;
  final bool collapsible;
  final Map<String, int> actionCounts;
  final ApplicantUnseenController? applicantUnseen;

  @override
  State<_WorkspaceMenu> createState() => _WorkspaceMenuState();
}

class _WorkspaceMenuState extends State<_WorkspaceMenu> {
  final _expanded = <String, bool>{};
  @override
  void didUpdateWidget(covariant _WorkspaceMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      for (final group in widget.groups.entries) {
        if (group.value.any((item) => item.$1 == widget.selected)) {
          _expanded[group.key] = true;
        }
      }
    }
  }

  Widget destination(WorkspaceDestination item) {
    final unseen = widget.applicantUnseen;
    if (item.$1 != AppRoutes.jobPostings || unseen == null) {
      return _destinationTile(item);
    }
    return ListenableBuilder(
      listenable: unseen,
      builder: (context, child) =>
          _destinationTile(item, hasNewApplicants: unseen.hasUnseen),
    );
  }

  Widget _destinationTile(
    WorkspaceDestination item, {
    bool hasNewApplicants = false,
  }) => ListTile(
    minTileHeight: 48,
    selected: widget.selected == item.$1,
    selectedTileColor: JobMateTheme.highlight,
    selectedColor: JobMateTheme.navigation,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
    ),
    textColor: JobMateTheme.onNavigation,
    iconColor: JobMateTheme.navigationMuted,
    leading:
        item.$1 == AppRoutes.messages || item.$1 == AppRoutes.employerMessages
        ? ChatUnreadIcon(icon: item.$3)
        : Icon(item.$3, size: 20),
    title: Text(
      item.$2,
      semanticsLabel: hasNewApplicants ? '${item.$2}, new applications' : null,
    ),
    trailing: hasNewApplicants
        ? const SizedBox.square(
            key: ValueKey('unseen-applicants-dot'),
            dimension: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: JobMateTheme.applicantNotification,
                shape: BoxShape.circle,
              ),
            ),
          )
        : (widget.actionCounts[item.$1] ?? 0) > 0
        ? Tooltip(
            message: '${widget.actionCounts[item.$1]} actions in loaded shifts',
            child: Semantics(
              label: '${widget.actionCounts[item.$1]} actions in loaded shifts',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: JobMateTheme.teal100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${widget.actionCounts[item.$1]}',
                  style: const TextStyle(
                    color: JobMateTheme.teal900,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          )
        : null,
    enabled: !widget.locked,
    onTap: () => widget.onSelected(item.$1),
  );

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: Theme.of(context).colorScheme.copyWith(
        onSurface: JobMateTheme.onNavigation,
        onSurfaceVariant: JobMateTheme.navigationMuted,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: JobMateTheme.onNavigation,
        iconColor: JobMateTheme.navigationMuted,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: JobMateTheme.onNavigation),
      ),
      textTheme: Theme.of(context).textTheme.apply(
        bodyColor: JobMateTheme.onNavigation,
        displayColor: JobMateTheme.onNavigation,
      ),
      dividerColor: Colors.transparent,
      iconTheme: const IconThemeData(color: JobMateTheme.navigationMuted),
      expansionTileTheme: const ExpansionTileThemeData(
        textColor: JobMateTheme.onNavigation,
        collapsedTextColor: JobMateTheme.onNavigation,
        iconColor: JobMateTheme.navigationMuted,
        collapsedIconColor: JobMateTheme.navigationMuted,
      ),
    ),
    child: Material(
      color: JobMateTheme.navigation,
      child: SafeArea(
        child: ListView(
          key: const ValueKey('workspace-navigation'),
          scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
          children: [
            if (widget.showMoreHeading)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 8, 12, 20),
                child: Text(
                  'More',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
              ),
            if (widget.locked)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Finish or cancel your current changes before navigating.',
                ),
              ),
            for (final group in widget.groups.values)
              for (final item in group.where(
                (item) => item.$1 == AppRoutes.home,
              ))
                destination(item),
            for (final group in widget.groups.entries)
              if (group.value.any((item) => item.$1 != AppRoutes.home))
                if (!widget.collapsible)
                  for (final item in group.value.where(
                    (item) => item.$1 != AppRoutes.home,
                  ))
                    destination(item)
                else
                  ExpansionTile(
                    key: ValueKey((group.key, widget.selected)),
                    title: Text(group.key),
                    maintainState: true,
                    enabled: !widget.locked,
                    initiallyExpanded:
                        _expanded[group.key] ??
                        group.value.any((item) => item.$1 == widget.selected),
                    onExpansionChanged: (value) => _expanded[group.key] = value,
                    children: [
                      for (final item in group.value.where(
                        (item) => item.$1 != AppRoutes.home,
                      ))
                        destination(item),
                    ],
                  ),
            ?widget.accountActions,
          ],
        ),
      ),
    ),
  );
}

class _MobileAccountAvatar extends StatefulWidget {
  const _MobileAccountAvatar({this.name, this.avatarUrl});
  final String? name;
  final String? avatarUrl;

  @override
  State<_MobileAccountAvatar> createState() => _MobileAccountAvatarState();
}

class _MobileAccountAvatarState extends State<_MobileAccountAvatar> {
  String? _name;
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    if (widget.avatarUrl == null) _loadAvatar();
  }

  Future<void> _loadAvatar() async {
    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) return;
      final row = await client
          .from('users')
          .select('name, profile_image_url')
          .eq('user_id', userId)
          .maybeSingle();
      if (!mounted || client.auth.currentUser?.id != userId) return;
      setState(() {
        _name = row?['name'] as String?;
        _avatarUrl = row?['profile_image_url'] as String?;
      });
    } catch (_) {
      // Navigation remains available if the optional photo cannot load.
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = (widget.name ?? _name ?? '').trim();
    final avatarUrl = widget.avatarUrl ?? _avatarUrl;
    return CircleAvatar(
      radius: 14,
      backgroundColor: JobMateTheme.teal100,
      child: avatarUrl == null || avatarUrl.isEmpty
          ? Text(name.isEmpty ? 'U' : name[0].toUpperCase())
          : ClipOval(
              child: Image.network(
                avatarUrl,
                width: 28,
                height: 28,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    Text(name.isEmpty ? 'U' : name[0].toUpperCase()),
              ),
            ),
    );
  }
}

class WorkspaceContent extends StatelessWidget {
  const WorkspaceContent({
    super.key,
    required this.child,
    this.maxWidth = 672,
    this.widthPolicy,
    this.title,
    this.centered = false,
    this.scrollKey,
  });
  final Widget child;
  final double maxWidth;
  final ContentWidth? widthPolicy;
  final String? title;
  final bool centered;
  final PageStorageKey<String>? scrollKey;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      key: scrollKey,
      padding: ResponsiveLayout.pagePaddingForWidth(constraints.maxWidth),
      child: ResponsiveContent(
        maxWidth: maxWidth,
        widthPolicy: widthPolicy,
        alignment: centered
            ? Alignment.topCenter
            : AlignmentDirectional.topStart.resolve(Directionality.of(context)),
        child: title == null
            ? child
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title!,
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                  const SizedBox(height: 16),
                  child,
                ],
              ),
      ),
    ),
  );
}

enum WorkspaceCardVariant { summary, listing, form, detail }

class WorkspaceCard extends StatelessWidget {
  const WorkspaceCard({
    super.key,
    this.title = '',
    required this.child,
    this.subtitle,
    this.leading,
    this.footer,
    this.variant = WorkspaceCardVariant.detail,
    this.padding = const EdgeInsets.all(JobMateTheme.space16),
  });
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? footer;
  final WorkspaceCardVariant variant;
  final EdgeInsetsGeometry padding;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: variant == WorkspaceCardVariant.listing
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.start,
      children: [
        if (variant == WorkspaceCardVariant.form && title.isNotEmpty)
          DecoratedBox(
            decoration: const BoxDecoration(
              color: JobMateTheme.background,
              border: Border(bottom: BorderSide(color: JobMateTheme.divider)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JobMateTheme.space16,
                vertical: JobMateTheme.space12,
              ),
              child: _heading(context),
            ),
          ),
        Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (variant != WorkspaceCardVariant.form && title.isNotEmpty) ...[
                _heading(context),
                const SizedBox(height: JobMateTheme.space12),
              ],
              if (subtitle != null) ...[
                Text(
                  subtitle!,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: JobMateTheme.secondary),
                ),
                const SizedBox(height: JobMateTheme.space12),
              ],
              child,
            ],
          ),
        ),
        if (footer != null)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: JobMateTheme.space16,
                  vertical: JobMateTheme.space8,
                ),
                child: footer,
              ),
            ],
          ),
      ],
    ),
  );

  Widget _heading(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (leading != null) ...[leading!, const SizedBox(width: 8)],
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
    ],
  );
}

class WorkspaceStatus extends StatelessWidget {
  const WorkspaceStatus(this.value, {super.key});
  final String value;
  @override
  Widget build(BuildContext context) {
    final color = switch (value) {
      'verified' || 'active' || 'published' => JobMateTheme.success,
      'pending' => JobMateTheme.warning,
      'rejected' || 'suspended' || 'deactivated' => JobMateTheme.error,
      _ => JobMateTheme.body,
    };
    return WorkspaceStatusLabel(
      label: workspaceLabel(value),
      color: color,
      icon: value == 'verified' ? Icons.verified_outlined : Icons.circle,
    );
  }
}

/// Shared badge geometry; callers retain their own labels and status meanings.
class WorkspaceStatusLabel extends StatelessWidget {
  const WorkspaceStatusLabel({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Chip(
    backgroundColor: color.withValues(alpha: .07),
    side: BorderSide(color: color.withValues(alpha: .2)),
    padding: const EdgeInsets.symmetric(horizontal: JobMateTheme.space4),
    visualDensity: VisualDensity.compact,
    avatar: icon == null ? null : Icon(icon, color: color, size: 14),
    label: Text(
      label,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color),
    ),
  );
}

String workspaceLabel(String value) =>
    const {
      'job_seeker': 'Job Seeker',
      'employer': 'Employer',
      'administrator': 'Administrator',
      'not_submitted': 'Not submitted',
      'pending': 'Pending review',
      'verified': 'Verified',
      'rejected': 'Rejected',
      'active': 'Active',
      'suspended': 'Suspended',
      'deactivated': 'Deactivated',
      'owner': 'Owner',
    }[value] ??
    (value.isEmpty ? 'Not available' : value.replaceAll('_', ' '));

class WorkspaceInfo extends StatelessWidget {
  const WorkspaceInfo(this.label, this.value, {super.key});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: JobMateTheme.space8),
    child: LayoutBuilder(
      builder: (context, box) {
        final heading = Text(
          label,
          style: Theme.of(context).textTheme.bodySmall,
        );
        final content = SelectableText(
          value.isEmpty ? 'Not provided' : value,
          style: Theme.of(context).textTheme.bodyMedium,
        );
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        return box.maxWidth >= 500 * scale
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 160, child: heading),
                  Expanded(child: content),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading, const SizedBox(height: 4), content],
              );
      },
    ),
  );
}
