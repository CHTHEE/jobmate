import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import 'chat_avatar.dart';
import 'workforce_chat_source.dart';

class WorkforceMemberCard extends StatefulWidget {
  const WorkforceMemberCard({
    super.key,
    required this.worker,
    this.creator = false,
    this.selected,
    this.onSelect,
    this.action,
    this.showJobs = true,
  });

  final WorkforceChatWorker worker;
  final bool creator, showJobs;
  final bool? selected;
  final ValueChanged<bool>? onSelect;
  final Widget? action;

  @override
  State<WorkforceMemberCard> createState() => _WorkforceMemberCardState();
}

class _WorkforceMemberCardState extends State<WorkforceMemberCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final worker = widget.worker, jobs = widget.worker.jobs;
    final styles = Theme.of(context).textTheme;
    final secondary = styles.bodySmall?.copyWith(color: JobMateTheme.body);
    final selected = widget.selected;
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChatAvatar(worker.name, radius: 16, avatarUrl: worker.avatarUrl),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                worker.name,
                style: styles.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              Wrap(
                spacing: 6,
                children: [
                  Text(
                    widget.creator ? 'Group employer' : 'Worker',
                    style: secondary,
                  ),
                  if (widget.creator)
                    _label('Creator', styles)
                  else if (widget.showJobs)
                    Text(
                      jobs.length == 1
                          ? '1 hired job'
                          : '${jobs.length} hired jobs',
                      style: secondary,
                    ),
                ],
              ),
            ],
          ),
        ),
        if (selected != null)
          Checkbox(
            value: selected,
            semanticLabel: 'Select ${worker.name}',
            onChanged: widget.onSelect == null
                ? null
                : (value) => widget.onSelect!(value == true),
          ),
        ?widget.action,
      ],
    );
    final showJobs = widget.showJobs && jobs.isNotEmpty;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selected != null && widget.onSelect != null)
              InkWell(onTap: () => widget.onSelect!(!selected), child: header)
            else
              header,
            if (showJobs) ...[
              const Divider(height: 12),
              for (final job in _expanded ? jobs : jobs.take(2))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.work_outline,
                        size: 15,
                        color: JobMateTheme.body,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(job.title, style: styles.bodySmall),
                            _label(
                              job.employmentType == 'part_time'
                                  ? 'Part-time'
                                  : 'Full-time',
                              styles,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (jobs.length > 2)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    icon: Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                    label: Text(
                      _expanded
                          ? 'Show fewer jobs'
                          : 'Show ${jobs.length - 2} more ${jobs.length == 3 ? 'job' : 'jobs'}',
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _label(String label, TextTheme styles) => DecoratedBox(
    decoration: BoxDecoration(
      color: JobMateTheme.teal50,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: Text(
        label,
        style: styles.labelSmall?.copyWith(color: JobMateTheme.darkTeal),
      ),
    ),
  );
}
