-- Manual deployment candidate. Install after the reviewed V1 and V2 shadow baselines.
-- Requires Supabase Cron to be enabled. V2 remains shadow-only. Stage 4 is separate.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $preflight$
DECLARE
  journal regclass;
  reserved_reason_exists boolean;
BEGIN
  IF current_user<>'postgres' OR pg_catalog.to_regclass('cron.job') IS NULL
    OR pg_catalog.to_regprocedure('cron.schedule(text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'Install from the postgres role with Supabase Cron enabled.';
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname='jobmate-company-trust-automatic-v1') THEN
    RAISE EXCEPTION 'The Company Trust automatic job already exists.';
  END IF;
  IF pg_catalog.to_regprocedure('private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'Reputation eligibility must remain inactive for this shadow candidate.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_namespace n WHERE n.nspname='private'
      AND n.nspowner='postgres'::regrole)
    OR EXISTS (SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) client(role_name)
      WHERE pg_catalog.has_schema_privilege(client.role_name,'private','CREATE')) THEN
    RAISE EXCEPTION 'Reviewed private schema owner and CREATE restrictions are required.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM (VALUES
      ('private.calculate_company_internal_trust_v1(uuid)','354df215941153552c592dbf34bdd4e6'),
      ('private.company_internal_trust_evidence_v1(uuid)','689a3f4a128ba2cb4a61f4dd78869409'),
      ('private.calculate_company_internal_trust_v2(uuid)','bd87be17ebce2fbc476c660348933e62'),
      ('private.company_internal_trust_evidence_v2(uuid)','29302f6fe2902cbc65f6058f9f76b481'),
      ('private.company_internal_trust_dispute_fingerprint_v2(uuid)','d4e8e3750bab053e17e6d1f13b449bcc'),
      ('private.dispute_effective_report_classified_v1(uuid,uuid)','20862d8c3d820b24e3ebf440cb6c4369'),
      ('private.prevent_company_internal_trust_history_mutation_v1()','ef068173e0efbd6ebdf01dba7cb158ae')
    ) e(signature,body_md5)
    LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
    WHERE pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')) IS DISTINCT FROM e.body_md5
      OR p.proowner<>'postgres'::regrole OR NOT p.prosecdef
      OR p.proconfig IS DISTINCT FROM ARRAY['search_path=""']
      OR pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
  ) THEN RAISE EXCEPTION 'Reviewed Company Trust calculator or evidence contract differs.'; END IF;
  IF EXISTS (
    SELECT 1 FROM (VALUES
      ('public.assess_company_internal_trust_v1(uuid,text)','1b2fd89d9dfb0b1ebde889987a3495a3'),
      ('public.assess_company_internal_trust_v2(uuid,text)','2e65580811caefe4bdbd656fa419b679'),
      ('public.get_admin_company_internal_trust_v1(uuid)','061213dc27304af94e7dfec5d330ab4c'),
      ('public.get_admin_company_internal_trust_v2(uuid)','b2a7ade89ab83a697ac90cc2acbd368a'),
      ('public.list_admin_company_internal_trust_history_v1(uuid,integer,integer)','f5f514fa9037a1d47360104e3595bcf3'),
      ('public.list_admin_company_internal_trust_history_v2(uuid,integer,integer)','23911602e21460634d53d877381a60ec')
    ) e(signature,body_md5)
    LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
    WHERE pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')) IS DISTINCT FROM e.body_md5
      OR p.proowner<>'postgres'::regrole OR NOT p.prosecdef
      OR p.proconfig IS DISTINCT FROM ARRAY['search_path=""']
      OR NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
  ) THEN RAISE EXCEPTION 'Reviewed Company Trust RPC contract differs.'; END IF;

  FOREACH journal IN ARRAY ARRAY[
    pg_catalog.to_regclass('private.company_internal_trust_assessments_v1'),
    pg_catalog.to_regclass('private.company_internal_trust_assessments_v2')
  ] LOOP
    IF journal IS NULL OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_class c WHERE c.oid=journal
        AND c.relowner='postgres'::regrole AND c.relrowsecurity
    ) OR EXISTS (
      SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) client(role_name)
      WHERE pg_catalog.has_table_privilege(client.role_name,journal,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
        OR pg_catalog.has_any_column_privilege(client.role_name,journal,
        'SELECT,INSERT,UPDATE,REFERENCES')
    ) OR (
      SELECT pg_catalog.count(DISTINCT t.tgtype) FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid=journal AND t.tgenabled IN ('O','A')
        AND t.tgfoid='private.prevent_company_internal_trust_history_mutation_v1()'::regprocedure
        AND t.tgtype IN (27,34)
    )<>2 OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint c WHERE c.conrelid=journal AND c.contype='u'
        AND pg_catalog.pg_get_constraintdef(c.oid)='UNIQUE (company_id, evidence_fingerprint, formula_version)'
    ) THEN
      RAISE EXCEPTION 'Reviewed private append-only Company Trust journals are required.';
    END IF;
    EXECUTE pg_catalog.format(
      'SELECT EXISTS(SELECT 1 FROM %s WHERE assessment_reason=$1)',journal)
      INTO reserved_reason_exists USING '[JobMate system] Evidence reassessment v1';
    IF reserved_reason_exists THEN
      RAISE EXCEPTION 'A historical assessment already uses the reserved system reason.';
    END IF;
  END LOOP;
