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
  bool? _wasSelected;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final selected = WorkspaceBranch.isSelected(context);
    if (selected && _wasSelected == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && WorkspaceBranch.isVisible(context)) refreshOnReturn();
      });
    }
    _wasSelected = selected;
  }

  void refreshOnReturn();
}
