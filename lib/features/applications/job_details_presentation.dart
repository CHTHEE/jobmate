import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../jobs/job_display.dart';
import 'job_marketplace_format.dart';
import 'module2_repository.dart';
import 'my_applications_repository.dart';

class JobDetailsLayout extends StatelessWidget {
  const JobDetailsLayout({
    super.key,
    required this.job,
    required this.header,
    required this.application,
    required this.company,
  });

  final BrowseJob job;
  final Widget header, application, company;

  @override
  Widget build(BuildContext context) {
    final summary = JobDetailCard(
      key: const ValueKey('job-detail-summary'),
      title: 'Job Summary',
      child: JobInformationGrid(job),
    );
    final sections = [
      for (final (field, label) in [
        ('role_overview', 'Role Overview'),
        ('original_description', 'Job Description'),
        ('responsibilities', 'Responsibilities'),
        ('requirements', 'Requirements'),
        ('benefits', 'Benefits'),
      ])
        if (JobContent.hasContent(job.fields[field]))
          JobDetailCard(title: label, child: JobContent(job.fields[field])),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: JobMateTheme.space16,
      children: [
        header,
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final split =
                constraints.maxWidth >= 880 * textScale.clamp(1.0, 2.0);
            if (!split) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: JobMateTheme.space16,
                children: [application, summary, ...sections, company],
              );
            }
            return Row(
              key: const ValueKey('job-detail-two-columns'),
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: JobMateTheme.space24,
              children: [
                Expanded(
                  flex: 13,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: JobMateTheme.space16,
                    children: sections.isEmpty ? [summary] : sections,
                  ),
                ),
                Expanded(
                  flex: 7,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: JobMateTheme.space16,
                    children: [
                      application,
                      if (sections.isNotEmpty) summary,
                      company,
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class JobInformationGrid extends StatelessWidget {
  const JobInformationGrid(this.job, {super.key});
  final BrowseJob job;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final arrangement = job.text('work_arrangement');
    final rows = [
      (Icons.payments_outlined, 'Salary', marketplaceSalary(job)),
      (Icons.location_on_outlined, 'Location', job.text('location')),
      (
        Icons.business_center_outlined,
        'Work arrangement',
        arrangement.isEmpty ? '' : jobLabel(arrangement),
      ),
      (Icons.people_outline, 'Vacancies', job.text('vacancies')),
      (
        Icons.event_outlined,
        'Application deadline',
        marketplaceDate(job.fields['application_deadline']),
      ),
      if (job.text('department').trim().isNotEmpty)
        (Icons.account_tree_outlined, 'Department', job.text('department')),
      if (job.text('published_at').trim().isNotEmpty)
        (
          Icons.schedule,
          'Published',
          marketplaceDate(job.fields['published_at']),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final inline = constraints.maxWidth >= 300 * textScale;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, (icon, label, raw)) in rows.indexed) ...[
              if (index != 0) const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Icon(icon, size: 18, color: JobMateTheme.secondary),
                    Expanded(
                      child: inline
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 8,
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    label,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    raw.isEmpty ? 'Not provided' : raw,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 2,
                              children: [
                                Text(label, style: theme.textTheme.bodySmall),
                                Text(
                                  raw.isEmpty ? 'Not provided' : raw,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class JobApplicationBanner extends StatelessWidget {
  const JobApplicationBanner(this.status, {super.key});
  final MyApplicationStatus? status;
  @override
  Widget build(BuildContext context) {
    final hired = status == MyApplicationStatus.hired;
    final negative = status == MyApplicationStatus.rejected;
    final color = hired
        ? const Color(0xFF15803D)
        : negative
        ? const Color(0xFF9F1239)
        : JobMateTheme.darkTeal;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            hired
                ? Icons.check_circle_outline
                : negative
                ? Icons.info_outline
                : Icons.assignment_outlined,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hired
                      ? 'You were hired for this job'
                      : status == null
                      ? 'Application submitted'
                      : 'Application status: ${status!.label}',
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
                if (hired)
                  Text(
                    'Application status: ${status!.label}',
                    style: TextStyle(color: color, fontSize: 12),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Lists remain lists; plain paragraphs are never split on sentence punctuation.
class JobContent extends StatelessWidget {
  const JobContent(this.value, {super.key});
  final Object? value;
  static bool hasContent(Object? value) => value is List
      ? value.whereType<String>().any((text) => text.trim().isNotEmpty)
      : value is String && value.trim().isNotEmpty;
  @override
  Widget build(BuildContext context) {
    final items = value is List
        ? (value as List)
              .whereType<String>()
              .where((text) => text.trim().isNotEmpty)
              .toList()
        : <String>[];
    if (items.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final text in items) _bullet(text)],
      );
    }
    final text = value is String ? value as String : '';
    final lines = text.split('\n');
    final marker = RegExp(r'^\s*([•●▪*-])\s+');
    if (lines.any((line) => marker.hasMatch(line))) {
      final children = <Widget>[];
      final paragraph = <String>[];
      void flushParagraph() {
        if (paragraph.any((line) => line.trim().isNotEmpty)) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                paragraph.join('\n'),
                style: const TextStyle(height: 1.6),
              ),
            ),
          );
        }
        paragraph.clear();
      }

      for (final line in lines) {
        if (marker.hasMatch(line)) {
          flushParagraph();
          children.add(_bullet(line.replaceFirst(marker, '')));
        } else {
          paragraph.add(line);
        }
      }
      flushParagraph();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return Text(text, style: const TextStyle(height: 1.6));
  }

  Widget _bullet(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 7),
          child: Icon(Icons.circle, size: 5, color: JobMateTheme.darkTeal),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(height: 1.6))),
      ],
    ),
  );
}

class JobDetailCard extends StatelessWidget {
  const JobDetailCard({super.key, required this.child, this.title});
  final Widget child;
  final String? title;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border.all(color: JobMateTheme.divider),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
        ],
        child,
      ],
    ),
  );
}