END;
$preflight$;

-- Existing manual writers keep the same INSERTs, authenticated actor and audit reason.
-- The reserved reason carries the source through the existing history RPC shape.
ALTER TABLE private.company_internal_trust_assessments_v1
  ALTER COLUMN assessed_by DROP NOT NULL,
  ADD COLUMN assessment_source text NOT NULL DEFAULT 'administrator',
  ADD COLUMN assessment_event_sources text[] NOT NULL DEFAULT ARRAY[]::text[],
  ADD CONSTRAINT company_trust_assessment_source_v1 CHECK (
    (assessment_source='administrator' AND assessed_by IS NOT NULL
      AND assessment_reason<>'[JobMate system] Evidence reassessment v1'
      AND pg_catalog.cardinality(assessment_event_sources)=0)
    OR (assessment_source='system' AND assessed_by IS NULL
      AND assessment_reason='[JobMate system] Evidence reassessment v1'
      AND pg_catalog.cardinality(assessment_event_sources)>0));
ALTER TABLE private.company_internal_trust_assessments_v2
  ALTER COLUMN assessed_by DROP NOT NULL,
  ADD COLUMN assessment_source text NOT NULL DEFAULT 'administrator',
  ADD COLUMN assessment_event_sources text[] NOT NULL DEFAULT ARRAY[]::text[],
  ADD CONSTRAINT company_trust_assessment_source_v2 CHECK (
    (assessment_source='administrator' AND assessed_by IS NOT NULL
      AND assessment_reason<>'[JobMate system] Evidence reassessment v1'
      AND pg_catalog.cardinality(assessment_event_sources)=0)
    OR (assessment_source='system' AND assessed_by IS NULL
      AND assessment_reason='[JobMate system] Evidence reassessment v1'
      AND pg_catalog.cardinality(assessment_event_sources)>0));

CREATE TABLE private.company_trust_reassessment_queue_v1 (
  company_id uuid PRIMARY KEY,
  change_token uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
  event_sources text[] NOT NULL,
  due_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  last_error_code text
);
CREATE INDEX company_trust_reassessment_due_v1
  ON private.company_trust_reassessment_queue_v1(due_at,company_id);
ALTER TABLE private.company_trust_reassessment_queue_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.company_trust_reassessment_queue_v1
  FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.enqueue_company_trust_reassessment_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  snapshots jsonb[] := ARRAY[]::jsonb[];
  snapshot jsonb;
  company_ids uuid[] := ARRAY[]::uuid[];
  affected_company uuid;
  scope text := TG_ARGV[0];
  event_source text := TG_TABLE_SCHEMA||'.'||TG_TABLE_NAME;
