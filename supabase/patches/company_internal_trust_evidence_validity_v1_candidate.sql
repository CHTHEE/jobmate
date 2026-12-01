-- Incremental repair for the deployed Company Trust V2 shadow baseline.
-- Apply once before Stage 4. Existing assessment rows and coverage are immutable.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $patch$
DECLARE
  spec record;
  routine record;
  definition text;
  old_fragment text;
  new_fragment text;
  match_count integer;
BEGIN
  IF current_user<>'postgres' OR pg_catalog.to_regprocedure(
    'private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'Apply the Company Trust evidence repair as postgres before Stage 4.';
  END IF;

  FOR spec IN SELECT * FROM (VALUES
    ('private.company_internal_trust_evidence_v2(uuid)','sql','jsonb',
      '29302f6fe2902cbc65f6058f9f76b481','ce4999268911b44d826ab2c9bfeeff8c',
$old_evidence$  ), mapped_cases AS (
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
          DISTINCT c.incident_engagement_id),NULL))[1] END AS application_id,$old_evidence$,
$new_evidence$  ), mapped_cases AS (
    SELECT c.*,
      CASE WHEN c.dispute_assignment_id IS NULL THEN c.dispute_application_id
        WHEN c.dispute_application_id IS NULL
          OR c.dispute_application_id=c.dispute_assignment_application_id
        THEN c.dispute_assignment_application_id END AS dispute_engagement_id,
      CASE WHEN c.incident_assignment_id IS NULL THEN c.incident_application_id
        WHEN c.incident_application_id IS NULL
          OR c.incident_application_id=c.incident_assignment_application_id
        THEN c.incident_assignment_application_id END AS incident_engagement_id
    FROM cases c
  ), incidents AS (
    SELECT c.incident_id,
      CASE WHEN pg_catalog.count(DISTINCT c.incident_engagement_id)=1
        AND pg_catalog.bool_and(
          c.dispute_engagement_id IS NOT NULL
          AND c.dispute_engagement_id IS NOT DISTINCT FROM c.incident_engagement_id
          AND c.dispute_application_id IS NOT DISTINCT FROM c.incident_application_id
          AND c.dispute_assignment_id IS NOT DISTINCT FROM c.incident_assignment_id
          AND (c.incident_company_id=p_company_id) IS TRUE
          AND (c.worker_id=c.incident_worker_id) IS TRUE)
        THEN (pg_catalog.array_remove(pg_catalog.array_agg(
          DISTINCT c.incident_engagement_id),NULL))[1] END AS application_id,$new_evidence$),
    ('private.company_internal_trust_assessment_state_v2(uuid)','plpgsql','text',
      '98ab889cc36b44a3cc5674cbf6c6b2a7','1c88e76a361cd1efa4696cedb1fed0c2',
$old_state$  current_result:=private.calculate_company_internal_trust_v2(a.company_id);
  IF a.evidence_fingerprint=current_result->>'evidence_fingerprint' THEN$old_state$,
$new_state$  current_result:=private.calculate_company_internal_trust_v2(a.company_id);
  IF current_result->>'state'='verification_required' THEN
    -- A current unavailable snapshot can still match; old scores cannot.
    RETURN CASE WHEN a.availability='unavailable'
      AND a.evidence_fingerprint=current_result->>'evidence_fingerprint'
      THEN 'valid' ELSE 'invalidated' END;
  END IF;
  IF a.evidence_fingerprint=current_result->>'evidence_fingerprint' THEN$new_state$)
  ) AS target(signature,language,result_type,old_md5,new_md5,old_text,new_text)
  LOOP
    SELECT p.oid,p.proacl,pg_catalog.replace(p.prosrc,E'\r\n',E'\n') AS body INTO routine
    FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_language l ON l.oid=p.prolang
    WHERE p.oid=pg_catalog.to_regprocedure(spec.signature)
      AND p.proowner='postgres'::regrole AND p.prosecdef AND p.provolatile='s'
      AND p.proconfig=ARRAY['search_path=""'] AND l.lanname=spec.language
      AND p.prorettype=pg_catalog.to_regtype(spec.result_type) AND NOT p.proretset
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
        COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) acl
        WHERE acl.grantee<>p.proowner OR acl.grantor<>p.proowner)
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE');
    IF NOT FOUND OR pg_catalog.md5(routine.body) IS DISTINCT FROM spec.old_md5 THEN
      RAISE EXCEPTION 'Installed Company Trust dependency differs: %.',spec.signature;
    END IF;

    definition:=pg_catalog.replace(pg_catalog.pg_get_functiondef(routine.oid),E'\r\n',E'\n');
    old_fragment:=pg_catalog.replace(spec.old_text,E'\r\n',E'\n');
    new_fragment:=pg_catalog.replace(spec.new_text,E'\r\n',E'\n');
    match_count:=(pg_catalog.length(definition)-pg_catalog.length(
      pg_catalog.replace(definition,old_fragment,'')))/pg_catalog.length(old_fragment);
    IF match_count<>1 THEN RAISE EXCEPTION 'Expected one reviewed fragment in %.',spec.signature; END IF;
    IF pg_catalog.md5(pg_catalog.replace(routine.body,old_fragment,new_fragment))
        IS DISTINCT FROM spec.new_md5 THEN
      RAISE EXCEPTION 'Proposed Company Trust body differs: %.',spec.signature;
    END IF;
    EXECUTE pg_catalog.replace(definition,old_fragment,new_fragment);

    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=routine.oid
      AND p.proowner='postgres'::regrole AND p.prosecdef AND p.provolatile='s'
      AND p.proconfig=ARRAY['search_path=""'] AND p.proacl IS NOT DISTINCT FROM routine.proacl
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=spec.new_md5) THEN
      RAISE EXCEPTION 'Company Trust repair postcheck failed: %.',spec.signature;
    END IF;
  END LOOP;
END;
$patch$;

COMMIT;
