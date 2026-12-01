import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';

/// Inline feedback keeps the queue heading and its controls in view.
class AdminQueueNotice extends StatelessWidget {
  const AdminQueueNotice({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.action,
  });

  final IconData icon;
  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.all(JobMateTheme.space8),
                child: Icon(icon, color: colors.onSecondaryContainer),
              ),
            ),
            const SizedBox(width: JobMateTheme.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: JobMateTheme.space4),
                  Text(description, style: theme.textTheme.bodyMedium),
                  if (action != null) ...[
                    const SizedBox(height: JobMateTheme.space8),
                    action!,
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
