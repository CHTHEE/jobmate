-- PREPARED ONLY. Additive Company Internal Trust V2 shadow candidate.
-- This installs no Reputation exclusion and does not replace or mutate V1.
-- Formula: round(0.50M + 0.50D, 2), without weight redistribution.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $preflight$
DECLARE v_signature text;
BEGIN
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'The Company Trust V2 shadow candidate must be applied as postgres.';
  END IF;
  IF pg_catalog.to_regclass('private.company_internal_trust_assessments_v1') IS NULL
    OR pg_catalog.to_regprocedure('private.company_internal_trust_assessment_state_v1(uuid)') IS NULL THEN
    RAISE EXCEPTION 'The reviewed Company Trust V1 shadow contract is required.';
  END IF;
  IF (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.company_internal_trust_assessment_state_v1(uuid)'))
      IS DISTINCT FROM '0bdee238b38df0e65e6cb6144a004ae0'
    OR (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.dispute_effective_report_classified_v1(uuid,uuid)'))
      IS DISTINCT FROM '20862d8c3d820b24e3ebf440cb6c4369' THEN
    RAISE EXCEPTION 'A reviewed V1 or correction-aware Dispute dependency differs.';
  END IF;
  IF EXISTS(
    SELECT 1 FROM (VALUES
      ('public.job_postings','status'),
      ('public.job_applications','application_id'),
      ('public.job_applications','job_id'),
      ('public.job_applications','applicant_id'),
      ('public.job_engagement_closures','application_id'),
      ('public.job_engagement_closures','closed_at'),
      ('public.work_assignments','assignment_id'),
      ('public.work_assignments','application_id'),
      ('public.disputes','application_id'),
      ('public.disputes','assignment_id'),
      ('public.disputes','worker_id'),
      ('public.disputes','created_at'),
      ('private.dispute_incidents_v1','incident_id'),
      ('private.dispute_incidents_v1','application_id'),
      ('private.dispute_incidents_v1','assignment_id'),
      ('private.dispute_incidents_v1','company_id'),
      ('private.dispute_incidents_v1','worker_id'),
      ('private.dispute_report_decisions_v1','dispute_id'),
      ('private.dispute_report_decisions_v1','incident_id'),
      ('private.dispute_report_decisions_v1','outcome'),
      ('private.dispute_report_decisions_v1','decided_at')
    ) e(relation_name,column_name)
    LEFT JOIN pg_catalog.pg_attribute a
      ON a.attrelid=pg_catalog.to_regclass(e.relation_name)
     AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
    WHERE a.attname IS NULL
  ) THEN
    RAISE EXCEPTION 'A required Company Trust V2 identity or evidence column is missing.';
  END IF;
  FOREACH v_signature IN ARRAY ARRAY[
    'private.company_internal_trust_dispute_fingerprint_v2(uuid)',
    'private.company_internal_trust_evidence_v2(uuid)',
    'private.calculate_company_internal_trust_v2(uuid)',
    'private.company_internal_trust_assessment_state_v2(uuid)',
    'public.attest_company_dispute_coverage_v2(uuid,text)',
    'public.assess_company_internal_trust_v2(uuid,text)',
    'public.get_admin_company_internal_trust_v2(uuid)',
    'public.list_admin_company_internal_trust_history_v2(uuid,integer,integer)'
  ] LOOP
    IF pg_catalog.to_regprocedure(v_signature) IS NOT NULL THEN
      RAISE EXCEPTION 'Company Trust V2 target already exists: %.',v_signature;
    END IF;
  END LOOP;
  IF pg_catalog.to_regclass('private.company_internal_trust_assessments_v2') IS NOT NULL
    OR pg_catalog.to_regclass('private.company_internal_trust_dispute_coverage_v2') IS NOT NULL
    OR pg_catalog.to_regclass('private.company_internal_trust_assessment_time_v2') IS NOT NULL
    OR pg_catalog.to_regclass('private.company_internal_trust_dispute_coverage_time_v2') IS NOT NULL THEN
    RAISE EXCEPTION 'Company Trust V2 storage already exists.';
  END IF;
END;
$preflight$;

CREATE TABLE private.company_internal_trust_dispute_coverage_v2 (
  attestation_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(company_id) ON DELETE RESTRICT,
  evidence_fingerprint text NOT NULL CHECK (evidence_fingerprint ~ '^[0-9a-f]{32}$'),
  attested_by uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  attestation_reason text NOT NULL CHECK (attestation_reason ~ '[^[:space:]]'
    AND pg_catalog.char_length(pg_catalog.btrim(attestation_reason)) BETWEEN 1 AND 2000),
  attested_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  contract_version text NOT NULL DEFAULT 'company-dispute-coverage-v2'
    CHECK (contract_version='company-dispute-coverage-v2'),
  UNIQUE(company_id,evidence_fingerprint)
);
CREATE INDEX company_internal_trust_dispute_coverage_time_v2
  ON private.company_internal_trust_dispute_coverage_v2(
    company_id,attested_at DESC,attestation_id DESC);
ALTER TABLE private.company_internal_trust_dispute_coverage_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.company_internal_trust_dispute_coverage_v2
  FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER company_internal_trust_dispute_coverage_immutable_v2
  BEFORE UPDATE OR DELETE ON private.company_internal_trust_dispute_coverage_v2
  FOR EACH ROW EXECUTE FUNCTION private.prevent_company_internal_trust_history_mutation_v1();
CREATE TRIGGER company_internal_trust_dispute_coverage_no_truncate_v2
  BEFORE TRUNCATE ON private.company_internal_trust_dispute_coverage_v2
  FOR EACH STATEMENT EXECUTE FUNCTION private.prevent_company_internal_trust_history_mutation_v1();

CREATE TABLE private.company_internal_trust_assessments_v2 (
  assessment_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(company_id) ON DELETE RESTRICT,
  availability text NOT NULL CHECK (availability IN ('available','unavailable')),
  trust_score numeric(5,2),
  factor_scores jsonb NOT NULL,
  evidence_findings jsonb NOT NULL,
  evidence_fingerprint text NOT NULL CHECK (evidence_fingerprint ~ '^[0-9a-f]{32}$'),
  formula_version text NOT NULL CHECK (formula_version='company-trust-m-d-v2-shadow'),
  evidence_version text NOT NULL CHECK (evidence_version='company-trust-evidence-v2'),
  assessed_by uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  assessment_reason text NOT NULL CHECK (assessment_reason ~ '[^[:space:]]'
    AND pg_catalog.char_length(pg_catalog.btrim(assessment_reason)) BETWEEN 1 AND 2000),
  assessed_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CHECK ((availability='available')=(trust_score IS NOT NULL)),
  CHECK (trust_score IS NULL OR trust_score BETWEEN 0 AND 100),
  UNIQUE(company_id,evidence_fingerprint,formula_version)
);
CREATE INDEX company_internal_trust_assessment_time_v2
  ON private.company_internal_trust_assessments_v2(
    company_id,assessed_at DESC,assessment_id DESC);
ALTER TABLE private.company_internal_trust_assessments_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.company_internal_trust_assessments_v2
  FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER company_internal_trust_assessment_immutable_v2
  BEFORE UPDATE OR DELETE ON private.company_internal_trust_assessments_v2
  FOR EACH ROW EXECUTE FUNCTION private.prevent_company_internal_trust_history_mutation_v1();
CREATE TRIGGER company_internal_trust_assessment_no_truncate_v2
  BEFORE TRUNCATE ON private.company_internal_trust_assessments_v2
  FOR EACH STATEMENT EXECUTE FUNCTION private.prevent_company_internal_trust_history_mutation_v1();

-- The fingerprint covers every matured engagement and every current Company
-- Dispute/link/finding/appeal state. A new matured engagement or evidence change
-- therefore invalidates an earlier coverage attestation, including no-case ones.
CREATE FUNCTION private.company_internal_trust_dispute_fingerprint_v2(p_company_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH matured AS (
    SELECT a.application_id,a.applicant_id,ec.closed_at
    FROM public.job_engagement_closures ec
    JOIN public.job_applications a ON a.application_id=ec.application_id
    JOIN public.job_postings j ON j.job_id=a.job_id
    WHERE j.company_id=p_company_id
  ), report_state AS (
    SELECT d.dispute_id,d.status::text AS status,d.application_id,d.assignment_id,
      d.worker_id,EXTRACT(epoch FROM d.created_at) AS created_at,l.incident_id,
      rd.incident_id AS decision_incident_id,rd.outcome AS report_outcome,
      EXTRACT(epoch FROM rd.decided_at) AS decided_at,
      private.dispute_effective_report_classified_v1(d.dispute_id,l.incident_id) AS classified
    FROM public.disputes d
    LEFT JOIN private.dispute_incident_links_v1 l ON l.dispute_id=d.dispute_id
    LEFT JOIN private.dispute_report_decisions_v1 rd ON rd.dispute_id=d.dispute_id
    WHERE d.company_id=p_company_id
  ), incident_state AS (
    SELECT i.incident_id,i.application_id,i.assignment_id,i.company_id,i.worker_id,
      f.revision,f.outcome,EXTRACT(epoch FROM f.decided_at) AS decided_at
    FROM private.dispute_incidents_v1 i
    JOIN (SELECT DISTINCT r.incident_id FROM report_state r
      WHERE r.incident_id IS NOT NULL) linked ON linked.incident_id=i.incident_id
    LEFT JOIN LATERAL (SELECT e.revision,e.outcome,e.decided_at
      FROM private.dispute_finding_events_v1 e WHERE e.incident_id=i.incident_id
      ORDER BY e.revision DESC LIMIT 1) f ON true
  ), appeal_state AS (
    SELECT a.appeal_id,a.incident_id,a.dispute_id,
      EXTRACT(epoch FROM a.requested_at) AS requested_at,
      ar.review_action,ar.replacement_outcome,
      EXTRACT(epoch FROM ar.reviewed_at) AS reviewed_at
    FROM private.dispute_appeals_v1 a
    LEFT JOIN private.dispute_appeal_reviews_v1 ar ON ar.appeal_id=a.appeal_id
    WHERE EXISTS(SELECT 1 FROM incident_state i WHERE i.incident_id=a.incident_id)
  )
  SELECT pg_catalog.md5(pg_catalog.jsonb_build_object(
    'contract_version','company-dispute-coverage-v2',
    'company_id',p_company_id,
    'matured_engagements',(SELECT COALESCE(pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object('application_id',m.application_id,
        'worker_id',m.applicant_id,'closed_at',m.closed_at)
      ORDER BY m.application_id),'[]'::jsonb) FROM matured m),
    'reports',(SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(r)
      ORDER BY r.dispute_id),'[]'::jsonb) FROM report_state r),
    'incidents',(SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(i)
      ORDER BY i.incident_id),'[]'::jsonb) FROM incident_state i),
    'appeals',(SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(a)
      ORDER BY a.appeal_id),'[]'::jsonb) FROM appeal_state a))::text);
