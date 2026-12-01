import 'package:supabase_flutter/supabase_flutter.dart';

const bool companyInternalTrustV2Enabled = bool.fromEnvironment(
  'JOBMATE_COMPANY_INTERNAL_TRUST_V2',
  defaultValue: true,
);

class AdminCompanyTrustScore {
  const AdminCompanyTrustScore({
    required this.companyId,
    required this.state,
    required this.availability,
    required this.trustScore,
    required this.factorScores,
    required this.assessmentId,
    required this.assessedAt,
    this.formulaVersion = 'company-trust-m-d-v1-candidate',
    this.assessmentSource,
  });

  final String companyId;
  final String state;
  final String availability;
  final num? trustScore;
  final Map<String, dynamic> factorScores;
  final String? assessmentId;
  final DateTime? assessedAt;
  final String formulaVersion;
  final String? assessmentSource;

  bool get isV2 => formulaVersion == 'company-trust-m-d-v2-shadow';
  bool get isV3 => formulaVersion == 'company-trust-events-v3';

  bool get isAvailable => availability == 'available';

  factory AdminCompanyTrustScore.fromRpc(dynamic value, String companyId) {
    if (value is! Map) {
      throw const FormatException('Invalid Company Internal Trust response.');
    }
    final row = Map<String, dynamic>.from(value);
    final contractVersion = row['contract_version'];
    final isV2 = contractVersion == 'admin-company-internal-trust-read-v2';
    final isV3 = contractVersion == 'admin-company-internal-trust-read-v3';
    _exactKeys(row, {
      'contract_version',
      'company_id',
      if (isV2 || isV3) 'formula_version',
      if (isV3) 'assessment_source',
      'state',
      'availability',
      'trust_score',
      'factor_scores',
      'assessment_id',
      'assessed_at',
      'provisional',
      'certification_state',
    });
    final formulaVersion = isV2 || isV3
        ? row['formula_version']
        : 'company-trust-m-d-v1-candidate';
    if (!{
          'admin-company-internal-trust-read-v1',
          'admin-company-internal-trust-read-v2',
          'admin-company-internal-trust-read-v3',
        }.contains(contractVersion) ||
        (isV2 && formulaVersion != 'company-trust-m-d-v2-shadow') ||
        (isV3 && formulaVersion != 'company-trust-events-v3') ||
        row['company_id'] != companyId ||
        !{
          'verification_required',
          'valid',
          'reassessment_pending',
          'invalidated',
          'available_evidence_unassessed',
          if (!isV3) ...{
            'never_assessed',
            'insufficient_history',
            'insufficient_moderation_evidence',
            'moderation_coverage_incomplete',
            'insufficient_matured_engagements',
            'dispute_evidence_unresolved',
            'dispute_coverage_incomplete',
          },
        }.contains(row['state']) ||
        !{'available', 'unavailable'}.contains(row['availability']) ||
        row['factor_scores'] is! Map ||
        row['provisional'] != true ||
        row['certification_state'] != 'provisional_not_certified') {
      throw const FormatException('Invalid Company Internal Trust contract.');
    }
    final score = row['trust_score'];
    if (row['availability'] == 'available') {
      if (!{'valid', 'reassessment_pending'}.contains(row['state']) ||
          score is! num ||
          !score.isFinite ||
          score < 0 ||
          score > 100) {
        throw const FormatException('Invalid available Company Trust score.');
      }
    } else if (score != null ||
        (isV3 && {'valid', 'reassessment_pending'}.contains(row['state']))) {
      throw const FormatException('Invalid unavailable Company Trust score.');
    }
    final assessmentId = row['assessment_id'];
    if (assessmentId != null && assessmentId is! String) {
      throw const FormatException('Invalid Company Trust assessment identity.');
    }
    final assessedAtValue = row['assessed_at'];
    final assessedAt = assessedAtValue == null
        ? null
        : assessedAtValue is String
        ? DateTime.tryParse(assessedAtValue)
        : null;
    if (assessedAtValue != null && assessedAt == null) {
      throw const FormatException('Invalid Company Trust assessment time.');
    }
    final source = row['assessment_source'];
    if (isV3 &&
        (assessmentId == null
            ? (source != null || assessedAt != null || score != null)
            : (assessmentId.isEmpty ||
                  assessedAt == null ||
                  !{'manual', 'system'}.contains(source)))) {
      throw const FormatException('Invalid Company Trust assessment source.');
    }
    final factorScores = _companyFactorScores(
      Map<String, dynamic>.from(row['factor_scores'] as Map),
      available: row['availability'] == 'available',
      formulaVersion: formulaVersion as String,
    );
    return AdminCompanyTrustScore(
      companyId: companyId,
      state: row['state'] as String,
      availability: row['availability'] as String,
      trustScore: score as num?,
      factorScores: factorScores,
      assessmentId: assessmentId as String?,
      assessedAt: assessedAt,
      formulaVersion: formulaVersion,
      assessmentSource: source as String?,
    );
  }
}

