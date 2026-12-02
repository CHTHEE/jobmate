import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import 'dispute_presentation.dart';

enum AdminDisputeSort {
  attention('Needs attention first'),
  newest('Newest first'),
  oldest('Oldest first');

  const AdminDisputeSort(this.label);
  final String label;
}

class AdminDisputeQueueList extends StatelessWidget {
  const AdminDisputeQueueList({
    super.key,
    required this.rows,
    required this.grouped,
    required this.sort,
    required this.onOpen,
  });

  final List<Map<String, dynamic>> rows;
  final bool grouped;
  final AdminDisputeSort sort;
  final ValueChanged<Map<String, dynamic>> onOpen;

  @override
  Widget build(BuildContext context) {
    final entries = rows.map((row) => _QueueEntry(row, grouped)).toList();
    entries.sort((a, b) {
      if (sort == AdminDisputeSort.attention) {
        final priority = a.priority.compareTo(b.priority);
        if (priority != 0) return priority;
      }
      final dateOrder = sort == AdminDisputeSort.oldest
          ? a.date.compareTo(b.date)
          : b.date.compareTo(a.date);
      return dateOrder != 0 ? dateOrder : a.key.compareTo(b.key);
    });

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >=
            830 * MediaQuery.textScalerOf(context).scale(14) / 14;
        final tableRows = [
          for (final entry in entries)
            if (entry.groupId != null)
              _group(context, entry, wide)
            else
              _case(context, entry.cases.single, wide),
        ];
        if (!wide) {
          return Column(
            key: const ValueKey('admin-dispute-queue-cards'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final row in tableRows)
                Card.outlined(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: row,
                ),
            ],
          );
        }
        return Card.outlined(
          key: const ValueKey('admin-dispute-queue-table'),
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.labelLarge,
                  child: _cells(const [
                    Text('Dispute type'),
                    Text('Status'),
                    Text('Submitted (MYT)'),
                    Text('Action'),
                  ]),
                ),
              ),
              for (final row in tableRows) ...[const Divider(height: 1), row],
            ],
          ),
        );
      },
    );
  }

  Widget _case(
    BuildContext context,
    Map<String, dynamic> row,
    bool wide, {
    bool showReferences = false,
  }) {
    return _line(
      context,
      wide: wide,
      title: disputeCategoryLabel(row['category']),
      status: DisputeStatusBadge(row['status'] as String?),
      date: disputeDateTime(row['created_at']),
      action: TextButton(
        onPressed: () => onOpen(row),
        child: const Text('View dispute'),
      ),
      subtitle: showReferences
          ? 'Dispute ID: ${row['dispute_id']}\n'
                'Incident ID: ${row['incident_id'] ?? 'Not linked'}'
          : null,
    );
  }

  Widget _group(BuildContext context, _QueueEntry entry, bool wide) {
    return ExpansionTile(
      key: PageStorageKey(entry.key),
      tilePadding: const EdgeInsets.symmetric(horizontal: JobMateTheme.space16),
      shape: const Border(),
      collapsedShape: const Border(),
      title: Text('Related disputes (${entry.cases.length})'),
      subtitle: Text(
        '${entry.categories.map(disputeCategoryLabel).join(' · ')}\n'
        '${entry.summary} · Latest ${disputeDateTime(entry.date)}',
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: JobMateTheme.space16),
          child: SelectionArea(
            child: Text('Related Group ID: ${entry.groupId}'),
          ),
        ),
        for (final child in entry.cases) ...[
          const Divider(height: 1),
          _case(context, child, wide, showReferences: true),
        ],
      ],
    );
  }

  Widget _line(
    BuildContext context, {
    required bool wide,
    required String title,
    required Widget status,
    required String date,
    required Widget action,
    String? subtitle,
  }) {
    final theme = Theme.of(context);
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        if (subtitle != null)
          SelectionArea(
            child: Text(subtitle, style: theme.textTheme.bodySmall),
          ),
      ],
    );
    final submitted = Text(date, style: theme.textTheme.bodySmall);
    if (wide) return _cells([identity, status, submitted, action]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          identity,
          const SizedBox(height: 4),
          submitted,
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [status, action],
          ),
        ],
      ),
    );
  }

  Widget _cells(List<Widget> cells) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Row(
      children: [
        for (final (index, cell) in cells.indexed) ...[
          if (index != 0) const SizedBox(width: 12),
          Expanded(
            flex: const [4, 3, 3, 2][index],
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: cell,
            ),
          ),
        ],
      ],
    ),
  );
}

class _QueueEntry {
  _QueueEntry(this.row, this.grouped);

  final Map<String, dynamic> row;
  final bool grouped;

  String get key => (grouped ? row['entry_key'] : row['dispute_id']) as String;
  String? get groupId => grouped ? row['related_group_id'] as String? : null;
  Iterable<Object?> get categories => row['categories'] as List;
  String get summary {
    final statuses = cases.map((entry) => entry['status']).toSet();
    return statuses.length == 1
        ? disputeStatusLabel(statuses.single)
        : 'Mixed statuses';
  }

  String get date =>
      ((grouped ? row['latest_created_at'] : row['created_at']) as String?) ??
      '';
  List<Map<String, dynamic>> get cases =>
      grouped ? (row['children'] as List).cast<Map<String, dynamic>>() : [row];

  int get priority {
    var result = 3;
    for (final row in cases) {
      final rank = switch (row['status']) {
        'open' => 0,
        'investigating' => 1,
        'pending_information' => 2,
        _ => 3,
      };
      if (rank < result) result = rank;
    }
    return result;
  }
}
