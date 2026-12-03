import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/notifications/notifications_page.dart';
import '../../features/notifications/notifications_feed.dart';
import '../../features/chat/chat_unread.dart';
import '../../features/chat/workforce_chat_source.dart';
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
import 'loading_feedback.dart';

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
    this.breadcrumbSection,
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
    this.loadingLabel,
    this.loadingLeading,
  });
  final String title;
  final Widget? titleWidget;
  final String? breadcrumbSection;
  final String path;
  final String role;
  final Widget child;
  final String? loadingLabel;
  final Widget? loadingLeading;

  Widget get _destinationBody => switch (loadingLabel) {
    final label? => PageLoading(label: label, leading: loadingLeading),
    null => child,
  };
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
    final shell = context
        .dependOnInheritedWidgetOfExactType<_WorkspaceChromeScope>();
    if (shell?.enabled == true) {
      return _HostedWorkspaceContent(workspace: this, scope: shell!);
    }
    if ((role == 'administrator' || role == 'admin') &&
        navigationGroups == null) {
      final permissions = context
          .dependOnInheritedWidgetOfExactType<_AdminNavigationScope>();
      if (permissions != null) {
        return _buildWorkspace(
          context,
          adminWorkspaceDestinations(permissions.permissions),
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
        final session = kIsWeb ? _standaloneWorkspaceSession() : null;
        final compact =
            sidebar &&
            (session?.compactSidebarFor(_canonicalRole(role)) ?? false);
        final sidebarWidth = compact
            ? JobMateTheme.compactSidebarWidth
            : JobMateTheme.sidebarWidth;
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
        final showHeaderAccount =
            showAccountMenu &&
            const {
              'job_seeker',
              'employer',
              'administrator',
              'admin',
            }.contains(role);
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
                : () => context.push<void>(AppRoutes.notifications),
            icon: const NotificationsBell(),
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
          staticSections: kIsWeb,
          compact: compact && !overlay,
          brand: kIsWeb
              ? _WorkspaceBrand(
                  compact: compact && !overlay,
                  onPressed: navigationLocked
                      ? null
                      : () {
                          if (overlay) Scaffold.of(menuContext).closeDrawer();
                          navigate(AppRoutes.home);
                        },
                )
              : null,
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
                    NavigationDestination(
                      icon: role == 'job_seeker' || role == 'employer'
                          ? ChatUnreadIcon(
                              icon: Icons.more_horiz,
                              idleLabel: 'More',
                              showGroupDiscovery: role == 'job_seeker',
                            )
                          : const Icon(Icons.more_horiz),
                      label: 'More',
                    ),
                  ],
                )
              : null,
          appBar: kIsWeb
              ? null
              : AppBar(
                  toolbarHeight: 56,
                  shape: const Border(
                    bottom: BorderSide(color: JobMateTheme.divider),
                  ),
                  automaticallyImplyLeading: false,
                  leading:
                      leading ??
                      (detail
                          ? IconButton(
                              tooltip: 'Back',
                              onPressed: navigationLocked
                                  ? null
                                  : () => returnToPage(context, backFallback),
                              icon: const Icon(Icons.arrow_back),
                            )
                          : null),
                  title: Tooltip(
                    message: 'Go to dashboard',
                    child: InkWell(
                      onTap: navigationLocked
                          ? null
                          : () => navigate(AppRoutes.home),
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
                    if (!showBottomBar && showHeaderAccount)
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
                  width: sidebarWidth,
                  child: navigation(context),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (kIsWeb)
                      Builder(
                        builder: (scaffoldContext) => _WorkspaceWebHeader(
                          role: role,
                          path: path,
                          session: session,
                          groups: groups,
                          selected: selected,
                          fallbackTitle: title,
                          fallbackSection: breadcrumbSection,
                          locked: navigationLocked,
                          toggleTooltip: sidebar
                              ? null
                              : 'Open navigation menu',
                          toggleIcon: Icons.menu,
                          onToggle: () =>
                              Scaffold.of(scaffoldContext).openDrawer(),
                          actions: actions,
                          accountBuilder: showHeaderAccount
                              ? (compact) => WorkspaceAccountMenu(
                                  role: role,
                                  name: accountName,
                                  avatarUrl: accountAvatarUrl,
                                  locked: navigationLocked,
                                  onNavigate: navigate,
                                  onSignOut: onSignOut,
                                  darkChrome: true,
                                  compact: compact,
                                )
                              : null,
                        ),
                      ),
                    Expanded(child: SafeArea(child: _destinationBody)),
                  ],
                ),
              ),
            ],
          ),
        );
        if (!sidebar || (role != 'administrator' && role != 'admin')) {
          return workspace;
        }
        final theme = Theme.of(context);
        final contentInsets = EdgeInsetsDirectional.fromSTEB(
          sidebarWidth + JobMateTheme.space16,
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

/// Shared chrome for the ordinary Web destinations. Focused routes keep their
/// own scaffold and contextual exits, and Android keeps its native navigation.
class WorkspaceSidebarHost extends StatefulWidget {
  const WorkspaceSidebarHost({
    super.key,
    required this.memory,
    required this.path,
    required this.child,
    this.accountLoader,
    this.prefetchDestination,
    this.webChromeForTesting,
  });

  final WorkspaceMemory memory;
  final String path;
  final Widget child;
  final Future<WorkspaceAccount?> Function(bool force)? accountLoader;
  final Future<void> Function(String path)? prefetchDestination;
  @visibleForTesting
  final bool? webChromeForTesting;

  static bool isHosted(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_WorkspaceChromeScope>()?.enabled ??
      false;

  static WorkspaceAccount? activeNativeAccountOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_AdminNavigationScope>()
          ?.account;

  @override
  State<WorkspaceSidebarHost> createState() => _WorkspaceSidebarHostState();
}

class _WorkspaceSidebarHostState extends State<WorkspaceSidebarHost> {
  final _scaffold = GlobalKey<ScaffoldState>();
  WorkspaceAccount? _account;
  ChatUnreadCounts? _workerChatCounts;
  AppWorkspace? _page;
  String? _pagePath;
  bool _homeReady = false;
  int _request = 0;
  bool _accountReading = false;
  bool _prefetching = false;
  DateTime? _accountCheckedAt;
  late int _sessionRevision;
  late final AppLifecycleListener _lifecycle;
  bool get _usesWebChrome => widget.webChromeForTesting ?? kIsWeb;

  @override
  void initState() {
    super.initState();
    _sessionRevision = widget.memory.sessionRevision;
    widget.memory.addListener(_memoryChanged);
    _lifecycle = AppLifecycleListener(
      onResume: () => _loadAccount(force: true),
    );
    _loadAccount();
  }

  @override
  void didUpdateWidget(covariant WorkspaceSidebarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.path != oldWidget.path) {
      _page = null;
      _pagePath = null;
    }
    if (widget.memory != oldWidget.memory) {
      oldWidget.memory.removeListener(_memoryChanged);
      widget.memory.addListener(_memoryChanged);
      _memoryChanged();
    } else if (widget.path != oldWidget.path && !_accountReading) {
      final lastCheck = _accountCheckedAt;
      if (lastCheck == null ||
          DateTime.now().difference(lastCheck) >= workspaceFreshness) {
        _loadAccount();
      }
    }
  }

  void _memoryChanged() {
    if (!mounted) return;
    final differentActor = _account?.id != widget.memory.actorId;
    final sessionChanged = _sessionRevision != widget.memory.sessionRevision;
    _sessionRevision = widget.memory.sessionRevision;
    final observed = widget.memory.observedAccess('account');
    setState(() {
      _page = null;
      _pagePath = null;
      if (differentActor ||
          sessionChanged ||
          (observed != null &&
              observed != (_account?.role, _account?.status))) {
        _account = null;
        _homeReady = false;
        _accountCheckedAt = null;
      }
    });
    _syncWorkerChatCounts();
    _loadAccount();
  }

  void _syncWorkerChatCounts() {
    // A closed drawer or hidden bottom bar may have no Messages icon mounted.
    // Keep the already shared controller alive for the authorized workspace.
    if (!workforceGroupChatEnabled ||
        _account?.id != widget.memory.actorId ||
        _account?.role != 'job_seeker' ||
        _account?.status != 'active') {
      _workerChatCounts?.release();
      _workerChatCounts = null;
    } else if (_workerChatCounts == null) {
      try {
        _workerChatCounts = ChatUnreadCounts.acquire(Supabase.instance.client);
      } on AssertionError {
        // Workspace previews may inject account data without Supabase.
      }
    }
  }

  Future<void> _loadAccount({bool force = false}) async {
    final loader = widget.accountLoader;
    final actor = widget.memory.actorId;
    final revision = widget.memory.revision;
    final request = ++_request;
    _accountReading = false;
    if (loader == null || actor == null) return;
    _accountReading = true;
    WorkspaceAccount? account;
    try {
      account = await loader(force);
    } catch (_) {
      // The route keeps its existing access error and retry UI.
    }
    if (!mounted ||
        request != _request ||
        actor != widget.memory.actorId ||
        revision != widget.memory.revision) {
      return;
    }
    _accountReading = false;
    if (account != null && account.id == actor) {
      _accountCheckedAt = DateTime.now();
      if (account != _account) setState(() => _account = account);
      _syncWorkerChatCounts();
    }
  }

  void _publish(String path, int revision, AppWorkspace page) {
    if (!mounted || widget.path != path || revision != widget.memory.revision) {
      return;
    }
    if (_account == null) {
      // A page can recover from the same initial request failure via Retry.
      if (!_accountReading) _loadAccount();
      return;
    }
    if (page.role.isNotEmpty && _canonicalRole(page.role) != _account?.role) {
      return;
    }
    if (_pagePath == path && identical(_page, page)) return;
    setState(() {
      _pagePath = path;
      _page = page;
      _homeReady = true;
    });
  }

  void _navigate(String destination) {
    final active = _pagePath == widget.path ? _page : null;
    if (active?.navigationLocked == true || destination == widget.path) return;
    final navigate = active?.onNavigate;
    if (navigate != null) {
      navigate(destination);
    } else {
      openWorkspaceDestination(context, destination);
    }
  }

  Future<void> _prefetch(String path) async {
    final prefetch = widget.prefetchDestination;
    if (prefetch == null ||
        _prefetching ||
        path == widget.path ||
        _pagePath != widget.path ||
        _page?.loadingLabel != null ||
        _page?.navigationLocked == true) {
      return;
    }
    _prefetching = true;
    try {
      await prefetch(path);
    } catch (_) {
      // The destination owns its foreground error and retry state.
    } finally {
      _prefetching = false;
    }
  }

  @override
  void dispose() {
    widget.memory.removeListener(_memoryChanged);
    _workerChatCounts?.release();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.accountLoader == null || widget.memory.actorId == null) {
      return widget.child;
    }
    final account = _account?.id == widget.memory.actorId ? _account : null;
    final role = account?.role;
    if (!_usesWebChrome) {
      return _AdminNavigationPermissions(
        enabled: role == 'administrator' && account?.status == 'active',
        revision: widget.memory.revision,
        path: widget.path,
        builder: (permissions) => _AdminNavigationScope(
          permissions: permissions,
          account: account?.status == 'active' ? account : null,
          child: widget.child,
        ),
      );
    }
    final signedIn = widget.memory.actorId != null;
    final active = _pagePath == widget.path ? _page : null;
    final locked = active?.navigationLocked ?? false;
    final showChrome =
        account?.status == 'active' &&
        (widget.path != AppRoutes.home || _homeReady) &&
        (role == 'administrator' || role == 'employer' || role == 'job_seeker');
    return _AdminNavigationPermissions(
      enabled: showChrome && role == 'administrator',
      revision: widget.memory.revision,
      path: widget.path,
      builder: (permissions) {
        final groups = role == 'administrator'
            ? adminWorkspaceDestinations(permissions)
            : workspaceDestinations(role ?? '');
        return Theme(
          data: JobMateTheme.apply(Theme.of(context)),
          child: LayoutBuilder(
            builder: (context, box) {
              final wide =
                  showChrome && ResponsiveLayout.usesSidebar(box.maxWidth);
              final compact =
                  role != null && widget.memory.compactSidebarFor(role);
              final width = wide
                  ? (compact
                        ? JobMateTheme.compactSidebarWidth
                        : JobMateTheme.sidebarWidth)
                  : 0.0;
              final selected = selectedWorkspacePath(
                widget.path,
                groups.values.expand((items) => items),
              );
              final menu = _WorkspaceMenu(
                key: ValueKey(('workspace-menu', account?.id, role)),
                groups: groups,
                selected: selected,
                locked: locked,
                staticSections: true,
                compact: wide && compact,
                brand: _WorkspaceBrand(
                  compact: wide && compact,
                  onPressed: locked
                      ? null
                      : () {
                          if (!wide) _scaffold.currentState?.closeDrawer();
                          _navigate(AppRoutes.home);
                        },
                ),
                onIntent: widget.prefetchDestination == null ? null : _prefetch,
                actionCounts: active?.navigationActionCounts ?? const {},
                applicantUnseen:
                    active?._employerApplicantUnseen() ??
                    _shellApplicantUnseen(role),
                onSelected: (path) {
                  if (!wide) _scaffold.currentState?.closeDrawer();
                  _navigate(path);
                },
              );
              final theme = Theme.of(context);
              return Theme(
                data: wide
                    ? theme.copyWith(
                        snackBarTheme: theme.snackBarTheme.copyWith(
                          behavior: SnackBarBehavior.floating,
                          insetPadding: EdgeInsetsDirectional.fromSTEB(
                            width + JobMateTheme.space16,
                            0,
                            JobMateTheme.space16,
                            JobMateTheme.space16,
                          ).resolve(Directionality.of(context)),
                        ),
                      )
                    : theme,
                child: Scaffold(
                  key: _scaffold,
                  drawer: showChrome && !wide
                      ? Drawer(width: 288, child: menu)
                      : null,
                  drawerEnableOpenDragGesture: !locked,
                  body: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        key: const ValueKey('workspace-sidebar'),
                        width: width,
                        child: wide ? menu : null,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showChrome)
                              _WorkspaceWebHeader(
                                key: const ValueKey('workspace-shared-header'),
                                role: role!,
                                path: widget.path,
                                session: widget.memory,
                                groups: groups,
                                selected: selected,
                                fallbackTitle: active?.title,
                                fallbackSection: active?.breadcrumbSection,
                                locked: locked,
                                toggleTooltip: wide
                                    ? (compact
                                          ? 'Expand sidebar'
                                          : 'Collapse sidebar')
                                    : 'Open navigation menu',
                                toggleIcon: wide
                                    ? (compact
                                          ? LucideIcons.panelLeftOpen
                                          : LucideIcons.panelLeftClose)
                                    : Icons.menu,
                                onToggle: () {
                                  if (!wide) {
                                    _scaffold.currentState?.openDrawer();
                                    return;
                                  }
                                  setState(() {
                                    widget.memory.toggleCompactSidebar(role);
                                  });
                                },
                                actions: active?.actions ?? const [],
                                accountBuilder:
                                    (active?.showAccountMenu ?? true)
                                    ? (compact) => WorkspaceAccountMenu(
                                        key: ValueKey(account!.id),
                                        role: role,
                                        name:
                                            active?.accountName ?? account.name,
                                        avatarUrl:
                                            active?.accountAvatarUrl ??
                                            account.avatarUrl,
                                        onNavigate: _navigate,
                                        onSignOut: active?.onSignOut,
                                        locked: locked,
                                        loadProfile: false,
                                        darkChrome: true,
                                        compact: compact,
                                      )
                                    : null,
                              ),
                            Expanded(
                              child: _WorkspaceChromeScope(
                                enabled: signedIn,
                                role: role,
                                status: account?.status,
                                revision: widget.memory.revision,
                                path: widget.path,
                                publish: _publish,
                                child: widget.child,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

String _canonicalRole(String role) => role == 'admin' ? 'administrator' : role;

WorkspaceMemory? _standaloneWorkspaceSession() {
  try {
    return workspaceSession(Supabase.instance.client);
  } on AssertionError {
    return null;
  }
}

ApplicantUnseenController? _shellApplicantUnseen(String? role) {
  if (role != 'employer') return null;
  try {
    return ApplicantUnseenController.session(Supabase.instance.client);
  } on AssertionError {
    return null;
  }
}

class _WorkspaceChromeScope extends InheritedWidget {
  const _WorkspaceChromeScope({
    required this.enabled,
    required this.role,
    required this.status,
    required this.revision,
    required this.path,
    required this.publish,
    required super.child,
  });

  final bool enabled;
  final String? role;
  final String? status;
  final String path;
  final int revision;
  final void Function(String path, int revision, AppWorkspace page) publish;

  @override
  bool updateShouldNotify(_WorkspaceChromeScope oldWidget) =>
      enabled != oldWidget.enabled ||
      role != oldWidget.role ||
      status != oldWidget.status ||
      path != oldWidget.path ||
      revision != oldWidget.revision;
}

class _AdminNavigationScope extends InheritedWidget {
  const _AdminNavigationScope({
    required this.permissions,
    required super.child,
    this.account,
  });
  final Map<String, dynamic>? permissions;
  final WorkspaceAccount? account;

  @override
  bool updateShouldNotify(_AdminNavigationScope oldWidget) =>
      permissions != oldWidget.permissions || account != oldWidget.account;
}

class _HostedWorkspaceContent extends StatelessWidget {
  const _HostedWorkspaceContent({required this.workspace, required this.scope});

  final AppWorkspace workspace;
  final _WorkspaceChromeScope scope;

  @override
  Widget build(BuildContext context) {
    if (WorkspaceBranch.isActive(context) &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      final router = GoRouter.maybeOf(context);
      final path = router == null
          ? workspace.path
          : GoRouterState.of(context).uri.path;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) scope.publish(path, scope.revision, workspace);
      });
    }
    if (scope.status != null &&
        (scope.status != 'active' ||
            (workspace.role.isNotEmpty &&
                _canonicalRole(workspace.role) != scope.role))) {
      return const Center(
        child: Text('This workspace is unavailable to your account.'),
      );
    }
    return SafeArea(child: workspace._destinationBody);
  }
}

class _WorkspaceBrand extends StatelessWidget {
  const _WorkspaceBrand({required this.compact, required this.onPressed});

  final bool compact;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: JobMateTheme.workspaceHeaderHeight,
    child: InkWell(
      key: const ValueKey('workspace-brand'),
      onTap: onPressed,
      hoverColor: JobMateTheme.navigationHover,
      focusColor: JobMateTheme.navigationControlBorder,
      child: Tooltip(
        message: 'Go to dashboard',
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: compact ? 0 : JobMateTheme.space24,
            end: compact ? 0 : JobMateTheme.space12,
          ),
          child: Align(
            alignment: compact
                ? Alignment.center
                : AlignmentDirectional.centerStart,
            child: AuthWordmark(
              compact: true,
              light: true,
              iconOnly: compact,
              iconColor: JobMateTheme.highlight,
            ),
          ),
        ),
      ),
    ),
  );
}

class _WorkspaceWebHeader extends StatelessWidget {
  const _WorkspaceWebHeader({
    super.key,
    required this.role,
    required this.path,
    required this.session,
    required this.groups,
    required this.selected,
    required this.fallbackTitle,
    required this.fallbackSection,
    required this.locked,
    required this.toggleTooltip,
    required this.toggleIcon,
    required this.onToggle,
    required this.actions,
    required this.accountBuilder,
  });

  final String role;
  final String path;
  final WorkspaceMemory? session;
  final Map<String, List<WorkspaceDestination>> groups;
  final String? selected;
  final String? fallbackTitle;
  final String? fallbackSection;
  final bool locked;
  final String? toggleTooltip;
  final IconData toggleIcon;
  final VoidCallback onToggle;
  final List<Widget> actions;
  final Widget Function(bool compact)? accountBuilder;

  (String?, String?) get _breadcrumb {
    for (final group in groups.entries) {
      for (final item in group.value) {
        if (item.$1 == selected) {
          return (item.$1 == AppRoutes.home ? 'Overview' : group.key, item.$2);
        }
      }
    }
    return (fallbackSection, fallbackTitle);
  }

  @override
  Widget build(BuildContext context) {
    const searchLabel = 'Search jobs and companies';
    final (section, destination) = _breadcrumb;
    final textFits = MediaQuery.textScalerOf(context).scale(14) <= 18;
    final accent = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.focused)) {
        return JobMateTheme.navigationControlBorder;
      }
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.pressed)) {
        return JobMateTheme.navigationHover;
      }
      return null;
    });
    final iconStyle = IconButton.styleFrom(
      foregroundColor: JobMateTheme.onNavigation,
      disabledForegroundColor: JobMateTheme.navigationMuted,
    ).copyWith(overlayColor: accent);
    return ColoredBox(
      color: JobMateTheme.navigation,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: JobMateTheme.workspaceHeaderHeight,
          child: LayoutBuilder(
            builder: (context, box) => AppBar(
              primary: false,
              automaticallyImplyLeading: false,
              centerTitle: false,
              toolbarHeight: JobMateTheme.workspaceHeaderHeight,
              backgroundColor: JobMateTheme.navigation,
              foregroundColor: JobMateTheme.onNavigation,
              shape: const Border(),
              elevation: 0,
              scrolledUnderElevation: 0,
              titleSpacing: JobMateTheme.space8,
              leading: toggleTooltip == null
                  ? null
                  : IconButton(
                      tooltip: toggleTooltip,
                      style: iconStyle,
                      icon: Icon(toggleIcon, size: 20),
                      onPressed: locked ? null : onToggle,
                    ),
              title: destination == null
                  ? null
                  : Row(
                      key: const ValueKey('workspace-breadcrumb'),
                      children: [
                        if (section != null &&
                            textFits &&
                            box.maxWidth >= 640) ...[
                          Flexible(
                            child: Text(
                              section,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: JobMateTheme.controlText.copyWith(
                                color: JobMateTheme.navigationMuted,
                              ),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: JobMateTheme.space4,
                            ),
                            child: Icon(
                              Icons.chevron_right,
                              color: JobMateTheme.navigationMuted,
                              size: 16,
                            ),
                          ),
                        ],
                        Flexible(
                          flex: 2,
                          child: Text(
                            destination,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: JobMateTheme.controlText.copyWith(
                              color: JobMateTheme.onNavigation,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
              actions: [
                if (textFits && box.maxWidth >= 760)
                  UniversalSearchPage(
                    key: ValueKey(('workspace-inline-search', role)),
                    inline: true,
                    session: session,
                    role: role,
                    location: path,
                    locked: locked,
                  )
                else
                  IconButton(
                    tooltip: searchLabel,
                    style: iconStyle,
                    icon: const Icon(Icons.search),
                    onPressed: locked
                        ? null
                        : () =>
                              showJobMateSearchPanel(context, session: session),
                  ),
                IconButton(
                  tooltip: 'Notifications',
                  style: iconStyle,
                  icon: const NotificationsBell(),
                  onPressed: locked
                      ? null
                      : () => showNotificationsPanel(context),
                ),
                ...actions,
                if (accountBuilder != null) accountBuilder!(box.maxWidth < 560),
                const SizedBox(width: JobMateTheme.space8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Loads sidebar flags for the signed-in Admin. The invitation and
/// permission-management flags come from the protected Edge access check;
/// every protected route/RPC remains authorized by the backend.
class _AdminNavigationPermissions extends StatefulWidget {
  const _AdminNavigationPermissions({
    required this.builder,
    this.enabled = true,
    this.revision = 0,
    this.path,
  });

  final Widget Function(Map<String, dynamic>?) builder;
  final bool enabled;
  final int revision;
  final String? path;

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
        widget.enabled != oldWidget.enabled) {
      _permissions = null;
      _lastCheck = null;
      _checking = false;
      _generation++;
      _reload();
    } else if (widget.path != oldWidget.path) {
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
      final access = await checkWorkspaceAdminAccess(client);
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
        final row = await loadWorkspaceAdminProfile(client, userId);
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
    super.key,
    required this.groups,
    required this.selected,
    required this.locked,
    required this.onSelected,
    this.accountActions,
    this.showMoreHeading = false,
    this.collapsible = true,
    this.staticSections = false,
    this.compact = false,
    this.actionCounts = const {},
    this.applicantUnseen,
    this.onIntent,
    this.brand,
  });
  final Map<String, List<WorkspaceDestination>> groups;
  final String? selected;
  final bool locked;
  final ValueChanged<String> onSelected;
  final Widget? accountActions;
  final bool showMoreHeading;
  final bool collapsible;
  final bool staticSections;
  final bool compact;
  final Map<String, int> actionCounts;
  final ApplicantUnseenController? applicantUnseen;
  final ValueChanged<String>? onIntent;
  final Widget? brand;

  @override
  State<_WorkspaceMenu> createState() => _WorkspaceMenuState();
}

class _WorkspaceMenuState extends State<_WorkspaceMenu> {
  final _controllers = <String, ExpansibleController>{};
  bool _animateSelection = false;

  String? _sectionOf(_WorkspaceMenu menu) {
    for (final group in menu.groups.entries) {
      if (group.value.any((item) => item.$1 == menu.selected)) return group.key;
    }
    return null;
  }

  @override
  void didUpdateWidget(covariant _WorkspaceMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.staticSections) {
      if (widget.selected != oldWidget.selected ||
          widget.compact != oldWidget.compact) {
        _animateSelection =
            widget.compact == oldWidget.compact &&
            widget.selected != oldWidget.selected &&
            _sectionOf(widget) != null &&
            _sectionOf(widget) == _sectionOf(oldWidget);
      }
      return;
    }
    if (oldWidget.selected != widget.selected) {
      for (final group in widget.groups.entries) {
        if (group.value.any((item) => item.$1 == widget.selected)) {
          final selected = widget.selected;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && widget.selected == selected) {
              _controllers[group.key]?.expand();
            }
          });
        }
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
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
  }) {
    final selected = widget.selected == item.$1;
    return ListTile(
      minTileHeight: 48,
      selected: selected,
      selectedTileColor: JobMateTheme.highlight,
      selectedColor: JobMateTheme.navigation,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
      ),
      textColor: JobMateTheme.onNavigation,
      iconColor: JobMateTheme.navigationMuted,
      leading:
          item.$1 == AppRoutes.messages ||
              item.$1 == AppRoutes.employerMessages ||
              item.$1 == AppRoutes.adminMessages
          ? ChatUnreadIcon(
              icon: item.$3,
              mediationOnly: item.$1 == AppRoutes.adminMessages,
              showCount: item.$1 == AppRoutes.adminMessages,
              showGroupDiscovery: item.$1 == AppRoutes.messages,
            )
          : Icon(item.$3, size: 20),
      title: Text(
        item.$2,
        semanticsLabel: hasNewApplicants
            ? '${item.$2}, new applications'
            : null,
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
              message:
                  '${widget.actionCounts[item.$1]} actions in loaded shifts',
              child: Semantics(
                label:
                    '${widget.actionCounts[item.$1]} actions in loaded shifts',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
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
  }

  Widget _staticLink(WorkspaceDestination item) {
    final unseen = widget.applicantUnseen;
    if (item.$1 == AppRoutes.jobPostings && unseen != null) {
      return ListenableBuilder(
        listenable: unseen,
        builder: (_, _) =>
            _staticTile(item, hasNewApplicants: unseen.hasUnseen),
      );
    }
    return _staticTile(item);
  }

  Widget _staticTile(
    WorkspaceDestination item, {
    bool hasNewApplicants = false,
  }) {
    final selected = widget.selected == item.$1;
    final adminMessages = item.$1 == AppRoutes.adminMessages;
    final color = selected
        ? JobMateTheme.navigation
        : JobMateTheme.onNavigation;
    final actionCount = widget.actionCounts[item.$1] ?? 0;
    final label = [
      item.$2,
      if (hasNewApplicants) 'new applications',
      if (actionCount > 0) '$actionCount actions in loaded shifts',
    ].join(', ');
    final destinationLabel = ExcludeSemantics(
      child: Text(
        item.$2,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: color,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
    final icon = IconTheme(
      data: IconThemeData(
        color: selected ? color : JobMateTheme.navigationMuted,
        size: 20,
      ),
      child:
          item.$1 == AppRoutes.messages ||
              item.$1 == AppRoutes.employerMessages ||
              item.$1 == AppRoutes.adminMessages
          ? ChatUnreadIcon(
              icon: item.$3,
              mediationOnly: adminMessages,
              showCount: adminMessages,
              expandedLabel: adminMessages && !widget.compact
                  ? destinationLabel
                  : null,
              showGroupDiscovery: item.$1 == AppRoutes.messages,
            )
          : Icon(item.$3),
    );
    const dot = SizedBox.square(
      dimension: 8,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: JobMateTheme.applicantNotification,
          shape: BoxShape.circle,
        ),
      ),
    );
    final tile = Semantics(
      selected: selected,
      button: true,
      enabled: !widget.locked,
      label: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
          key: ValueKey(('workspace-destination', item.$1)),
          hoverColor: selected ? null : JobMateTheme.navigationHover,
          focusColor: selected ? null : JobMateTheme.navigationControlBorder,
          onTap: widget.locked ? null : () => widget.onSelected(item.$1),
          onHover: (hovering) {
            if (hovering && !widget.locked) widget.onIntent?.call(item.$1);
          },
          child: ExcludeSemantics(
            excluding: !adminMessages,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JobMateTheme.space12,
              ),
              child: widget.compact
                  ? Center(
                      child: Badge(
                        isLabelVisible: hasNewApplicants || actionCount > 0,
                        backgroundColor: JobMateTheme.applicantNotification,
                        child: icon,
                      ),
                    )
                  : adminMessages
                  ? icon
                  : Row(
                      children: [
                        icon,
                        const SizedBox(width: JobMateTheme.space12),
                        Expanded(child: destinationLabel),
                        if (hasNewApplicants) ...[
                          const SizedBox(width: JobMateTheme.space8),
                          dot,
                        ],
                        if (actionCount > 0) ...[
                          const SizedBox(width: JobMateTheme.space8),
                          Text('$actionCount', style: TextStyle(color: color)),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    return widget.compact
        ? Tooltip(message: label, excludeFromSemantics: true, child: tile)
        : tile;
  }

  Widget _staticMenu(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final rowHeight = widget.compact
        ? 48.0
        : (textScaler.scale(14) * 2 + 16).clamp(48.0, 120.0);
    final headingHeight = (textScaler.scale(12) + 24).clamp(36.0, 92.0);
    final rows = <Widget>[];
    var height = 0.0;
    double? selectionTop;
    for (final group in widget.groups.entries.where(
      (group) => group.value.isNotEmpty,
    )) {
      if (widget.compact) {
        if (rows.isNotEmpty) {
          rows.add(
            const Divider(
              height: JobMateTheme.space16,
              color: JobMateTheme.navigationDivider,
            ),
          );
          height += JobMateTheme.space16;
        }
      } else {
        rows.add(
          SizedBox(
            height: headingHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JobMateTheme.space12,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Semantics(
                  header: true,
                  child: Text(
                    group.key.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: JobMateTheme.navigationMuted,
                      letterSpacing: .8,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        height += headingHeight;
      }
      for (final item in group.value) {
        if (item.$1 == widget.selected) selectionTop = height;
        rows.add(SizedBox(height: rowHeight, child: _staticLink(item)));
        height += rowHeight;
      }
    }
    return ListView(
      key: const ValueKey('workspace-navigation'),
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? JobMateTheme.space8 : JobMateTheme.space12,
        vertical: JobMateTheme.space16,
      ),
      children: [
        if (widget.locked && !widget.compact)
          const Padding(
            padding: EdgeInsets.all(JobMateTheme.space12),
            child: Text(
              'Finish or cancel your current changes before navigating.',
            ),
          ),
        Stack(
          children: [
            if (selectionTop != null)
              AnimatedPositionedDirectional(
                key: const ValueKey('workspace-active-indicator'),
                duration:
                    !MediaQuery.disableAnimationsOf(context) &&
                        _animateSelection
                    ? JobMateTheme.workspaceMotion
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                top: selectionTop + JobMateTheme.space4,
                start: 0,
                end: 0,
                height: rowHeight - JobMateTheme.space8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: JobMateTheme.highlight,
                    borderRadius: BorderRadius.circular(
                      JobMateTheme.controlRadius,
                    ),
                  ),
                ),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ],
        ),
        ?widget.accountActions,
      ],
    );
  }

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
        child: widget.staticSections
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?widget.brand,
                  Expanded(child: _staticMenu(context)),
                ],
              )
            : ListView(
                key: const ValueKey('workspace-navigation'),
                scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
                children: [
                  if (widget.showMoreHeading)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 8, 12, 20),
                      child: Text(
                        'More',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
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
                          key: PageStorageKey((
                            'workspace-sidebar-section',
                            group.key,
                          )),
                          controller: _controllers.putIfAbsent(
                            group.key,
                            ExpansibleController.new,
                          ),
                          title: Text(group.key),
                          maintainState: true,
                          enabled: !widget.locked,
                          initiallyExpanded: group.value.any(
                            (item) => item.$1 == widget.selected,
                          ),
                          expansionAnimationStyle:
                              MediaQuery.disableAnimationsOf(context)
                              ? AnimationStyle.noAnimation
                              : null,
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
      final account = await loadWorkspaceAccount(client, reuseFresh: true);
      if (!mounted ||
          account?.id != userId ||
          client.auth.currentUser?.id != userId) {
        return;
      }
      setState(() {
        _name = account?.name;
        _avatarUrl = account?.avatarUrl;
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
  const WorkspaceStatus(this.value, {super.key, this.label});
  final String value;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final color = switch (value) {
      'verified' || 'active' || 'published' => JobMateTheme.success,
      'pending' => JobMateTheme.warning,
      'rejected' || 'suspended' || 'deactivated' => JobMateTheme.error,
      _ => JobMateTheme.body,
    };
    return WorkspaceStatusLabel(
      label: label ?? workspaceLabel(value),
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
