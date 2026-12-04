import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/widgets/loading_feedback.dart';

import 'work_attendance_lifecycle.dart';
import 'work_attendance_models.dart';
import 'work_shift_ui.dart';

/// The Phase A RPCs are the authorization and eligibility boundary.
abstract interface class EngagementClosureGateway {
  Future<Map<String, dynamic>> status(String applicationId);
  Future<DateTime> close(String applicationId, String reason);
  Future<String> request(String applicationId, String reason);
  Future<List<Map<String, dynamic>>> companyRequests();
  Future<DateTime?> respond(String requestId, String decision, String reason);
}

const unresolvedEngagementShiftsReason =
    'Every Shift must be verified, confirmed absent, or have an audited cancellation.';
const unresolvedShiftReservationReason =
    'An unresolved Shift reservation must be created or cancelled before closure.';

abstract interface class ShiftReservationRecoveryGateway {
  Future<List<PendingShiftReservation>> pendingReservations(
    String applicationId,
  );
  Future<void> cancelReservation(String requestId, String reason);
}

class PendingShiftReservation {
  const PendingShiftReservation({
    required this.requestId,
    required this.start,
    required this.end,
    required this.createdAt,
    required this.workplace,
  });

  final String requestId;
  final DateTime start, end, createdAt;
  final String workplace;

  String get schedule =>
      '${shiftDateLabel(start, full: true)} · ${shiftTimeRange(start, end)}';
}

@immutable
class EngagementClosureStatusSnapshot {
  const EngagementClosureStatusSnapshot({
    this.loading = false,
    this.status,
    this.error,
  });

  final bool loading;
  final Map<String, dynamic>? status;
  final String? error;

  bool get isClosed => status?['closure_status'] == 'closed';
}

