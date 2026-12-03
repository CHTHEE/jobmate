import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:go_router/go_router.dart';

import '../navigation/app_routes.dart';
import '../theme/jobmate_theme.dart';
import 'responsive_layout.dart';

enum _AccountAction { account, reputation, signOut }

/// Account entry point on workspace pages, including direct URLs.
class WorkspaceAccountMenu extends StatefulWidget {
  const WorkspaceAccountMenu({
    super.key,
    required this.role,
    required this.onNavigate,
    this.name,
    this.avatarUrl,
    this.onSignOut,
    this.locked = false,
    this.loadProfile = true,
    this.darkChrome = false,
    this.compact = false,
  });

  final String role;
  final ValueChanged<String> onNavigate;
  final String? name;
  final String? avatarUrl;
  final Future<void> Function()? onSignOut;
  final bool locked;
  final bool loadProfile;
  final bool darkChrome;
  final bool compact;

  @override
  State<WorkspaceAccountMenu> createState() => _WorkspaceAccountMenuState();
}

class _WorkspaceAccountMenuState extends State<WorkspaceAccountMenu> {
  String? _loadedName;
  String? _loadedAvatarUrl;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    // Dashboard supplies its already loaded profile; other pages read only the
    // two fields needed for the header. Widget previews may have no Supabase.
    if (!widget.loadProfile || widget.name?.trim().isNotEmpty == true) return;
    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) return;
      final profile = await client
          .from('users')
          .select('name, profile_image_url')
          .eq('user_id', userId)
          .maybeSingle();
      if (!mounted || client.auth.currentUser?.id != userId) return;
      setState(() {
        _loadedName = profile?['name'] as String?;
        _loadedAvatarUrl = profile?['profile_image_url'] as String?;
      });
    } catch (_) {
      // The account menu still provides navigation and sign-out if this
      // optional header read fails.
    }
  }

  Future<void> _signOut() async {
    // Capture the root router before auth listeners dispose this nested page.
    // Do not call its page-specific navigation callback, which may push Home
    // onto the still-protected detail stack instead of replacing that stack.
    final router = GoRouter.maybeOf(context);
    try {
      if (widget.onSignOut != null) {
        await widget.onSignOut!();
      } else {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      }
      router?.go(AppRoutes.home);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to sign out. Please retry.')),
      );
    }
  }

  String get _name {
    final value = widget.name?.trim();
    return value != null && value.isNotEmpty
        ? value
        : (_loadedName?.trim().isNotEmpty == true
              ? _loadedName!.trim()
              : 'Your account');
  }

  String get _initials {
    if (_name == 'Your account') return 'U';
    final parts = _name.split(RegExp(r'\s+'));
    return parts.length > 1
        ? '${parts.first[0]}${parts.last[0]}'.toUpperCase()
        : parts.first
              .substring(0, parts.first.length.clamp(1, 2))
              .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final avatarUrl = widget.avatarUrl ?? _loadedAvatarUrl;
    final showLabel =
        !widget.compact &&
        ResponsiveLayout.usesSidebar(MediaQuery.sizeOf(context).width) &&
        MediaQuery.textScalerOf(context).scale(14) <= 18;
    return PopupMenuButton<_AccountAction>(
      key: const ValueKey('workspace-account-menu'),
      borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
      tooltip: 'Account menu',
      enabled: !widget.locked,
      onSelected: (action) {
        switch (action) {
          case _AccountAction.account:
            widget.onNavigate(AppRoutes.profile);
          case _AccountAction.reputation:
            widget.onNavigate(AppRoutes.employerReputation);
          case _AccountAction.signOut:
            _signOut();
        }
      },
      itemBuilder: (context) {
        final theme = Theme.of(context);
        final popupTheme = PopupMenuTheme.of(context);
        final labelStyle = theme.useMaterial3
            ? popupTheme.labelTextStyle?.resolve(const {})
            : popupTheme.textStyle;
        final foreground = labelStyle?.color ?? theme.colorScheme.onSurface;
        return [
          PopupMenuItem(
            value: _AccountAction.account,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.person_outline, color: foreground),
                const SizedBox(width: 12),
                const Flexible(child: Text('My Account')),
              ],
            ),
          ),
          if (widget.role == 'employer')
            PopupMenuItem(
              value: _AccountAction.reputation,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.stars_outlined, color: foreground),
                  const SizedBox(width: 12),
                  const Flexible(child: Text('Company Reputation')),
                ],
              ),
            ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _AccountAction.signOut,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.logout, color: foreground),
                const SizedBox(width: 12),
                const Flexible(child: Text('Sign out')),
              ],
            ),
          ),
        ];
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: JobMateTheme.space8,
          vertical: JobMateTheme.space4,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: JobMateTheme.teal100,
              child: avatarUrl != null && avatarUrl.isNotEmpty
                  ? ClipOval(
                      child: Image.network(
                        avatarUrl,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Text(_initials),
                      ),
                    )
                  : Text(_initials),
            ),
            if (showLabel) ...[
              const SizedBox(width: JobMateTheme.space8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: widget.darkChrome
                            ? JobMateTheme.onNavigation
                            : null,
                      ),
                    ),
                    Text(
                      widget.role == 'employer'
                          ? 'Employer'
                          : widget.role == 'administrator' ||
                                widget.role == 'admin'
                          ? 'Administrator'
                          : 'Job Seeker',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        color: widget.darkChrome
                            ? JobMateTheme.navigationMuted
                            : JobMateTheme.body,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(width: 4),
            Icon(
              Icons.expand_more,
              size: 20,
              color: widget.darkChrome ? JobMateTheme.navigationMuted : null,
            ),
          ],
        ),
      ),
    );
  }
}