BEGIN
  IF TG_OP='UPDATE' AND pg_catalog.to_jsonb(OLD)=pg_catalog.to_jsonb(NEW) THEN RETURN NULL; END IF;
  IF TG_OP<>'INSERT' THEN snapshots:=pg_catalog.array_append(snapshots,pg_catalog.to_jsonb(OLD)); END IF;
  IF TG_OP<>'DELETE' THEN snapshots:=pg_catalog.array_append(snapshots,pg_catalog.to_jsonb(NEW)); END IF;
  FOREACH snapshot IN ARRAY snapshots LOOP
    IF scope='company' THEN
      company_ids:=pg_catalog.array_append(company_ids,(snapshot->>'company_id')::uuid);
    ELSE
      company_ids:=company_ids||ARRAY(
        SELECT j.company_id FROM public.job_postings j
        WHERE scope='job' AND j.job_id=(snapshot->>'job_id')::uuid
        UNION
        SELECT j.company_id FROM public.job_applications a
        JOIN public.job_postings j ON j.job_id=a.job_id
        WHERE scope='closure' AND a.application_id=(snapshot->>'application_id')::uuid
        UNION
        SELECT d.company_id FROM public.disputes d
        WHERE scope='report' AND d.dispute_id=(snapshot->>'dispute_id')::uuid
        UNION
        SELECT d.company_id FROM private.dispute_incident_links_v1 l
        JOIN public.disputes d ON d.dispute_id=l.dispute_id
        WHERE (scope='incident' AND l.incident_id=(snapshot->>'incident_id')::uuid)
          OR (scope='appeal_review' AND l.incident_id=(SELECT a.incident_id
            FROM private.dispute_appeals_v1 a WHERE a.appeal_id=(snapshot->>'appeal_id')::uuid))
        UNION
        SELECT d.company_id FROM public.disputes d
        WHERE scope='assignment' AND d.assignment_id=(snapshot->>'assignment_id')::uuid
        UNION
        SELECT d.company_id FROM private.dispute_incidents_v1 i
        JOIN private.dispute_incident_links_v1 l ON l.incident_id=i.incident_id
        JOIN public.disputes d ON d.dispute_id=l.dispute_id
        WHERE scope='assignment' AND i.assignment_id=(snapshot->>'assignment_id')::uuid
      );
    END IF;
  END LOOP;
  FOR affected_company IN SELECT DISTINCT id FROM pg_catalog.unnest(company_ids) AS ids(id)
    WHERE id IS NOT NULL ORDER BY id
  LOOP
    INSERT INTO private.company_trust_reassessment_queue_v1 AS q(company_id,event_sources,due_at)
    VALUES (affected_company,ARRAY[event_source],pg_catalog.clock_timestamp()+interval '30 seconds')
    ON CONFLICT(company_id) DO UPDATE SET
      change_token=EXCLUDED.change_token,
      event_sources=CASE WHEN event_source=ANY(q.event_sources) THEN q.event_sources
        ELSE pg_catalog.array_append(q.event_sources,event_source) END,
      due_at=LEAST(q.due_at,EXCLUDED.due_at),last_error_code=NULL;
  END LOOP;
  RETURN NULL;
END;
$function$;

CREATE FUNCTION private.process_company_trust_reassessment_queue_v1()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' SET lock_timeout TO '1s'
AS $function$
DECLARE
  pending private.company_trust_reassessment_queue_v1%ROWTYPE;
  v integer;
  result jsonb;
BEGIN
  FOR pending IN SELECT * FROM private.company_trust_reassessment_queue_v1 q
    WHERE q.due_at<=pg_catalog.statement_timestamp()
    ORDER BY q.due_at,q.company_id LIMIT 8
  LOOP
    BEGIN
      IF EXISTS (SELECT 1 FROM public.companies c WHERE c.company_id=pending.company_id) THEN
        FOR v IN 1..2 LOOP
          result:=CASE v WHEN 1 THEN private.calculate_company_internal_trust_v1(pending.company_id)
            ELSE private.calculate_company_internal_trust_v2(pending.company_id) END;
          -- Match the existing authorized fallback writer's admissible states.
          IF (v=1 AND result->>'state' IN ('available','insufficient_history','verification_required'))
            OR (v=2 AND result->>'state' IN ('available','verification_required',
                'insufficient_moderation_evidence','moderation_coverage_incomplete',
                'insufficient_matured_engagements','dispute_coverage_incomplete')) THEN
            EXECUTE pg_catalog.format(
              'INSERT INTO private.company_internal_trust_assessments_v%s (
                company_id,availability,trust_score,factor_scores,evidence_findings,
                evidence_fingerprint,formula_version,evidence_version,assessment_reason,
                assessment_source,assessment_event_sources)
               VALUES ($1,$2->>''availability'',($2->>''trust_score'')::numeric,
                 $2->''factor_scores'',$2->''evidence_findings'',$2->>''evidence_fingerprint'',
                 $2->>''formula_version'',$3,''[JobMate system] Evidence reassessment v1'',''system'',$4)
               ON CONFLICT(company_id,evidence_fingerprint,formula_version) DO NOTHING',v)
              USING pending.company_id,result,'company-trust-evidence-v'||v,pending.event_sources;
          END IF;
        END LOOP;
      END IF;
      -- Keep any newer notification committed during this calculation.
      DELETE FROM private.company_trust_reassessment_queue_v1 q
      WHERE q.company_id=pending.company_id AND q.change_token=pending.change_token;
    EXCEPTION
      WHEN lock_not_available OR deadlock_detected THEN
        -- Leave the event queued when a concurrent business write owns it.
        NULL;
      WHEN OTHERS THEN
        UPDATE private.company_trust_reassessment_queue_v1 q
        SET last_error_code=SQLSTATE,due_at=pg_catalog.clock_timestamp()+interval '5 minutes'
        WHERE q.company_id=pending.company_id AND q.change_token=pending.change_token;
    END;
  END LOOP;
