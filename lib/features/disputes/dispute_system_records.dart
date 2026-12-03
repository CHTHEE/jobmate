import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/app_workspace.dart';
import '../../shared/widgets/loading_feedback.dart';
import '../../shared/widgets/responsive_layout.dart';
import '../jobs/job_display.dart';
import '../payments/payment_models.dart';
import 'dispute_presentation.dart';
import 'dispute_system_records_source.dart';

class DisputeSystemRecords extends StatefulWidget {
  const DisputeSystemRecords({
    super.key,
    required this.disputeId,
    required this.category,
    required this.source,
    required this.onEvidence,
    this.onMediation,
  });

  final String disputeId;
  final String? category;
  final DisputeSystemRecordsSource? source;
  final VoidCallback onEvidence;
  final VoidCallback? onMediation;

  @override
  State<DisputeSystemRecords> createState() => _DisputeSystemRecordsState();
}

class _DisputeSystemRecordsState extends State<DisputeSystemRecords> {
  bool _restricted = false;

  Future<Map<String, dynamic>?> _load(
    DisputeSystemSection section,
    int shiftPage,
  ) async {
    try {
      return await widget.source!.systemRecords(
        widget.disputeId,
        section,
        shiftPage: shiftPage,
      );
    } on PostgrestException catch (error) {
      if (error.code == '42501' && mounted) {
        setState(() => _restricted = true);
      }
      rethrow;
    } on StateError {
      if (mounted) setState(() => _restricted = true);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_restricted) {
      return const WorkspaceCard(
        child: Text('Access to this case’s system records is restricted.'),
      );
    }
    final isPayment = widget.category == 'payment';
    final isWork = widget.category == 'work';
    final sections = [
      if (isWork) DisputeSystemSection.attendance,
      if (isPayment) ...[
        DisputeSystemSection.offer,
        DisputeSystemSection.attendance,
        DisputeSystemSection.payment,
      ],
      DisputeSystemSection.application,
      if (!isPayment) DisputeSystemSection.offer,
      if (isWork || isPayment) DisputeSystemSection.closure,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: JobMateTheme.space12,
      children: [
        const Text(
          'Read-only records linked to this dispute. Review submitted files and messages in Evidence & activity.',
        ),
        for (final (index, section) in sections.indexed)
          _RecordPanel(
            key: ValueKey(section),
            section: section,
            open: index == 0,
            load: widget.source == null ? null : (page) => _load(section, page),
          ),
        WorkspaceCard(
          title: 'Related conversation',
          leading: const Icon(Icons.chat_outlined),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Private conversations are unavailable in this view. Review any messages submitted as case evidence.',
              ),
              TextButton(
                onPressed: widget.onEvidence,
                child: const Text('View submitted evidence'),
              ),
            ],
          ),
        ),
        if (widget.onMediation != null)
          WorkspaceCard(
            title: 'Dispute mediation',
            leading: const Icon(Icons.forum_outlined),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: widget.onMediation,
                child: const Text('Go to group mediation'),
              ),
            ),
          ),
      ],
    );
  }
}

class _RecordPanel extends StatefulWidget {
  const _RecordPanel({
    super.key,
    required this.section,
    required this.open,
    required this.load,
  });

  final DisputeSystemSection section;
  final bool open;
  final Future<Map<String, dynamic>?> Function(int shiftPage)? load;

  @override
  State<_RecordPanel> createState() => _RecordPanelState();
}

class _RecordPanelState extends State<_RecordPanel> {
  Future<({Map<String, dynamic>? record, Object? error})>? _request;
  int _shiftPage = 0;

  @override
  void initState() {
    super.initState();
    if (widget.open && widget.load != null) _request = _read(_shiftPage);
  }

  Future<({Map<String, dynamic>? record, Object? error})> _read(
    int page,
  ) async {
    try {
      return (record: await widget.load!(page), error: null);
    } catch (error) {
      return (record: null, error: error);
    }
  }

  void _reload({int? shiftPage}) {
    final page = shiftPage ?? _shiftPage;
    final request = _read(page);
    setState(() {
      _shiftPage = page;
      _request = request;
    });
  }

