import 'package:material_ui/material_ui.dart';

import '../evaluations/radar_chart.dart';
import 'admin_activity_gateway.dart';
import 'admin_record_presentation.dart';

List<RadarChartCriterion> adminUserActivityRadarCriteria(
  AdminUserActivity activity,
) {
  final totals = <String, ({String label, double sum, int count})>{};
  for (final evaluation in activity.evaluations) {
    final ratings = evaluation['ratings'];
    if (ratings is! List) continue;
    for (final value in ratings) {
      if (value is! Map || value['not_observed'] == true) continue;
      final id = value['skill_id'];
      final label = value['label'];
      final rating = value['rating'];
      if (id is! String ||
          id.isEmpty ||
          label is! String ||
          label.isEmpty ||
          rating is! num ||
          !rating.isFinite ||
          rating < 1 ||
          rating > 5) {
        continue;
      }
      final current = totals[id];
      totals[id] = (
        label: label,
        sum: (current?.sum ?? 0) + rating.toDouble(),
        count: (current?.count ?? 0) + 1,
      );
    }
  }
  final result = [
    for (final entry in totals.entries)
      RadarChartCriterion(
        id: entry.key,
        label: entry.value.label,
        score: entry.value.sum / entry.value.count,
      ),
  ]..sort((left, right) => left.label.compareTo(right.label));
  return List.unmodifiable(result);
}

enum AdminUserActivityArea { workAndProfile, evaluations, safety }

class AdminUserActivitySections extends StatelessWidget {
  const AdminUserActivitySections({
    super.key,
    required this.activity,
    this.area,
  });

  final AdminUserActivity activity;
  final AdminUserActivityArea? area;

  @override
  Widget build(BuildContext context) {
    final evaluations =
        area == null || area == AdminUserActivityArea.evaluations;
    final work = area == null || area == AdminUserActivityArea.workAndProfile;
    final safety = area == null || area == AdminUserActivityArea.safety;
    final radarCriteria = evaluations && activity.targetRole == 'job_seeker'
        ? adminUserActivityRadarCriteria(activity)
        : const <RadarChartCriterion>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (activity.targetRole == 'job_seeker' && radarCriteria.length >= 3)
          _section(
            context,
            title: 'Published soft skill profile',
            icon: Icons.radar_outlined,
            empty: false,
            children: [
              const Text(
                'Averages use only observed ratings from authorized published evaluations.',
              ),
              EvaluationRadarChart(
                presentation: RadarChartPresentation.compact,
                criteria: radarCriteria,
              ),
            ],
          ),
        if (work)
          _section(
            context,
            title: 'Personal profile',
            icon: Icons.person_outline,
            empty: activity.profile.values.every(
              (value) =>
                  value == null ||
                  value == '' ||
                  value is List && value.isEmpty,
            ),
            children: [
              for (final entry in activity.profile.entries)
                if (entry.value != null &&
                    entry.value != '' &&
                    !(entry.value is List && (entry.value as List).isEmpty))
                  _field(adminRecordLabel(entry.key), _display(entry.value)),
            ],
          ),
        if (work && activity.targetRole == 'job_seeker') ...[
          _section(
            context,
            title: 'Jobs and applications',
            icon: Icons.work_outline,
            empty: activity.applications.isEmpty,
            children: [
              for (final row in activity.applications)
                _record(
                  context,
                  title: _text(row['job_title'], 'Job'),
                  subtitle:
                      '${_text(row['company_name'], 'Company')} · ${adminRecordLabel(row['status'])}',
                  date: row['applied_at'],
                ),
            ],
          ),
          _section(
            context,
            title: 'Work and attendance',
            icon: Icons.schedule_outlined,
            empty: activity.workHistory.isEmpty,
            children: [
              for (final row in activity.workHistory)
                _record(
                  context,
                  title: _text(row['job_title'], 'Work assignment'),
                  subtitle:
                      '${_text(row['company_name'], 'Company')} · ${adminRecordLabel(row['status'])} · ${adminRecordLabel(row['verification_status'])}',
                  date: row['scheduled_start'],
                ),
            ],
          ),
        ] else if (work)
          _section(
            context,
            title: 'Attributable recruitment activity',
            icon: Icons.assignment_ind_outlined,
            empty: activity.recruitmentActivity.isEmpty,
            children: [
              for (final row in activity.recruitmentActivity)
                _record(
                  context,
                  title: _text(row['job_title'], 'Job'),
                  subtitle:
                      '${_text(row['company_name'], 'Company')} · ${adminRecordLabel(row['application_status'])}',
                  date: row['applied_at'],
                ),
            ],
          ),
        if (evaluations)
          _section(
            context,
            title: 'Published evaluations',
            icon: Icons.rate_review_outlined,
            empty: activity.evaluations.isEmpty,
            children: [
              for (final row in activity.evaluations)
                _record(
                  context,
                  title: _text(row['job_title'], 'Evaluation'),
                  subtitle: [
                    _text(row['company_name'], 'Company'),
                    adminRecordLabel(row['direction']),
                    if (row['core_average'] is num)
                      '${(row['core_average'] as num).toStringAsFixed(1)} / 5',
                  ].join(' · '),
                  date: row['submitted_at'],
                ),
            ],
          ),
        if (safety)
          _protectedCases(
            context,
            title: 'Disputes',
            icon: Icons.gavel_outlined,
            authorized: activity.canViewDisputes,
            rows: activity.disputes,
            primary: 'category',
          ),
        if (safety)
          _protectedCases(
            context,
            title: 'Reports',
            icon: Icons.report_outlined,
            authorized: activity.canViewReports,
            rows: activity.reports,
            primary: 'subject',
          ),
      ],
    );
  }
}

