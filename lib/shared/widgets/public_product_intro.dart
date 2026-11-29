import 'package:material_ui/material_ui.dart';

import '../theme/jobmate_theme.dart';

/// An explanation of existing workflows, without fictional jobs or statistics.
class PublicProductIntro extends StatelessWidget {
  const PublicProductIntro({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (!compact) ...[
        Text(
          'Recruitment and workforce management',
          style: JobMateTheme.controlText.copyWith(color: JobMateTheme.primary),
        ),
        const SizedBox(height: JobMateTheme.space16),
      ],
      Text(
        'Good work starts\nwith the right people.',
        style: TextStyle(
          fontFamily: 'DM Serif Display',
          fontSize: compact ? 30 : 60,
          height: 1.06,
          color: JobMateTheme.heading,
        ),
      ),
      const SizedBox(height: JobMateTheme.space12),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Text(
          compact ? 'Find jobs, hire workers and manage shifts.' : 'Find your next role. Build your team. Keep applications, shifts and work records connected with JobMate.',
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: JobMateTheme.secondary, height: 1.6),
        ),
      ),
      if (!compact) ...[const SizedBox(height: 32), const _WorkJourney()],
    ],
  );
}

class _WorkJourney extends StatelessWidget {
  const _WorkJourney();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      color: JobMateTheme.navigation,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'From opportunity to a job well done',
          style: JobMateTheme.sectionHeading.copyWith(
            color: JobMateTheme.onNavigation,
          ),
        ),
        const SizedBox(height: 24),
        for (final (icon, title, description) in [
          (
            Icons.work_outline,
            'Find jobs and hire',
            'Jobs, applications and compensation offers',
          ),
          (
            Icons.event_available_outlined,
            'Schedule and track work',
            'Assignments, shifts and attendance',
          ),
          (
            Icons.fact_check_outlined,
            'Review completed work',
            'Work verification, pay records and feedback',
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: JobMateTheme.highlight, width: 2),
                    ),
                  ),
                  child: Icon(icon, color: JobMateTheme.highlight, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: JobMateTheme.cardTitle.copyWith(
                          color: JobMateTheme.onNavigation,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        description,
                        style: JobMateTheme.metadata.copyWith(
                          color: JobMateTheme.navigationMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class PublicProductFeatures extends StatelessWidget {
  const PublicProductFeatures({super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide =
          box.maxWidth >= 840 * MediaQuery.textScalerOf(context).scale(14) / 14;
      final features =
          [
                (
                  Icons.work_outline,
                  'For your next opportunity',
                  'Discover jobs, manage applications and build your professional profile.',
                ),
                (
                  Icons.groups_outlined,
                  'For your growing team',
                  'Publish roles, review applicants and organize the people doing the work.',
                ),
                (
                  Icons.fact_check_outlined,
                  'For the whole working day',
                  'Track attendance, review completed work and keep pay and feedback in context.',
                ),
              ]
              .map(
                (item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(item.$1, size: 24, color: JobMateTheme.darkTeal),
                      const SizedBox(height: 16),
                      Text(
                        item.$2,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.$3,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: JobMateTheme.secondary),
                      ),
                    ],
                  ),
                ),
              )
              .toList();
      return wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var index = 0; index < features.length; index++) ...[
                  if (index > 0) const SizedBox(width: 40),
                  Expanded(child: features[index]),
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: features,
            );
    },
  );
}
