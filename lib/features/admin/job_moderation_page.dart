import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/responsive_layout.dart';
import 'admin_record_presentation.dart';
import 'job_moderation_gateway.dart';

class JobModerationPage extends StatefulWidget {
  const JobModerationPage({
    super.key,
    this.jobId,
    this.gateway,
    this.startFlagged = false,
  });

  final String? jobId;
  final JobModerationGateway? gateway;
  final bool startFlagged;

  @override
  State<JobModerationPage> createState() => _JobModerationPageState();
}

class _JobModerationPageState extends State<JobModerationPage>
    with RefreshOnWorkspaceReturn<JobModerationPage> {
  static const _pageSize = adminModerationPageSize;
  static const _snapshotBatchSize = 101;

  late final JobModerationGateway _gateway =
      widget.gateway ?? SupabaseJobModerationGateway(Supabase.instance.client);
  final _searchController = TextEditingController();
  final _companyController = TextEditingController();
  Timer? _searchDebounce;
  Timer? _pollTimer;
  List<Map<String, dynamic>> _jobs = [];
  List<Map<String, dynamic>> _completeRows = [];
  String? _moderationStatus;
  String? _employmentType;
  String? _postingStatus;
  DateTimeRange? _postingDates;
  String _search = '';
  String _company = '';
  String _sort = 'priority';
  String? _error;
  int _offset = 0;
  int _requestGeneration = 0;
  int? _pendingGeneration;
  Object? _pendingQuery;
  int _filterRevision = 0;
  int? _totalResults;
  bool _loading = false;
  bool _refreshing = false;
  bool _hasMore = false;
  bool _reviewDialogOpen = false;
  DateTime? _loadedAt;

  bool get _usesCompleteSnapshot =>
      _search.isNotEmpty ||
      _company.isNotEmpty ||
      _employmentType != null ||
      _postingStatus != null ||
      _postingDates != null ||
      _sort != 'priority';

  @override
  void initState() {
    super.initState();
    if (widget.startFlagged) _moderationStatus = 'flagged';
    if (widget.jobId == null) unawaited(_load());
    _pollTimer = Timer.periodic(
      const Duration(seconds: 90),
      (_) => _refreshVisible(),
    );
  }

  @override
  void didUpdateWidget(covariant JobModerationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startFlagged != widget.startFlagged) {
      _moderationStatus = widget.startFlagged ? 'flagged' : null;
      _offset = 0;
      unawaited(_load());
    } else if (oldWidget.jobId != widget.jobId && widget.jobId == null) {
      unawaited(_load());
    }
  }

  @override
  bool get refreshBeforeBuild => true;

  @override
  void refreshOnReturn() {
    if (widget.jobId == null &&
        !_reviewDialogOpen &&
        !(_searchDebounce?.isActive ?? false) &&
        (_loadedAt == null ||
            DateTime.now().difference(_loadedAt!) >= workspaceFreshness)) {
      unawaited(_load(silent: _jobs.isNotEmpty));
    }
  }

  void _refreshVisible() {
    if (!mounted || widget.jobId != null) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if ((lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        WorkspaceBranch.isVisible(context) &&
        !_loading &&
        !_refreshing) {
      refreshOnReturn();
    }
  }

  Future<void> _load({bool silent = false, bool replace = false}) async {
    final memory = switch (_gateway) {
      SupabaseJobModerationGateway(:final client) => workspaceSession(client),
      _ => null,
    };
    final revision = memory?.revision;
    final actor = memory?.actorId;
    final status = _moderationStatus;
    final offset = _offset;
    final complete = _usesCompleteSnapshot;
    final query = (
      revision,
      actor,
      status,
      offset,
      _search,
      _company,
      _employmentType,
      _postingStatus,
      _postingDates,
      _sort,
    );
    if (!replace &&
        _pendingGeneration == _requestGeneration &&
        _pendingQuery == query) {
      return;
    }
    final generation = ++_requestGeneration;
    _pendingGeneration = generation;
    _pendingQuery = query;
    bool currentScope() =>
        memory?.revision == revision && memory?.actorId == actor;
    bool current() =>
        mounted && generation == _requestGeneration && currentScope();
    setState(() {
      _loading = !silent;
      _refreshing = silent;
      if (!silent) {
        _jobs = [];
        _completeRows = [];
      }
      _error = null;
    });
    try {
      if (complete) {
        final all = <Map<String, dynamic>>[];
        final ids = <Object?>{};
        var cursor = 0;
        while (true) {
          final rows = await _gateway
              .list(status: status, limit: _snapshotBatchSize, offset: cursor)
              .timeout(workspaceFreshness);
          if (!current()) return;
          if (rows.any((row) => !ids.add(row['job_id']))) {
            throw const FormatException(
              'Job Moderation changed while filters were loading.',
            );
          }
          all.addAll(rows);
          if (rows.length < _snapshotBatchSize) break;
          cursor += rows.length;
        }
        _completeRows = all;
        _applyCompleteSnapshot(generation);
      } else {
        final rows = await _gateway
            .list(status: status, limit: _pageSize + 1, offset: offset)
            .timeout(workspaceFreshness);
        if (!current()) return;
        setState(() {
          _completeRows = [];
          _jobs = rows.take(_pageSize).toList();
          _hasMore = rows.length > _pageSize;
          _totalResults = null;
        });
      }
      if (current()) _loadedAt = DateTime.now();
    } catch (error) {
      if (current()) {
        setState(() {
          _error = 'We could not load job reviews. Please try again.';
          if (!silent || workspaceAccessDenied(error) || error is StateError) {
            _jobs = [];
            _completeRows = [];
            _hasMore = false;
            _totalResults = null;
          }
        });
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        _pendingGeneration = null;
        _pendingQuery = null;
        setState(() {
          _loading = false;
          _refreshing = false;
          if (!currentScope()) {
            _jobs = [];
            _completeRows = [];
            _hasMore = false;
            _totalResults = null;
          }
        });
      }
    }
  }

  void _applyCompleteSnapshot(int generation) {
    final query = _search.toLowerCase();
    final company = _company.toLowerCase();
    final filtered = _completeRows.where((row) {
      final title = (row['title'] ?? '').toString().toLowerCase();
      final companyName = (row['company_name'] ?? '').toString().toLowerCase();
      if (query.isNotEmpty &&
          !title.contains(query) &&
          !companyName.contains(query)) {
        return false;
      }
      if (company.isNotEmpty && !companyName.contains(company)) return false;
      if (_employmentType != null &&
          row['employment_type'] != _employmentType) {
        return false;
      }
      if (_postingStatus != null && row['job_status'] != _postingStatus) {
        return false;
      }
      final dates = _postingDates;
      if (dates != null) {
        final created = DateTime.tryParse('${row['created_at']}')?.toLocal();
        if (created == null) return false;
        final date = DateUtils.dateOnly(created);
        if (date.isBefore(DateUtils.dateOnly(dates.start)) ||
            date.isAfter(DateUtils.dateOnly(dates.end))) {
          return false;
        }
      }
      return true;
    }).toList();
    if (_sort != 'priority') {
      filtered.sort((a, b) {
        final first = DateTime.tryParse('${a['created_at']}');
        final second = DateTime.tryParse('${b['created_at']}');
        final comparison = switch ((first, second)) {
          (final left?, final right?) => left.compareTo(right),
          (null, null) => 0,
          (null, _) => -1,
          (_, null) => 1,
        };
        return _sort == 'oldest' ? comparison : -comparison;
      });
    }
    if (_offset >= filtered.length && _offset > 0) {
      _offset =
          ((filtered.length - 1).clamp(0, filtered.length) ~/ _pageSize) *
          _pageSize;
    }
    final page = filtered.skip(_offset).take(_pageSize).toList();
    if (!mounted || generation != _requestGeneration) return;
    setState(() {
      _jobs = page;
      _totalResults = filtered.length;
      _hasMore = _offset + page.length < filtered.length;
    });
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _requestGeneration++;
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _search = value.trim();
        _offset = 0;
      });
      unawaited(_load());
    });
  }

  void _onCompanyChanged(String value) {
    _searchDebounce?.cancel();
    _requestGeneration++;
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _company = value.trim();
        _offset = 0;
      });
      unawaited(_load());
    });
  }

  void _setFilter(void Function() update) {
    setState(() {
      update();
      _offset = 0;
    });
    unawaited(_load());
  }

  void _clearFilters() {
    _companyController.clear();
    setState(() {
      _company = '';
      _moderationStatus = null;
      _employmentType = null;
      _postingStatus = null;
      _postingDates = null;
      _sort = 'priority';
      _offset = 0;
      _filterRevision++;
    });
    unawaited(_load());
  }

  void _changePage(int direction) {
    if (_loading || (direction > 0 && !_hasMore)) return;
    final next = _offset + direction * _pageSize;
    if (next < 0) return;
    setState(() => _offset = next);
    if (_usesCompleteSnapshot && _completeRows.isNotEmpty) {
      _applyCompleteSnapshot(_requestGeneration);
    } else {
      unawaited(_load());
    }
  }

  Future<void> _choosePostingDates() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _postingDates,
    );
    if (range != null && mounted) {
      _setFilter(() => _postingDates = range);
    }
  }

  Future<void> _openReview(Map<String, dynamic> row) async {
    final jobId = row['job_id'];
    if (!mounted || _reviewDialogOpen || jobId is! String || jobId.isEmpty) {
      return;
    }
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    _reviewDialogOpen = true;
    try {
      final changed = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (dialogContext) {
          // The directory may live in a nested workspace Navigator.
          // Close the root dialog, not the underlying workspace route.
          final navigator = Navigator.of(dialogContext, rootNavigator: true);
          final route = ModalRoute.of(dialogContext);
          return Dialog(
            insetPadding: const EdgeInsets.all(16),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 960, maxHeight: maxHeight),
              child: _JobModerationReviewPanel(
                jobId: jobId,
                gateway: _gateway,
                onClose: (didChange) {
                  if (navigator.mounted && route?.isCurrent == true) {
                    navigator.pop<bool>(didChange);
                  }
                },
              ),
            ),
          );
        },
      );
      if (changed == true && mounted) {
        await _load(silent: _jobs.isNotEmpty, replace: true);
      }
    } finally {
      _reviewDialogOpen = false;
    }
  }

  int get _activeFilterCount => [
    _company.isNotEmpty,
    _moderationStatus != null,
    _employmentType != null,
    _postingStatus != null,
    _postingDates != null,
    _sort != 'priority',
  ].where((active) => active).length;

  Widget _integrationNotice() => Card.outlined(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: const Padding(
      padding: EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'A restriction does not yet hide this posting everywhere in JobMate.',
            ),
          ),
        ],
      ),
    ),
  );

  Widget _directory() => LayoutBuilder(
    builder: (context, constraints) => ListView(
      key: const ValueKey('job-moderation-directory-scroll'),
      padding: ResponsiveLayout.pagePadding(context),
      children: [
        const PageHeading(
          title: 'Job Moderation',
          description: 'Review job posting content and record moderation decisions without changing the employer\'s posting lifecycle.',
        ),
        _integrationNotice(),
        const SizedBox(height: 16),
        ExpandableFilterBar(
          search: TextField(
            key: const ValueKey('job-moderation-search'),
            controller: _searchController,
            onChanged: _onSearchChanged,
            decoration: const InputDecoration(
              labelText: 'Search job title or company',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          activeCount: _activeFilterCount,
          onClear: _activeFilterCount == 0 ? null : _clearFilters,
          filters: [
            ResponsiveFilter(
              child: TextField(
                key: const ValueKey('job-moderation-company-filter'),
                controller: _companyController,
                onChanged: _onCompanyChanged,
                decoration: const InputDecoration(labelText: 'Company'),
              ),
            ),
            ResponsiveFilter(
              width: 304,
              child: DropdownButtonFormField<String?>(
                key: ValueKey('job-moderation-status-filter-$_filterRevision'),
                initialValue: _moderationStatus,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Moderation status',
                ),
                items: const [
                  DropdownMenuItem<String?>(value: null, child: Text('All')),
                  DropdownMenuItem(
                    value: 'unflagged',
                    child: Text('Unflagged'),
                  ),
                  DropdownMenuItem(value: 'flagged', child: Text('Flagged')),
                  DropdownMenuItem(
                    value: 'under_review',
                    child: Text('Under review'),
                  ),
                  DropdownMenuItem(value: 'cleared', child: Text('Cleared')),
                  DropdownMenuItem(
                    value: 'restricted',
                    child: Text('Restricted'),
                  ),
                ],
                onChanged: _loading
                    ? null
                    : (value) => _setFilter(() => _moderationStatus = value),
              ),
            ),
            ResponsiveFilter(
              width: 304,
              child: DropdownButtonFormField<String?>(
                key: ValueKey(
                  'job-moderation-employment-filter-$_filterRevision',
                ),
                initialValue: _employmentType,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Employment type'),
                items: const [
                  DropdownMenuItem<String?>(value: null, child: Text('All')),
                  DropdownMenuItem(
                    value: 'full_time',
                    child: Text('Full time'),
                  ),
                  DropdownMenuItem(
                    value: 'part_time',
                    child: Text('Part time'),
                  ),
                  DropdownMenuItem(value: 'contract', child: Text('Contract')),
                  DropdownMenuItem(
                    value: 'internship',
                    child: Text('Internship'),
                  ),
                  DropdownMenuItem(
                    value: 'temporary',
                    child: Text('Temporary'),
                  ),
                ],
                onChanged: _loading
                    ? null
                    : (value) => _setFilter(() => _employmentType = value),
              ),
            ),
            ResponsiveFilter(
              width: 304,
              child: DropdownButtonFormField<String?>(
                key: ValueKey('job-moderation-posting-filter-$_filterRevision'),
                initialValue: _postingStatus,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Posting status'),
                items: const [
                  DropdownMenuItem<String?>(value: null, child: Text('All')),
                  DropdownMenuItem(value: 'draft', child: Text('Draft')),
                  DropdownMenuItem(
                    value: 'published',
                    child: Text('Published'),
                  ),
                  DropdownMenuItem(value: 'closed', child: Text('Closed')),
                ],
                onChanged: _loading
                    ? null
                    : (value) => _setFilter(() => _postingStatus = value),
              ),
            ),
            ResponsiveFilter(
              child: OutlinedButton.icon(
                key: const ValueKey('job-moderation-date-filter'),
                onPressed: _loading ? null : _choosePostingDates,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(
                  _postingDates == null
                      ? 'Posting date range'
                      : '${MaterialLocalizations.of(context).formatShortDate(_postingDates!.start)} – ${MaterialLocalizations.of(context).formatShortDate(_postingDates!.end)}',
                ),
              ),
            ),
            ResponsiveFilter(
              width: 304,
              child: DropdownButtonFormField<String>(
                key: ValueKey('job-moderation-sort-$_filterRevision'),
                initialValue: _sort,
                decoration: const InputDecoration(labelText: 'Sort'),
                items: const [
                  DropdownMenuItem(
                    value: 'priority',
                    child: Text('Review priority'),
                  ),
                  DropdownMenuItem(value: 'newest', child: Text('Newest')),
                  DropdownMenuItem(value: 'oldest', child: Text('Oldest')),
                ],
                onChanged: _loading
                    ? null
                    : (value) {
                        if (value != null) _setFilter(() => _sort = value);
                      },
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text(
              _totalResults == null
                  ? 'Showing ${_jobs.length} postings on this page'
                  : '${_totalResults!} matching postings',
            ),
            if (_usesCompleteSnapshot)
              const Text('Filtered from the complete authorized directory'),
          ],
        ),
        if (_error != null) _errorPanel(),
        if (_loading && _jobs.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: LoadingStatus(label: 'Loading job moderation'),
          )
        else if (_jobs.isEmpty && _error == null)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(
              child: Text('No job postings match the selected criteria.'),
            ),
          )
        else if (constraints.maxWidth >=
            960 *
                (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                  1.0,
                  double.infinity,
                ))
          _desktopTable()
        else
          for (final row in _jobs) _mobileCard(row),
        if (!_loading && _error == null && (_jobs.isNotEmpty || _offset > 0))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ResponsivePagination(
              page: _offset ~/ _pageSize + 1,
              onPrevious: _offset == 0 ? null : () => _changePage(-1),
              onNext: !_hasMore ? null : () => _changePage(1),
            ),
          ),
      ],
    ),
  );

  Widget _desktopTable() => Card.outlined(
    margin: const EdgeInsets.only(top: 12),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        const _ModerationTableRow.header(),
        const Divider(height: 1),
        for (final row in _jobs) ...[
          _ModerationTableRow(row: row, onReview: () => _openReview(row)),
          if (!identical(row, _jobs.last)) const Divider(height: 1),
        ],
      ],
    ),
  );

  Widget _mobileCard(Map<String, dynamic> row) => Card.outlined(
    margin: const EdgeInsets.only(top: 12),
    clipBehavior: Clip.antiAlias,
    child: OperationalRow(
      title: (row['title'] ?? 'Job posting').toString(),
      summary: [
        (row['company_name'] ?? 'Company').toString(),
        'Posting: ${adminRecordLabel(row['job_status'])}',
        if (row['employment_type'] != null)
          adminRecordLabel(row['employment_type']),
        if (row['work_arrangement'] != null)
          adminRecordLabel(row['work_arrangement']),
        if (row['location'] != null) row['location'].toString(),
        if (row['created_at'] != null)
          adminRecordDate(context, row['created_at'], time: false),
      ].join(' · '),
      status: OperationalStatus(
        'Review: ${adminRecordLabel(row['moderation_status'])}',
        row['moderation_status'],
      ),
      onOpen: row['job_id'] is String ? () => _openReview(row) : null,
    ),
  );

  Widget _errorPanel() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              Icons.error_outline,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(_error!)),
            TextButton(
              onPressed: _loading ? null : _load,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AppWorkspace(
    title: 'Job Moderation',
    path: AppRoutes.adminJobModeration,
    role: 'administrator',
    child: widget.jobId == null
        ? _directory()
        : Padding(
            padding: ResponsiveLayout.pagePadding(context),
            child: _JobModerationReviewPanel(
              jobId: widget.jobId!,
              gateway: _gateway,
              onClose: (_) => context.go(AppRoutes.adminJobModeration),
              fullPage: true,
            ),
          ),
  );

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _pollTimer?.cancel();
    _searchController.dispose();
    _companyController.dispose();
    super.dispose();
  }
}