class AdminCompanyTrustAssessment {
  const AdminCompanyTrustAssessment({
    required this.companyId,
    required this.assessmentId,
    required this.trustScore,
    required this.availability,
    required this.state,
    required this.factorScores,
    required this.formulaVersion,
    required this.reason,
    required this.assessedAt,
  });

  final String companyId;
  final String assessmentId;
  final num? trustScore;
  final String availability;
  final String state;
  final Map<String, dynamic> factorScores;
  final String formulaVersion;
  final String reason;
  final DateTime assessedAt;

  /// Reserved by the automatic-assessment patch so it cannot be submitted as
  /// a manual review reason after installation.
  bool get isAutomatic =>
      reason == '[JobMate system] Evidence reassessment v1' ||
      (formulaVersion == 'company-trust-events-v3' &&
          reason == '[JobMate system] Event reassessment v3');

  factory AdminCompanyTrustAssessment.fromRpc(dynamic value, String companyId) {
    if (value is! Map) {
      throw const FormatException('Invalid Company Trust history row.');
    }
    final row = Map<String, dynamic>.from(value);
    _exactKeys(row, const {
      'assessment_id',
      'trust_score',
      'availability',
      'assessment_state',
      'factor_scores',
      'formula_version',
      'evidence_fingerprint',
      'assessment_reason',
      'assessed_at',
    });
    final assessmentId = row['assessment_id'];
    final availability = row['availability'];
    final state = row['assessment_state'];
    final score = row['trust_score'];
    final formulaVersion = row['formula_version'];
    final reason = row['assessment_reason'];
    final fingerprint = row['evidence_fingerprint'];
    final assessedAtValue = row['assessed_at'];
    final assessedAt = assessedAtValue is String
        ? DateTime.tryParse(assessedAtValue)
        : null;
    if (assessmentId is! String ||
        assessmentId.isEmpty ||
        !{'available', 'unavailable'}.contains(availability) ||
        !{'valid', 'reassessment_pending', 'invalidated'}.contains(state) ||
        !{
          'company-trust-m-d-v1-candidate',
          'company-trust-m-d-v2-shadow',
          'company-trust-events-v3',
        }.contains(formulaVersion) ||
        reason is! String ||
        reason.trim().isEmpty ||
        fingerprint is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(fingerprint) ||
        assessedAt == null ||
        row['factor_scores'] is! Map) {
      throw const FormatException('Invalid Company Trust history contract.');
    }
    if (availability == 'available') {
      if (score is! num || !score.isFinite || score < 0 || score > 100) {
        throw const FormatException('Invalid historical Company Trust score.');
      }
    } else if (score != null) {
      throw const FormatException(
        'Unavailable Company Trust history contains a score.',
      );
    }
    return AdminCompanyTrustAssessment(
      companyId: companyId,
      assessmentId: assessmentId,
      trustScore: score as num?,
      availability: availability as String,
      state: state as String,
      factorScores: _companyFactorScores(
        Map<String, dynamic>.from(row['factor_scores'] as Map),
        available: availability == 'available',
        formulaVersion: formulaVersion,
      ),
      formulaVersion: formulaVersion as String,
      reason: reason,
      assessedAt: assessedAt,
    );
  }
}

