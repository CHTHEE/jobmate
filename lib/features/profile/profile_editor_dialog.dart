import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../applications/module2_widgets.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/theme/jobmate_theme.dart';

/// Profile presentation only. Callers retain validation, ownership and writes.
class ProfileEditorDialog extends StatefulWidget {
  const ProfileEditorDialog({
    super.key,
    required this.title,
    required this.fields,
    required this.save,
    this.controllers = const [],
    this.isDirty,
    this.disposeControllers = false,
    this.canSave = true,
  });
  final String title;
  final List<Widget> fields;
  final Future<bool> Function() save;
  final List<TextEditingController> controllers;
  final bool Function()? isDirty;
  final bool disposeControllers;
  final bool canSave;
  @override
  State<ProfileEditorDialog> createState() => _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends State<ProfileEditorDialog> {
  late final List<String> initial;
  bool saving = false, leaving = false, confirming = false;
  String? error;
  bool get dirty =>
      widget.isDirty?.call() == true ||
      widget.controllers.indexed.any(
        (entry) => entry.$2.text != initial[entry.$1],
      );

  Future<void> close() async {
    if (saving || confirming || leaving) return;
    if (dirty) {
      confirming = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard profile changes?'),
          content: const Text('Your unsaved profile edits will be lost.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              style: JobMateTheme.destructiveActionStyle(context),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      confirming = false;
      if (!mounted || discard != true || saving) return;
    }
    finish(false);
  }

  void finish(bool saved) {
    setState(() => leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(saved);
    });
  }

  Future<void> save() async {
    if (saving || leaving || !widget.canSave) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final saved = await widget.save();
      if (!mounted) return;
      if (saved) {
        finish(true);
        return;
      }
      setState(
        () => error =
            'Your changes have not been saved. Check the fields and try again.',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              error = 'Unable to save your changes. Your input is still here.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    initial = [for (final controller in widget.controllers) controller.text];
  }

  @override
  void dispose() {
    if (widget.disposeControllers) {
      for (final controller in widget.controllers) {
        controller.dispose();
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
    child: PopScope<bool>(
      canPop: leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: ModalBody(
        title: widget.title,
        onClose: close,
        closeEnabled: !saving,
        actions: [
          TextButton(
            onPressed: saving ? null : close,
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving || !widget.canSave ? null : save,
            child: ActionButtonLabel(
              label: saving ? 'Saving…' : 'Save',
              loading: saving,
            ),
          ),
        ],
        children: [
          ExcludeFocus(
            excluding: saving,
            child: AbsorbPointer(
              absorbing: saving,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final field in widget.fields)
                    Padding(
                      padding: const EdgeInsets.only(
                        bottom: JobMateTheme.fieldGap,
                      ),
                      child: field,
                    ),
                ],
              ),
            ),
          ),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: JobMateTheme.error),
              ),
            ),
        ],
      ),
    ),
  );
}