  Widget _attendancePage(Map<String, dynamic> record) {
    final shifts = record['shifts'];
    if (shifts is! List || shifts.any((shift) => shift is! Map)) {
      return const Text('Attendance records are unavailable.');
    }
    if (record['scope'] == 'assignment') {
      final shift = shifts.singleOrNull;
      return shift is Map
          ? _RecordDetails(
              section: widget.section,
              row: Map<String, dynamic>.from(shift),
            )
          : const Text('The disputed shift record is unavailable.');
    }
    if (record case {
      'scope': 'application',
      'has_more': final bool hasMore,
      'summary': {
        'total': final int total,
        'completed': final int completed,
        'verified': final int verified,
        'cancelled': final int cancelled,
        'confirmed_absent': final int absent,
      },
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: JobMateTheme.space12,
        children: [
          Text(
            'Application attendance',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          _RecordDetails._rows([
            ('Total shifts', '$total'),
            ('Completed shifts', '$completed'),
            ('Verified shifts', '$verified'),
            ('Cancelled shifts', '$cancelled'),
            ('Confirmed absences', '$absent'),
          ]),
          if (shifts.isEmpty)
            Text(
              total == 0
                  ? 'No attendance records are linked to this application.'
                  : 'No shifts are available on this page.',
            ),
          for (final shift in shifts.cast<Map>())
            _RecordDetails(
              section: widget.section,
              row: Map<String, dynamic>.from(shift),
              shiftTitle: 'Shift',
            ),
          if (hasMore || _shiftPage > 0)
            ResponsivePagination(
              page: _shiftPage + 1,
              onPrevious: _shiftPage > 0
                  ? () => _reload(shiftPage: _shiftPage - 1)
                  : null,
              onNext: hasMore ? () => _reload(shiftPage: _shiftPage + 1) : null,
            ),
        ],
      );
    }
    return const Text('Attendance records are unavailable.');
  }

  @override
  Widget build(BuildContext context) {
    final (title, icon) = switch (widget.section) {
      DisputeSystemSection.application => (
        'Job & application',
        Icons.work_outline,
      ),
      DisputeSystemSection.offer => (
        'Accepted compensation offer',
        Icons.description_outlined,
      ),
      DisputeSystemSection.attendance => (
        'Attendance & work verification',
        Icons.event_available_outlined,
      ),
      DisputeSystemSection.closure => (
        'Engagement closure',
        Icons.task_alt_outlined,
      ),
      DisputeSystemSection.payment => (
        'Salary & payment records',
        Icons.receipt_long_outlined,
      ),
    };
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        leading: Icon(icon),
        title: Text(title),
        initiallyExpanded: widget.open,
        onExpansionChanged: (expanded) {
          if (expanded && _request == null && widget.load != null) {
            _reload();
          }
        },
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          FutureBuilder<({Map<String, dynamic>? record, Object? error})>(
            future: _request,
            builder: (context, snapshot) {
              if (widget.load == null) {
                return const Text('System records are unavailable.');
              }
              if (_request == null) {
                return const Text('Records have not been loaded.');
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const LoadingStatus(label: 'Loading system records');
              }
              final error = snapshot.data?.error;
              if (error is PostgrestException &&
                  const {'PGRST202', '42883'}.contains(error.code)) {
                return const Text(
                  'System records are unavailable in this environment.',
                );
              }
              if (error != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Could not load these records.'),
                    TextButton(
                      onPressed: _reload,
                      child: const Text('Retry system records'),
                    ),
                  ],
                );
              }
              final record = snapshot.data?.record;
              return record == null
                  ? const Text('No relevant record exists for this dispute.')
                  : widget.section == DisputeSystemSection.attendance
                  ? _attendancePage(record)
                  : _RecordDetails(section: widget.section, row: record);
            },
          ),
        ],
      ),
    );
  }
}

class _RecordDetails extends StatelessWidget {
  const _RecordDetails({
    required this.section,
    required this.row,
    this.shiftTitle = 'Disputed shift',
  });

  final DisputeSystemSection section;
  final Map<String, dynamic> row;
  final String shiftTitle;