class _ModerationTableRow extends StatelessWidget {
  const _ModerationTableRow({required this.row, required this.onReview})
    : header = false;
  const _ModerationTableRow.header()
    : row = const {},
      onReview = null,
      header = true;

  final Map<String, dynamic> row;
  final VoidCallback? onReview;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final style = header ? Theme.of(context).textTheme.labelLarge : null;
    final textScale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      double.infinity,
    );
    final actionWidth = 104.0 * textScale;
    Widget cell(String value, int flex) => Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(value, style: style, maxLines: header ? 2 : 3),
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: header ? 12 : 14),
      child: Row(
        children: header
            ? [
                cell('Job and company', 4),
                cell('Employment', 2),
                cell('Workplace', 2),
                cell('Posted', 2),
                cell('Posting', 2),
                cell('Moderation', 2),
                SizedBox(
                  width: actionWidth,
                  child: Text(
                    'Action',
                    style: style,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ]
            : [
                Expanded(
                  flex: 4,
                  child: Row(
                    children: [
                      AdminRecordAvatar(name: '${row['company_name']}'),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${row['title']}',
                              style: Theme.of(context).textTheme.titleSmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${row['company_name']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                cell(adminRecordLabel(row['employment_type']), 2),
                cell(row['location']?.toString() ?? 'Not provided', 2),
                cell(
                  adminRecordDate(context, row['created_at'], time: false),
                  2,
                ),
                cell(adminRecordLabel(row['job_status']), 2),
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _ModerationStatus(value: row['moderation_status']),
                    ),
                  ),
                ),
                SizedBox(
                  width: actionWidth,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: onReview,
                    child: const Text('Review', maxLines: 1, softWrap: false),
                  ),
                ),
              ],
      ),
    );
  }
}

