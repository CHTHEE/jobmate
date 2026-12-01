import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final candidate = File(
    'supabase/patches/company_internal_trust_v2_shadow_candidate.sql',
  ).readAsStringSync();
  final eligibility = File(
    'supabase/patches/company_trust_reputation_eligibility_candidate.sql',
  ).readAsStringSync();

  test('V2 remains additive and preserves the fixed formula', () {
    expect(candidate, contains('company_internal_trust_assessments_v2'));
    expect(candidate, contains("'formula','0.50M + 0.50D'"));
    expect(candidate, contains("formula_version='company-trust-m-d-v2-shadow'"));
    expect(candidate, isNot(contains('CREATE OR REPLACE FUNCTION')));
    expect(candidate, isNot(contains('UPDATE private.company_internal_trust_assessments_v1')));
    expect(candidate, isNot(contains('DELETE FROM private.company_internal_trust_assessments_v1')));
  });

  test('V2 enforces approved moderation and engagement minimums', () {
    expect(candidate, contains('v_m_coverage>=80'));
    expect(candidate, contains('v_terminal>=1'));
    expect(candidate, contains('v_d_total>=3'));
    expect(candidate, contains("j.status::text IN ('published','closed')"));
    expect(candidate, isNot(contains("'job_status',m.job_status")));
    expect(candidate, contains('pg_catalog.count(DISTINCT i.application_id)'));
  });

  test('V2 treats both employer outcomes as adverse without incident duplication', () {
    expect(candidate, contains("i.outcome IN ('employer_at_fault','both_at_fault')"));
    expect(candidate, contains("'fault_affected_engagement_count',v_d_fault"));
    expect(candidate, contains('dispute_unattributable_count'));
    expect(candidate, contains('dispute_coverage_complete'));
  });

  test('eligibility remains gated and consumes only reviewed V2 assessments', () {
    expect(eligibility, contains('v_policy_approved boolean:=false'));
    expect(eligibility, contains('v_deployment_approved boolean:=false'));
    expect(
      eligibility,
      contains('private.reputation_eligible_employer_evaluations_v2'),
    );
    expect(
      eligibility,
      contains("assessment.formula_version='company-trust-m-d-v2-shadow'"),
    );
    expect(eligibility, contains('a.trust_score<50'));
    expect(eligibility, isNot(contains('a.trust_score<=50')));
  });
}
