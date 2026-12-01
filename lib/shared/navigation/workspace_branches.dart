import 'package:material_ui/material_ui.dart';

/// Keeps visited navigation branches mounted and marks which one may refresh.
class WorkspaceBranches extends StatelessWidget {
  const WorkspaceBranches({
    super.key,
    required this.index,
    required this.children,
    this.liveOnly = const {},
  });

  final int index;
  final List<Widget> children;
  final Set<int> liveOnly;

  @override
  Widget build(BuildContext context) {
    final shellVisible = ModalRoute.isCurrentOf(context) ?? true;
    return IndexedStack(
      index: index,
      children: [
        for (var i = 0; i < children.length; i++)
          WorkspaceBranch(
            selected: i == index,
            active: i == index && shellVisible,
            child: ExcludeFocus(
              excluding: i != index,
              child: TickerMode(
                enabled: i == index,
                child: i != index && liveOnly.contains(i)
                    ? const SizedBox.shrink()
                    : children[i],
              ),
            ),
          ),
      ],
    );
  }
}

class WorkspaceBranch extends InheritedWidget {
  const WorkspaceBranch({
    super.key,
    required this.selected,
    required this.active,
    required super.child,
  });

  final bool selected;
  final bool active;

  static bool isHosted(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceBranch>() != null;

  static bool isSelected(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceBranch>()?.selected ??
      true;

  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceBranch>()?.active ??
      true;

  static bool isVisible(BuildContext context) =>
      isActive(context) && (ModalRoute.isCurrentOf(context) ?? true);

  @override
  bool updateShouldNotify(WorkspaceBranch oldWidget) =>
      selected != oldWidget.selected || active != oldWidget.active;
}

mixin RefreshOnWorkspaceReturn<T extends StatefulWidget> on State<T> {
  bool? _wasActive;
  late final AppLifecycleListener _lifecycle;

  bool get refreshBeforeBuild => false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_wasActive == true) refreshOnReturn();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
    _lifecycle.dispose();
    super.dispose();
  }

  void refreshOnReturn();
}
