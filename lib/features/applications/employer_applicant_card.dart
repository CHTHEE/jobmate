import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../jobs/job_display.dart';
import 'browse_job_card.dart';
import 'employer_applicants_repository.dart';
import 'employer_status_change_form.dart';
import 'module2_widgets.dart';
import 'my_applications_repository.dart';

/// Overview presentation only. The page supplies the authorized action widgets.
class EmployerApplicantCard extends StatelessWidget {
  const EmployerApplicantCard({
    super.key,
    required this.applicant,
    required this.jobTitle,
    required this.profileAction,
    this.resumeAction,
    required this.messageAction,
    required this.updating,
    this.offerAvailable = true,
    required this.onTransition,
    this.onViewOffer,
    this.moreAction,
  });
  final JobApplicant applicant;
  final String jobTitle;
  final Widget profileAction, messageAction;
  final Widget? moreAction;
  final Widget? resumeAction;
  final bool updating;
  final bool offerAvailable;
  final ValueChanged<MyApplicationStatus> onTransition;
  final VoidCallback? onViewOffer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final local = applicant.appliedAt.toLocal();
    final name = applicant.name.trim();
    final words = name
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2);
    final initials = words
        .map((word) => word.characters.first)
        .join()
        .toUpperCase();
    final offered = applicant.status == MyApplicationStatus.offered;
    final next = applicant.employerNext
        .where(
          (state) =>
              state != MyApplicationStatus.rejected &&
              (state != MyApplicationStatus.offered || offerAvailable),
        )
        .firstOrNull;
    final primary = offered
        ? FilledButton(
            onPressed: updating ? null : onViewOffer,
            child: const Text('View Offer'),
          )
        : next == null
        ? null
        : FilledButton(
            onPressed: updating ? null : () => onTransition(next),
            child: Text(employerTransitionLabel(next)),
          );
    return Material(
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final identity = Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 20,
                          backgroundColor: JobMateTheme.teal50,
                          foregroundColor: JobMateTheme.darkTeal,
                          child: initials.isEmpty
                              ? const Icon(Icons.person_outline, size: 20)
                              : Text(
                                  initials,
                                  style: const TextStyle(fontSize: 14),
                                ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                applicant.name,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (jobTitle.isNotEmpty)
                                Text(
                                  'Applied for: $jobTitle',
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                    final badge = MyApplicationStatusBadge(applicant.status);
                    if (box.maxWidth <
                        480 * MediaQuery.textScalerOf(context).scale(14) / 14) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          identity,
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(child: badge),
                              ?moreAction,
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: identity),
                        const SizedBox(width: 12),
                        badge,
                        if (moreAction != null) ...[
                          const SizedBox(width: 4),
                          moreAction!,
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    JobListingMetadata(
                      Icons.schedule,
                      'Applied: ${jobDate(local)} • ${TimeOfDay.fromDateTime(local).format(context)}',
                    ),
                    JobListingMetadata(
                      Icons.attach_file,
                      applicant.resumeId != null
                          ? 'Resume attached'
                          : 'No resume attached',
                    ),
                  ],
                ),
                if (applicant.coverNote?.trim().isNotEmpty == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cover note',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          applicant.coverNote!,
                          style: const TextStyle(fontSize: 13, height: 1.4),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Container(
            key: const ValueKey('applicant-action-footer'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: theme.brightness == Brightness.dark
                  ? colors.surfaceContainerLow
                  : JobMateTheme.background,
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: OutlinedButtonTheme(
                data: OutlinedButtonThemeData(
                  style: OutlinedButton.styleFrom(
                    side: BorderSide.none,
                    foregroundColor: colors.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: const Size(48, 48),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    final paired = constraints.maxWidth >= 360 * scale;
                    Widget actionRow(Widget leading, Widget? trailing) {
                      if (!paired) {
                        return Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [leading, ?trailing],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: leading,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: trailing,
                            ),
                          ),
                        ],
                      );
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        actionRow(
                          profileAction,
                          resumeAction ??
                              OutlinedButton.icon(
                                onPressed: null,
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                                label: const Text('Resume unavailable'),
                              ),
                        ),
                        actionRow(messageAction, primary),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ApplicantSummaryFilters extends StatelessWidget {
  const ApplicantSummaryFilters({
    super.key,
    required this.counts,
    required this.selected,
    required this.onSelected,
  });
  final Map<String, int> counts;
  final String selected;
  final ValueChanged<String> onSelected;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final columns = box.maxWidth >= 540 * scale
          ? 3
          : box.maxWidth >= 320 * scale
          ? 2
          : 1;
      const labels = ['All', 'Active', 'Completed'];
      return Column(
        children: [
          for (var offset = 0; offset < labels.length; offset += columns)
            Padding(
              padding: EdgeInsets.only(top: offset == 0 ? 0 : 10),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (
                      var i = offset;
                      i < offset + columns && i < labels.length;
                      i++
                    ) ...[
                      if (i > offset) const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: selected == labels[i],
                          label:
                              '${labels[i]} applications: ${counts[labels[i]]}',
                          child: Material(
                            color: selected == labels[i]
                                ? JobMateTheme.teal50
                                : Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: selected == labels[i]
                                    ? JobMateTheme.darkTeal
                                    : JobMateTheme.divider,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => onSelected(labels[i]),
                              child: Padding(
                                key: ValueKey('applicant-summary-${labels[i]}'),
                                padding: const EdgeInsets.all(16),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        labels[i],
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${counts[labels[i]]}',
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w600,
                                        color: JobMateTheme.darkTeal,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}