class AdminReputationBreakdown {
  const AdminReputationBreakdown({
    required this.targetUserId,
    required this.publishedCount,
    required this.eligibleCount,
    required this.excludedCount,
    required this.criteria,
  });

  final String targetUserId;
  final int publishedCount;
  final int eligibleCount;
  final int excludedCount;
  final List<Map<String, dynamic>> criteria;

  factory AdminReputationBreakdown.fromRpc(dynamic value, String targetId) {
    if (value is! Map) {
      throw const FormatException('Invalid Reputation breakdown response.');
    }
    final row = Map<String, dynamic>.from(value);
    _exactKeys(row, const {
      'contract_version',
      'target_user_id',
      'published_application_count',
      'eligible_application_count',
      'excluded_application_count',
      'criteria',
    });
    if (row['contract_version'] != 'admin-job-seeker-reputation-breakdown-v1' ||
        row['target_user_id'] != targetId ||
        row['criteria'] is! List) {
      throw const FormatException('Invalid Reputation breakdown contract.');
    }
    final published = _count(row['published_application_count']);
    final eligible = _count(row['eligible_application_count']);
    final excluded = _count(row['excluded_application_count']);
    if (eligible + excluded != published) {
      throw const FormatException(
        'Inconsistent Reputation eligibility counts.',
      );
    }
    final criteria = <Map<String, dynamic>>[];
    for (final value in row['criteria'] as List) {
      if (value is! Map) {
        throw const FormatException('Invalid Reputation criterion.');
      }
      final criterion = Map<String, dynamic>.from(value);
      _exactKeys(criterion, const {
        'skill_id',
        'label',
        'group',
        'average',
        'sample_count',
      });
      final average = criterion['average'];
      final sample = _count(criterion['sample_count']);
      if (criterion['skill_id'] is! String ||
          criterion['label'] is! String ||
          criterion['group'] is! String ||
          average is! num ||
          !average.isFinite ||
          average < 1 ||
          average > 5 ||
          sample < 1 ||
          sample > eligible) {
        throw const FormatException('Invalid Reputation criterion values.');
      }
      criteria.add(Map.unmodifiable(criterion));
    }
    return AdminReputationBreakdown(
      targetUserId: targetId,
      publishedCount: published,
      eligibleCount: eligible,
      excludedCount: excluded,
      criteria: List.unmodifiable(criteria),
    );
  }
}

abstract interface class AdminTrustEligibilityGateway {
  Future<AdminCompanyTrustScore> companyTrust(String companyId);
  Future<List<AdminCompanyTrustAssessment>> companyTrustHistory(
    String companyId,
  );
  Future<bool> canAssessCompanyTrust();
  Future<String> assessCompanyTrust(String companyId, String reason);
  Future<AdminReputationBreakdown> jobSeekerBreakdown(String targetUserId);
  Future<List<Map<String, dynamic>>> reputationExclusions(String targetUserId);
}