  String? _text(String key) {
    final value = row[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return value is num ? value.toString() : null;
  }

  String? _label(String key) {
    final value = _text(key);
    if (value == null) return null;
    final label = jobLabel(value).replaceAll('_', ' ');
    return '${label[0].toUpperCase()}${label.substring(1)}';
  }

  String? _date(String key) =>
      _text(key) == null ? null : disputeDateTime(row[key]);

  String? _money(String key) {
    final value = int.tryParse(_text(key) ?? '');
    return value == null || value < 0 ? null : formatPaymentMinor(value);
  }

  @override
  Widget build(BuildContext context) => switch (section) {
    DisputeSystemSection.application => _rows([
      ('Job title', _text('job_title')),
      ('Company', _text('company')),
      ('Worker', _text('worker')),
      ('Current employment type', _label('employment_type')),
      ('Current application status', _label('application_status')),
      ('Application submitted', _date('applied_at')),
    ]),
    DisputeSystemSection.offer => _rows([
      ('Terms', 'Accepted offer snapshot'),
      ('Offer version', _text('offer_version')),
      ('Employment type', _label('employment_type')),
      ('Salary basis', _label('salary_period')),
      ('Offered minimum', _money('salary_min_sen')),
      ('Offered maximum', _money('salary_max_sen')),
      ('Acceptance', 'Accepted'),
      ('Accepted at', _date('accepted_at')),
    ]),
    DisputeSystemSection.attendance => _attendance(),
    DisputeSystemSection.closure => _rows([
      ('Engagement status', _label('status')),
      ('Closed at', _date('closed_at')),
      ('Closed by', _text('closed_by')),
      ('Closure reason', _text('reason')),
    ]),
    DisputeSystemSection.payment => _rows([
      (
        'Payable evidence',
        switch (row['bounds_source']) {
          'saved_salary_snapshot' => 'Saved salary snapshot',
          'current_payment_calculation' => 'Current payment calculation',
          _ => null,
        },
      ),
      if (row['bounds_source'] == 'saved_salary_snapshot')
        (
          'Payment eligibility',
          'Current eligibility requires a separate check.',
        ),
      ('Verified payable hours', _text('payable_hours')),
      ('Calculated minimum', _money('calculated_min_sen')),
      ('Calculated maximum', _money('calculated_max_sen')),
      ('Calculation blocked', _text('blocking_reason')),
      ('Salary proposal version', _text('proposal_version')),
      ('Proposed final salary', _money('proposed_base_sen')),
      ('Worker response', _label('proposal_status')),
      ('Proposed at', _date('proposed_at')),
      ('Worker responded at', _date('responded_at')),
      ('Confirmed salary', _money('confirmed_base_sen')),
      (
        'Simulated payment',
        row['payment_status'] == 'demo_recorded'
            ? 'Recorded · No money was transferred'
            : 'No simulation recorded',
      ),
      ('Simulated payment reference', _text('payment_reference')),
      ('Payment method', _label('method_type')),
      ('Bank', _text('bank_name')),
      ('Masked recipient', _masked),
      ('Recorded bonus', _money('bonus_sen')),
      ('Recorded total', _money('total_sen')),
      ('Recorded at', _date('recorded_at')),
    ]),
  };

  String? get _masked {
    final value = _text('masked_identifier');
    return value != null && RegExp(r'^\*{4}[0-9]{4}$').hasMatch(value)
        ? value
        : null;
  }

  Widget _attendance() => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(shiftTitle),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text([?_date('scheduled_start'), ?_date('scheduled_end')].join(' – ')),
        Text(
          [
            ?_label('attendance_status'),
            ?_label('work_status'),
            ?_label('verification_status'),
          ].join(' · '),
        ),
      ],
    ),
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _rows([
        ('Scheduled start', _date('scheduled_start')),
        ('Scheduled end', _date('scheduled_end')),
        ('Work status', _label('work_status')),
        ('Attendance status', _label('attendance_status')),
        ('Recorded clock-in', _date('recorded_check_in')),
        ('Recorded clock-out', _date('recorded_check_out')),
        ('Corrected clock-in', _date('corrected_check_in')),
        ('Corrected clock-out', _date('corrected_check_out')),
        ('Attendance resolution', _label('resolution')),
        ('Resolution recorded', _date('resolved_at')),
        ('Resolution reason', _text('resolution_reason')),
        ('Cancellation recorded', _date('cancelled_at')),
        ('Cancellation reason', _text('cancellation_reason')),
        ('Verification status', _label('verification_status')),
        ('Verified at', _date('verified_at')),
        ('Verified by', _text('verified_by')),
      ]),
      if (row['verification_history'] case final List events
          when events.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text('Recent verification activity for this shift'),
        for (final event in events.whereType<Map>().take(10))
          _rows([
            ('Recorded at', disputeDateTime(event['at'])),
            ('Action', jobLabel(event['action']?.toString() ?? '')),
            ('Recorded by', event['actor'] as String?),
            ('Reason', event['reason'] as String?),
          ]),
      ],
    ],
  );

  static Widget _rows(List<(String, String?)> fields) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: JobMateTheme.space8,
    children: [
      for (final (label, value) in fields)
        if (value != null)
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label  ',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(text: value),
              ],
            ),
          ),
    ],
  );
}
