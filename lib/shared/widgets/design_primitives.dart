import 'package:material_ui/material_ui.dart';

import '../theme/jobmate_theme.dart';
import 'app_workspace.dart';
import 'loading_feedback.dart';
import 'responsive_layout.dart';

class WorkspaceLoadingRows extends StatelessWidget {
  const WorkspaceLoadingRows({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    liveRegion: true,
    child: ExcludeSemantics(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              JobMateTheme.space16,
              JobMateTheme.space8,
              JobMateTheme.space16,
              JobMateTheme.space4,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(label),
            ),
          ),
          for (final fraction in const [.75, .6, .7])
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: JobMateTheme.space16,
                vertical: JobMateTheme.space8,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(
                  widthFactor: fraction,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(
                        JobMateTheme.controlRadius,
                      ),
                    ),
                    child: const SizedBox(height: JobMateTheme.space32),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Visual loading feedback only; the caller still owns submission locking.
class ActionButtonLabel extends StatelessWidget {
  const ActionButtonLabel({
    super.key,
    required this.label,
    this.loading = false,
  });
  final String label;
  final bool loading;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: loading,
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: JobMateTheme.space8,
      children: [
        if (loading)
          ExcludeSemantics(
            child: LoadingIndicator(
              compact: true,
              color: DefaultTextStyle.of(context).style.color,
            ),
          ),
        Text(label),
      ],
    ),
  );
}

/// A visual summary only: callers own the score, provenance and explanation.
class ScoreRing extends StatelessWidget {
  const ScoreRing({
    super.key,
    required this.value,
    required this.label,
    this.size = 96,
  });
  final int value;
  final String label;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $value out of 100',
    child: SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              value: value.clamp(0, 100) / 100,
              strokeWidth: 7,
              backgroundColor: JobMateTheme.teal100,
              color: JobMateTheme.teal,
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$value',
                style: const TextStyle(
                  fontFamily: 'DM Mono',
                  fontSize: 24,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                label,
                style: const TextStyle(fontSize: 10, color: JobMateTheme.body),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading({
    super.key,
    required this.title,
    required this.description,
    this.eyebrow,
    this.actions = const [],
    this.fontSize = 24,
  });
  final String title, description;
  final String? eyebrow;
  final List<Widget> actions;
  final double fontSize;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: LayoutBuilder(
      builder: (context, box) {
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (eyebrow != null) ...[
              Text(
                eyebrow!,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: JobMateTheme.secondary),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              title,
              style: Theme.of(context).textTheme.headlineLarge
                  ?.copyWith(fontSize: fontSize),
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                description,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: JobMateTheme.secondary),
              ),
            ],
          ],
        );
        if (actions.isEmpty) return heading;
        final actionGroup = Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: ResponsiveLayout.actionGap,
          runSpacing: ResponsiveLayout.actionGap,
          children: actions,
        );
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (box.maxWidth < ResponsiveLayout.compactBreakpoint * textScale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [heading, const SizedBox(height: 12), actionGroup],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 24),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth * .55),
              child: actionGroup,
            ),
          ],
        );
      },
    ),
  );
}

class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.note,
    this.color = JobMateTheme.darkTeal,
    this.valueSize = 24,
  });
  final String label, value;
  final IconData icon;
  final String? note;
  final Color color;
  final double valueSize;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final compact = box.maxWidth < 220;
      return WorkspaceCard(
        variant: WorkspaceCardVariant.summary,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: JobMateTheme.secondary),
                  ),
                ),
                const SizedBox(width: JobMateTheme.space8),
                Icon(
                  icon,
                  color: JobMateTheme.secondary,
                  size: compact ? 18 : 20,
                ),
              ],
            ),
            const SizedBox(height: JobMateTheme.space8),
            Text(
              value,
              style: JobMateTheme.numberText.copyWith(fontSize: valueSize),
            ),
            if (note != null) ...[
              const SizedBox(height: JobMateTheme.space4),
              Text(note!, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      );
    },
  );
}

class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ResponsiveGrid(
    minItemWidth: 140,
    maxColumns: 4,
    equalRowHeight: true,
    children: children,
  );
}

class BrandPanel extends StatelessWidget {
  const BrandPanel({
    super.key,
    required this.title,
    required this.description,
    this.child,
    this.icon = Icons.auto_awesome_outlined,
  });
  final String title, description;
  final Widget? child;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: JobMateTheme.navigation,
      borderRadius: BorderRadius.circular(JobMateTheme.cardRadius),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: JobMateTheme.sectionHeading.copyWith(
            color: JobMateTheme.onNavigation,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          description,
          style: JobMateTheme.bodyText.copyWith(
            color: JobMateTheme.navigationMuted,
          ),
        ),
        if (child != null) ...[
          const SizedBox(height: 20),
          Theme(
            data: Theme.of(context).copyWith(
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  foregroundColor: JobMateTheme.onNavigation,
                  side: const BorderSide(color: JobMateTheme.navigationMuted),
                ),
              ),
            ),
            child: child!,
          ),
        ],
      ],
    ),
  );
}

class FormSectionHeading extends StatelessWidget {
  const FormSectionHeading(
    this.title,
    this.description, {
    super.key,
    this.icon = Icons.notes_outlined,
  });
  final String title, description;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(icon, color: JobMateTheme.darkTeal, size: 21),
            const SizedBox(width: 10),
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          description,
          style: const TextStyle(color: JobMateTheme.body, height: 1.5),
        ),
      ],
    ),
  );
}

class ProfileHeading extends StatelessWidget {
  const ProfileHeading({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    this.trailing,
    this.avatar,
  });
  final String title, description;
  final IconData icon;
  final Widget? trailing;
  final Widget? avatar;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: JobMateTheme.space16),
    padding: const EdgeInsets.all(JobMateTheme.space16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: JobMateTheme.divider),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(JobMateTheme.space8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child:
                  avatar ?? Icon(icon, color: JobMateTheme.darkTeal, size: 28),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.headlineLarge),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: JobMateTheme.secondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (trailing != null) ...[const SizedBox(height: 16), trailing!],
      ],
    ),
  );
}

class PreviewNotice extends StatelessWidget {
  const PreviewNotice(
    this.message, {
    super.key,
    this.note = 'Session only • resets on refresh/account change. No server persistence or uploads.',
  });
  final String message, note;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 20),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFFFFBEB),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFFDE68A)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.science_outlined, color: Color(0xFF92400E), size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'DEMO / PREVIEW',
                style: TextStyle(
                  color: Color(0xFF92400E),
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: Color(0xFF78350F),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                note,
                style: const TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: Color(0xFF92400E),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
