import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/jobmate_theme.dart';
import 'workspace_destinations.dart';

final workspaceTransitionGroups = {
  for (final role in ['administrator', 'employer', 'job_seeker'])
    for (final section in workspaceDestinations(role).entries)
      if (section.value.length > 1)
        for (final destination in section.value) destination.$1: section.key,
};

/// Keeps visited navigation branches mounted and marks which one may refresh.
class WorkspaceBranches extends StatefulWidget {
  const WorkspaceBranches({
    super.key,
    required this.index,
    required this.children,
    this.liveOnly = const {},
    this.transitionGroups = const {},
    this.animateContent = false,
  });

  final int index;
  final List<Widget> children;
  final Set<int> liveOnly;
  final Map<int, String> transitionGroups;
  final bool animateContent;

  @override
  State<WorkspaceBranches> createState() => _WorkspaceBranchesState();
}

class _WorkspaceBranchesState extends State<WorkspaceBranches> {
  bool _animateEntry = false;

  @override
  void didUpdateWidget(covariant WorkspaceBranches oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index) return;
    final group = widget.transitionGroups[widget.index];
    _animateEntry =
        group != null && group == oldWidget.transitionGroups[oldWidget.index];
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    final children = widget.children;
    final shellVisible = ModalRoute.isCurrentOf(context) ?? true;
    return IndexedStack(
      index: index,
      children: [
        for (var i = 0; i < children.length; i++)
          WorkspaceBranch(
            selected: i == index,
            active: i == index && shellVisible,
            animateEntry: i == index && _animateEntry,
            child: ExcludeFocus(
              excluding: i != index,
              child: TickerMode(
                enabled: i == index,
                child: _branchContent(
                  i != index && widget.liveOnly.contains(i)
                      ? const SizedBox.shrink()
                      : children[i],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _branchContent(Widget child) =>
      widget.animateContent ? _WorkspaceContentTransition(child: child) : child;
}

class _WorkspaceContentTransition extends StatefulWidget {
  const _WorkspaceContentTransition({required this.child});

  final Widget child;

  @override
  State<_WorkspaceContentTransition> createState() =>
      _WorkspaceContentTransitionState();
}

class _WorkspaceContentTransitionState
    extends State<_WorkspaceContentTransition>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: JobMateTheme.workspaceMotion,
    value: 1,
  );
  late final _curve = _motion.drive(CurveTween(curve: Curves.easeOutCubic));
  bool _selected = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final selected = WorkspaceBranch.isSelected(context);
    final animate = WorkspaceBranch.animatesEntry(context);
    if (!selected || MediaQuery.disableAnimationsOf(context)) {
      _motion.value = 1;
    } else if (!_selected && animate) {
      _motion.forward(from: 0);
    }
    _selected = selected;
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: FadeTransition(
      key: const ValueKey('workspace-content-transition'),
      opacity: _curve.drive(Tween(begin: .92, end: 1.0)),
      child: SlideTransition(
        position: _curve.drive(
          Tween(begin: const Offset(.012, 0), end: Offset.zero),
        ),
        textDirection: Directionality.of(context),
        child: widget.child,
      ),
    ),
  );
}

class WorkspaceBranch extends InheritedWidget {
  const WorkspaceBranch({
    super.key,
    required this.selected,
    required this.active,
    this.animateEntry = false,
    required super.child,
  });

  final bool selected;
  final bool active;
  final bool animateEntry;

  static bool isHosted(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceBranch>() != null;

  static bool isSelected(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceBranch>()?.selected ??
      true;

  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceBranch>()?.active ??
      true;

  static bool animatesEntry(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<WorkspaceBranch>()
          ?.animateEntry ??
      false;

  static bool isVisible(BuildContext context) =>
      isActive(context) && (ModalRoute.isCurrentOf(context) ?? true);

  @override
  bool updateShouldNotify(WorkspaceBranch oldWidget) =>
      selected != oldWidget.selected ||
      active != oldWidget.active ||
      animateEntry != oldWidget.animateEntry;
}

mixin RefreshOnWorkspaceReturn<T extends StatefulWidget> on State<T> {
  bool? _wasActive;
  late final AppLifecycleListener _lifecycle;
  Timer? _workspaceRefreshTimer;

  bool get refreshBeforeBuild => false;
  Duration? get workspaceRefreshInterval => null;

  void _syncWorkspaceTimer() {
    final interval = workspaceRefreshInterval;
    if (interval == null) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!WorkspaceBranch.isVisible(context) ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      _stopWorkspaceTimer();
      return;
    }
    _workspaceRefreshTimer ??= Timer.periodic(
      interval,
      (_) => _refreshVisibleWorkspace(),
    );
  }

  void _stopWorkspaceTimer() {
    _workspaceRefreshTimer?.cancel();
    _workspaceRefreshTimer = null;
  }

  void _refreshVisibleWorkspace() {
    if (!mounted || !WorkspaceBranch.isVisible(context)) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == null || lifecycle == AppLifecycleState.resumed) {
      refreshOnReturn();
    }
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (workspaceRefreshInterval != null) {
          _syncWorkspaceTimer();
          _refreshVisibleWorkspace();
        } else if (_wasActive == true) {
          refreshOnReturn();
        }
      },
      onInactive: _stopWorkspaceTimer,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncWorkspaceTimer();
    if (!WorkspaceBranch.isHosted(context)) return;
    final active = WorkspaceBranch.isActive(context);
    final returning = active && _wasActive == false;
    _wasActive = active;
    if (!returning) return;
    if (refreshBeforeBuild) {
      refreshOnReturn();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _wasActive == true) refreshOnReturn();
      });
    }
  }

  @override
  void dispose() {
    _stopWorkspaceTimer();
    _lifecycle.dispose();
    super.dispose();
  }

  void refreshOnReturn();
}