END;
$function$;

REVOKE ALL ON FUNCTION private.enqueue_company_trust_reassessment_v1(),
  private.process_company_trust_reassessment_queue_v1() FROM PUBLIC,anon,authenticated,service_role;

CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF verification_status OR DELETE
  ON public.companies FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('company');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF company_id,status,job_id OR DELETE
  ON public.job_postings FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('company');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF job_id,moderation_status,updated_at OR DELETE
  ON public.job_moderation_state FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('job');
CREATE TRIGGER company_trust_reassessment_v1 AFTER UPDATE OF application_id,job_id,applicant_id
  ON public.job_applications FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('job');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF application_id,closed_at OR DELETE
  ON public.job_engagement_closures FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('closure');
CREATE TRIGGER company_trust_reassessment_v1 AFTER UPDATE OF assignment_id,application_id
  ON public.work_assignments FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('assignment');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF status,application_id,assignment_id,company_id,worker_id,created_at OR DELETE
  ON public.disputes FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('company');
CREATE TRIGGER company_trust_reassessment_v1 AFTER UPDATE OF company_id,worker_id,application_id,assignment_id
  ON private.dispute_incidents_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('incident');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OR DELETE
  ON private.dispute_incident_links_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('report');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OR DELETE
  ON private.dispute_report_decisions_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('report');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OR DELETE
  ON private.dispute_correction_reviews_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('report');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF incident_id,revision,outcome,decided_at OR DELETE
  ON private.dispute_finding_events_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('incident');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF incident_id,dispute_id,appeal_id,requested_at OR DELETE
  ON private.dispute_appeals_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('incident');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OF appeal_id,review_action,replacement_outcome,reviewed_at OR DELETE
  ON private.dispute_appeal_reviews_v1 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('appeal_review');
CREATE TRIGGER company_trust_reassessment_v1 AFTER INSERT OR UPDATE OR DELETE
  ON private.company_internal_trust_dispute_coverage_v2 FOR EACH ROW EXECUTE FUNCTION private.enqueue_company_trust_reassessment_v1('company');

-- One-time initial queue. No existing assessment or evidence rows are rewritten.
INSERT INTO private.company_trust_reassessment_queue_v1(company_id,event_sources)
SELECT c.company_id,ARRAY['initialization'] FROM public.companies c
WHERE c.verification_status::text='verified' OR EXISTS (
  SELECT 1 FROM private.company_internal_trust_assessments_v1 a WHERE a.company_id=c.company_id
) OR EXISTS (
  SELECT 1 FROM private.company_internal_trust_assessments_v2 a WHERE a.company_id=c.company_id
);

SELECT cron.schedule('jobmate-company-trust-automatic-v1','*/2 * * * *',
  'SELECT private.process_company_trust_reassessment_queue_v1()');

DO $postinstall$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) g
    WHERE p.oid IN ('private.enqueue_company_trust_reassessment_v1()'::regprocedure,
      'private.process_company_trust_reassessment_queue_v1()'::regprocedure)
      AND g.grantee<>p.proowner
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c
    CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(c.relacl,pg_catalog.acldefault('r',c.relowner))) g
    WHERE c.oid='private.company_trust_reassessment_queue_v1'::regclass AND g.grantee<>c.relowner
  ) OR NOT EXISTS (
    SELECT 1 FROM cron.job WHERE jobname='jobmate-company-trust-automatic-v1'
      AND active AND username='postgres' AND database=current_database()
      AND command='SELECT private.process_company_trust_reassessment_queue_v1()'
  ) THEN RAISE EXCEPTION 'Company Trust job or private access postcheck failed.'; END IF;
END;
$postinstall$;
COMMIT;
