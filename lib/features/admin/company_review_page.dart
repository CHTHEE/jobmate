import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/design_primitives.dart';
import '../../shared/widgets/operational_records.dart';
import '../../shared/navigation/app_routes.dart';
import '../../shared/navigation/workspace_branches.dart';
import '../../shared/navigation/workspace_session.dart';
import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/responsive_layout.dart';
import 'admin_queue_notice.dart';
import 'admin_record_presentation.dart';
import 'company_rejection_dialog.dart';
import 'company_review_details.dart';
import 'company_review_gateway.dart';
import 'company_logo_review_details.dart';

class CompanyReviewPage extends StatefulWidget {
  const CompanyReviewPage({super.key, this.gateway, this.logoGateway});
  final CompanyReviewGateway? gateway;
  final CompanyReviewGateway? logoGateway;

  @override
  State<CompanyReviewPage> createState() => _CompanyReviewPageState();
}

class _CompanyReviewPageState extends State<CompanyReviewPage>
    with RefreshOnWorkspaceReturn<CompanyReviewPage> {
  static const _pageSize = 20;
  late final CompanyReviewGateway _documentGateway;
  final _queueScroll = ScrollController();
  late final CompanyReviewGateway _logoGateway =
      widget.logoGateway ??
      SupabaseCompanyLogoReviewGateway(Supabase.instance.client);
  bool _isLogo = false;
  CompanyReviewGateway get _gateway =>
      _isLogo ? _logoGateway : _documentGateway;
  List<Map<String, dynamic>> _requests = [];
  bool _loading = false;
  bool _working = false;
  bool _confirming = false;
  bool _reconcileAfterRead = false;
  bool _hasMore = false;
  int _offset = 0;
  String? _error;
  bool get _busy => (_loading && _requests.isEmpty) || _working || _confirming;

  @override
  void initState() {
    super.initState();
    _documentGateway =
        widget.gateway ??
        SupabaseCompanyReviewGateway(Supabase.instance.client);
    _loadRequests();
  }

  @override
  void dispose() {
    _queueScroll.dispose();
    super.dispose();
  }

  @override
  Duration get workspaceRefreshInterval => workspaceFreshness;

  @override
  void refreshOnReturn() {
    unawaited(_loadRequests());
  }

  String _message(Object error) {
    if (error is PostgrestException) return error.message;
    if (error is StateError) return error.message.toString();
    if (error is FormatException) return error.message;
    return 'Unable to confirm the result. Refresh the queue and try again.';
  }

  Future<void> _loadRequests() async {
    if (_loading || _working || _confirming) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final gateway = _gateway;
      final rows = await gateway
          .pending(limit: _pageSize + 1, offset: _offset)
          .timeout(workspaceFreshness);
      if (!mounted) return;
      gateway.checkSession();
      if (_reconcileAfterRead) return;
      setState(() {
        _requests = rows.take(_pageSize).toList();
        _hasMore = rows.length > _pageSize;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          if (workspaceAccessDenied(error) || error is StateError) {
            _requests = [];
            _hasMore = false;
          }
          _error = _message(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (_reconcileAfterRead) {
          _reconcileAfterRead = false;
          unawaited(_loadRequests());
        }
      }
    }
  }

  Future<void> _showDetails(Map<String, dynamic> request) async {
    if (_busy) return;
    setState(() => _confirming = true);
    try {
      _gateway.checkSession();
      await showDialog<void>(
        context: context,
        builder: (_) => _isLogo
            ? CompanyLogoReviewDetails(request: request, gateway: _gateway)
            : CompanyReviewDetails(request: request, gateway: _gateway),
      );
    } catch (error) {
      _showMessage(_message(error));
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  Future<void> _review(
    Map<String, dynamic> request, {
    required bool approve,
  }) async {
    if (_busy) return;
    setState(() => _confirming = true);
    try {
      _gateway.checkSession();
      final comment = await showDialog<String>(
        context: context,
        builder: (_) => CompanyRejectionDialog(approve: approve, logo: _isLogo),
      );
      if (!mounted || comment == null) return;
      setState(() {
        _confirming = false;
        _working = true;
      });
      await _gateway.review(
        requestId: request['request_id'] as String,
        decision: approve ? 'verified' : 'rejected',
        comment: comment,
      );
      if (!mounted) return;
      _showMessage(
        _isLogo
            ? (approve
                  ? 'Company logo approved.'
                  : 'Company logo rejected. The owner has been notified.')
            : approve
            ? 'Company approved.'
            : 'Company rejected. The reason has been saved for the owner.',
      );
      if (_requests.length == 1 && _offset > 0) _offset -= _pageSize;
      setState(() {
        _requests = _requests
            .where((row) => row['request_id'] != request['request_id'])
            .toList();
        _working = false;
      });
      if (_loading) _reconcileAfterRead = true;
      await _loadRequests();
    } catch (error) {
      if (!mounted) return;
      _showMessage(_message(error));
      // Reload on stale/permission/network errors rather than allowing a blind
      // retry against a request that may already have been reviewed.
      setState(() {
        _working = false;
        _confirming = false;
      });
      await _loadRequests();
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _confirming = false;
        });
      }
    }
  }

  void _showMessage(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _changePage(int amount) {
    if (_loading ||
        _busy ||
        _offset + amount < 0 ||
        (amount > 0 && !_hasMore)) {
      return;
    }
    if (_queueScroll.hasClients) _queueScroll.jumpTo(0);
    setState(() {
      _offset += amount;
      _requests = [];
    });
    _loadRequests();
  }

  void _selectQueue(bool logo) {
    if (_loading || _busy || logo == _isLogo) return;
    if (_queueScroll.hasClients) _queueScroll.jumpTo(0);
    setState(() {
      _isLogo = logo;
      _offset = 0;
      _requests = [];
      _hasMore = false;
      _error = null;
    });
    _loadRequests();
  }

  Widget _requestCard(Map<String, dynamic> request) {
    final name = request['company_name'] as String? ?? 'Company application';
    final snapshot = request['profile_snapshot'];
    final metadata = [
      if (snapshot is Map) ...[
        for (final key in ['industry', 'location'])
          if (snapshot[key] case final String value
              when value.trim().isNotEmpty)
            value.trim(),
      ],
    ];
    final theme = Theme.of(context);
    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdminRecordAvatar(name: name),
        const SizedBox(width: JobMateTheme.space12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: theme.textTheme.titleMedium),
              if (metadata.isNotEmpty) Text(metadata.join(' · ')),
              const SizedBox(height: JobMateTheme.space4),
              Text(
                _isLogo
                    ? 'Logo change request'
                    : 'Document: ${request['original_name'] ?? 'Not available'}',
              ),
            ],
          ),
        ),
      ],
    );
    final requestStatus = Wrap(
      spacing: JobMateTheme.space12,
      runSpacing: JobMateTheme.space4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const OperationalStatus('Pending review', 'pending'),
        Text(
          'Submitted ${companySubmissionDate(context, request['submitted_at'])}',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );

    return Card.outlined(
      margin: const EdgeInsets.only(bottom: JobMateTheme.space8),
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                if (box.maxWidth < 640 * scale) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      identity,
                      const SizedBox(height: JobMateTheme.space8),
                      requestStatus,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: identity),
                    const SizedBox(width: JobMateTheme.space16),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * .45),
                      child: requestStatus,
                    ),
                  ],
                );
              },
            ),
            const Divider(height: JobMateTheme.space24),
            Wrap(
              spacing: JobMateTheme.space8,
              runSpacing: JobMateTheme.space8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : () => _showDetails(request),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('View Details'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _busy
                      ? null
                      : () => _review(request, approve: true),
                  icon: const Icon(Icons.check),
                  label: const Text('Approve'),
                ),
                FilledButton.tonal(
                  onPressed: _busy
                      ? null
                      : () => _review(request, approve: false),
                  child: const Text('Reject'),
                ),
                IntrinsicWidth(
                  child: AdminCompanyLink(
                    companyId: request['company_id'],
                    enabled: !_busy,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _queueToolbar() {
    final text = Theme.of(context).textTheme;
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: JobMateTheme.space8,
              runSpacing: JobMateTheme.space8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('Company documents'),
                  selected: !_isLogo,
                  onSelected: _busy || _loading
                      ? null
                      : (_) => _selectQueue(false),
                ),
                ChoiceChip(
                  label: const Text('Logo changes'),
                  selected: _isLogo,
                  onSelected: _busy || _loading
                      ? null
                      : (_) => _selectQueue(true),
                ),
              ],
            ),
            const Divider(height: JobMateTheme.space24),
            Wrap(
              spacing: JobMateTheme.space12,
              runSpacing: JobMateTheme.space4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _isLogo
                      ? 'Pending logo changes'
                      : 'Pending company applications',
                  style: text.titleMedium,
                ),
                if (_requests.isNotEmpty)
                  Text(
                    '${_requests.length} on this page',
                    style: text.labelMedium,
                  ),
              ],
            ),
            const SizedBox(height: JobMateTheme.space4),
            Text(
              _isLogo
                  ? 'Compare the current and proposed logo before deciding.'
                  : 'Check the submitted profile and supporting PDF before deciding.',
              style: text.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: AppWorkspace(
      title: 'Company Verification',
      path: AppRoutes.companyReviews,
      role: 'administrator',
      navigationLocked: _working || _confirming,
      child: SafeArea(
        child: Stack(
          children: [
            ResponsiveContent(
              maxWidth: 1060,
              child: ListView(
                controller: _queueScroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: ResponsiveLayout.pagePadding(context),
                children: [
                  const PageHeading(
                    title: 'Company Verification',
                    description:
                        'Review supporting documents and company logo changes.',
                  ),
                  _queueToolbar(),
                  const SizedBox(height: JobMateTheme.space12),
                  if (_loading && _requests.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(JobMateTheme.space16),
                      child: Center(
                        child: LoadingIndicator(
                          label: 'Loading verification requests',
                        ),
                      ),
                    )
                  else if (_error != null)
                    Card.outlined(
                      margin: EdgeInsets.zero,
                      child: AdminQueueNotice(
                        icon: Icons.error_outline,
                        title: 'Could not load the verification queue',
                        description: _error!,
                        action: OutlinedButton(
                          onPressed: _busy ? null : _loadRequests,
                          child: const Text('Retry'),
                        ),
                      ),
                    ),
                  if (!_loading && _error == null && _requests.isEmpty)
                    Card.outlined(
                      margin: EdgeInsets.zero,
                      child: AdminQueueNotice(
                        icon: _isLogo
                            ? Icons.image_outlined
                            : Icons.fact_check_outlined,
                        title: _isLogo
                            ? 'No logo changes are waiting on this page.'
                            : 'No company applications are waiting on this page.',
                        description: _offset > 0
                            ? 'Go to the previous page to check earlier requests.'
                            : _isLogo
                            ? 'Submitted logo changes will appear here for review.'
                            : 'Submitted company profiles and supporting documents will appear here for review.',
                      ),
                    )
                  else
                    for (final request in _requests) _requestCard(request),
                  if (_hasMore || _offset > 0)
                    ResponsivePagination(
                      page: _offset ~/ _pageSize + 1,
                      onPrevious: _busy || _loading || _offset == 0
                          ? null
                          : () => _changePage(-_pageSize),
                      onNext: _busy || _loading || _error != null || !_hasMore
                          ? null
                          : () => _changePage(_pageSize),
                    ),
                ],
              ),
            ),
            if (_working)
              const Positioned.fill(
                child: Stack(
                  children: [
                    ModalBarrier(dismissible: false, color: Color(0x55000000)),
                    Center(
                      child: Card(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              LoadingStatus(label: 'Saving company review...'),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