class AdminCompanyActivitySections extends StatelessWidget {
  const AdminCompanyActivitySections({
    super.key,
    required this.activity,
    this.companyCreatorId,
    this.profileImages = const {},
    this.onOpenAccount,
  });

  final AdminCompanyActivity activity;
  final String? companyCreatorId;
  final Map<String, String?> profileImages;
  final ValueChanged<AdminActivityRow>? onOpenAccount;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _section(
        context,
        title: 'Job postings',
        icon: Icons.work_outline,
        empty: activity.jobs.isEmpty,
        children: [
          for (final row in activity.jobs)
            _record(
              context,
              title: _text(row['title'], 'Job'),
              subtitle: [
                adminRecordLabel(row['status']),
                adminRecordLabel(row['employment_type']),
                if (_text(row['location'], '').isNotEmpty)
                  _text(row['location'], ''),
              ].join(' · '),
              date: row['created_at'],
            ),
        ],
      ),
      _section(
        context,
        title: 'Company accounts (${activity.members.length})',
        icon: Icons.groups_outlined,
        empty: activity.members.isEmpty,
        children: [
          for (final row in activity.members)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: AdminRecordAvatar(
                name: _text(row['name'], 'Account'),
                imageUrl:
                    profileImages[row['user_id']] ??
                    row['profile_image_url']?.toString(),
              ),
              title: Text(_text(row['name'], 'Account')),
              subtitle: Text(
                [
                  _companyRelationship(row, companyCreatorId),
                  adminRecordLabel(row['account_status']),
                ].join(' · '),
              ),
              trailing: onOpenAccount == null
                  ? null
                  : const Icon(Icons.chevron_right),
              onTap: onOpenAccount == null ? null : () => onOpenAccount!(row),
            ),
        ],
      ),
      _section(
        context,
        title: 'Workforce and engagements',
        icon: Icons.badge_outlined,
        empty: activity.workforce.isEmpty,
        children: [
          for (final row in activity.workforce)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: AdminRecordAvatar(
                name: _text(row['worker_name'], 'Worker'),
                imageUrl: profileImages[row['worker_id']],
              ),
              title: Text(_text(row['worker_name'], 'Worker')),
              subtitle: Text(
                '${_text(row['job_title'], 'Job')} · ${row['verified_assignment_count'] ?? 0}/${row['assignment_count'] ?? 0} verified shifts · ${row['engagement_closed'] == true ? 'Closed' : 'Active'}',
              ),
            ),
        ],
      ),
      _section(
        context,
        title: 'Published evaluations',
        icon: Icons.rate_review_outlined,
        empty: activity.evaluations.isEmpty,
        children: [
          for (final row in activity.evaluations)
            _record(
              context,
              title: _text(row['job_title'], 'Evaluation'),
              subtitle: row['core_average'] is num
                  ? '${(row['core_average'] as num).toStringAsFixed(1)} / 5'
                  : 'No observed core rating',
              date: row['submitted_at'],
            ),
        ],
      ),
      _protectedCases(
        context,
        title: 'Disputes',
        icon: Icons.gavel_outlined,
        authorized: activity.canViewDisputes,
        rows: activity.disputes,
        primary: 'category',
      ),
      _protectedCases(
        context,
        title: 'Reports',
        icon: Icons.report_outlined,
        authorized: activity.canViewReports,
        rows: activity.reports,
        primary: 'subject',
      ),
    ],
  );
}

String _companyRelationship(AdminActivityRow row, String? companyCreatorId) {
  if (row['user_id'] == companyCreatorId || row['member_role'] == 'owner') {
    return 'Company owner';
  }
  if (row['member_role'] == 'employer') return 'Associated Employer';
  return 'Company member · ${adminRecordLabel(row['member_role'])}';
}

Widget _section(
  BuildContext context, {
  required String title,
  required IconData icon,
  required bool empty,
  required List<Widget> children,
}) => ExpansionTile(
  key: PageStorageKey(('admin-activity', title)),
  tilePadding: EdgeInsets.zero,
  leading: Icon(icon),
  title: Text(title),
  subtitle: empty ? const Text('No records available.') : null,
  childrenPadding: const EdgeInsets.only(left: 40, bottom: 8),
  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
  children: empty ? const [] : children,
);

Widget _protectedCases(
  BuildContext context, {
  required String title,
  required IconData icon,
  required bool authorized,
  required List<AdminActivityRow>? rows,
  required String primary,
}) {
  if (!authorized) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: const Text('A separate Admin permission is required.'),
    );
  }
  return _section(
    context,
    title: title,
    icon: icon,
    empty: rows?.isEmpty ?? true,
    children: [
      for (final row in rows ?? const <AdminActivityRow>[])
        _record(
          context,
          title: adminRecordLabel(row[primary]),
          subtitle: adminRecordLabel(row['status']),
          date: row['created_at'],
        ),
    ],
  );
}

Widget _record(
  BuildContext context, {
  required String title,
  required String subtitle,
  Object? date,
}) => ListTile(
  contentPadding: EdgeInsets.zero,
  dense: true,
  title: Text(title),
  subtitle: Text(
    date == null
        ? subtitle
        : '$subtitle · ${adminRecordDate(context, date, time: false)}',
  ),
);

Widget _field(String label, String value) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text('$label: $value'),
);

String _text(Object? value, String fallback) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

String _display(Object? value) {
  if (value is List) return value.map((item) => item.toString()).join(', ');
  if (value is Map) {
    return value.values.map((item) => item.toString()).join(', ');
  }
  return value?.toString() ?? 'Not provided';
}
