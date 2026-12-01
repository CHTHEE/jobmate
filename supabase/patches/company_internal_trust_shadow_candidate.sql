-- PREPARED ONLY. Shadow-mode Company Internal Trust candidate.
-- Formula candidate: 0.50M + 0.50D. This file does not change Reputation,
-- evaluation eligibility, Company Reputation, Job Seeker Trust, or any account.
-- Deployment and formula approval remain separate owner decisions.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $preflight$
DECLARE v_relation text; v_signature text;
BEGIN
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'The Company Trust shadow candidate must be applied as postgres.';
  END IF;
  FOREACH v_relation IN ARRAY ARRAY[
    'public.users','public.administrator_profiles','public.companies',
    'public.company_memberships','public.job_postings','public.job_moderation_state',
    'public.disputes','private.dispute_incident_links_v1',
    'private.dispute_finding_events_v1','private.dispute_appeals_v1',
    'private.dispute_appeal_reviews_v1'
  ] LOOP
    IF pg_catalog.to_regclass(v_relation) IS NULL THEN
      RAISE EXCEPTION 'Required Company Trust evidence relation is missing: %.',v_relation;
    END IF;
  END LOOP;
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_attribute a
    WHERE a.attrelid='public.administrator_profiles'::pg_catalog.regclass
      AND a.attname='can_view_internal_trust_scores' AND a.atttypid='boolean'::pg_catalog.regtype
      AND a.attnotnull AND a.attnum>0 AND NOT a.attisdropped) THEN
    RAISE EXCEPTION 'The dedicated Internal Trust permission is required.';
  END IF;
  IF EXISTS(
    SELECT 1 FROM (VALUES
      ('public.users','user_id'),('public.users','role'),('public.users','status'),
      ('public.administrator_profiles','user_id'),
      ('public.administrator_profiles','can_manage_admin_permissions'),
      ('public.companies','company_id'),('public.companies','created_by'),
      ('public.companies','verification_status'),
      ('public.company_memberships','company_id'),('public.company_memberships','user_id'),
      ('public.job_postings','job_id'),('public.job_postings','company_id'),
      ('public.job_moderation_state','job_id'),
      ('public.job_moderation_state','moderation_status'),
      ('public.job_moderation_state','updated_at'),
      ('public.disputes','dispute_id'),('public.disputes','company_id'),
      ('public.disputes','status'),
      ('private.dispute_incident_links_v1','dispute_id'),
      ('private.dispute_incident_links_v1','incident_id'),
      ('private.dispute_finding_events_v1','incident_id'),
      ('private.dispute_finding_events_v1','revision'),
      ('private.dispute_finding_events_v1','outcome'),
      ('private.dispute_appeals_v1','appeal_id'),
      ('private.dispute_appeals_v1','incident_id'),
      ('private.dispute_appeal_reviews_v1','appeal_id')
    ) e(relation_name,column_name)
    LEFT JOIN pg_catalog.pg_attribute a
      ON a.attrelid=pg_catalog.to_regclass(e.relation_name)
     AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
    WHERE a.attname IS NULL
  ) THEN
    RAISE EXCEPTION 'A required Company Trust evidence column is missing.';
  END IF;
  IF pg_catalog.to_regprocedure(
      'private.dispute_effective_report_classified_v1(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Correction-aware Dispute coverage is required.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid=pg_catalog.to_regprocedure(
        'private.dispute_effective_report_classified_v1(uuid,uuid)')
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
      AND p.prosecdef AND p.provolatile='s'
      AND p.proconfig=ARRAY['search_path=""'])
    OR pg_catalog.has_function_privilege('anon',
      'private.dispute_effective_report_classified_v1(uuid,uuid)','EXECUTE')
    OR pg_catalog.has_function_privilege('authenticated',
      'private.dispute_effective_report_classified_v1(uuid,uuid)','EXECUTE')
    OR pg_catalog.has_function_privilege('service_role',
      'private.dispute_effective_report_classified_v1(uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Correction-aware Dispute coverage security differs.';
  END IF;
  FOREACH v_signature IN ARRAY ARRAY[
    'private.prevent_company_internal_trust_history_mutation_v1()',
    'private.company_internal_trust_evidence_v1(uuid)',
    'private.calculate_company_internal_trust_v1(uuid)',
    'private.company_internal_trust_assessment_state_v1(uuid)',
    'public.assess_company_internal_trust_v1(uuid,text)',
    'public.get_admin_company_internal_trust_v1(uuid)',
    'public.list_admin_company_internal_trust_history_v1(uuid,integer,integer)'
  ] LOOP
    IF pg_catalog.to_regprocedure(v_signature) IS NOT NULL THEN
      RAISE EXCEPTION 'Company Trust target already exists: %.',v_signature;
    END IF;
  END LOOP;
  IF pg_catalog.to_regclass('private.company_internal_trust_assessments_v1') IS NOT NULL THEN
    RAISE EXCEPTION 'Company Trust assessment history already exists.';
  END IF;
END;
$preflight$;

CREATE TABLE private.company_internal_trust_assessments_v1 (
  assessment_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(company_id) ON DELETE RESTRICT,
  availability text NOT NULL CHECK (availability IN ('available','unavailable')),
  trust_score numeric(5,2),
  factor_scores jsonb NOT NULL,
  evidence_findings jsonb NOT NULL,
  evidence_fingerprint text NOT NULL CHECK (evidence_fingerprint ~ '^[0-9a-f]{32}$'),
  formula_version text NOT NULL CHECK (formula_version='company-trust-m-d-v1-candidate'),
  evidence_version text NOT NULL CHECK (evidence_version='company-trust-evidence-v1'),
  assessed_by uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  assessment_reason text NOT NULL CHECK (assessment_reason ~ '[^[:space:]]'
    AND pg_catalog.char_length(pg_catalog.btrim(assessment_reason)) BETWEEN 1 AND 2000),
  assessed_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CHECK ((availability='available')=(trust_score IS NOT NULL)),
  CHECK (trust_score IS NULL OR trust_score BETWEEN 0 AND 100),
  UNIQUE(company_id,evidence_fingerprint,formula_version)
);
CREATE INDEX company_internal_trust_assessment_time_v1
  ON private.company_internal_trust_assessments_v1(company_id,assessed_at DESC,assessment_id DESC);
ALTER TABLE private.company_internal_trust_assessments_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.company_internal_trust_assessments_v1
  FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.prevent_company_internal_trust_history_mutation_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  RAISE EXCEPTION 'Company Internal Trust assessment history is append-only.' USING ERRCODE='42501';
END;
$function$;
CREATE TRIGGER company_internal_trust_assessment_immutable_v1
  BEFORE UPDATE OR DELETE ON private.company_internal_trust_assessments_v1
  FOR EACH ROW EXECUTE FUNCTION private.prevent_company_internal_trust_history_mutation_v1();
CREATE TRIGGER company_internal_trust_assessment_no_truncate_v1
  BEFORE TRUNCATE ON private.company_internal_trust_assessments_v1
  FOR EACH STATEMENT EXECUTE FUNCTION private.prevent_company_internal_trust_history_mutation_v1();

-- M evidence counts each terminally reviewed Job once, using its current
-- authoritative moderation state. Flagged/under-review Jobs remain pending and
-- are neither positive nor negative. D evidence counts each grouped Incident
-- once. employer_at_fault and both_at_fault are adverse, matching the existing
-- confirmed-fault semantics; pending appeals and inconclusive/incomplete cases
-- are excluded from the denominator and reported separately.
CREATE FUNCTION private.company_internal_trust_evidence_v1(p_company_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH company AS (
    SELECT c.company_id,c.verification_status::text AS verification_status
    FROM public.companies c WHERE c.company_id=p_company_id
  ), moderation AS (
    SELECT j.job_id,s.moderation_status,s.updated_at
    FROM public.job_postings j JOIN public.job_moderation_state s ON s.job_id=j.job_id
    WHERE j.company_id=p_company_id
  ), moderation_terminal AS (
    SELECT m.* FROM moderation m WHERE m.moderation_status IN ('cleared','restricted')
  ), moderation_pending AS (
    SELECT m.* FROM moderation m WHERE m.moderation_status IN ('flagged','under_review')
  ), cases AS (
    SELECT d.dispute_id,d.status,l.incident_id,
      CASE WHEN l.incident_id IS NULL THEN false ELSE
        private.dispute_effective_report_classified_v1(
          d.dispute_id,l.incident_id) END AS report_classified
    FROM public.disputes d
    LEFT JOIN private.dispute_incident_links_v1 l ON l.dispute_id=d.dispute_id
    WHERE d.company_id=p_company_id
  ), incidents AS (
    SELECT c.incident_id,f.revision,f.outcome,
      EXISTS(SELECT 1 FROM private.dispute_appeals_v1 a
        WHERE a.incident_id=c.incident_id AND NOT EXISTS(
          SELECT 1 FROM private.dispute_appeal_reviews_v1 ar WHERE ar.appeal_id=a.appeal_id))
        AS pending_appeal,
      EXISTS(SELECT 1 FROM cases c2 WHERE c2.incident_id=c.incident_id
        AND (c2.status NOT IN ('resolved','rejected')
          OR c2.report_classified IS NOT TRUE)) AS incomplete
    FROM cases c
    LEFT JOIN LATERAL (
      SELECT fe.revision,fe.outcome FROM private.dispute_finding_events_v1 fe
      WHERE fe.incident_id=c.incident_id ORDER BY fe.revision DESC LIMIT 1
    ) f ON true
    WHERE c.incident_id IS NOT NULL
    GROUP BY c.incident_id,f.revision,f.outcome
  ), dispute_terminal AS (
    SELECT i.* FROM incidents i WHERE NOT i.pending_appeal AND NOT i.incomplete
      AND i.outcome IS NOT NULL AND i.outcome<>'inconclusive'
  ), moderation_refs AS (
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'job_id',m.job_id,'status',m.moderation_status,'updated_at',m.updated_at)
      ORDER BY m.job_id),'[]'::jsonb) AS value FROM moderation_terminal m
  ), dispute_refs AS (
    SELECT COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'incident_id',i.incident_id,'revision',i.revision,'outcome',i.outcome)
      ORDER BY i.incident_id),'[]'::jsonb) AS value FROM dispute_terminal i
  ), authoritative AS (
    SELECT pg_catalog.jsonb_build_object(
      'company_id',p_company_id,
      'verification_status',(SELECT c.verification_status FROM company c),
      'moderation_findings',(SELECT value FROM moderation_refs),
      'dispute_findings',(SELECT value FROM dispute_refs)) AS value
  )
  SELECT pg_catalog.jsonb_build_object(
    'evidence_version','company-trust-evidence-v1',
    'company_id',p_company_id,
    'company_exists',EXISTS(SELECT 1 FROM company),
    'verification_status',(SELECT c.verification_status FROM company c),
    'moderation_terminal_count',(SELECT pg_catalog.count(*) FROM moderation_terminal),
    'moderation_cleared_count',(SELECT pg_catalog.count(*) FROM moderation_terminal m
      WHERE m.moderation_status='cleared'),
    'moderation_restricted_count',(SELECT pg_catalog.count(*) FROM moderation_terminal m
      WHERE m.moderation_status='restricted'),
    'moderation_pending_count',(SELECT pg_catalog.count(*) FROM moderation_pending),
    'moderation_findings',(SELECT value FROM moderation_refs),
    'dispute_matured_incident_count',(SELECT pg_catalog.count(*) FROM dispute_terminal),
    'dispute_employer_fault_count',(SELECT pg_catalog.count(*) FROM dispute_terminal i
      WHERE i.outcome IN ('employer_at_fault','both_at_fault')),
    'dispute_pending_count',(SELECT pg_catalog.count(*) FROM incidents i
      WHERE i.pending_appeal OR i.incomplete OR i.outcome IS NULL OR i.outcome='inconclusive')
      +(SELECT pg_catalog.count(*) FROM cases c WHERE c.incident_id IS NULL),
    'dispute_findings',(SELECT value FROM dispute_refs),
    'authoritative_fingerprint',pg_catalog.md5((SELECT a.value::text FROM authoritative a)));