class _ModerationStatus extends StatelessWidget {
  const _ModerationStatus({required this.value});
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final status = value?.toString() ?? 'unflagged';
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      'restricted' => (colors.errorContainer, colors.onErrorContainer),
      'flagged' ||
      'under_review' => (colors.tertiaryContainer, colors.onTertiaryContainer),
      'cleared' => (colors.secondaryContainer, colors.onSecondaryContainer),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        adminRecordLabel(status),
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: foreground),
      ),
    );
  }
}

class _JobModerationReviewPanel extends StatefulWidget {
  const _JobModerationReviewPanel({
    required this.jobId,
    required this.gateway,
    required this.onClose,
    this.fullPage = false,
  });

  final String jobId;
  final JobModerationGateway gateway;
  final ValueChanged<bool> onClose;
  final bool fullPage;

  @override
  State<_JobModerationReviewPanel> createState() =>
      _JobModerationReviewPanelState();
}

class _JobModerationReviewPanelState extends State<_JobModerationReviewPanel>
    with WidgetsBindingObserver {
  Map<String, dynamic>? _job;
  List<Map<String, dynamic>> _history = [];
  bool _loading = false;
  bool _refreshing = false;
  bool _busy = false;
  bool _changed = false;
  bool _closing = false;
  String? _error;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
    _pollTimer = Timer.periodic(
      const Duration(seconds: 90),
      (_) => _refreshVisible(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshVisible();
  }

  void _refreshVisible() {
    if (!mounted || _closing) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if ((lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        !_loading &&
        !_refreshing &&
        !_busy) {
      unawaited(_load(silent: _job != null));
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted || _closing || _loading || _refreshing) return;
    setState(() {
      if (silent) {
        _refreshing = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      final result = await Future.wait([
        widget.gateway.details(widget.jobId),
        widget.gateway.history(widget.jobId),
      ], eagerError: true).timeout(workspaceFreshness);
      if (!mounted) return;
      setState(() {
        _job = result[0] as Map<String, dynamic>;
        _history = result[1] as List<Map<String, dynamic>>;
      });
    } catch (failure) {
      if (mounted) {
        setState(() {
          if (workspaceAccessDenied(failure) || failure is StateError) {
            _job = null;
            _history = [];
          }
          _error = 'We could not load this job review. Please retry.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  void _closeReview() {
    if (!mounted || _busy || _closing || _loading || _refreshing) return;
    _closing = true;
    widget.onClose(_changed);
  }

  Future<void> _act(String action) async {
    if (!mounted || _busy || _closing) return;
    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ModerationReasonDialog(action: action),
    );
    if (reason == null || !mounted || _closing) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.gateway.act(widget.jobId, action, reason);
      if (!mounted) return;
      _changed = true;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_success(action))));
      await _load(silent: true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'The moderation action was not confirmed. Reload and check the saved status before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _success(String action) => switch (action) {
    'flag' => 'Job flagged for investigation.',
    'start_review' => 'Moderation review started.',
    'note' => 'Investigation note recorded.',
    'clear' => 'Job cleared.',
    'restrict' => 'Job restriction recorded.',
    'restore' => 'Job restriction restored.',
    _ => 'Moderation status updated.',
  };

  List<(String, String, IconData)> _actions(String status) => switch (status) {
    'unflagged' ||
    'cleared' => [('flag', 'Flag for investigation', Icons.flag_outlined)],
    'flagged' => [
      ('start_review', 'Start review', Icons.manage_search),
      ('note', 'Record note', Icons.note_add_outlined),
      ('clear', 'Record no violation', Icons.check_circle_outline),
      ('restrict', 'Restrict job', Icons.block),
    ],
    'under_review' => [
      ('note', 'Record note', Icons.note_add_outlined),
      ('clear', 'Record no violation', Icons.check_circle_outline),
      ('restrict', 'Restrict job', Icons.block),
    ],
    'restricted' => [('restore', 'Restore job', Icons.lock_open)],
    _ => const [],
  };

  String _value(Object? value) {
    if (value is Iterable) {
      final items = value
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList();
      return items.isEmpty ? 'Not provided' : items.join('\n• ');
    }
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? 'Not provided' : text;
  }

  Widget _field(String label, Object? value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 3),
        SelectableText(_value(value)),
      ],
    ),
  );

  Widget _section(String title, List<Widget> children) => Card.outlined(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final job = _job;
    final status = job?['moderation_status']?.toString() ?? 'unflagged';
    final events = _history.reversed.toList();
    if (widget.fullPage && _loading && job == null) {
      return PageLoading(
        label: 'Loading job review',
        leading: IconButton(
          tooltip: 'Close review',
          onPressed: _busy ? null : () => widget.onClose(_changed),
          icon: const Icon(Icons.close),
        ),
      );
    }
    return PopScope(
      canPop: !_busy,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
            child: Row(
              children: [
                AdminRecordAvatar(
                  name: job?['company_name']?.toString() ?? 'Company',
                  radius: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job?['title']?.toString() ?? 'Job review',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (job != null) Text('${job['company_name']}'),
                    ],
                  ),
                ),
                if (job != null) _ModerationStatus(value: status),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Close review',
                  onPressed: _busy || _closing ? null : _closeReview,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading && job == null
                ? const LoadingStatus(label: 'Loading job review')
                : _error != null && job == null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!),
                        TextButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    key: const ValueKey('job-moderation-details-scroll'),
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        _section('Job identity', [
                          _field('Company', job?['company_name']),
                          _field(
                            'Employment type',
                            adminRecordLabel(job?['employment_type']),
                          ),
                          _field(
                            'Posting status',
                            adminRecordLabel(job?['job_status']),
                          ),
                          _field('Moderation status', adminRecordLabel(status)),
                        ]),
                        _section('Job information', [
                          _field('Department', job?['department']),
                          _field(
                            'Work arrangement',
                            adminRecordLabel(job?['work_arrangement']),
                          ),
                          _field('Workplace', job?['location']),
                          _field(
                            'Original description',
                            job?['original_description'],
                          ),
                          _field('Role overview', job?['role_overview']),
                          _field('Responsibilities', job?['responsibilities']),
                          _field('Requirements', job?['requirements']),
                          _field('Benefits', job?['benefits']),
                          _field(
                            'Posting date',
                            adminRecordDate(context, job?['created_at']),
                          ),
                        ]),
                        _section('Company information', [
                          _field('Company', job?['company_name']),
                          _field('Industry', job?['company_industry']),
                          _field('Location', job?['company_location']),
                          _field(
                            'Verification status',
                            adminRecordLabel(
                              job?['company_verification_status'],
                            ),
                          ),
                          AdminCompanyLink(companyId: job?['company_id']),
                        ]),
                        _section('Moderation history', [
                          if (events.isEmpty)
                            const Text('No moderation actions recorded.'),
                          for (final event in events)
                            OperationalHistoryItem(
                              title:
                                  '${adminRecordLabel(event['action'])} · ${adminRecordDate(context, event['created_at'])}',
                              fields: [
                                (
                                  'Status',
                                  '${adminRecordLabel(event['previous_status'])} → ${adminRecordLabel(event['new_status'])}',
                                ),
                                ('Reason', _value(event['reason'])),
                                ('Administrator', _value(event['actor_name'])),
                              ],
                            ),
                        ]),
                      ],
                    ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final action in _actions(status)) ...[
                          OutlinedButton.icon(
                            onPressed: _busy || _refreshing
                                ? null
                                : () => _act(action.$1),
                            icon: Icon(action.$3),
                            label: Text(action.$2),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _busy || _closing ? null : _closeReview,
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }
}

class _ModerationReasonDialog extends StatefulWidget {
  const _ModerationReasonDialog({required this.action});
  final String action;

  @override
  State<_ModerationReasonDialog> createState() =>
      _ModerationReasonDialogState();
}

class _ModerationReasonDialogState extends State<_ModerationReasonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _title => switch (widget.action) {
    'flag' => 'Flag job for investigation',
    'start_review' => 'Start moderation review',
    'note' => 'Record investigation note',
    'clear' => 'Record no violation',
    'restrict' => 'Restrict job',
    'restore' => 'Restore job restriction',
    _ => 'Moderation action',
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_title),
    scrollable: true,
    content: TextField(
      key: const ValueKey('job-moderation-reason'),
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: 7,
      maxLength: 4000,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        labelText: 'Reason (required)',
        helperText: 'This will be recorded in moderation history.',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _controller.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('Save action'),
      ),
    ],
  );
}
