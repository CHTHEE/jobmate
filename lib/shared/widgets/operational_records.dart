import 'package:material_ui/material_ui.dart';

import '../theme/jobmate_theme.dart';
import 'app_workspace.dart';

/// A dense directory row that stacks status and metadata when space is limited.
class OperationalRow extends StatelessWidget {
  const OperationalRow({
    super.key,
    required this.title,
    this.summary,
    this.leading,
    this.status,
    this.onOpen,
    this.selected = false,
  });

  final String title;
  final String? summary;
  final Widget? leading, status;
  final VoidCallback? onOpen;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: onOpen == null ? null : selected,
      child: Material(
        color: selected ? JobMateTheme.teal50 : JobMateTheme.surface,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: LayoutBuilder(
              builder: (context, box) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final aligned = status != null && box.maxWidth >= 550 * scale;
                return Row(
                  children: [
                    if (leading != null) ...[
                      leading!,
                      const SizedBox(width: JobMateTheme.space12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleMedium),
                          if (summary case final text?) ...[
                            const SizedBox(height: JobMateTheme.space4),
                            Text(
                              text,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: JobMateTheme.secondary,
                              ),
                            ),
                          ],
                          if (!aligned && status != null) ...[
                            const SizedBox(height: JobMateTheme.space4),
                            status!,
                          ],
                        ],
                      ),
                    ),
                    if (aligned) ...[
                      const SizedBox(width: JobMateTheme.space16),
                      SizedBox(
                        width: 178 * scale,
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: status,
                        ),
                      ),
                    ],
                    if (onOpen != null) ...[
                      const SizedBox(width: JobMateTheme.space8),
                      const Icon(Icons.chevron_right, color: JobMateTheme.body),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class OperationalStatus extends StatelessWidget {
  const OperationalStatus(this.label, this.value, {super.key});

  final String label;
  final Object? value;

  @override
  Widget build(BuildContext context) => WorkspaceStatusLabel(
    label: label,
    color: switch (value) {
      'active' ||
      'verified' ||
      'cleared' ||
      'resolved' ||
      'completed' => JobMateTheme.success,
      'flagged' ||
      'pending' ||
      'information_requested' ||
      'pending_information' => JobMateTheme.warning,
      'restricted' || 'suspended' || 'rejected' => JobMateTheme.error,
      'open' || 'investigating' || 'under_review' => JobMateTheme.information,
      _ => JobMateTheme.secondary,
    },
  );
}

/// Gives audit records a consistent reading order at every text scale.
class OperationalHistoryItem extends StatelessWidget {
  const OperationalHistoryItem({
    super.key,
    required this.title,
    required this.fields,
  });

  final String title;
  final List<(String, String)> fields;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: JobMateTheme.space12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            for (final (label, value) in fields) WorkspaceInfo(label, value),
          ],
        ),
      ),
    ],
  );
}
