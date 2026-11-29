import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../applications/module2_widgets.dart';
import 'company_workers_repository.dart';
import 'work_assignment_creation_repository.dart';

class CompanyWorkersPage extends StatefulWidget {
  const CompanyWorkersPage({super.key, this.repository});

  /// The page owns only its default repository; injected repositories stay owned
  /// by their caller, matching the existing Module 4 page conventions.
  final CompanyWorkersRepository? repository;

  @override
  State<CompanyWorkersPage> createState() => _CompanyWorkersPageState();
}

class _CompanyWorkersPageState extends State<CompanyWorkersPage> {
  late CompanyWorkersRepository _repository;
  final _search = TextEditingController();
  final _countInfo = GlobalKey<TooltipState>();
  String _job = '';
  String? _actor;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _repository =
        widget.repository ??
        CompanyWorkersRepository(
          SupabaseWorkAssignmentCreationSource(
            Supabase.instance.client,
            includeCompanyLogo: false,
          ),
        );
    _actor = _repository.source.userId;
    _repository.addListener(_accountChanged);
    _repository.load();
  }

  void _accountChanged() {
    if (_actor != _repository.source.userId) {
      _actor = _repository.source.userId;
      _search.clear();
      _job = '';
    }
  }

  @override
  void didUpdateWidget(covariant CompanyWorkersPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _repository.removeListener(_accountChanged);
      if (oldWidget.repository == null) _repository.dispose();
      _search.clear();
      _job = '';
      _attach();
    }
  }

  @override
  void dispose() {
    _repository.removeListener(_accountChanged);
    if (widget.repository == null) _repository.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _repository,
    builder: (context, _) {
      final workers = _repository.workers;
      final jobs = {for (final worker in workers) ...worker.jobs};
      final query = _search.text.trim().toLowerCase();
      final visible = workers
          .where(
            (worker) =>
                (_job.isEmpty || worker.jobs.containsKey(_job)) &&
                (query.isEmpty ||
                    worker.name.toLowerCase().contains(query) ||
                    worker.jobs.values.any(
                      (title) => title.toLowerCase().contains(query),
                    )),
          )
          .toList();
      return AppWorkspace(
        title: 'Company Workers',
        role: 'employer',
        path: AppRoutes.workers,
        actions: [
          IconButton(
            tooltip: 'Refresh company workers',
            onPressed: _repository.loading ? null : _repository.load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        child: WorkspaceContent(
          maxWidth: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageHeading(
                title: 'Company Workers',
                description: 'Review your hired workers, their jobs and verified shifts.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: () => context.go(AppRoutes.workVerification),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('Attendance & verification'),
                  ),
                  TextButton.icon(
                    onPressed: () => context.go(AppRoutes.employerPayments),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Payment Handling (sandbox)'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_repository.loading && _repository.companyName == null)
                const _WorkersLoading()
              else if (_repository.error != null)
                Semantics(
                  liveRegion: true,
                  child: ModuleState(
                    title: 'Company workers unavailable',
                    message: _repository.error!,
                    action: _repository.load,
                    actionLabel: 'Retry',
                  ),
                )
              else ...[
                if (_repository.loading) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text('Refreshing company workers'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_repository.companyName != null) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.business_outlined,
                        size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _repository.companyName!,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
                _WorkersOverview(
                  workers: workers,
                  countsAvailable: _repository.countsAvailable,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Tooltip(
                    key: _countInfo,
                    message: 'Counts cover all returned shifts for listed hired applications, including cancelled shifts. Verified shifts use the saved verification state. Totals do not change with filters. A dash means complete shift counts are unavailable.',
                    child: TextButton.icon(
                      onPressed: () =>
                          _countInfo.currentState?.ensureTooltipVisible(),
                      icon: const Icon(Icons.info_outline, size: 16),
                      label: const Text('About shift counts'),
                    ),
                  ),
                ),
                if (!_repository.countsAvailable && workers.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Shift counts unavailable. Refresh to try again.',
                    ),
                  ),
                const SizedBox(height: 12),
                if (workers.isEmpty)
                  const _WorkersEmptyState(
                    title: 'No hired workers yet',
                    message: 'Workers will appear here once they are hired through your company jobs.',
                  )
                else ...[
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final search = TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Search workers or jobs',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () => setState(_search.clear),
                                  icon: const Icon(Icons.close),
                                ),
                        ),
                      );
                      final showJob = jobs.length > 1 || _job.isNotEmpty;
                      final job = DropdownButtonFormField<String>(
                        key: ValueKey(_job),
                        initialValue: _job,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Job'),
                        items:
                            {
                                  '': 'All hired jobs',
                                  ...jobs,
                                  if (_job.isNotEmpty &&
                                      !jobs.containsKey(_job))
                                    _job:
                                        'Previously selected job (unavailable)',
                                }.entries
                                .map(
                                  (entry) => DropdownMenuItem(
                                    value: entry.key,
                                    child: Text(
                                      entry.value,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                        onChanged: (value) {
                          if (value != null) setState(() => _job = value);
                        },
                      );
                      if (!showJob) return search;
                      return ExpandableFilterBar(
                        search: search,
                        activeCount: _job.isEmpty ? 0 : 1,
                        onClear: () => setState(() {
                          _search.clear();
                          _job = '';
                        }),
                        filters: [
                          SizedBox(
                            width: constraints.maxWidth
                                .clamp(0, 300)
                                .toDouble(),
                            child: job,
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Showing ${visible.length} of ${workers.length} hired workers',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (visible.isEmpty)
                    const _WorkersEmptyState(
                      title: 'No matching workers',
                      message:
                          'Try another worker name or job, or clear filters.',
                    ),
                  if (visible.isNotEmpty)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: visible.length == 1 ? 460 : 1200,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final worker in visible)
                              _WorkerProfileCard(
                                key: ValueKey(worker.id),
                                worker: worker,
                                onViewAssignments: () =>
                                    context.go(AppRoutes.workVerification),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _WorkersLoading extends StatelessWidget {
  const _WorkersLoading();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outlineVariant;
    Widget bar(double width) => Container(
      width: width,
      height: 9,
      decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
    );
    Widget placeholder({required bool worker}) => Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            if (worker) ...[
              CircleAvatar(backgroundColor: color),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Wrap(
                direction: Axis.vertical,
                spacing: 10,
                children: [bar(worker ? 140 : 46), bar(worker ? 96 : 56)],
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Loading company workers'),
          const SizedBox(height: 12),
          ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ResponsiveGrid(
                  minItemWidth: 108,
                  spacing: 8,
                  children: List.generate(3, (_) => placeholder(worker: false)),
                ),
                const SizedBox(height: 24),
                for (var i = 0; i < 2; i++) ...[
                  placeholder(worker: true),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkersOverview extends StatelessWidget {
  const _WorkersOverview({
    required this.workers,
    required this.countsAvailable,
  });
  final List<CompanyWorker> workers;
  final bool countsAvailable;

  @override
  Widget build(BuildContext context) {
    final reliable =
        countsAvailable &&
        workers.every(
          (w) => w.assignedShifts != null && w.verifiedShifts != null,
        );
    final stats = [
      ('Hired Workers', '${workers.length}', Icons.groups_outlined),
      (
        'Total Assigned Shifts',
        reliable
            ? '${workers.fold<int>(0, (n, w) => n + w.assignedShifts!)}'
            : '\u2014',
        Icons.calendar_month_outlined,
      ),
      (
        'Verified Shifts',
        reliable
            ? '${workers.fold<int>(0, (n, w) => n + w.verifiedShifts!)}'
            : '\u2014',
        Icons.verified_outlined,
      ),
    ];
    final theme = Theme.of(context);
    return ResponsiveGrid(
      minItemWidth: 108,
      spacing: 8,
      equalRowHeight: true,
      children: [
        for (final (label, value, icon) in stats)
          Container(
            key: ValueKey('summary-$label'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final number = Semantics(
                  label: value == '\u2014'
                      ? '$label: unavailable'
                      : '$label: $value',
                  excludeSemantics: true,
                  child: Text(value, style: theme.textTheme.headlineSmall),
                );
                final symbol = Icon(
                  icon,
                  size: 20,
                  color: theme.colorScheme.primary,
                );
                if (constraints.maxWidth < 130) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [symbol, number],
                      ),
                      Text(label, style: theme.textTheme.bodySmall),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: symbol,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [number, Text(label)],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}

class _WorkerProfileCard extends StatefulWidget {
  const _WorkerProfileCard({
    super.key,
    required this.worker,
    required this.onViewAssignments,
  });
  final CompanyWorker worker;
  final VoidCallback onViewAssignments;
  @override
  State<_WorkerProfileCard> createState() => _WorkerProfileCardState();
}

class _WorkerProfileCardState extends State<_WorkerProfileCard> {
  bool _allJobs = false;
  @override
  Widget build(BuildContext context) {
    final worker = widget.worker;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final initials = worker.name
        .trim()
        .split(RegExp(r'\s+'))
        .take(2)
        .map((part) => part.characters.first)
        .join()
        .toUpperCase();
    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: CircleAvatar(
            backgroundColor: colors.primaryContainer,
            foregroundColor: colors.onPrimaryContainer,
            child: Text(initials),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(worker.name, style: text.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Hired',
                style: text.labelMedium?.copyWith(color: colors.primary),
              ),
            ],
          ),
        ),
      ],
    );
    final stats = worker.assignedShifts != null && worker.verifiedShifts != null
        ? Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _WorkerStat(
                label: 'Assigned Shifts',
                count: worker.assignedShifts!,
              ),
              _WorkerStat(
                label: 'Verified Shifts',
                count: worker.verifiedShifts!,
                verified: true,
              ),
            ],
          )
        : Text('Shift counts unavailable', style: text.bodySmall);
    final jobs = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        Text(
          '${worker.jobs.length} hired ${worker.jobs.length == 1 ? 'job' : 'jobs'}',
          style: text.labelLarge,
        ),
        for (final job in worker.jobs.values.take(
          _allJobs ? worker.jobs.length : 2,
        ))
          Text(job, style: text.bodySmall),
        if (worker.jobs.length > 2)
          Semantics(
            expanded: _allJobs,
            child: TextButton.icon(
              onPressed: () => setState(() => _allJobs = !_allJobs),
              icon: Icon(
                _allJobs ? Icons.expand_less : Icons.expand_more,
                size: 18,
              ),
              iconAlignment: IconAlignment.end,
              label: Text(
                _allJobs
                    ? 'Show fewer jobs'
                    : '+${worker.jobs.length - 2} more',
              ),
            ),
          ),
      ],
    );
    final action = OutlinedButton.icon(
      onPressed: widget.onViewAssignments,
      icon: const Icon(Icons.assignment_turned_in_outlined, size: 18),
      label: const Text('View Work Assignments'),
    );
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            if (constraints.maxWidth >= 850 * scale) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Expanded(flex: 5, child: identity),
                  Expanded(flex: 5, child: stats),
                  Expanded(flex: 6, child: jobs),
                  Expanded(
                    flex: 5,
                    child: Align(
                      alignment: AlignmentDirectional.topEnd,
                      child: action,
                    ),
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                identity,
                stats,
                const Divider(height: 1),
                jobs,
                action,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _WorkerStat extends StatelessWidget {
  const _WorkerStat({
    required this.label,
    required this.count,
    this.verified = false,
  });
  final String label;
  final int count;
  final bool verified;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label: $count',
    excludeSemantics: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: verified ? Theme.of(context).colorScheme.secondary : null,
          ),
        ),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    ),
  );
}

class _WorkersEmptyState extends StatelessWidget {
  const _WorkersEmptyState({required this.title, required this.message});
  final String title, message;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Column(
      children: [
        Icon(
          Icons.people_outline,
          size: 36,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 12),
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Text(message, textAlign: TextAlign.center),
      ],
    ),
  );
}
