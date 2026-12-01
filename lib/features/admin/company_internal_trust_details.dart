import 'package:material_ui/material_ui.dart';

import '../../shared/theme/jobmate_theme.dart';
import '../../shared/widgets/operational_records.dart';
import '../phase4/reputation_gateway.dart'
    show companyTrustReputationEligibilityEnabled;
import 'admin_record_presentation.dart';
import 'admin_trust_eligibility_gateway.dart';

/// Presentation for the authorized assessment and history already loaded by
/// Company Management. This widget does not request or calculate evidence.
class CompanyInternalTrustDetails extends StatelessWidget {
  const CompanyInternalTrustDetails({
    super.key,
    required this.trust,
    required this.history,
    required this.onRefresh,
    this.historyError,
    this.reassessment,
  });

  final AdminCompanyTrustScore trust;
  final List<AdminCompanyTrustAssessment> history;
  final VoidCallback? onRefresh;
  final String? historyError;
  final Widget? reassessment;

  static String _versionLabel(String version) => switch (version) {
    'company-trust-events-v3' => 'Company Internal Trust V3',
    'company-trust-m-d-v2-shadow' =>
      companyTrustReputationEligibilityEnabled
          ? 'Company Internal Trust V2'
          : 'Company Trust V2 shadow',
    _ => 'Company Internal Trust V1',
  };

  (String, String) get _status => switch (trust.state) {
    'valid' when trust.isAvailable => ('Up to date', 'verified'),
    'reassessment_pending' => ('Reassessment pending', 'pending'),
    'available_evidence_unassessed' => ('Awaiting assessment', 'pending'),
    'invalidated' => ('Invalidated', 'restricted'),
    'never_assessed' => ('Awaiting first assessment', 'pending'),
    'verification_required' => ('Verification required', 'pending'),
    'dispute_evidence_unresolved' => ('Evidence under review', 'pending'),
    _ => ('Insufficient evidence', 'pending'),
  };

  String? get _nextStep => switch (trust.state) {
    'valid' when trust.isAvailable => null,
    'reassessment_pending' =>
      'The last usable score remains in effect while new evidence is reviewed.',
    'available_evidence_unassessed' =>
      trust.isV3
          ? 'Waiting for the next automatic calculation.'
          : 'Evidence is ready for automatic assessment.',
    'never_assessed' =>
      'The first assessment is recorded once enough evidence is available.',
    'invalidated' => 'The previous assessment no longer matches the evidence.',
    'verification_required' =>
      'Company verification is required before a score can be shown.',
    'insufficient_moderation_evidence' => 'Complete a job moderation review.',
    'moderation_coverage_incomplete' =>
      'Review enough eligible jobs to meet the coverage target.',
    'insufficient_matured_engagements' =>
      'More engagements need to close before a score is available.',
    'dispute_evidence_unresolved' =>
      'Resolve or attribute the outstanding dispute evidence.',
    'dispute_coverage_incomplete' =>
      'Review dispute coverage for the current evidence.',
    _ => 'More reviewed moderation or dispute evidence is needed.',
  };

  Map<String, dynamic> _factor(String key) => switch (trust.factorScores[key]) {
    final Map<String, dynamic> value => value,
    _ => const {},
  };

