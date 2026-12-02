import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_destinations.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/widgets/mobile_back_action.dart';
import '../../shared/widgets/responsive_layout.dart';
import 'module2_repository.dart';
import 'my_applications_repository.dart';

class Module2Gate extends StatefulWidget {
  const Module2Gate({
    super.key,
    required this.role,
    required this.child,
    this.checkAccess,
    this.workspacePath,
    this.reuseFreshAccess = false,
  });
  final String role;
  final Widget child;
  final Future<bool> Function()? checkAccess;
  final String? workspacePath;
  final bool reuseFreshAccess;
  @override
  State<Module2Gate> createState() => _Module2GateState();
}

class _Module2GateState extends State<Module2Gate>
    with RefreshOnWorkspaceReturn<Module2Gate> {
  late Future<bool> access = load();
  bool _checkingAccessInFlight = false;

  @override
  bool get refreshBeforeBuild => true;

  @override
  void refreshOnReturn() {
    if (_checkingAccessInFlight) return;
    if (widget.checkAccess == null && WorkspaceSidebarHost.isHosted(context)) {
      final client = Supabase.instance.client;
      final recent = recentWorkspaceAccount(client);
      if (recent?.role == widget.role &&
          recent?.status == 'active' &&
          (!widget.reuseFreshAccess ||
              client.auth.currentSession?.isExpired == false)) {
        return;
      }
    }
    setState(() {
      access = load();
    });
  }

  Future<bool> load() {
    _checkingAccessInFlight = true;
    return Future<bool>.sync(_readAccess).whenComplete(() {
      _checkingAccessInFlight = false;
    });
  }

  Future<bool> _readAccess() {
    final checkAccess = widget.checkAccess;
    if (checkAccess != null) return checkAccess();
    final client = Supabase.instance.client;
    final hosted =
        WorkspaceSidebarHost.isHosted(context) ||
        widget.reuseFreshAccess && WorkspaceBranch.isHosted(context);
    final reuseFresh =
        hosted &&
        (!widget.reuseFreshAccess ||
            client.auth.currentSession?.isExpired == false);
    if (reuseFresh) {
      final recent = recentWorkspaceAccount(client);
      if (recent != null) {
        return SynchronousFuture(
          recent.role == widget.role && recent.status == 'active',
        );
      }
    }
    return verifyWorkspaceRole(client, widget.role, reuseFresh: reuseFresh);
  }

  Widget _checkingAccess(BuildContext context) {
    const label = 'Checking account access';
    final router = GoRouter.maybeOf(context);
    final path =
        widget.workspacePath ??
        (router == null ? null : GoRouterState.of(context).uri.path);
    final account = WorkspaceSidebarHost.activeNativeAccountOf(context);
    final title = path == null
        ? null
        : workspaceDestinations(widget.role).values
              .expand((destinations) => destinations)
              .where((destination) => destination.$1 == path)
              .firstOrNull
              ?.$2;
    if (WorkspaceSidebarHost.isHosted(context)) {
      return const PageLoading(label: label);
    }
    if (account != null &&
        account.role == widget.role &&
        path != null &&
        WorkspaceBranch.isHosted(context)) {
      return AppWorkspace(
        title: title ?? 'Account access',
        path: path,
        role: widget.role,
        accountName: account.name,
        accountAvatarUrl: account.avatarUrl ?? '',
        child: const PageLoading(label: label),
      );
    }
    return Scaffold(
      backgroundColor: JobMateTheme.background,
      appBar: router == null
          ? null
          : const ResponsivePageAppBar(title: Text('Account access')),
      body: const SafeArea(child: PageLoading(label: label)),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: access,
    builder: (context, snapshot) {
      final checking = snapshot.connectionState != ConnectionState.done;
      final allowed = snapshot.data == true;
      if (checking || allowed) {
        return Stack(
          fit: StackFit.expand,
          children: [
            if (allowed)
              Offstage(
                offstage: checking,
                child: TickerMode(
                  enabled: !checking,
                  child: ExcludeFocus(excluding: checking, child: widget.child),
                ),
              ),
            if (checking) _checkingAccess(context),
          ],
        );
      }
      return Scaffold(
        appBar: const ResponsivePageAppBar(title: Text('Account access')),
        body: Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: ResponsiveLayout.pagePadding(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ModuleState(
                    title: snapshot.hasError
                        ? 'Unable to check access'
                        : 'Page unavailable',
                    message: snapshot.hasError
                        ? 'Check your connection and retry.'
                        : 'An active ${widget.role.replaceAll('_', ' ')} account is required.',
                    action: snapshot.hasError
                        ? () => setState(() {
                            access = load();
                          })
                        : null,
                  ),
                  if (GoRouter.maybeOf(context) != null)
                    TextButton(
                      onPressed: () => context.go(AppRoutes.home),
                      child: const Text('Back to Dashboard'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class DemoNotice extends StatelessWidget {
  const DemoNotice({super.key});
  @override
  Widget build(BuildContext context) => const PreviewNotice(
    'Fictional jobs, companies, profiles and applications. No real application is sent or resume shared.',
  );
}

class ModuleState extends StatelessWidget {
  const ModuleState({
    super.key,
    required this.title,
    required this.message,
    this.action,
    this.actionLabel = 'Retry',
  });
  final String title, message, actionLabel;
  final VoidCallback? action;
  @override
  Widget build(BuildContext context) => WorkspaceCard(
    title: title,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          message,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: JobMateTheme.secondary),
        ),
        if (action != null) ...[
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(onPressed: action, child: Text(actionLabel)),
          ),
        ],
      ],
    ),
  );
}

class StageBadge extends StatelessWidget {
  const StageBadge(this.stage, {super.key, this.label});
  final ApplicationStage stage;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final color = switch (stage) {
      ApplicationStage.rejected => JobMateTheme.error,
      ApplicationStage.withdrawn => JobMateTheme.secondary,
      ApplicationStage.offered => JobMateTheme.primary,
      ApplicationStage.applied ||
      ApplicationStage.interview => JobMateTheme.information,
      ApplicationStage.shortlisted => JobMateTheme.warning,
      ApplicationStage.hired => JobMateTheme.success,
    };
    return WorkspaceStatusLabel(label: label ?? stage.label, color: color);
  }
}

class MyApplicationStatusBadge extends StatelessWidget {
  const MyApplicationStatusBadge(this.status, {super.key, this.label});
  final MyApplicationStatus status;
  final String? label;
  @override
  Widget build(BuildContext context) => StageBadge(switch (status) {
    MyApplicationStatus.submitted => ApplicationStage.applied,
    MyApplicationStatus.shortlisted => ApplicationStage.shortlisted,
    MyApplicationStatus.interview => ApplicationStage.interview,
    MyApplicationStatus.offered => ApplicationStage.offered,
    MyApplicationStatus.hired => ApplicationStage.hired,
    MyApplicationStatus.rejected ||
    MyApplicationStatus.declined => ApplicationStage.rejected,
    MyApplicationStatus.withdrawn => ApplicationStage.withdrawn,
  }, label: label ?? status.label);
}

class ModuleSelect extends StatelessWidget {
  const ModuleSelect({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String label, value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => ResponsiveFilter(
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label:$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: options.entries
          .map(
            (e) => DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    ),
  );
}

Future<T?> moduleModal<T>(
  BuildContext context,
  Widget child, {
  double maxWidth = 448,
  double heightFraction = .85,
  bool barrierDismissible = false,
  bool enableDrag = false,
}) {
  if (ResponsiveLayout.isCompact(context)) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: barrierDismissible,
      enableDrag: enableDrag,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .94,
        ),
        child: child,
      ),
    );
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (_) => Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: JobMateTheme.space24,
        vertical: JobMateTheme.space16,
      ),
      child: SizedBox(
        width: maxWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * heightFraction,
          ),
          child: child,
        ),
      ),
    ),
  );
}