class SupabaseAdminTrustEligibilityGateway
    implements AdminTrustEligibilityGateway {
  SupabaseAdminTrustEligibilityGateway(
    this.client, {
    this._useCompanyTrustV2 = companyInternalTrustV2Enabled,
  }) : _actorId = client.auth.currentUser?.id;

  final SupabaseClient client;
  final bool _useCompanyTrustV2;
  final String? _actorId;
  bool? _useEventTrust;

  void _checkSession() {
    if (_actorId == null || client.auth.currentUser?.id != _actorId) {
      throw StateError(
        'Your administrator account changed. Reopen these details.',
      );
    }
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    _checkSession();
    final value = await client.rpc(name, params: params);
    _checkSession();
    return value;
  }

  @override
  Future<AdminCompanyTrustScore> companyTrust(String companyId) async {
    final params = {'p_company_id': companyId};
    if (_useCompanyTrustV2) {
      try {
        final trust = AdminCompanyTrustScore.fromRpc(
          await _rpc('get_admin_company_internal_trust_v3', params),
          companyId,
        );
        if (!trust.isV3) {
          throw const FormatException('Invalid Company Trust V3 response.');
        }
        _useEventTrust = true;
        return trust;
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST202') rethrow;
      }
    }
    final trust = AdminCompanyTrustScore.fromRpc(
      await _rpc(
        _useCompanyTrustV2
            ? 'get_admin_company_internal_trust_v2'
            : 'get_admin_company_internal_trust_v1',
        params,
      ),
      companyId,
    );
    _useEventTrust = false;
    return trust;
  }

  // Mutations use the same policy as the successful read. There is no writer
  // fallback after an authorization error or an incomplete V3 installation.
  String get _companyTrustVersion => !_useCompanyTrustV2
      ? 'v1'
      : _useEventTrust == false
      ? 'v2'
      : 'v3';

  @override
  Future<List<AdminCompanyTrustAssessment>> companyTrustHistory(
    String companyId,
  ) async {
    final value = await _rpc(
      'list_admin_company_internal_trust_history_$_companyTrustVersion',
      {'p_company_id': companyId, 'p_limit': 21, 'p_offset': 0},
    );
    if (value is! List || value.length > 21) {
      throw const FormatException('Invalid Company Trust history response.');
    }
    return List.unmodifiable(
      value.map((row) => AdminCompanyTrustAssessment.fromRpc(row, companyId)),
    );
  }

  @override
  Future<bool> canAssessCompanyTrust() async {
    final value = await _rpc(
      'get_my_administrator_management_access_v1',
      const {},
    );
    if (value is! List || value.length != 1 || value.first is! Map) {
      throw const FormatException('Invalid administrator access response.');
    }
    final row = Map<String, dynamic>.from(value.first as Map);
    _exactKeys(row, const {
      'is_active_superadmin',
      'can_manage_administrator_permissions',
      'can_invite_administrators',
    });
    if (row.values.any((value) => value is! bool)) {
      throw const FormatException('Invalid administrator access fields.');
    }
    return row['is_active_superadmin'] as bool;
  }

  @override
  Future<String> assessCompanyTrust(String companyId, String reason) async {
    final normalizedReason = reason.trim();
    if (normalizedReason.isEmpty || normalizedReason.length > 2000) {
      throw const FormatException('A valid assessment reason is required.');
    }
    final value = await _rpc(
      'assess_company_internal_trust_$_companyTrustVersion',
      {'p_company_id': companyId, 'p_reason': normalizedReason},
    );
    if (value is! String || value.isEmpty) {
      throw const FormatException('Invalid Company Trust assessment result.');
    }
    return value;
  }

  @override
  Future<AdminReputationBreakdown> jobSeekerBreakdown(
    String targetUserId,
  ) async => AdminReputationBreakdown.fromRpc(
    await _rpc('get_admin_job_seeker_reputation_breakdown_v1', {
      'p_target_user_id': targetUserId,
    }),
    targetUserId,
  );

  @override
  Future<List<Map<String, dynamic>>> reputationExclusions(
    String targetUserId,
  ) async {
    final value = await _rpc('list_admin_reputation_exclusions_v1', {
      'p_target_user_id': targetUserId,
      'p_limit': 51,
      'p_offset': 0,
    });
    if (value is! List) {
      throw const FormatException('Invalid Reputation exclusion response.');
    }
    return List.unmodifiable(
      value.map((row) {
        if (row is! Map) {
          throw const FormatException('Invalid Reputation exclusion row.');
        }
        final result = Map<String, dynamic>.from(row);
        _exactKeys(result, const {
          'evaluation_id',
          'application_id',
          'company_id',
          'company_name',
          'job_title',
          'submitted_at',
          'exclusion_reason',
          'assessment_state',
        });
        if (result.values.any((value) => value == null) ||
            result.values.any((value) => value is! String)) {
          throw const FormatException('Invalid Reputation exclusion fields.');
        }
        return Map<String, dynamic>.unmodifiable(result);
      }),
    );
  }
}