  static String _number(num? value) => value == null
      ? 'N/A'
      : value.toStringAsFixed(value == value.round() ? 0 : 2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final moderation = _factor('moderation');
    final dispute = _factor('dispute');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                trust.isV2 || trust.isV3
                    ? _versionLabel(trust.formulaVersion)
                    : 'Internal Trust Score',
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              onPressed: onRefresh,
              tooltip: 'Refresh assessment status',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        Text(
          'Provisional assessment · Not certified',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: JobMateTheme.space12),
        _overview(context),
        const SizedBox(height: JobMateTheme.space20),
        if (!trust.isV3) ...[
          _readiness(context, moderation, dispute),
          const SizedBox(height: JobMateTheme.space20),
        ],
        _eligibility(context),
        if (reassessment case final fallback?) ...[
          const SizedBox(height: JobMateTheme.space12),
          fallback,
        ],
        const Divider(),
        if (trust.isV3 && trust.factorScores.isNotEmpty)
          _eventBreakdown()
        else if (moderation.isNotEmpty || dispute.isNotEmpty)
          _breakdown(moderation, dispute),
        _history(context),
      ],
    );
  }

  Widget _overview(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final score = trust.isAvailable ? trust.trustScore : null;
    final label = score == null ? 'N/A' : '${score.toStringAsFixed(2)} / 100';
    final (state, tone) = _status;
    final latest = trust.isV3
        ? history
              .where((item) => item.formulaVersion == trust.formulaVersion)
              .firstOrNull
        : history.firstOrNull;
    final lastCalculated = latest?.assessedAt ?? trust.assessedAt;
    final source = latest == null
        ? switch (trust.assessmentSource) {
            'system' => 'Automatic',
            'manual' => 'Manual',
            _ => null,
          }
        : (latest.isAutomatic ? 'Automatic' : 'Manual');
    final indicator = Semantics(
      label: score == null ? 'Trust score unavailable' : 'Trust score $label',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: JobMateTheme.space48 * 2,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (score == null)
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.outlineVariant, width: 5),
                ),
              )
            else
              CircularProgressIndicator(
                value: score.toDouble() / 100,
                strokeWidth: 5,
                backgroundColor: colors.outlineVariant,
              ),
            Padding(
              padding: const EdgeInsets.all(JobMateTheme.space12),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: theme.textTheme.titleLarge),
              ),
            ),
          ],
        ),
      ),
    );
    final status = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        OperationalStatus(state, tone),
        if (trust.isV3) ...[
          const SizedBox(height: JobMateTheme.space8),
          Text(
            'Automatically recalculated as verified records change.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (source != null || lastCalculated != null) ...[
          const SizedBox(height: JobMateTheme.space8),
          Text(
            [
              ?source,
              if (lastCalculated != null)
                'Recorded ${adminRecordDate(context, lastCalculated, time: false)}',
            ].join(' · '),
            style: theme.textTheme.bodyMedium,
          ),
        ],
        if (latest != null &&
            trust.isAvailable &&
            trust.assessedAt != null &&
            latest.assessmentId != trust.assessmentId)
          Text(
            'Score from ${adminRecordDate(context, trust.assessedAt, time: false)}',
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(JobMateTheme.controlRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(JobMateTheme.space16),
        child: LayoutBuilder(
          builder: (context, constraints) =>
              constraints.maxWidth >=
                  340 * MediaQuery.textScalerOf(context).scale(14) / 14
              ? Row(
                  children: [
                    indicator,
                    const SizedBox(width: JobMateTheme.space16),
                    Expanded(child: status),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    indicator,
                    const SizedBox(height: JobMateTheme.space12),
                    status,
                  ],
                ),
        ),
      ),
    );
  }

  Widget _readiness(
    BuildContext context,
    Map<String, dynamic> moderation,
    Map<String, dynamic> dispute,
  ) {
    final theme = Theme.of(context);
    final coverage = moderation['coverage_percent'] as num?;
    final target = moderation['minimum_coverage_percent'] as num?;
    final reviewed = moderation['terminal_reviewed_count'] as num?;
    final eligible = moderation['population_count'] as num?;
    final matured = dispute['matured_engagement_count'] as num?;
    final required = dispute['minimum_matured_engagements'] as num?;
    final covered = dispute['coverage_complete'] as bool?;
    final pending = dispute['pending_count'] as num?;
    final unattributable = dispute['unattributable_count'] as num?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Evidence readiness', style: theme.textTheme.titleSmall),
        if (trust.state == 'reassessment_pending' && trust.isAvailable)
          Text(
            'Evidence from the last usable assessment',
            style: theme.textTheme.bodySmall,
          ),
        if (_nextStep case final step?) ...[
          const SizedBox(height: JobMateTheme.space4),
          Text(step),
        ],
        const SizedBox(height: JobMateTheme.space8),
        if (trust.isV2) ...[
          _EvidenceRow(
            icon: Icons.fact_check_outlined,
            title: 'Job moderation',
            children: [
              Text(
                [
                  if (coverage != null)
                    '${_number(coverage)}% coverage'
                  else
                    'Coverage unavailable',
                  if (target != null) '${_number(target)}% required',
                ].join(' · '),
              ),
              if (coverage != null) ...[
                const SizedBox(height: JobMateTheme.space4),
                LinearProgressIndicator(
                  value: coverage.toDouble() / 100,
                  semanticsLabel: 'Job moderation coverage',
                  semanticsValue: _number(coverage),
                ),
                const SizedBox(height: JobMateTheme.space4),
              ],
              Text(
                reviewed != null && eligible != null
                    ? '${_number(reviewed)} of ${_number(eligible)} eligible jobs reviewed'
                    : 'Reviewed job counts unavailable',
              ),
            ],
          ),
          const Divider(height: 1),
          _EvidenceRow(
            icon: Icons.work_outline,
            title: 'Matured engagements',
            children: [
              Text(
                [
                  if (matured != null)
                    '${_number(matured)} closed'
                  else
                    'Closed engagement count unavailable',
                  if (required != null) '${_number(required)} required',
                ].join(' · '),
              ),
            ],
          ),
          const Divider(height: 1),
          _EvidenceRow(
            icon: Icons.gavel_outlined,
            title: 'Dispute evidence coverage',
            children: [
              Text(switch (covered) {
                true => 'Complete',
                false => 'Incomplete',
                null => 'Coverage unavailable',
              }),
              if (pending != null && pending > 0)
                Text('${_number(pending)} unresolved'),
              if (unattributable != null && unattributable > 0)
                Text(
                  '${_number(unattributable)} could not be linked to an engagement',
                ),
            ],
          ),
        ] else
          const Text(
            'Coverage and closed engagement counts are available with V2.',
          ),
      ],
    );
  }

  Widget _eligibility(BuildContext context) {
    final theme = Theme.of(context);
    final (label, tone, description) = !companyTrustReputationEligibilityEnabled
        ? (
            'Details disabled',
            'pending',
            'This build hides eligibility details. The server determines eligibility.',
          )
        : !trust.isV2 && !trust.isV3
        ? (
            'V2 assessment required',
            'pending',
            'Evaluation eligibility uses the V2 assessment.',
          )
        : !trust.isAvailable
        ? (
            'Retained eligibility',
            'active',
            'No usable score. Published Employer-to-Worker evaluations keep their existing eligibility.',
          )
        : trust.trustScore! < 50
        ? (
            'Excluded from aggregates',
            'restricted',
            'The score is below 50. Published Employer-to-Worker evaluations remain in history.',
          )
        : (
            'Eligible for aggregates',
            'active',
            'The score meets the 50-point threshold. Published Employer-to-Worker evaluations remain eligible.',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Evaluation eligibility', style: theme.textTheme.titleSmall),
        const SizedBox(height: JobMateTheme.space8),
        OperationalStatus(label, tone),
        const SizedBox(height: JobMateTheme.space4),
        Text(description),
      ],
    );
  }

  Widget _breakdown(
    Map<String, dynamic> moderation,
    Map<String, dynamic> dispute,
  ) {
    String field(Map<String, dynamic> factor, String key) =>
        _number(factor[key] as num?);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Score Breakdown'),
      children: [
        const Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text('Formula: 0.50M + 0.50D'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Moderation compliance (M)'),
          subtitle: Text(
            'Score ${field(moderation, 'score')} / 100\n'
            '${field(moderation, 'cleared_count')} cleared · ${field(moderation, 'restricted_count')} restricted · ${field(moderation, 'pending_count')} pending'
            '${trust.isV2 ? ' · ${field(moderation, 'unreviewed_count')} unreviewed' : ' · ${field(moderation, 'denominator')} reviewed'}',
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Dispute accountability (D)'),
          subtitle: Text(
            'Score ${field(dispute, 'score')} / 100\n'
            '${trust.isV2 ? '${field(dispute, 'fault_affected_engagement_count')} fault-affected engagements' : '${field(dispute, 'employer_fault_count')} employer-fault findings across ${field(dispute, 'denominator')} matured incidents'}'
            ' · ${field(dispute, 'pending_count')} pending',
          ),
        ),
      ],
    );
  }

  Widget _eventBreakdown() {
    String points(String key) {
      final value = trust.factorScores[key] as num?;
      return value != null && value > 0 ? '+${_number(value)}' : _number(value);
    }

    String count(String key) => _number(trust.factorScores[key] as num?);

    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Score Breakdown'),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Verified company starting score'),
          trailing: Text(count('initial_score')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Completed engagement rewards'),
          subtitle: Text(
            '${count('completed_engagement_count')} verified and closed',
          ),
          trailing: Text(points('engagement_points')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Dispute deductions'),
          subtitle: Text(
            '${count('confirmed_dispute_count')} currently penalized',
          ),
          trailing: Text(points('dispute_points')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Moderation deductions'),
          subtitle: Text(
            '${count('confirmed_moderation_count')} currently penalized',
          ),
          trailing: Text(points('moderation_points')),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Appeal and correction adjustments'),
          subtitle: Text('${count('adjustment_count')} adjustments'),
          trailing: Text(points('adjustment_points')),
        ),
        const Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text('The final score stays between 0 and 100.'),
        ),
      ],
    );
  }

  Widget _history(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text('Assessment history (${history.length})'),
    subtitle: historyError == null ? null : Text(historyError!),
    children: [
      if (history.isEmpty && historyError == null)
        const ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('No recorded assessments.'),
        ),
      for (final item in history)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '${item.trustScore == null ? 'N/A' : '${item.trustScore!.toStringAsFixed(2)} / 100'} · ${adminRecordLabel(item.state)}',
          ),
          subtitle: Text(
            '${adminRecordDate(context, item.assessedAt)} · '
            '${_versionLabel(item.formulaVersion)}\n'
            '${item.isAutomatic ? 'Automatic assessment' : 'Manual review: ${item.reason}'}',
          ),
        ),
    ],
  );
}

class _EvidenceRow extends StatelessWidget {
  const _EvidenceRow({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: JobMateTheme.space8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary, size: 20),
        const SizedBox(width: JobMateTheme.space12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: JobMateTheme.space4),
              ...children,
            ],
          ),
        ),
      ],
    ),
  );
}
