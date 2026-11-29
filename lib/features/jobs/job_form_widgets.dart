import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';

class JobFormSection extends StatelessWidget {
  const JobFormSection({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.compact = false,
  });
  final String title;
  final IconData icon;
  final Widget child;
  final bool compact;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: WorkspaceCard(
      title: title,
      leading: Icon(icon, color: JobMateTheme.darkTeal, size: 20),
      variant: WorkspaceCardVariant.form,
      padding: EdgeInsets.all(
        compact ? JobMateTheme.space12 : JobMateTheme.space16,
      ),
      child: child,
    ),
  );
}

class JobLabeledField extends StatelessWidget {
  const JobLabeledField({
    super.key,
    required this.label,
    required this.child,
    this.action,
  });
  final Widget label, child;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (action == null)
        label
      else
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [label, action!],
        ),
      const SizedBox(height: 8),
      child,
    ],
  );
}
