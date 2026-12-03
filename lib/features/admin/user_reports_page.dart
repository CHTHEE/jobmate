import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/expandable_filter_bar.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/responsive_layout.dart';
import 'admin_queue_notice.dart';
import 'admin_record_presentation.dart';
import 'user_reports_gateway.dart';
import '../../shared/navigation/workspace_session.dart';

enum _ReportQueueOrder {
  queue('Queue order'),
  newest('Newest first'),
  oldest('Oldest first');

  const _ReportQueueOrder(this.label);
  final String label;
}

class UserReportsPage extends StatefulWidget {
  const UserReportsPage({
    super.key,
    this.admin = false,
    this.reportId,
    this.gateway,
    this.role = 'job_seeker',
  });
  final bool admin;
  final String? reportId;
  final UserReportsGateway? gateway;
  final String role;
  @override
  State<UserReportsPage> createState() => _UserReportsPageState();
}

class _UserReportsPageState extends State<UserReportsPage>
    with RefreshOnWorkspaceReturn<UserReportsPage> {
  static const _pageSize = 30;
  late final UserReportsGateway _gateway =
      widget.gateway ?? SupabaseUserReportsGateway(Supabase.instance.client);
  final _subject = TextEditingController(),
      _description = TextEditingController(),
      _targetQuery = TextEditingController();
  final _queueSearch = TextEditingController();
  final _queueScroll = ScrollController();
  List<Map<String, dynamic>> _rows = [], _history = [];
  List<Map<String, dynamic>> _targetOptions = [];
  Map<String, dynamic>? _report;
  Map<String, dynamic>? _selectedTarget;
  String _category = 'account_safety';
  bool _targetCompanies = false, _targetLoading = false;
  int _targetSearchGeneration = 0;
  int _readGeneration = 0;
  int _offset = 0;
  int? _loadedOffset;
  String? _queueStatus, _queueCategory;
  _ReportQueueOrder _queueOrder = _ReportQueueOrder.queue;
  bool _loading = true, _busy = false, _hasMore = false;
  bool _accountCanSubmit = false;
  bool get _canSubmit => _accountCanSubmit || widget.gateway != null;
  String _role = 'job_seeker';
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    if (!widget.admin) {
      _loadRole();
    }
  }

  @override
  void didUpdateWidget(covariant UserReportsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reportId != widget.reportId ||
        oldWidget.admin != widget.admin) {
      _load();
    }
  }

  @override
  void dispose() {
    _subject.dispose();
    _description.dispose();
    _targetQuery.dispose();
    _queueSearch.dispose();
    _queueScroll.dispose();
    super.dispose();
  }

  Future<void> _loadRole() async {
    try {
      final client = Supabase.instance.client,
          id = Supabase.instance.client.auth.currentUser?.id;
      if (id == null) {
        return;
      }
      final account = await client
          .from('users')
          .select('role,status')
          .eq('user_id', id)
          .single();
      if (!mounted || client.auth.currentUser?.id != id) {
        return;
      }
      setState(() {
        if (account['role'] == 'employer') {
          _role = 'employer';
        }
        _accountCanSubmit =
            account['status'] == 'active' &&
            ['job_seeker', 'employer'].contains(account['role']);
      });
    } catch (_) {
      /* RPCs remain the authority; the form stays unavailable. */
    }
  }

  @override
  Duration? get workspaceRefreshInterval =>
      widget.admin && widget.gateway == null ? workspaceFreshness : null;

  @override
  void refreshOnReturn() {
    if (workspaceRefreshInterval != null && !_loading && !_busy) {
      unawaited(_load(silent: true));
    }
  }

  Future<void> _load({bool silent = false}) async {
    final request = ++_readGeneration;
    final reportId = widget.reportId;
    final admin = widget.admin;
    final client = _gateway is SupabaseUserReportsGateway
        ? _gateway.client
        : null;
    final memory = client == null ? null : workspaceSession(client);
    final revision = memory?.revision;
    final actor = client?.auth.currentUser?.id;
    var failed = false;
    bool current() =>
        mounted &&
        request == _readGeneration &&
        reportId == widget.reportId &&
        admin == widget.admin &&
        memory?.revision == revision &&
        client?.auth.currentUser?.id == actor;
    setState(() {
      _loading = true;
      _error = null;
      if (reportId != null && !silent) {
        _report = null;
        _history = [];
      }
    });
    try {
      if (reportId == null) {
        final rows = await _gateway
            .list(admin: admin, limit: _pageSize + 1, offset: _offset)
            .timeout(workspaceFreshness);
        if (!current()) {
          return;
        }
        setState(() {
          _rows = rows.take(_pageSize).toList();
          _loadedOffset = _offset;
          _hasMore = rows.length > _pageSize;
          _report = null;
          _history = [];
        });
      } else {
        await Future.wait<void>([
          _gateway.details(reportId).timeout(workspaceFreshness).then((report) {
            if (!failed && current()) setState(() => _report = report);
          }),
          _gateway.history(reportId).timeout(workspaceFreshness).then((
            history,
          ) {
            if (!failed && current()) setState(() => _history = history);
          }),
        ], eagerError: true);
      }
    } catch (failure) {
      failed = true;
      if (current()) {
        setState(() {
          if (!silent ||
              workspaceAccessDenied(failure) ||
              failure is StateError) {
            _report = null;
            _history = [];
          }
          if (workspaceAccessDenied(failure) || failure is StateError) {
            _rows = [];
            _hasMore = false;
          }
          _error = 'We could not load reports. Please try again.';
        });
      }
    } finally {
      if (current()) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _submit() async {
    if (_busy) {
      return;
    }
    if (_selectedTarget == null) {
      setState(
        () => _error =
            'Search for and select a User or Company before submitting.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _gateway.submit(
        _category,
        _subject.text.trim(),
        _description.text.trim(),
        targetUserId: _targetCompanies
            ? null
            : _selectedTarget!['user_id'] as String?,
        targetCompanyId: _targetCompanies
            ? _selectedTarget!['company_id'] as String?
            : null,
      );
      if (!mounted) {
        return;
      }
      _subject.clear();
      _description.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Report submitted for review.')),
      );
      await _load(silent: widget.admin);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Report submission was not confirmed. Check your reports before retrying.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _act(String action) async {
    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _ReportReasonDialog(action: action),
    );
    if (reason == null || !mounted || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _gateway.act(widget.reportId!, action, reason);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Report updated.')));
      await _load(silent: true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'The report action was not confirmed. Refresh and check its saved status.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _label(Object? value) =>
      (value?.toString() ?? '').replaceAll('_', ' ').trim();

  Future<void> _searchTargets() async {
    final query = _targetQuery.text.trim();
    if (query.length < 2 || _busy) {
      return;
    }
    final generation = ++_targetSearchGeneration;
    final companies = _targetCompanies;
    setState(() {
      _targetLoading = true;
      _error = null;
      _selectedTarget = null;
    });
    try {
      final results = await _gateway.searchTargets(
        companies: companies,
        query: query,
      );
      if (mounted && generation == _targetSearchGeneration) {
        setState(() => _targetOptions = results);
      }
    } catch (_) {
      if (mounted && generation == _targetSearchGeneration) {
        setState(
          () => _error =
              'Unable to search report targets. Try a longer name or retry.',
        );
      }
    } finally {
      if (mounted && generation == _targetSearchGeneration) {
        setState(() => _targetLoading = false);
      }
    }
  }

  Widget _form() => WorkspaceCard(
    title: 'Submit a report',
    subtitle: 'Describe a concern for the JobMate team. Reports are reviewed separately from account, company, job and payment actions.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _category,
          decoration: const InputDecoration(labelText: 'Category'),
          items: const [
            DropdownMenuItem(
              value: 'account_safety',
              child: Text('Account safety'),
            ),
            DropdownMenuItem(value: 'job_content', child: Text('Job content')),
            DropdownMenuItem(
              value: 'company_conduct',
              child: Text('Company conduct'),
            ),
            DropdownMenuItem(value: 'other', child: Text('Other')),
          ],
          onChanged: _busy
              ? null
              : (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _category = value;
                    if (['account_safety', 'company_conduct'].contains(value)) {
                      _targetSearchGeneration++;
                      _targetLoading = false;
                      _targetCompanies = value == 'company_conduct';
                      _selectedTarget = null;
                      _targetOptions = [];
                      _targetQuery.clear();
                    }
                  });
                },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<bool>(
          initialValue: _targetCompanies,
          decoration: const InputDecoration(labelText: 'Reported entity'),
          items: const [
            DropdownMenuItem(value: false, child: Text('User')),
            DropdownMenuItem(value: true, child: Text('Company')),
          ],
          onChanged: _busy
              ? null
              : (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _targetSearchGeneration++;
                    _targetLoading = false;
                    _targetCompanies = value;
                    _selectedTarget = null;
                    _targetOptions = [];
                    _targetQuery.clear();
                  });
                },
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('user-report-target-search'),
          controller: _targetQuery,
          enabled: !_busy,
          onChanged: (_) => setState(() {
            _targetSearchGeneration++;
            _targetLoading = false;
            _selectedTarget = null;
            _targetOptions = [];
          }),
          onSubmitted: (_) => _searchTargets(),
          decoration: InputDecoration(
            labelText: _targetCompanies
                ? 'Search Company name'
                : 'Search User name',
            helperText: 'Enter at least 2 characters. Email and phone details are not shown.',
            suffixIcon: IconButton(
              tooltip: 'Search',
              onPressed: _busy ? null : _searchTargets,
              icon: const Icon(Icons.search),
            ),
          ),
        ),
        if (_targetLoading)
          const LoadingProgress(label: 'Searching report targets'),
        if (_targetOptions.isEmpty &&
            _targetQuery.text.trim().length >= 2 &&
            !_targetLoading &&
            _selectedTarget == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No matching targets.'),
          ),
        for (final option in _targetOptions)
          Card.outlined(
            child: ListTile(
              title: Text(
                (option[_targetCompanies ? 'company_name' : 'display_name'] ??
                        'Unnamed')
                    .toString(),
              ),
              subtitle: null,
              trailing: TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _selectedTarget = option;
                        _targetOptions = [];
                      }),
                child: const Text('Select'),
              ),
            ),
          ),
        if (_selectedTarget != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.check_circle_outline),
            title: Text(
              'Selected: ${_selectedTarget![_targetCompanies ? 'company_name' : 'display_name']}',
            ),
            trailing: IconButton(
              tooltip: 'Clear selection',
              onPressed: _busy
                  ? null
                  : () => setState(() => _selectedTarget = null),
              icon: const Icon(Icons.close),
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('user-report-subject'),
          controller: _subject,
          enabled: !_busy,
          maxLength: 160,
          decoration: const InputDecoration(labelText: 'Subject'),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('user-report-description'),
          controller: _description,
          enabled: !_busy,
          minLines: 4,
          maxLines: 8,
          maxLength: 4000,
          decoration: const InputDecoration(labelText: 'What happened?'),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            key: const ValueKey('user-report-submit'),
            onPressed: _busy ? null : _submit,
            icon: const Icon(Icons.send_outlined),
            label: const Text('Submit report'),
          ),
        ),
      ],
    ),
  );

  Widget _directory() => ResponsiveContent(
    maxWidth: 900,
    child: ListView(
      key: const ValueKey('user-reports-directory-scroll'),
      padding: ResponsiveLayout.pagePadding(context),
      children: [
        PageHeading(
          title: widget.admin ? 'Report queue' : 'My Reports',
          description: widget.admin
              ? 'Review user-submitted concerns. Resolution records do not automatically suspend accounts, restrict companies or moderate jobs.'
              : 'Submit and follow up on reports you have submitted.',
        ),
        if (!widget.admin && _canSubmit) ...[
          _form(),
          const SizedBox(height: 20),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _loading ? null : _load,
            child: const Text('Refresh'),
          ),
        ),
        if (_error != null) _errorPanel(),
        if (_rows.isEmpty && !_loading && _error == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('No reports found.')),
          ),
        if (_rows.isNotEmpty)
          Card.outlined(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, item) in _rows.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  OperationalRow(
                    title: (item['subject'] ?? 'Report').toString(),
                    summary: [
                      _label(item['category']),
                      item['target_user_name'] ??
                          item['target_company_name'] ??
                          'Target unavailable',
                      if (widget.admin && item['reporter_name'] != null)
                        'Submitted by ${item['reporter_name']}',
                    ].join(' · '),
                    status: OperationalStatus(
                      _label(item['status']),
                      item['status'],
                    ),
                    onOpen: item['report_id'] is String
                        ? () => context.push(
                            '${widget.admin ? AppRoutes.adminReports : AppRoutes.userReports}/${item['report_id']}',
                          )
                        : null,
                  ),
                ],
              ],
            ),
          ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: LoadingStatus(label: 'Loading reports'),
          ),
        if (!_loading && _error == null)
          ResponsivePagination(
            page: _offset ~/ _pageSize + 1,
            onPrevious: _offset == 0
                ? null
                : () {
                    setState(() => _offset -= _pageSize);
                    _load();
                  },
            onNext: !_hasMore
                ? null
                : () {
                    setState(() => _offset += _pageSize);
                    _load();
                  },
          ),
      ],
    ),
  );

  void _changeQueuePage(int pages) {
    if (_loading) return;
    if (_queueScroll.hasClients) _queueScroll.jumpTo(0);
    setState(() => _offset += pages * _pageSize);
    _load();
  }

  List<Map<String, dynamic>> _visibleQueueRows(
    List<Map<String, dynamic>> pageRows,
  ) {
    final query = _queueSearch.text.trim().toLowerCase();
    final filtered = pageRows.where((row) {
      if (_queueStatus != null && row['status'] != _queueStatus) return false;
      if (_queueCategory != null && row['category'] != _queueCategory) {
        return false;
      }
      return [
        row['subject'],
        row['reporter_name'],
        row['target_user_name'],
        row['target_company_name'],
        _label(row['category']),
      ].whereType<String>().any((value) => value.toLowerCase().contains(query));
    }).toList();
    if (_queueOrder == _ReportQueueOrder.queue) return filtered;

    DateTime? submitted(Map<String, dynamic> row) =>
        DateTime.tryParse('${row['created_at']}');
    // Keep server order for identical or missing timestamps.
    final ordered = filtered.indexed.toList()
      ..sort((a, b) {
        final first = submitted(a.$2);
        final second = submitted(b.$2);
        if (first == null && second != null) return 1;
        if (first != null && second == null) return -1;
        if (first != null && second != null) {
          final byDate = first.compareTo(second);
          if (byDate != 0) {
            return _queueOrder == _ReportQueueOrder.newest ? -byDate : byDate;
          }
        }
        return a.$1.compareTo(b.$1);
      });
    return ordered.map((entry) => entry.$2).toList();
  }

  void _clearQueueFilters() => setState(() {
    _queueSearch.clear();
    _queueStatus = _queueCategory = null;
    _queueOrder = _ReportQueueOrder.queue;
  });

  Widget _queueFilter<T>({
    required String label,
    required T initial,
    required Map<T, String> options,
    required ValueChanged<T> onChanged,
  }) => ResponsiveFilter(
    child: DropdownButtonFormField<T>(
      key: ValueKey((label, initial)),
      initialValue: initial,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final option in options.entries)
          DropdownMenuItem(
            value: option.key,
            child: Text(option.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _loading
          ? null
          : (value) {
              if (value != null) onChanged(value);
            },
    ),
  );

  Widget _adminReportRow(Map<String, dynamic> row) {
    final theme = Theme.of(context);
    final target = row['target_company_name'] ?? row['target_user_name'];
    final reporter = row['reporter_name'];
    final reportId = row['report_id'];
    final submitted = DateTime.tryParse('${row['created_at']}');
    final status = row['status'];
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (row['category'] != null)
          Text(
            adminRecordLabel(row['category']),
            style: theme.textTheme.labelMedium,
          ),
        Text(
          (row['subject'] ?? 'Report').toString(),
          style: theme.textTheme.titleMedium,
        ),
        if (target is String && target.trim().isNotEmpty)
          Text('Target: $target'),
        if (reporter is String && reporter.trim().isNotEmpty)
          Text('Submitted by $reporter'),
        if (submitted != null)
          Text(
            adminRecordDate(context, submitted),
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: JobMateTheme.space8,
      runSpacing: JobMateTheme.space4,
      children: [
        if (status != null) OperationalStatus(adminRecordLabel(status), status),
        FilledButton.tonalIcon(
          onPressed: reportId is String
              ? () => context.push('${AppRoutes.adminReports}/$reportId')
              : null,
          icon: const Icon(Icons.arrow_forward),
          label: const Text('Review details'),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(JobMateTheme.space16),
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          if (box.maxWidth < 660 * scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                summary,
                const SizedBox(height: JobMateTheme.space12),
                actions,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: summary),
              const SizedBox(width: JobMateTheme.space16),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * .45),
                child: actions,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _adminDirectory() {
    final pageRows = _loadedOffset == _offset
        ? _rows
        : <Map<String, dynamic>>[];
    final visible = _visibleQueueRows(pageRows);
    final text = Theme.of(context).textTheme;
    final reportNoun = pageRows.length == 1 ? 'report' : 'reports';
    final filters = [
      _queueStatus != null,
      _queueCategory != null,
      _queueOrder != _ReportQueueOrder.queue,
    ].where((selected) => selected).length;

    return ResponsiveContent(
      maxWidth: 1060,
      child: ListView(
        key: const ValueKey('user-reports-directory-scroll'),
        controller: _queueScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: ResponsiveLayout.pagePadding(context),
        children: [
          const PageHeading(
            title: 'Report queue',
            description: 'Review reported concerns and record the next step. Report outcomes are separate from restrictions and job moderation.',
          ),
          Card.outlined(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(JobMateTheme.space16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ExpandableFilterBar(
                        search: TextField(
                          controller: _queueSearch,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Search this page',
                            hintText: 'Subject, target or reporter',
                            prefixIcon: Icon(Icons.search),
                          ),
                        ),
                        activeCount: filters,
                        onClear: _clearQueueFilters,
                        filters: [
                          _queueFilter<String>(
                            label: 'Status',
                            initial: _queueStatus ?? '',
                            options: const {
                              '': 'Any status',
                              'open': 'Open',
                              'investigating': 'Investigating',
                              'information_requested': 'Information requested',
                              'resolved': 'Resolved',
                              'dismissed': 'Dismissed',
                            },
                            onChanged: (value) => setState(
                              () => _queueStatus = value.isEmpty ? null : value,
                            ),
                          ),
                          _queueFilter<String>(
                            label: 'Report category',
                            initial: _queueCategory ?? '',
                            options: const {
                              '': 'Any category',
                              'account_safety': 'Account safety',
                              'job_content': 'Job content',
                              'company_conduct': 'Company conduct',
                              'other': 'Other',
                            },
                            onChanged: (value) => setState(
                              () =>
                                  _queueCategory = value.isEmpty ? null : value,
                            ),
                          ),
                          _queueFilter<_ReportQueueOrder>(
                            label: 'Sort this page',
                            initial: _queueOrder,
                            options: {
                              for (final order in _ReportQueueOrder.values)
                                order: order.label,
                            },
                            onChanged: (value) =>
                                setState(() => _queueOrder = value),
                          ),
                        ],
                      ),
                      const SizedBox(height: JobMateTheme.space8),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        runSpacing: JobMateTheme.space4,
                        spacing: JobMateTheme.space8,
                        children: [
                          Text(
                            _error == null && _loadedOffset == _offset
                                ? '${visible.length} of ${pageRows.length} $reportNoun on this page'
                                : 'Search and filters apply to the current page.',
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (_loading && pageRows.isEmpty)
                  const LoadingProgress(label: 'Loading reports'),
                if (_error != null)
                  AdminQueueNotice(
                    icon: Icons.error_outline,
                    title: 'Report queue unavailable',
                    description: _error!,
                    action: TextButton(
                      onPressed: _loading ? null : () => _load(silent: true),
                      child: const Text('Retry'),
                    ),
                  )
                else if (!_loading && pageRows.isEmpty)
                  AdminQueueNotice(
                    icon: Icons.inbox_outlined,
                    title: 'No reports on this page',
                    description: _offset > 0
                        ? 'Go back a page to see earlier results.'
                        : 'Reports you have permission to review will appear here.',
                  )
                else if (!_loading && visible.isEmpty)
                  AdminQueueNotice(
                    icon: Icons.search_off,
                    title: 'No matching reports on this page',
                    description:
                        'Try a different search or clear the page filters.',
                    action: TextButton(
                      onPressed: _clearQueueFilters,
                      child: const Text('Clear search and filters'),
                    ),
                  ),
                for (final (index, row) in visible.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  _adminReportRow(row),
                ],
                if (_offset > 0 || _hasMore) ...[
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: JobMateTheme.space12,
                    ),
                    child: ResponsivePagination(
                      page: _offset ~/ _pageSize + 1,
                      onPrevious: _loading || _offset == 0
                          ? null
                          : () => _changeQueuePage(-1),
                      onNext: _loading || _error != null || !_hasMore
                          ? null
                          : () => _changeQueuePage(1),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _details() {
    final report = _report;
    if (report == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loading)
              const LoadingStatus(label: 'Loading report details')
            else ...[
              Text(_error ?? 'Report details are unavailable.'),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
          ],
        ),
      );
    }
    final status = report['status']?.toString() ?? '';
    final canAct = !_loading && !_busy;
    return ResponsiveContent(
      maxWidth: 900,
      child: ListView(
        padding: ResponsiveLayout.pagePadding(context),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => context.go(
                widget.admin ? AppRoutes.adminReports : AppRoutes.userReports,
              ),
              icon: const Icon(Icons.arrow_back),
              label: Text(widget.admin ? 'Report queue' : 'My reports'),
            ),
          ),
          PageHeading(
            title: (report['subject'] ?? 'Report').toString(),
            description: _label(report['category']),
            actions: [OperationalStatus(_label(status), status)],
          ),
          if (widget.admin && report['reporter_name'] != null)
            WorkspaceInfo('Submitted by', report['reporter_name'].toString()),
          if (widget.admin && report['target_user_name'] != null)
            WorkspaceInfo(
              'Reported User',
              '${report['target_user_name']} (${_label(report['target_user_role'])})',
            ),
          if (widget.admin && report['target_company_name'] != null)
            WorkspaceInfo(
              'Reported Company',
              report['target_company_name'].toString(),
              key: const ValueKey('user-report-company-detail'),
            ),
          WorkspaceCard(
            title: 'Description',
            child: SelectableText((report['description'] ?? '').toString()),
          ),
          const SizedBox(height: 12),
          if (status == 'information_requested' && !widget.admin)
            OutlinedButton.icon(
              onPressed: canAct ? () => _act('respond_information') : null,
              icon: const Icon(Icons.reply),
              label: const Text('Respond to information request'),
            ),
          if (widget.admin && status == 'open')
            FilledButton(
              onPressed: canAct ? () => _act('investigate') : null,
              child: const Text('Start investigation'),
            ),
          if (widget.admin && status == 'investigating')
            OutlinedButton(
              onPressed: canAct ? () => _act('request_information') : null,
              child: const Text('Request information'),
            ),
          if (widget.admin &&
              [
                'open',
                'investigating',
                'information_requested',
              ].contains(status))
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: canAct ? () => _act('resolve') : null,
                  child: const Text('Resolve'),
                ),
                OutlinedButton(
                  onPressed: canAct ? () => _act('dismiss') : null,
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          if (_error != null) _errorPanel(),
          const SizedBox(height: 16),
          const Text(
            'Status history',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          if (_loading && _history.isEmpty)
            const LoadingStatus(label: 'Loading status history')
          else if (_history.isEmpty)
            const Text('No history available.'),
          for (final event in _history)
            OperationalHistoryItem(
              title:
                  '${_label(event['action'])} · ${_label(event['new_status'])}',
              fields: [
                ('Recorded by', (event['actor_name'] ?? 'Account').toString()),
                ('Reason', (event['reason'] ?? '').toString()),
              ],
            ),
        ],
      ),
    );
  }

  Widget _errorPanel() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      _error!,
      textAlign: TextAlign.center,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final path = widget.admin ? AppRoutes.adminReports : AppRoutes.userReports;
    final role = widget.admin ? 'administrator' : _role;
    return AppWorkspace(
      title: widget.admin ? 'User Reports' : 'My Reports',
      path: path,
      role: role,
      loadingLabel:
          _loading && _report == null && _rows.isEmpty && _loadedOffset == null
          ? 'Loading reports'
          : null,
      child: widget.reportId != null
          ? _details()
          : widget.admin
          ? _adminDirectory()
          : _directory(),
    );
  }
}

class _ReportReasonDialog extends StatefulWidget {
  const _ReportReasonDialog({required this.action});
  final String action;
  @override
  State<_ReportReasonDialog> createState() => _ReportReasonDialogState();
}

class _ReportReasonDialogState extends State<_ReportReasonDialog> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(switch (widget.action) {
      'investigate' => 'Start investigation',
      'request_information' => 'Request information',
      'respond_information' => 'Respond to request',
      'resolve' => 'Resolve report',
      'dismiss' => 'Dismiss report',
      _ => 'Update report',
    }),
    content: TextField(
      controller: _text,
      autofocus: true,
      minLines: 3,
      maxLines: 7,
      maxLength: 4000,
      decoration: InputDecoration(
        labelText: widget.action == 'respond_information'
            ? 'Your response'
            : 'Required reason',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final value = _text.text.trim();
          if (value.isNotEmpty) {
            Navigator.pop(context, value);
          }
        },
        child: const Text('Submit'),
      ),
    ],
  );
}