$function$;

CREATE FUNCTION private.calculate_company_internal_trust_v1(p_company_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_evidence jsonb; v_m_total bigint; v_m_clear bigint; v_m_pending bigint;
  v_d_total bigint; v_d_fault bigint; v_d_pending bigint;
  v_m numeric; v_d numeric; v_score numeric; v_state text;
BEGIN
  IF p_company_id IS NULL THEN
    RAISE EXCEPTION 'A Company is required.' USING ERRCODE='22023';
  END IF;
  v_evidence:=private.company_internal_trust_evidence_v1(p_company_id);
  IF (v_evidence->>'company_exists')::boolean IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501';
  END IF;
  v_m_total:=(v_evidence->>'moderation_terminal_count')::bigint;
  v_m_clear:=(v_evidence->>'moderation_cleared_count')::bigint;
  v_m_pending:=(v_evidence->>'moderation_pending_count')::bigint;
  v_d_total:=(v_evidence->>'dispute_matured_incident_count')::bigint;
  v_d_fault:=(v_evidence->>'dispute_employer_fault_count')::bigint;
  v_d_pending:=(v_evidence->>'dispute_pending_count')::bigint;

  v_m:=CASE WHEN v_m_total>0 THEN pg_catalog.round(100::numeric*v_m_clear/v_m_total,2) END;
  v_d:=CASE WHEN v_d_total>0 THEN pg_catalog.round(
    100::numeric*(v_d_total-v_d_fault)/v_d_total,2) END;
  v_state:=CASE
    WHEN v_evidence->>'verification_status' IS DISTINCT FROM 'verified'
      THEN 'verification_required'
    WHEN v_m IS NULL OR v_d IS NULL THEN 'insufficient_history'
    WHEN v_m_pending>0 OR v_d_pending>0 THEN 'reassessment_pending'
    ELSE 'available' END;
  IF v_state='available' THEN
    v_score:=pg_catalog.round(0.50*v_m+0.50*v_d,2);
  END IF;
  RETURN pg_catalog.jsonb_build_object(
    'contract_version','company-internal-trust-candidate-v1',
    'formula_version','company-trust-m-d-v1-candidate',
    'formula','0.50M + 0.50D','company_id',p_company_id,
    'state',v_state,'availability',CASE WHEN v_state='available' THEN 'available' ELSE 'unavailable' END,
    'trust_score',v_score,'provisional',true,'certification_state','provisional_not_certified',
    'factor_scores',pg_catalog.jsonb_build_object(
      'moderation',pg_catalog.jsonb_build_object('score',v_m,'denominator',v_m_total,
        'cleared_count',v_m_clear,'restricted_count',v_m_total-v_m_clear,
        'minimum_evidence',1,'pending_count',v_m_pending),
      'dispute',pg_catalog.jsonb_build_object('score',v_d,'denominator',v_d_total,
        'employer_fault_count',v_d_fault,'minimum_evidence',1,'pending_count',v_d_pending)),
    'evidence_fingerprint',v_evidence->>'authoritative_fingerprint',
    'evidence_findings',pg_catalog.jsonb_build_object(
      'moderation',v_evidence->'moderation_findings','dispute',v_evidence->'dispute_findings'));
END;
$function$;

CREATE FUNCTION private.company_internal_trust_assessment_state_v1(p_assessment_id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_assessment private.company_internal_trust_assessments_v1%ROWTYPE;
  v_current jsonb; v_calculation jsonb;
BEGIN
  SELECT * INTO v_assessment FROM private.company_internal_trust_assessments_v1 a
  WHERE a.assessment_id=p_assessment_id;
  IF NOT FOUND THEN RETURN 'invalidated'; END IF;
  v_current:=private.company_internal_trust_evidence_v1(v_assessment.company_id);
  v_calculation:=private.calculate_company_internal_trust_v1(v_assessment.company_id);
  IF v_calculation->>'state'='reassessment_pending'
    AND (v_current->'moderation_findings') @>
        COALESCE(v_assessment.evidence_findings->'moderation','[]'::jsonb)
    AND (v_current->'dispute_findings') @>
        COALESCE(v_assessment.evidence_findings->'dispute','[]'::jsonb) THEN
    RETURN 'reassessment_pending';
  END IF;
  IF v_assessment.evidence_fingerprint=v_current->>'authoritative_fingerprint' THEN
    RETURN 'valid';
  END IF;
  IF (v_current->'moderation_findings') @>
        COALESCE(v_assessment.evidence_findings->'moderation','[]'::jsonb)
    AND (v_current->'dispute_findings') @>
        COALESCE(v_assessment.evidence_findings->'dispute','[]'::jsonb)
    AND v_calculation->>'state' IN ('available','reassessment_pending') THEN
    RETURN 'reassessment_pending';
  END IF;
  RETURN 'invalidated';
END;
$function$;

CREATE FUNCTION public.assess_company_internal_trust_v1(p_company_id uuid,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_actor uuid:=auth.uid(); v_reason text:=NULLIF(pg_catalog.btrim(p_reason),'');
  v_result jsonb; v_id uuid; v_availability text;
BEGIN
  IF v_actor IS NULL OR p_company_id IS NULL OR v_reason IS NULL
    OR pg_catalog.char_length(v_reason)>2000 OR NOT EXISTS(
      SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
      WHERE u.user_id=v_actor AND u.role::text='administrator' AND u.status::text='active'
        AND ap.can_manage_admin_permissions) THEN
    RAISE EXCEPTION 'Only an active Superadmin may record a reviewed Company Trust assessment.'
      USING ERRCODE='42501';
  END IF;
  IF EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=p_company_id
      AND c.created_by IS NOT DISTINCT FROM v_actor)
    OR EXISTS(SELECT 1 FROM public.company_memberships m
      WHERE m.company_id=p_company_id AND m.user_id=v_actor) THEN
    RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501';
  END IF;
  PERFORM c.company_id FROM public.companies c WHERE c.company_id=p_company_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company Trust target is unavailable.' USING ERRCODE='42501'; END IF;
  v_result:=private.calculate_company_internal_trust_v1(p_company_id);
  IF v_result->>'state' NOT IN (
      'available','insufficient_history','verification_required') THEN
    RAISE EXCEPTION 'Company Trust evidence is pending authoritative review.' USING ERRCODE='55000';
  END IF;
  v_availability:=CASE WHEN v_result->>'state'='available'
    THEN 'available' ELSE 'unavailable' END;
  INSERT INTO private.company_internal_trust_assessments_v1(
    company_id,availability,trust_score,factor_scores,evidence_findings,
    evidence_fingerprint,formula_version,evidence_version,assessed_by,assessment_reason)
  VALUES(p_company_id,v_availability,(v_result->>'trust_score')::numeric,
    v_result->'factor_scores',v_result->'evidence_findings',v_result->>'evidence_fingerprint',
    v_result->>'formula_version','company-trust-evidence-v1',v_actor,v_reason)
  ON CONFLICT(company_id,evidence_fingerprint,formula_version) DO NOTHING
  RETURNING assessment_id INTO v_id;
  IF v_id IS NULL THEN
    SELECT a.assessment_id INTO v_id
    FROM private.company_internal_trust_assessments_v1 a
    WHERE a.company_id=p_company_id
      AND a.evidence_fingerprint=v_result->>'evidence_fingerprint'
      AND a.formula_version=v_result->>'formula_version';
  END IF;
  RETURN v_id;
END;
$function$;

CREATE FUNCTION public.get_admin_company_internal_trust_v1(p_company_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_actor uuid:=auth.uid(); v_latest private.company_internal_trust_assessments_v1%ROWTYPE;
  v_unavailable private.company_internal_trust_assessments_v1%ROWTYPE;
  v_state text; v_candidate jsonb;
BEGIN
  IF v_actor IS NULL OR p_company_id IS NULL OR NOT EXISTS(
      SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
      WHERE u.user_id=v_actor AND u.role::text='administrator' AND u.status::text='active'
        AND (ap.can_manage_admin_permissions OR ap.can_view_internal_trust_scores))
    OR EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=p_company_id
      AND c.created_by IS NOT DISTINCT FROM v_actor)
    OR EXISTS(SELECT 1 FROM public.company_memberships m
      WHERE m.company_id=p_company_id AND m.user_id=v_actor) THEN
    RAISE EXCEPTION 'Company Internal Trust is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=p_company_id) THEN
    RAISE EXCEPTION 'Company Internal Trust target is unavailable.' USING ERRCODE='42501';
  END IF;
  v_candidate:=private.calculate_company_internal_trust_v1(p_company_id);
  SELECT * INTO v_latest FROM private.company_internal_trust_assessments_v1 a
  WHERE a.company_id=p_company_id AND a.availability='available'
  ORDER BY a.assessed_at DESC,a.assessment_id DESC LIMIT 1;
  IF NOT FOUND THEN
    SELECT * INTO v_unavailable
    FROM private.company_internal_trust_assessments_v1 a
    WHERE a.company_id=p_company_id AND a.availability='unavailable'
    ORDER BY a.assessed_at DESC,a.assessment_id DESC LIMIT 1;
    RETURN pg_catalog.jsonb_build_object(
      'contract_version','admin-company-internal-trust-read-v1','company_id',p_company_id,
      'state',CASE WHEN v_unavailable.assessment_id IS NULL THEN 'never_assessed'
        WHEN v_candidate->>'state' IN ('insufficient_history','verification_required')
          THEN v_candidate->>'state'
        ELSE 'never_assessed' END,
      'availability','unavailable','trust_score',NULL,
      'factor_scores',v_candidate->'factor_scores',
      'assessment_id',v_unavailable.assessment_id,
      'assessed_at',v_unavailable.assessed_at,'provisional',true,
      'certification_state','provisional_not_certified');
  END IF;
  v_state:=private.company_internal_trust_assessment_state_v1(v_latest.assessment_id);
  RETURN pg_catalog.jsonb_build_object(
    'contract_version','admin-company-internal-trust-read-v1','company_id',p_company_id,
    'state',v_state,
    'availability',CASE WHEN v_state IN ('valid','reassessment_pending')
      AND v_latest.availability='available' THEN 'available' ELSE 'unavailable' END,
    'trust_score',CASE WHEN v_state IN ('valid','reassessment_pending')
      THEN v_latest.trust_score ELSE NULL END,
    'factor_scores',v_latest.factor_scores,'assessment_id',v_latest.assessment_id,
    'assessed_at',v_latest.assessed_at,'provisional',true,
    'certification_state','provisional_not_certified');
END;
$function$;

CREATE FUNCTION public.list_admin_company_internal_trust_history_v1(
  p_company_id uuid,p_limit integer DEFAULT 21,p_offset integer DEFAULT 0)
RETURNS TABLE(assessment_id uuid,trust_score numeric,availability text,
  assessment_state text,factor_scores jsonb,formula_version text,
  evidence_fingerprint text,assessment_reason text,assessed_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 101 OR p_offset IS NULL OR p_offset<0 THEN
    RAISE EXCEPTION 'Invalid Company Trust history page.' USING ERRCODE='22023';
  END IF;
  PERFORM public.get_admin_company_internal_trust_v1(p_company_id);
  RETURN QUERY SELECT a.assessment_id,a.trust_score,a.availability,
    private.company_internal_trust_assessment_state_v1(a.assessment_id),
    a.factor_scores,a.formula_version,a.evidence_fingerprint,a.assessment_reason,a.assessed_at
  FROM private.company_internal_trust_assessments_v1 a WHERE a.company_id=p_company_id
  ORDER BY a.assessed_at DESC,a.assessment_id DESC LIMIT p_limit OFFSET p_offset;
END;
$function$;

ALTER FUNCTION private.prevent_company_internal_trust_history_mutation_v1() OWNER TO postgres;
ALTER FUNCTION private.company_internal_trust_evidence_v1(uuid) OWNER TO postgres;
ALTER FUNCTION private.calculate_company_internal_trust_v1(uuid) OWNER TO postgres;
ALTER FUNCTION private.company_internal_trust_assessment_state_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.assess_company_internal_trust_v1(uuid,text) OWNER TO postgres;
ALTER FUNCTION public.get_admin_company_internal_trust_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.list_admin_company_internal_trust_history_v1(uuid,integer,integer) OWNER TO postgres;

REVOKE ALL ON FUNCTION private.prevent_company_internal_trust_history_mutation_v1(),
  private.company_internal_trust_evidence_v1(uuid),
  private.calculate_company_internal_trust_v1(uuid),
  private.company_internal_trust_assessment_state_v1(uuid),
  public.assess_company_internal_trust_v1(uuid,text),
  public.get_admin_company_internal_trust_v1(uuid),
  public.list_admin_company_internal_trust_history_v1(uuid,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.assess_company_internal_trust_v1(uuid,text),
  public.get_admin_company_internal_trust_v1(uuid),
  public.list_admin_company_internal_trust_history_v1(uuid,integer,integer)
  TO authenticated;

DO $postinstall$
BEGIN
  IF (SELECT c.relrowsecurity FROM pg_catalog.pg_class c
      WHERE c.oid='private.company_internal_trust_assessments_v1'::pg_catalog.regclass) IS NOT TRUE
    OR pg_catalog.has_table_privilege('anon','private.company_internal_trust_assessments_v1','SELECT,INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('authenticated','private.company_internal_trust_assessments_v1','SELECT,INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('service_role','private.company_internal_trust_assessments_v1','SELECT,INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'Company Trust assessment storage security differs.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t
    WHERE t.tgrelid='private.company_internal_trust_assessments_v1'::pg_catalog.regclass
      AND t.tgname='company_internal_trust_assessment_immutable_v1' AND t.tgenabled='O')
    OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t
    WHERE t.tgrelid='private.company_internal_trust_assessments_v1'::pg_catalog.regclass
      AND t.tgname='company_internal_trust_assessment_no_truncate_v1' AND t.tgenabled='O') THEN
    RAISE EXCEPTION 'Company Trust append-only guards differ.';
  END IF;
END;
$postinstall$;

NOTIFY pgrst,'reload schema';
COMMIT;