class SupabaseEngagementClosureGateway
    implements EngagementClosureGateway, ShiftReservationRecoveryGateway {
  SupabaseEngagementClosureGateway(this.client);
  final SupabaseClient client;
  late final String? _actorId = client.auth.currentUser?.id;

  Future<dynamic> _call(String name, [Map<String, dynamic>? params]) async {
    if (_actorId == null || client.auth.currentUser?.id != _actorId) {
      throw const AuthException('Authentication required.');
    }
    final result = await client
        .rpc(name, params: params)
        .retry(enabled: false, requestTimeout: const Duration(seconds: 30));
    if (client.auth.currentUser?.id != _actorId) {
      throw const AuthException('Account changed. Refresh engagement status.');
    }
    return result;
  }

  @override
  Future<Map<String, dynamic>> status(String applicationId) async {
    final result = await _call('get_my_job_engagement_closure_status', {
      'p_application_id': applicationId,
    });
    if (result is! List || result.length != 1 || result.single is! Map) {
      throw const FormatException('Invalid engagement status response.');
    }
    final row = Map<String, dynamic>.from(result.single as Map);
    if (!const {
          'open',
          'closure_requested',
          'closed',
          'ineligible',
        }.contains(row['closure_status']) ||
        row['eligible'] is! bool) {
      throw const FormatException('Invalid engagement status fields.');
    }
    return row;
  }

  DateTime _timestamp(Object? value) {
    if (value is! String) {
      throw const FormatException('Invalid closure timestamp.');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null) {
      throw const FormatException('Invalid closure timestamp.');
    }
    return parsed.toUtc();
  }

  @override
  Future<List<PendingShiftReservation>> pendingReservations(
    String applicationId,
  ) async {
    final scope = workUuid(applicationId);
    final result = await _call('list_pending_work_assignment_reservations', {
      'p_application_id': scope,
    });
    if (result is! List) {
      throw const FormatException('Invalid shift reservation response.');
    }
    final ids = <String>{};
    return result.map((row) {
      if (row is! Map || row['application_id'] != scope) {
        throw const FormatException('Invalid shift reservation scope.');
      }
      final id = workUuid(row['request_id']);
      final start = _timestamp(row['scheduled_start']);
      final end = _timestamp(row['scheduled_end']);
      final workplace = row['workplace_location'];
      if (!ids.add(id) ||
          !end.isAfter(start) ||
          workplace is! String ||
          workplace.trim().isEmpty) {
        throw const FormatException('Invalid shift reservation fields.');
      }
      return PendingShiftReservation(
        requestId: id,
        start: start,
        end: end,
        createdAt: _timestamp(row['created_at']),
        workplace: workplace,
      );
    }).toList();
  }

  @override
  Future<void> cancelReservation(String requestId, String reason) async {
    await _call('cancel_work_assignment_request', {
      'p_request_id': workUuid(requestId),
      'p_reason': reason,
    });
  }

  @override
  Future<DateTime> close(String applicationId, String reason) async =>
      _timestamp(
        await _call('close_job_engagement', {
          'p_application_id': applicationId,
          'p_reason': reason,
        }),
      );

  @override
  Future<String> request(String applicationId, String reason) async {
    final result = await _call('request_job_engagement_closure', {
      'p_application_id': applicationId,
      'p_reason': reason,
    });
    if (result is! String || result.isEmpty) {
      throw const FormatException('Invalid closure request response.');
    }
    return result;
  }

  @override
  Future<List<Map<String, dynamic>>> companyRequests() async {
    final result = await _call('list_company_engagement_closure_requests');
    if (result is! List || result.any((row) => row is! Map)) {
      throw const FormatException('Invalid closure request list.');
    }
    return result.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  @override
  Future<DateTime?> respond(
    String requestId,
    String decision,
    String reason,
  ) async {
    final result = await _call('respond_job_engagement_closure_request', {
      'p_request_id': requestId,
      'p_decision': decision,
      'p_reason': reason,
    });
    return result == null ? null : _timestamp(result);
  }
}

/// Adds close/request actions to the existing application-group surfaces.
class EngagementClosureControls extends StatefulWidget {
  const EngagementClosureControls({
    super.key,
    required this.applicationId,
    required this.worker,
    this.gateway,
    this.onClosed,
    this.onStatusChanged,
    this.refreshToken = 0,
    this.shiftSummary,
  });
  final String applicationId;
  final bool worker;
  final EngagementClosureGateway? gateway;
  final VoidCallback? onClosed;
  final ValueChanged<EngagementClosureStatusSnapshot>? onStatusChanged;
  final int refreshToken;
  final String? shiftSummary;

  @override
  State<EngagementClosureControls> createState() =>
      _EngagementClosureControlsState();
}

class _EngagementClosureControlsState extends State<EngagementClosureControls> {
  late EngagementClosureGateway _gateway =
      widget.gateway ??
      SupabaseEngagementClosureGateway(Supabase.instance.client);
  bool _busy = false;
  bool _reviewingReservations = false;
  bool _statusLoading = true;
  Map<String, dynamic>? _status;
  String? _message;
  bool _failed = false;
  int _statusRequest = 0;
  (String, EngagementClosureGateway)? _statusScope;
  bool _statusReloadQueued = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void didUpdateWidget(covariant EngagementClosureControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway) {
      _gateway =
          widget.gateway ??
          SupabaseEngagementClosureGateway(Supabase.instance.client);
    }
    if (oldWidget.applicationId != widget.applicationId ||
        oldWidget.gateway != widget.gateway ||
        oldWidget.refreshToken != widget.refreshToken) {
      _loadStatus();
    }
  }

  void _publishStatus() {
    final callback = widget.onStatusChanged;
    if (callback == null) return;
    callback(
      EngagementClosureStatusSnapshot(
        loading: _statusLoading,
        status: _status,
        error: _failed ? _message : null,
      ),
    );
  }

  Future<void> _loadStatus() async {
    final scope = (widget.applicationId, _gateway);
    if (_statusScope == scope) {
      _statusReloadQueued = true;
      return;
    }
    _statusScope = scope;
    _statusReloadQueued = false;
    final request = ++_statusRequest;
    setState(() {
      _statusLoading = true;
      _status = null;
      _failed = false;
      _message = null;
    });
    // Avoid asking the parent to rebuild while this child is mounting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishStatus();
    });
    try {
      final value = await scope.$2
          .status(scope.$1)
          .timeout(const Duration(seconds: 20));
      if (mounted && request == _statusRequest) {
        setState(() {
          _status = value;
          _statusLoading = false;
        });
        _publishStatus();
      }
    } catch (error) {
      if (mounted && request == _statusRequest) {
        setState(() {
          _statusLoading = false;
          _failed = true;
          _message = _serverMessage(error);
        });
        _publishStatus();
      }
    } finally {
      if (mounted && request == _statusRequest) {
        _statusScope = null;
        if (_statusReloadQueued) await _loadStatus();
      }
    }
  }

  Future<String?> _reason(String title, String prompt) async {
    return showDialog<String>(
      context: context,
      builder: (_) => _ClosureReasonDialog(
        title: title,
        prompt: prompt,
        confirmLabel: widget.worker ? 'Submit request' : 'Close engagement',
      ),
    );
  }

  Future<void> _reviewReservations(
    ShiftReservationRecoveryGateway recovery,
  ) async {
    if (_busy || _reviewingReservations) return;
    final applicationId = widget.applicationId;
    bool current() =>
        mounted &&
        !widget.worker &&
        widget.applicationId == applicationId &&
        identical(_gateway, recovery);
    setState(() {
      _reviewingReservations = true;
      _message = null;
    });
    try {
      Future<List<PendingShiftReservation>>? pending;
      final selected = await showDialog<PendingShiftReservation>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Pending shift reservations'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: FutureBuilder(
                future: current()
                    ? pending ??= recovery.pendingReservations(applicationId)
                    : null,
                builder: (context, snapshot) {
                  if (!current()) return const Text('This engagement changed.');
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const LoadingProgress(
                      label: 'Checking reservations',
                    );
                  }
                  final error = snapshot.error;
                  if (error != null) {
                    return Text(
                      error is PostgrestException && error.code == 'PGRST202'
                          ? 'Online reservation review is unavailable. Ask JobMate support to review the pending reservation for this engagement.'
                          : 'Unable to check reservations. Verify your company access or try again.',
                    );
                  }
                  final rows = snapshot.requireData;
                  if (rows.isEmpty) {
                    return const Text(
                      'No pending reservations found. Close this dialog to refresh engagement status.',
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Select a reservation to review cancellation. Past reservations still require a decision.',
                      ),
                      for (final row in rows)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(row.schedule),
                          subtitle: Text(
                            '${row.workplace}\nReserved ${attendanceMyt(row.createdAt)}',
                          ),
                          onTap: () => Navigator.pop(dialogContext, row),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (!mounted || !current()) return;
      if (selected != null) {
        final reason = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _ClosureReasonDialog(
            title: 'Cancel shift reservation',
            prompt: 'Cancellation reason',
            confirmLabel: 'Cancel reservation',
            explanation:
                '${selected.schedule}\n${selected.workplace}\n\nThis records an audited cancellation of the reservation.',
          ),
        );
        if (!current()) return;
        if (reason != null) {
          setState(() => _busy = true);
          await recovery.cancelReservation(selected.requestId, reason);
          if (!current()) return;
          await _loadStatus();
          if (current() && _status != null) {
            setState(() => _message = 'Shift reservation cancelled.');
          }
          return;
        }
      }
      await _loadStatus();
    } catch (error) {
      if (!current()) return;
      await _loadStatus();
      if (current()) {
        setState(() {
          _failed = true;
          _message ??= _serverMessage(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _reviewingReservations = false;
        });
      }
    }
  }

  Future<void> _act() async {
    if (_busy ||
        _reviewingReservations ||
        _statusLoading ||
        _status?['closure_status'] == 'closed' ||
        (!widget.worker && _status?['eligible'] != true)) {
      return;
    }
    final applicationId = widget.applicationId;
    final gateway = _gateway;
    bool current() =>
        mounted &&
        widget.applicationId == applicationId &&
        identical(_gateway, gateway);
    final reason = await _reason(
      widget.worker ? 'Request engagement closure' : 'Close engagement',
      widget.worker ? 'Reason for your request' : 'Closure reason',
    );
    if (!current() || reason == null) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (widget.worker) {
        await gateway.request(applicationId, reason);
        if (current()) {
          setState(() => _message = 'Closure request submitted.');
        }
      } else {
        await gateway.close(applicationId, reason);
        if (current()) {
          setState(
            () => _message = 'Engagement closed. New shifts cannot be scheduled. This does not approve or process payment.',
          );
          widget.onClosed?.call();
        }
      }
      if (current()) await _loadStatus();
    } catch (error) {
      if (current()) {
        setState(() {
          _failed = true;
          _message = _serverMessage(error);
        });
        // Reconcile after failed or uncertain network responses before
        // allowing another action; the server remains authoritative.
        await _loadStatus();
        if (current() && _status?['closure_status'] != 'ineligible') {
          setState(() {
            _failed = true;
            _message ??= _serverMessage(error);
          });
        }
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final content = DefaultTextStyle(
        style:
            Theme.of(context).textTheme.bodyMedium ??
            const TextStyle(fontSize: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_message != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _message!,
                    style: TextStyle(
                      color: _failed
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
                  ),
                ),
              ),
            if (_statusLoading)
              const LoadingProgress(label: 'Loading closure status')
            else if (_status == null)
              TextButton.icon(
                onPressed: _loadStatus,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh engagement status'),
              )
            else ...[
              AttendanceStatusBadge(
                tone: _status!['closure_status'] == 'closed'
                    ? AttendanceTone.positive
                    : _status!['closure_status'] == 'closure_requested'
                    ? AttendanceTone.pending
                    : AttendanceTone.neutral,
                label: switch (_status!['closure_status']) {
                  'closed' => 'Engagement status: Closed',
                  'closure_requested' => 'Engagement status: Closure requested',
                  'ineligible' => 'Engagement status: Open',
                  _ => 'Engagement status: Open',
                },
              ),
              if (widget.worker) const SizedBox(height: 8),
              if (_status!['closure_status'] == 'open' ||
                  _status!['closure_status'] == 'ineligible')
                const Text(
                  'Verifying a shift completes that shift. The engagement stays open, and the company may schedule more shifts if eligible.',
                ),
              if (_status!['closure_status'] == 'closure_requested')
                Text(
                  widget.worker
                      ? 'The company can review your request and will decide whether to close the engagement.'
                      : 'Review the worker’s request and confirm whether to close the engagement.',
                ),
              if (_status!['closure_status'] == 'closed')
                const Text(
                  'No new shifts can be scheduled. You can still review past shifts.',
                ),
              if (_status!['eligible'] == true &&
                  _status!['closure_status'] != 'closed' &&
                  _status!['closure_status'] != 'closure_requested') ...[
                const Text(
                  'Eligible for closure',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                if (widget.shiftSummary != null) Text(widget.shiftSummary!),
                Text(
                  widget.worker
                      ? 'All shifts meet the closure requirements. You can now request to close this engagement.'
                      : 'All shifts meet the closure requirements. You can close this engagement without waiting for a worker request.',
                ),
              ],
              if (_status!['eligible'] != true &&
                  _status!['closure_status'] != 'closed' &&
                  _status!['closure_status'] != 'closure_requested' &&
                  _status!['eligibility_reason'] == null)
                const Text(
                  'Refresh engagement status to check the remaining requirements.',
                ),
              if (_status!['eligibility_reason'] is String &&
                  _status!['closure_status'] != 'closure_requested' &&
                  (_status!['eligibility_reason'] as String).isNotEmpty)
                Text(
                  !widget.worker &&
                          _status!['eligibility_reason'] ==
                              unresolvedEngagementShiftsReason
                      ? 'To close this engagement, each shift must be verified, confirmed absent, or have an audited cancellation.'
                      : '${_status!['eligibility_reason']}',
                ),
              if (!widget.worker &&
                  _status!['eligible'] == false &&
                  _status!['eligibility_reason'] ==
                      unresolvedShiftReservationReason &&
                  _gateway is ShiftReservationRecoveryGateway)
                TextButton.icon(
                  onPressed: _busy || _reviewingReservations
                      ? null
                      : () => _reviewReservations(
                          _gateway as ShiftReservationRecoveryGateway,
                        ),
                  icon: const Icon(Icons.event_busy_outlined),
                  label: const Text('Review pending reservations'),
                ),
              if (_status!['response_reason'] is String &&
                  (_status!['response_reason'] as String).isNotEmpty)
                Text('Company response: ${_status!['response_reason']}'),
            ],
            if (!_statusLoading &&
                _status != null &&
                _status!['closure_status'] != 'closed' &&
                _status!['closure_status'] != 'closure_requested' &&
                (widget.worker || _status!['eligible'] == true)) ...[
              if (widget.worker) const SizedBox(height: 12),
              OutlinedButton.icon(
                style: _status!['eligible'] == true
                    ? OutlinedButton.styleFrom(
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .primaryContainer,
                        foregroundColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                      )
                    : null,
                onPressed: _busy || _reviewingReservations
                    ? null
                    : widget.worker && _status!['eligible'] != true
                    ? () => showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Closure requirements'),
                          content: Text(
                            _status!['eligibility_reason'] as String? ?? 'Refresh engagement status to review closure requirements.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      )
                    : _act,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: LoadingIndicator(compact: true),
                      )
                    : Icon(
                        widget.worker
                            ? Icons.request_page_outlined
                            : Icons.task_alt_outlined,
                      ),
                label: Text(
                  widget.worker
                      ? _status!['eligible'] == true
                            ? 'Request closure'
                            : 'View closure requirements'
                      : 'Close Engagement',
                ),
              ),
            ],
            if (_busy) const LoadingProgress(label: 'Updating work status'),
          ],
        ),
      );
      return constraints.hasBoundedHeight
          ? SingleChildScrollView(child: content)
          : content;
    },
  );
}

