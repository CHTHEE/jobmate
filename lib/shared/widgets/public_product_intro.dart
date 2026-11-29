import 'package:flutter/material.dart';

import '../theme/jobmate_theme.dart';

/// An explanation of existing workflows, without fictional jobs or statistics.
class PublicProductIntro extends StatelessWidget {
  const PublicProductIntro({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Recruitment. Work. One place.',
        style: JobMateTheme.controlText.copyWith(color: JobMateTheme.darkTeal),
      ),
      const SizedBox(height: 16),
      Text(
        'Good work starts\nwith the right people.',
        style: TextStyle(
          fontFamily: 'DM Serif Display',
          fontSize: compact ? 36 : 60,
          height: 1.06,
          color: JobMateTheme.heading,
        ),
      ),
      const SizedBox(height: 20),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Text(
          'Find your next role. Build your team. Keep applications, shifts and work records connected with JobMate.',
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
        for (final (index, title, description) in [
          (
            '01',
            'Find the right match',
            'Jobs, applications and compensation offers',
          ),
          (
            '02',
            'Make the working day count',
            'Assignments, shifts and attendance',
          ),
          (
            '03',
            'Close the loop',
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
                  child: Text(
                    index,
                    textAlign: TextAlign.center,
                    style: JobMateTheme.controlText.copyWith(
                      color: JobMateTheme.highlight,
                    ),
                  ),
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
