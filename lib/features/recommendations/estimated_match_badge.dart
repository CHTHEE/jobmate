import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';

class EstimatedMatchBadge extends StatelessWidget {
  const EstimatedMatchBadge({
    super.key,
    required this.score,
    this.limitedLabel = 'Limited matching evidence',
  });

  final int? score;
  final String limitedLabel;

  @override
  Widget build(BuildContext context) {
    final value = score;
    return Tooltip(
      message: value == null
          ? 'There is too little comparable information to show an estimated match.'
          : 'Estimated profile fit based on available information. This is not a hiring probability.',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: value == null ? JobMateTheme.surface : JobMateTheme.background,
          border: Border.all(color: JobMateTheme.divider),
          borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            value == null ? limitedLabel : 'Estimated Match $value%',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: JobMateTheme.secondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