class ModalBody extends StatelessWidget {
  const ModalBody({
    super.key,
    required this.title,
    required this.children,
    required this.actions,
    this.onClose,
    this.closeEnabled = true,
  });
  final String title;
  final List<Widget> children, actions;

  /// Caller owns dirty-input confirmation and busy-state protection.
  final VoidCallback? onClose;
  final bool closeEnabled;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final header = Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                ),
                if (onClose != null) ...[
                  const SizedBox(width: JobMateTheme.space8),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: closeEnabled ? onClose : null,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ],
            ),
          );
          final body = Padding(
            padding: const EdgeInsets.all(JobMateTheme.space16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          );
          final footer = Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: JobMateTheme.space16,
              vertical: JobMateTheme.space12,
            ),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: JobMateTheme.actionGap,
              runSpacing: JobMateTheme.actionGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
          );
          // At very short heights or large text, let the whole panel scroll.
          // Pinning chrome here would leave no usable room for its content.
          if (!constraints.hasBoundedHeight ||
              constraints.maxHeight < 320 * textScale) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const Divider(height: 1),
                  body,
                  if (actions.isNotEmpty) ...[const Divider(height: 1), footer],
                ],
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              const Divider(height: 1),
              Flexible(
                fit: constraints.hasTightHeight ? FlexFit.tight : FlexFit.loose,
                child: SingleChildScrollView(child: body),
              ),
              if (actions.isNotEmpty) ...[const Divider(height: 1), footer],
            ],
          );
        },
      ),
    ),
  );
}

void moduleBack(BuildContext context, String fallback) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(fallback);
  }
}