/// Company request inbox backed by the Phase A company-authorized listing RPC.
class CompanyEngagementClosureRequests extends StatefulWidget {
  const CompanyEngagementClosureRequests({
    super.key,
    this.gateway,
    this.onClosed,
    this.initialRequests,
  });
  final EngagementClosureGateway? gateway;
  final ValueChanged<String>? onClosed;
  final AsyncSnapshot<List<Map<String, dynamic>>>? initialRequests;
  @override
  State<CompanyEngagementClosureRequests> createState() =>
      _CompanyEngagementClosureRequestsState();
}

class _CompanyEngagementClosureRequestsState
    extends State<CompanyEngagementClosureRequests> {
  late EngagementClosureGateway _gateway =
      widget.gateway ??
      SupabaseEngagementClosureGateway(Supabase.instance.client);
  late Future<List<Map<String, dynamic>>>? _future =
      widget.initialRequests == null ? _gateway.companyRequests() : null;
  bool _responding = false;
  int _generation = 0;

  @override
  void didUpdateWidget(covariant CompanyEngagementClosureRequests oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gateway != widget.gateway ||
        oldWidget.initialRequests != widget.initialRequests) {
      ++_generation;
      _gateway =
          widget.gateway ??
          SupabaseEngagementClosureGateway(Supabase.instance.client);
      _future = widget.initialRequests == null
          ? _gateway.companyRequests()
          : null;
    }
  }

  Future<String?> _reason(String title) async {
    return showDialog<String>(
      context: context,
      builder: (_) => _ClosureReasonDialog(
        title: title,
        prompt: 'Response reason',
        confirmLabel: 'Submit',
      ),
    );
  }

  Future<void> _respond(Map<String, dynamic> row, String decision) async {
    if (_responding) return;
    final gateway = _gateway;
    final generation = _generation;
    bool current() =>
        mounted && generation == _generation && identical(gateway, _gateway);
    setState(() => _responding = true);
    var dispatched = false;
    try {
      final reason = await _reason(
        decision == 'close' ? 'Close Engagement' : 'Decline closure request',
      );
      if (!current() || reason == null) return;
      dispatched = true;
      await gateway.respond('${row['request_id']}', decision, reason);
      if (!current()) return;
      if (decision == 'close') {
        widget.onClosed?.call('${row['application_id']}');
      }
    } catch (error) {
      if (mounted &&
          generation == _generation &&
          identical(gateway, _gateway)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_serverMessage(error))));
      }
    } finally {
      if (mounted) {
        setState(() {
          _responding = false;
          // A lost response may have committed. Replace stale actions with a
          // fresh authoritative read before permitting another response.
          if (current() && dispatched) _future = gateway.companyRequests();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.initialRequests;
    if (_future == null && initial != null) return _content(context, initial);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: _content,
    );
  }

  Widget _content(
    BuildContext context,
    AsyncSnapshot<List<Map<String, dynamic>>> snapshot,
  ) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const LoadingProgress(label: 'Loading closure details');
    }
    if (snapshot.hasError) {
      return Card.outlined(
        child: ListTile(
          title: const Text('Closure requests unavailable'),
          subtitle: const Text('Retry to load Company requests.'),
          trailing: IconButton(
            onPressed: () =>
                setState(() => _future = _gateway.companyRequests()),
            icon: const Icon(Icons.refresh),
          ),
        ),
      );
    }
    final rows = snapshot.data ?? const [];
    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Engagement closure requests',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        for (final row in rows)
          Card.outlined(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${row['job_title'] ?? 'Job'} · ${row['worker_name'] ?? 'Worker'}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('Status: ${row['status'] ?? 'unknown'}'),
                  if ('${row['request_reason'] ?? ''}'.isNotEmpty)
                    Text('Worker reason: ${row['request_reason']}'),
                  if ('${row['response_reason'] ?? ''}'.isNotEmpty)
                    Text('Response: ${row['response_reason']}'),
                  if (row['status'] == 'pending')
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: _responding
                              ? null
                              : () => _respond(row, 'decline'),
                          child: const Text('Decline'),
                        ),
                        FilledButton(
                          onPressed: _responding
                              ? null
                              : () => _respond(row, 'close'),
                          child: const Text('Review and close'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

String _serverMessage(Object error) {
  if (error is PostgrestException && error.code == '55P03') {
    return 'Another scheduling or engagement change is in progress. This action was not saved. Review the refreshed server state before trying again.';
  }
  if (error is PostgrestException && error.message.trim().isNotEmpty) {
    return error.message;
  }
  if (error is AuthException) {
    return 'Sign in again to continue.';
  }
  return 'The request could not be confirmed. Refresh and check the server state before retrying.';
}

class _ClosureReasonDialog extends StatefulWidget {
  const _ClosureReasonDialog({
    required this.title,
    required this.prompt,
    this.confirmLabel = 'Continue',
    this.explanation,
  });

  final String title;
  final String prompt;
  final String confirmLabel;
  final String? explanation;

  @override
  State<_ClosureReasonDialog> createState() => _ClosureReasonDialogState();
}

class _ClosureReasonDialogState extends State<_ClosureReasonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dialog = _buildDialog(context);
    if (widget.explanation == null) return dialog;
    return ValueListenableBuilder(
      valueListenable: _controller,
      builder: (context, value, child) =>
          PopScope(canPop: value.text.trim().isEmpty, child: child!),
      child: dialog,
    );
  }

  Widget _buildDialog(BuildContext context) => AlertDialog(
    constraints: BoxConstraints(
      maxWidth: 560,
      maxHeight: MediaQuery.sizeOf(context).height * .88,
    ),
    insetPadding: const EdgeInsets.all(16),
    title: Text(widget.title),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.explanation ??
                  (widget.title == 'Close engagement'
                      ? 'All required shift outcomes have been resolved. Closing this engagement prevents scheduling new shifts. This does not approve or process payment.'
                      : 'Record the reason for this engagement request. This does not approve or process payment.'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              inputFormatters: [LengthLimitingTextInputFormatter(2000)],
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: widget.prompt),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.explanation == null ? 'Cancel' : 'Keep reservation'),
      ),
      FilledButton(
        onPressed: () {
          final value = _controller.text.trim();
          if (value.isNotEmpty) {
            Navigator.pop(context, value);
          }
        },
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}