void _exactKeys(Map<String, dynamic> row, Set<String> expected) {
  if (row.length != expected.length ||
      !row.keys.toSet().containsAll(expected)) {
    throw const FormatException('Unexpected Admin Trust response fields.');
  }
}

int _count(Object? value) {
  if (value is! num || !value.isFinite || value < 0 || value != value.round()) {
    throw const FormatException('Invalid Reputation count.');
  }
  return value.toInt();
}

Map<String, dynamic> _companyFactorScores(
  Map<String, dynamic> value, {
  required bool available,
  required String formulaVersion,
}) {
  if (formulaVersion == 'company-trust-events-v3') {
    if (!available) {
      _exactKeys(value, const {});
      return const {};
    }
    const counts = {
      'completed_engagement_count',
      'confirmed_dispute_count',
      'confirmed_moderation_count',
      'adjustment_count',
    };
    const points = {
      'initial_score',
      'engagement_points',
      'dispute_points',
      'moderation_points',
      'adjustment_points',
    };
    _exactKeys(value, {...counts, ...points});
    for (final key in counts) {
      _count(value[key]);
    }
    for (final key in points) {
      final amount = value[key];
      if (amount is! num || !amount.isFinite || amount != amount.round()) {
        throw const FormatException('Invalid Company Trust event points.');
      }
    }
    return Map<String, dynamic>.unmodifiable(value);
  }
  _exactKeys(value, const {'moderation', 'dispute'});
  const v1Keys = {
    'moderation': {
      'score',
      'denominator',
      'cleared_count',
      'restricted_count',
      'minimum_evidence',
      'pending_count',
    },
    'dispute': {
      'score',
      'denominator',
      'employer_fault_count',
      'minimum_evidence',
      'pending_count',
    },
  };
  const v2Keys = {
    'moderation': {
      'score',
      'population_count',
      'terminal_reviewed_count',
      'cleared_count',
      'restricted_count',
      'coverage_percent',
      'minimum_terminal_reviews',
      'minimum_coverage_percent',
      'pending_count',
      'unreviewed_count',
    },
    'dispute': {
      'score',
      'matured_engagement_count',
      'fault_affected_engagement_count',
      'minimum_matured_engagements',
      'coverage_complete',
      'pending_count',
      'unattributable_count',
    },
  };
  final keys = formulaVersion == 'company-trust-m-d-v2-shadow'
      ? v2Keys
      : v1Keys;
  final result = <String, dynamic>{};
  for (final entry in keys.entries) {
    final raw = value[entry.key];
    if (raw is! Map) {
      throw const FormatException('Invalid Company Trust factor.');
    }
    final factor = Map<String, dynamic>.from(raw);
    _exactKeys(factor, entry.value);
    final score = factor['score'];
    if (score != null &&
        (score is! num || !score.isFinite || score < 0 || score > 100)) {
      throw const FormatException('Invalid Company Trust factor score.');
    }
    if (available && score == null) {
      throw const FormatException('Available Company Trust factor is missing.');
    }
    for (final countKey in entry.value.where(
      (key) =>
          !{'score', 'coverage_complete', 'coverage_percent'}.contains(key),
    )) {
      _count(factor[countKey]);
    }
    if (factor.containsKey('coverage_complete') &&
        factor['coverage_complete'] is! bool) {
      throw const FormatException('Invalid Company Trust coverage state.');
    }
    final coverage = factor['coverage_percent'];
    if (coverage != null &&
        (coverage is! num ||
            !coverage.isFinite ||
            coverage < 0 ||
            coverage > 100)) {
      throw const FormatException('Invalid Company Trust coverage percent.');
    }
    result[entry.key] = Map<String, dynamic>.unmodifiable(factor);
  }
  return Map<String, dynamic>.unmodifiable(result);
}