$function$;

-- M population: all published or closed Company Jobs, including historical
-- closed postings. Drafts have never entered the review population.
-- D denominator: distinct closed Applications. Incidents are adverse only when
-- they map to exactly one such engagement and the latest effective finding is
-- employer_at_fault or both_at_fault.
CREATE FUNCTION private.company_internal_trust_evidence_v2(p_company_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH company AS (
    SELECT c.company_id,c.verification_status::text AS verification_status
    FROM public.companies c WHERE c.company_id=p_company_id
  ), moderation_population AS (
    SELECT j.job_id,j.status::text AS job_status,s.moderation_status,s.updated_at
    FROM public.job_postings j
    LEFT JOIN public.job_moderation_state s ON s.job_id=j.job_id
    WHERE j.company_id=p_company_id AND j.status::text IN ('published','closed')
  ), moderation_terminal AS (
    SELECT p.* FROM moderation_population p
    WHERE p.moderation_status IN ('cleared','restricted')
  ), matured AS (
    SELECT a.application_id,a.applicant_id,ec.closed_at
    FROM public.job_engagement_closures ec
    JOIN public.job_applications a ON a.application_id=ec.application_id
    JOIN public.job_postings j ON j.job_id=a.job_id
    WHERE j.company_id=p_company_id
  ), cases AS (
    SELECT d.dispute_id,d.status::text AS status,d.worker_id,l.incident_id,
      d.application_id AS dispute_application_id,d.assignment_id AS dispute_assignment_id,
      wa.application_id AS dispute_assignment_application_id,
      i.application_id AS incident_application_id,i.assignment_id AS incident_assignment_id,
      iwa.application_id AS incident_assignment_application_id,
      i.company_id AS incident_company_id,i.worker_id AS incident_worker_id,
      private.dispute_effective_report_classified_v1(d.dispute_id,l.incident_id) AS classified
    FROM public.disputes d
    LEFT JOIN private.dispute_incident_links_v1 l ON l.dispute_id=d.dispute_id
    LEFT JOIN private.dispute_incidents_v1 i ON i.incident_id=l.incident_id
    LEFT JOIN public.work_assignments wa ON wa.assignment_id=d.assignment_id
    LEFT JOIN public.work_assignments iwa ON iwa.assignment_id=i.assignment_id
    WHERE d.company_id=p_company_id
  ), mapped_cases AS (
    SELECT c.*,
      COALESCE(c.dispute_application_id,c.dispute_assignment_application_id) AS dispute_engagement_id,
      COALESCE(c.incident_application_id,c.incident_assignment_application_id) AS incident_engagement_id
    FROM cases c
  ), incidents AS (
    SELECT c.incident_id,
      CASE WHEN pg_catalog.count(DISTINCT c.dispute_engagement_id)=1
        AND pg_catalog.count(DISTINCT c.incident_engagement_id)=1
        AND (pg_catalog.array_remove(pg_catalog.array_agg(
          DISTINCT c.dispute_engagement_id),NULL))[1]
          =(pg_catalog.array_remove(pg_catalog.array_agg(
            DISTINCT c.incident_engagement_id),NULL))[1]
        AND pg_catalog.bool_and(c.incident_company_id=p_company_id)
        AND pg_catalog.bool_and(c.worker_id=c.incident_worker_id)
        THEN (pg_catalog.array_remove(pg_catalog.array_agg(
          DISTINCT c.incident_engagement_id),NULL))[1] END AS application_id,
      (pg_catalog.array_remove(pg_catalog.array_agg(
        DISTINCT c.incident_worker_id),NULL))[1] AS worker_id,
      pg_catalog.bool_and(c.status IN ('resolved','rejected') AND c.classified IS TRUE) AS reports_complete,
      f.revision,f.outcome,f.decided_at,
      EXISTS(SELECT 1 FROM private.dispute_appeals_v1 a
        WHERE a.incident_id=c.incident_id AND NOT EXISTS(SELECT 1
          FROM private.dispute_appeal_reviews_v1 ar WHERE ar.appeal_id=a.appeal_id)) AS appeal_pending
    FROM mapped_cases c
    LEFT JOIN LATERAL (SELECT e.revision,e.outcome,e.decided_at
      FROM private.dispute_finding_events_v1 e WHERE e.incident_id=c.incident_id
      ORDER BY e.revision DESC LIMIT 1) f ON true
    WHERE c.incident_id IS NOT NULL
    GROUP BY c.incident_id,f.revision,f.outcome,f.decided_at
  ), classified_incidents AS (
    SELECT i.*,(m.application_id IS NOT NULL
      AND m.applicant_id=i.worker_id) AS is_matured
    FROM incidents i LEFT JOIN matured m ON m.application_id=i.application_id
  ), moderation_refs AS (
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'job_id',m.job_id,'status',m.moderation_status,'updated_at',m.updated_at)
      ORDER BY m.job_id),'[]'::jsonb) AS value FROM moderation_terminal m
  ), moderation_population_refs AS (
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'job_id',m.job_id,'status',m.moderation_status,
      'updated_at',m.updated_at) ORDER BY m.job_id),'[]'::jsonb) AS value
    FROM moderation_population m
  ), engagement_refs AS (
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'application_id',m.application_id,'worker_id',m.applicant_id,'closed_at',m.closed_at)
      ORDER BY m.application_id),'[]'::jsonb) AS value FROM matured m
  ), dispute_refs AS (
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'incident_id',i.incident_id,'application_id',i.application_id,
      'revision',i.revision,'outcome',i.outcome,'decided_at',i.decided_at)
      ORDER BY i.incident_id),'[]'::jsonb) AS value
    FROM classified_incidents i
    WHERE i.application_id IS NOT NULL AND i.is_matured AND i.reports_complete
      AND NOT i.appeal_pending AND i.outcome IS NOT NULL AND i.outcome<>'inconclusive'
  ), fingerprint AS (
    SELECT private.company_internal_trust_dispute_fingerprint_v2(p_company_id) AS value
  ), attestation AS (
    SELECT a.attestation_id,a.attested_at,a.evidence_fingerprint
    FROM private.company_internal_trust_dispute_coverage_v2 a
    WHERE a.company_id=p_company_id ORDER BY a.attested_at DESC,a.attestation_id DESC LIMIT 1
  ), authoritative AS (
    SELECT pg_catalog.jsonb_build_object(
      'company_id',p_company_id,
      'verification_status',(SELECT c.verification_status FROM company c),
      'moderation_population',(SELECT value FROM moderation_population_refs),
      'moderation_findings',(SELECT value FROM moderation_refs),
      'matured_engagements',(SELECT value FROM engagement_refs),
      'dispute_findings',(SELECT value FROM dispute_refs),
      'dispute_coverage_fingerprint',(SELECT value FROM fingerprint),
      'dispute_coverage_attestation_id',(SELECT a.attestation_id FROM attestation a
        WHERE a.evidence_fingerprint=(SELECT value FROM fingerprint))) AS value
  )
  SELECT pg_catalog.jsonb_build_object(
    'evidence_version','company-trust-evidence-v2','company_id',p_company_id,
    'company_exists',EXISTS(SELECT 1 FROM company),
    'verification_status',(SELECT c.verification_status FROM company c),
    'moderation_population_count',(SELECT pg_catalog.count(*) FROM moderation_population),
    'moderation_terminal_count',(SELECT pg_catalog.count(*) FROM moderation_terminal),
    'moderation_cleared_count',(SELECT pg_catalog.count(*) FROM moderation_terminal m
      WHERE m.moderation_status='cleared'),
    'moderation_restricted_count',(SELECT pg_catalog.count(*) FROM moderation_terminal m
      WHERE m.moderation_status='restricted'),
    'moderation_pending_count',(SELECT pg_catalog.count(*) FROM moderation_population m
      WHERE m.moderation_status IN ('flagged','under_review')),
    'moderation_unreviewed_count',(SELECT pg_catalog.count(*) FROM moderation_population m
      WHERE m.moderation_status IS NULL),
    'moderation_coverage',CASE WHEN (SELECT pg_catalog.count(*) FROM moderation_population)>0
      THEN pg_catalog.round(100::numeric*(SELECT pg_catalog.count(*) FROM moderation_terminal)
        /(SELECT pg_catalog.count(*) FROM moderation_population),2) END,
    'moderation_findings',(SELECT value FROM moderation_refs),
    'moderation_population',(SELECT value FROM moderation_population_refs),
    'dispute_matured_engagement_count',(SELECT pg_catalog.count(*) FROM matured),
    'dispute_fault_affected_engagement_count',(SELECT pg_catalog.count(DISTINCT i.application_id)
      FROM classified_incidents i WHERE i.is_matured AND i.reports_complete
        AND NOT i.appeal_pending AND i.outcome IN ('employer_at_fault','both_at_fault')),
    'dispute_incident_count',(SELECT pg_catalog.count(*) FROM classified_incidents),
    'dispute_pending_count',(SELECT pg_catalog.count(*) FROM classified_incidents i
      WHERE i.appeal_pending OR NOT i.reports_complete OR i.outcome IS NULL OR i.outcome='inconclusive'),
    'dispute_unattributable_count',(SELECT pg_catalog.count(*) FROM classified_incidents i
      WHERE i.application_id IS NULL OR NOT i.is_matured)
      +(SELECT pg_catalog.count(*) FROM mapped_cases c WHERE c.incident_id IS NULL),
    'dispute_findings',(SELECT value FROM dispute_refs),
    'matured_engagements',(SELECT value FROM engagement_refs),
    'dispute_coverage_fingerprint',(SELECT value FROM fingerprint),
    'dispute_coverage_attestation_id',(SELECT a.attestation_id FROM attestation a),
    'dispute_coverage_attested_at',(SELECT a.attested_at FROM attestation a),
    'dispute_coverage_complete',EXISTS(SELECT 1 FROM attestation a
      WHERE a.evidence_fingerprint=(SELECT value FROM fingerprint))
      AND NOT EXISTS(SELECT 1 FROM classified_incidents i
        WHERE i.appeal_pending OR NOT i.reports_complete OR i.outcome IS NULL
          OR i.outcome='inconclusive' OR i.application_id IS NULL OR NOT i.is_matured)
      AND NOT EXISTS(SELECT 1 FROM mapped_cases c WHERE c.incident_id IS NULL),
    'authoritative_fingerprint',pg_catalog.md5((SELECT a.value::text FROM authoritative a)));
$function$;

CREATE FUNCTION private.calculate_company_internal_trust_v2(p_company_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v jsonb; v_population bigint; v_terminal bigint; v_clear bigint;
  v_m_coverage numeric; v_m numeric; v_m_pending bigint; v_m_unreviewed bigint;
  v_d_total bigint; v_d_fault bigint; v_d_pending bigint; v_d_unattributable bigint;
  v_d_complete boolean; v_d numeric; v_score numeric; v_state text;
BEGIN
  IF p_company_id IS NULL THEN
    RAISE EXCEPTION 'A Company is required.' USING ERRCODE='22023';
  END IF;
  v:=private.company_internal_trust_evidence_v2(p_company_id);
  IF (v->>'company_exists')::boolean IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501';
  END IF;
  v_population:=(v->>'moderation_population_count')::bigint;
  v_terminal:=(v->>'moderation_terminal_count')::bigint;
  v_clear:=(v->>'moderation_cleared_count')::bigint;
  v_m_pending:=(v->>'moderation_pending_count')::bigint;
  v_m_unreviewed:=(v->>'moderation_unreviewed_count')::bigint;
  v_m_coverage:=(v->>'moderation_coverage')::numeric;
  v_d_total:=(v->>'dispute_matured_engagement_count')::bigint;
  v_d_fault:=(v->>'dispute_fault_affected_engagement_count')::bigint;
  v_d_pending:=(v->>'dispute_pending_count')::bigint;
  v_d_unattributable:=(v->>'dispute_unattributable_count')::bigint;
  v_d_complete:=(v->>'dispute_coverage_complete')::boolean IS TRUE;
  v_m:=CASE WHEN v_terminal>=1 AND v_m_coverage>=80
    THEN pg_catalog.round(100::numeric*v_clear/v_terminal,2) END;
  v_d:=CASE WHEN v_d_total>=3 AND v_d_complete
    THEN pg_catalog.round(100::numeric*(v_d_total-v_d_fault)/v_d_total,2) END;
  v_state:=CASE
    WHEN v->>'verification_status' IS DISTINCT FROM 'verified' THEN 'verification_required'
    WHEN v_terminal<1 THEN 'insufficient_moderation_evidence'
    WHEN v_population=0 OR v_m_coverage<80 THEN 'moderation_coverage_incomplete'
    WHEN v_d_total<3 THEN 'insufficient_matured_engagements'
    WHEN v_d_pending>0 OR v_d_unattributable>0 THEN 'dispute_evidence_unresolved'
    WHEN NOT v_d_complete THEN 'dispute_coverage_incomplete'
    ELSE 'available' END;
  IF v_state='available' THEN v_score:=pg_catalog.round(0.50*v_m+0.50*v_d,2); END IF;
  RETURN pg_catalog.jsonb_build_object(
    'contract_version','company-internal-trust-shadow-v2',
    'formula_version','company-trust-m-d-v2-shadow','formula','0.50M + 0.50D',
    'company_id',p_company_id,'state',v_state,
    'availability',CASE WHEN v_state='available' THEN 'available' ELSE 'unavailable' END,
    'trust_score',v_score,'provisional',true,
    'certification_state','provisional_not_certified',
    'factor_scores',pg_catalog.jsonb_build_object(
      'moderation',pg_catalog.jsonb_build_object('score',v_m,
        'population_count',v_population,'terminal_reviewed_count',v_terminal,
        'cleared_count',v_clear,'restricted_count',v_terminal-v_clear,
        'coverage_percent',v_m_coverage,'minimum_terminal_reviews',1,
        'minimum_coverage_percent',80,'pending_count',v_m_pending,
        'unreviewed_count',v_m_unreviewed),
      'dispute',pg_catalog.jsonb_build_object('score',v_d,
        'matured_engagement_count',v_d_total,
        'fault_affected_engagement_count',v_d_fault,
        'minimum_matured_engagements',3,'coverage_complete',v_d_complete,
        'pending_count',v_d_pending,'unattributable_count',v_d_unattributable)),
    'evidence_fingerprint',v->>'authoritative_fingerprint',
    'evidence_findings',pg_catalog.jsonb_build_object(
      'moderation',v->'moderation_findings',
      'moderation_population',v->'moderation_population',
      'matured_engagements',v->'matured_engagements',
      'dispute',v->'dispute_findings',
      'dispute_coverage_attestation_id',v->'dispute_coverage_attestation_id'));
END;
$function$;

CREATE FUNCTION private.company_internal_trust_assessment_state_v2(p_assessment_id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE a private.company_internal_trust_assessments_v2%ROWTYPE; current_result jsonb;
BEGIN
  SELECT x.* INTO a FROM private.company_internal_trust_assessments_v2 x
  WHERE x.assessment_id=p_assessment_id;
  IF NOT FOUND THEN RETURN 'invalidated'; END IF;
  current_result:=private.calculate_company_internal_trust_v2(a.company_id);
  IF a.evidence_fingerprint=current_result->>'evidence_fingerprint' THEN
    RETURN 'valid';
  END IF;
  IF NOT EXISTS(
      SELECT 1 FROM pg_catalog.jsonb_array_elements(
        COALESCE(a.evidence_findings->'moderation','[]'::jsonb)) previous
      WHERE NOT EXISTS(
        SELECT 1 FROM pg_catalog.jsonb_array_elements(COALESCE(
          current_result#>'{evidence_findings,moderation_population}','[]'::jsonb)) current_row
        WHERE current_row->>'job_id'=previous->>'job_id'
          AND (current_row @> previous
            OR current_row->>'status' IN ('flagged','under_review'))))
    AND COALESCE(current_result#>'{evidence_findings,matured_engagements}','[]'::jsonb) @>
       COALESCE(a.evidence_findings->'matured_engagements','[]'::jsonb)
    AND COALESCE(current_result#>'{evidence_findings,dispute}','[]'::jsonb) @>
       COALESCE(a.evidence_findings->'dispute','[]'::jsonb) THEN
    RETURN 'reassessment_pending';
  END IF;
  RETURN 'invalidated';
END;
$function$;

CREATE FUNCTION public.attest_company_dispute_coverage_v2(p_company_id uuid,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE actor uuid:=auth.uid(); reason text:=NULLIF(pg_catalog.btrim(p_reason),'');
  evidence jsonb; result_id uuid; fingerprint text;
BEGIN
  IF actor IS NULL OR p_company_id IS NULL OR reason IS NULL
    OR pg_catalog.char_length(reason)>2000 OR NOT EXISTS(
      SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
      WHERE u.user_id=actor AND u.role::text='administrator' AND u.status::text='active'
        AND ap.can_manage_admin_permissions) THEN
    RAISE EXCEPTION 'Only an active Superadmin may attest Company Dispute coverage.'
      USING ERRCODE='42501';
  END IF;
  IF EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=p_company_id
      AND c.created_by IS NOT DISTINCT FROM actor)
    OR EXISTS(SELECT 1 FROM public.company_memberships m
      WHERE m.company_id=p_company_id AND m.user_id=actor) THEN
    RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501';
  END IF;
  PERFORM c.company_id FROM public.companies c WHERE c.company_id=p_company_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501'; END IF;
  evidence:=private.company_internal_trust_evidence_v2(p_company_id);
  IF (evidence->>'dispute_pending_count')::bigint<>0
    OR (evidence->>'dispute_unattributable_count')::bigint<>0 THEN
    RAISE EXCEPTION 'Complete, safely attributed Company Dispute evidence is required.'
      USING ERRCODE='55000';
  END IF;
  fingerprint:=evidence->>'dispute_coverage_fingerprint';
  INSERT INTO private.company_internal_trust_dispute_coverage_v2(
    company_id,evidence_fingerprint,attested_by,attestation_reason)
  VALUES(p_company_id,fingerprint,actor,reason)
  ON CONFLICT(company_id,evidence_fingerprint) DO NOTHING
  RETURNING attestation_id INTO result_id;
  IF result_id IS NULL THEN
    SELECT a.attestation_id INTO result_id
    FROM private.company_internal_trust_dispute_coverage_v2 a
    WHERE a.company_id=p_company_id AND a.evidence_fingerprint=fingerprint;
  END IF;
  RETURN result_id;
END;
$function$;

CREATE FUNCTION public.assess_company_internal_trust_v2(p_company_id uuid,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE actor uuid:=auth.uid(); reason text:=NULLIF(pg_catalog.btrim(p_reason),'');
  result jsonb; result_id uuid; availability text;
BEGIN
  IF actor IS NULL OR p_company_id IS NULL OR reason IS NULL
    OR pg_catalog.char_length(reason)>2000 OR NOT EXISTS(
      SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
      WHERE u.user_id=actor AND u.role::text='administrator' AND u.status::text='active'
        AND ap.can_manage_admin_permissions) THEN
    RAISE EXCEPTION 'Only an active Superadmin may record a reviewed Company Trust V2 assessment.'
      USING ERRCODE='42501';
  END IF;
  IF EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=p_company_id
      AND c.created_by IS NOT DISTINCT FROM actor)
    OR EXISTS(SELECT 1 FROM public.company_memberships m
      WHERE m.company_id=p_company_id AND m.user_id=actor) THEN
    RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501';
  END IF;
  PERFORM c.company_id FROM public.companies c WHERE c.company_id=p_company_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501'; END IF;
  result:=private.calculate_company_internal_trust_v2(p_company_id);
  IF result->>'state' IN ('dispute_evidence_unresolved') THEN
    RAISE EXCEPTION 'Company Trust evidence is pending authoritative review.' USING ERRCODE='55000';
  END IF;
  availability:=CASE WHEN result->>'state'='available' THEN 'available' ELSE 'unavailable' END;
  INSERT INTO private.company_internal_trust_assessments_v2(
    company_id,availability,trust_score,factor_scores,evidence_findings,
    evidence_fingerprint,formula_version,evidence_version,assessed_by,assessment_reason)
  VALUES(p_company_id,availability,(result->>'trust_score')::numeric,
    result->'factor_scores',result->'evidence_findings',result->>'evidence_fingerprint',
    result->>'formula_version','company-trust-evidence-v2',actor,reason)
  ON CONFLICT(company_id,evidence_fingerprint,formula_version) DO NOTHING
  RETURNING assessment_id INTO result_id;
  IF result_id IS NULL THEN
    SELECT a.assessment_id INTO result_id FROM private.company_internal_trust_assessments_v2 a
    WHERE a.company_id=p_company_id
      AND a.evidence_fingerprint=result->>'evidence_fingerprint'
      AND a.formula_version='company-trust-m-d-v2-shadow';
  END IF;
  RETURN result_id;
END;
$function$;

CREATE FUNCTION public.get_admin_company_internal_trust_v2(p_company_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE actor uuid:=auth.uid(); latest private.company_internal_trust_assessments_v2%ROWTYPE;
  latest_unavailable private.company_internal_trust_assessments_v2%ROWTYPE;
  candidate jsonb; assessment_state text;
BEGIN
  IF actor IS NULL OR p_company_id IS NULL OR NOT EXISTS(
      SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
      WHERE u.user_id=actor AND u.role::text='administrator' AND u.status::text='active'
        AND (ap.can_manage_admin_permissions OR ap.can_view_internal_trust_scores))
    OR EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=p_company_id
      AND c.created_by IS NOT DISTINCT FROM actor)
    OR EXISTS(SELECT 1 FROM public.company_memberships m
      WHERE m.company_id=p_company_id AND m.user_id=actor) THEN
    RAISE EXCEPTION 'Company Internal Trust is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  candidate:=private.calculate_company_internal_trust_v2(p_company_id);
  SELECT a.* INTO latest FROM private.company_internal_trust_assessments_v2 a
  WHERE a.company_id=p_company_id AND a.availability='available'
    AND private.company_internal_trust_assessment_state_v2(a.assessment_id)
      IN ('valid','reassessment_pending')
  ORDER BY a.assessed_at DESC,a.assessment_id DESC LIMIT 1;
  IF NOT FOUND THEN
    SELECT a.* INTO latest_unavailable FROM private.company_internal_trust_assessments_v2 a
    WHERE a.company_id=p_company_id ORDER BY a.assessed_at DESC,a.assessment_id DESC LIMIT 1;
    RETURN pg_catalog.jsonb_build_object(
      'contract_version','admin-company-internal-trust-read-v2','company_id',p_company_id,
      'formula_version','company-trust-m-d-v2-shadow','state',
        CASE WHEN candidate->>'state'='available' THEN 'available_evidence_unassessed'
          ELSE candidate->>'state' END,
      'availability','unavailable','trust_score',NULL,
      'factor_scores',candidate->'factor_scores','assessment_id',latest_unavailable.assessment_id,
      'assessed_at',latest_unavailable.assessed_at,'provisional',true,
      'certification_state','provisional_not_certified');
  END IF;
  assessment_state:=private.company_internal_trust_assessment_state_v2(latest.assessment_id);
  RETURN pg_catalog.jsonb_build_object(
    'contract_version','admin-company-internal-trust-read-v2','company_id',p_company_id,
    'formula_version',latest.formula_version,'state',assessment_state,
    'availability','available','trust_score',latest.trust_score,
    'factor_scores',latest.factor_scores,'assessment_id',latest.assessment_id,
    'assessed_at',latest.assessed_at,'provisional',true,
    'certification_state','provisional_not_certified');
END;
$function$;

CREATE FUNCTION public.list_admin_company_internal_trust_history_v2(
  p_company_id uuid,p_limit integer DEFAULT 21,p_offset integer DEFAULT 0)
RETURNS TABLE(assessment_id uuid,trust_score numeric,availability text,
  assessment_state text,factor_scores jsonb,formula_version text,
  evidence_fingerprint text,assessment_reason text,assessed_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 101 OR p_offset IS NULL OR p_offset<0 THEN
    RAISE EXCEPTION 'Invalid Company Trust history page.' USING ERRCODE='22023';
  END IF;
  PERFORM public.get_admin_company_internal_trust_v2(p_company_id);
  RETURN QUERY SELECT a.assessment_id,a.trust_score,a.availability,
    private.company_internal_trust_assessment_state_v2(a.assessment_id),
    a.factor_scores,a.formula_version,a.evidence_fingerprint,a.assessment_reason,a.assessed_at
  FROM private.company_internal_trust_assessments_v2 a WHERE a.company_id=p_company_id
  ORDER BY a.assessed_at DESC,a.assessment_id DESC LIMIT p_limit OFFSET p_offset;
END;
$function$;

ALTER FUNCTION private.company_internal_trust_dispute_fingerprint_v2(uuid) OWNER TO postgres;
ALTER FUNCTION private.company_internal_trust_evidence_v2(uuid) OWNER TO postgres;
ALTER FUNCTION private.calculate_company_internal_trust_v2(uuid) OWNER TO postgres;
ALTER FUNCTION private.company_internal_trust_assessment_state_v2(uuid) OWNER TO postgres;
ALTER FUNCTION public.attest_company_dispute_coverage_v2(uuid,text) OWNER TO postgres;
ALTER FUNCTION public.assess_company_internal_trust_v2(uuid,text) OWNER TO postgres;
ALTER FUNCTION public.get_admin_company_internal_trust_v2(uuid) OWNER TO postgres;
ALTER FUNCTION public.list_admin_company_internal_trust_history_v2(uuid,integer,integer) OWNER TO postgres;

REVOKE ALL ON FUNCTION
  private.company_internal_trust_dispute_fingerprint_v2(uuid),
  private.company_internal_trust_evidence_v2(uuid),
  private.calculate_company_internal_trust_v2(uuid),
  private.company_internal_trust_assessment_state_v2(uuid),
  public.attest_company_dispute_coverage_v2(uuid,text),
  public.assess_company_internal_trust_v2(uuid,text),
  public.get_admin_company_internal_trust_v2(uuid),
  public.list_admin_company_internal_trust_history_v2(uuid,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION
  public.attest_company_dispute_coverage_v2(uuid,text),
  public.assess_company_internal_trust_v2(uuid,text),
  public.get_admin_company_internal_trust_v2(uuid),
  public.list_admin_company_internal_trust_history_v2(uuid,integer,integer)
  TO authenticated;

DO $postinstall$
DECLARE relation_name text;
BEGIN
  FOREACH relation_name IN ARRAY ARRAY[
    'private.company_internal_trust_dispute_coverage_v2',
    'private.company_internal_trust_assessments_v2'
  ] LOOP
    IF (SELECT c.relrowsecurity FROM pg_catalog.pg_class c
        WHERE c.oid=relation_name::pg_catalog.regclass) IS NOT TRUE
      OR pg_catalog.has_table_privilege('anon',relation_name,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      OR pg_catalog.has_table_privilege('authenticated',relation_name,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      OR pg_catalog.has_table_privilege('service_role',relation_name,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
      RAISE EXCEPTION 'Company Trust V2 private storage security differs: %.',relation_name;
    END IF;
  END LOOP;
END;
$postinstall$;

NOTIFY pgrst,'reload schema';
COMMIT;
