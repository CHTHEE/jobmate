-- DISPOSABLE ISOLATED DATABASE ONLY. Synthetic fixtures always roll back.
-- Enable the local guard only for a disposable database with an empty queue.
-- Direct inserts construct evidence fixtures; they do not test write authorization.
DO $test$
DECLARE
  isolated_fixture_approved constant boolean:=false;
  employer_id uuid:=pg_catalog.gen_random_uuid();
  reviewer_id uuid:=pg_catalog.gen_random_uuid();
  workers uuid[]:=ARRAY[pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()];
  applications uuid[]:=ARRAY[pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid(),pg_catalog.gen_random_uuid()];
  company uuid:=pg_catalog.gen_random_uuid();
  job uuid:=pg_catalog.gen_random_uuid();
  shift_a uuid:=pg_catalog.gen_random_uuid();
  shift_b uuid:=pg_catalog.gen_random_uuid();
  report uuid:=pg_catalog.gen_random_uuid();
  incident uuid:=pg_catalog.gen_random_uuid();
  shift_start timestamptz:=(pg_catalog.date_trunc('day',
    pg_catalog.clock_timestamp() AT TIME ZONE 'Asia/Kuala_Lumpur')+interval '1 day 9 hours')
    AT TIME ZONE 'Asia/Kuala_Lumpur';
  evidence jsonb;
  score jsonb;
  original_fingerprint text;
  assessment uuid;
  revoked_assessment uuid;
BEGIN
  IF NOT isolated_fixture_approved OR current_user<>'postgres' THEN
    RAISE EXCEPTION 'Company Trust regression requires explicit isolated-database approval.';
  END IF;
  IF EXISTS(SELECT 1 FROM private.company_trust_reassessment_queue_v1) OR
    pg_catalog.to_regprocedure('private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'Use a disposable shadow baseline with an empty queue.';
  END IF;
  IF (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.company_internal_trust_assessment_state_v2(uuid)'))
      IS DISTINCT FROM '1c88e76a361cd1efa4696cedb1fed0c2' THEN
    RAISE EXCEPTION 'Install the evidence-validity repair in the isolated database first.';
  END IF;

  BEGIN
    INSERT INTO auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,
      raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    SELECT u.id,'authenticated','authenticated','trust-validity-'||u.id||'@example.invalid','',
      pg_catalog.clock_timestamp(),'{}'::jsonb,
      pg_catalog.jsonb_build_object('name','Synthetic Company Trust','requested_role',u.requested_role),
      pg_catalog.clock_timestamp(),pg_catalog.clock_timestamp()
    FROM (VALUES (employer_id,'employer'),(reviewer_id,'job_seeker'),
      (workers[1],'job_seeker'),(workers[2],'job_seeker'),(workers[3],'job_seeker')) u(id,requested_role);
    UPDATE public.users SET status='active' WHERE user_id IN (employer_id,reviewer_id) OR user_id=ANY(workers);
    UPDATE public.users SET role='administrator' WHERE user_id=reviewer_id;

    INSERT INTO public.companies(company_id,company_name,company_description,industry,location,verification_status,created_by)
    VALUES (company,'Trust validity '||company,'Rollback fixture','Testing','Kuala Lumpur','verified',employer_id);
    INSERT INTO public.company_memberships(user_id,company_id,member_role)
    VALUES (employer_id,company,'owner') ON CONFLICT DO NOTHING;
    INSERT INTO public.job_postings(job_id,company_id,created_by,title,employment_type,
      work_arrangement,location,role_overview,status)
    VALUES (job,company,employer_id,'Synthetic Trust Job','part_time','on_site','Kuala Lumpur','Rollback fixture','published');
    INSERT INTO public.job_moderation_state(job_id,moderation_status,updated_by)
    VALUES (job,'cleared',reviewer_id);
    FOR i IN 1..3 LOOP
      INSERT INTO public.job_applications(application_id,job_id,applicant_id,status)
      VALUES (applications[i],job,workers[i],'hired');
    END LOOP;
    INSERT INTO public.work_assignments(assignment_id,application_id,job_id,worker_id,company_id,
      scheduled_start,scheduled_end,workplace_location,created_by)
    VALUES (shift_a,applications[1],job,workers[1],company,shift_start,shift_start+interval '1 hour','Fixture',employer_id),
      (shift_b,applications[1],job,workers[1],company,shift_start+interval '2 hours',shift_start+interval '3 hours','Fixture',employer_id);

    -- Historical terminal report with matching shift identity.
    INSERT INTO public.disputes(dispute_id,category,assignment_id,company_id,worker_id,submitted_by,description,status)
    VALUES (report,'work',shift_a,company,workers[1],workers[1],'Synthetic resolved report','resolved');
    INSERT INTO private.dispute_incidents_v1(incident_id,category,assignment_id,worker_id,company_id,created_by)
    VALUES (incident,'work',shift_a,workers[1],company,reviewer_id);
    INSERT INTO private.dispute_incident_links_v1(dispute_id,incident_id,linked_by)
    VALUES (report,incident,reviewer_id);
    INSERT INTO private.dispute_report_decisions_v1(dispute_id,incident_id,outcome,decided_by,reason)
    VALUES (report,incident,'no_violation',reviewer_id,'Synthetic decision');
    INSERT INTO private.dispute_finding_events_v1(incident_id,dispute_id,revision,outcome,decided_by,reason)
    VALUES (incident,report,1,'no_violation',reviewer_id,'Synthetic finding');
    INSERT INTO public.job_engagement_closures(application_id,closed_by,closure_reason)
    SELECT a,employer_id,'Synthetic closed engagement' FROM pg_catalog.unnest(applications) a;
    INSERT INTO private.company_internal_trust_dispute_coverage_v2(company_id,evidence_fingerprint,attested_by,attestation_reason)
    VALUES (company,private.company_internal_trust_dispute_fingerprint_v2(company),reviewer_id,'Synthetic reviewed coverage');

    score:=private.calculate_company_internal_trust_v2(company);
    original_fingerprint:=score->>'evidence_fingerprint';
    IF score->>'state' IS DISTINCT FROM 'available' OR (score->>'trust_score')::numeric IS DISTINCT FROM 100
      OR score#>>'{factor_scores,dispute,matured_engagement_count}' IS DISTINCT FROM '3' THEN
      RAISE EXCEPTION 'Sufficient V2 evidence with matching identities must produce 100.';
    END IF;
    IF NOT EXISTS(SELECT 1 FROM private.company_trust_reassessment_queue_v1 q WHERE q.company_id=company
      AND q.event_sources @> ARRAY['public.job_engagement_closures','private.company_internal_trust_dispute_coverage_v2']) THEN
      RAISE EXCEPTION 'Engagement closure and coverage must enqueue the affected company.';
    END IF;
    FOR attempt IN 1..2 LOOP
      INSERT INTO private.company_trust_reassessment_queue_v1(company_id,event_sources,due_at)
      VALUES (company,ARRAY['isolated replay'],pg_catalog.statement_timestamp())
      ON CONFLICT(company_id) DO UPDATE SET due_at=EXCLUDED.due_at;
      PERFORM private.process_company_trust_reassessment_queue_v1();
      IF EXISTS(SELECT 1 FROM private.company_trust_reassessment_queue_v1 q WHERE q.company_id=company) THEN
        RAISE EXCEPTION 'Worker did not drain the fixture queue.';
      END IF;
    END LOOP;
    IF (SELECT pg_catalog.count(*) FROM private.company_internal_trust_assessments_v2 a WHERE a.company_id=company)<>1
      OR (SELECT pg_catalog.count(*) FROM private.company_internal_trust_assessments_v1 a WHERE a.company_id=company)<>1
      OR NOT EXISTS(SELECT 1 FROM private.company_internal_trust_assessments_v2 a WHERE a.company_id=company
        AND a.evidence_fingerprint=original_fingerprint AND a.assessment_source='system' AND a.assessed_by IS NULL) THEN
      RAISE EXCEPTION 'An unchanged replay must preserve one assessment of each version with system attribution.';
    END IF;

    UPDATE public.job_moderation_state SET moderation_status='restricted' WHERE job_id=job;
    score:=private.calculate_company_internal_trust_v2(company);
    IF score->>'state' IS DISTINCT FROM 'available' OR (score->>'trust_score')::numeric IS DISTINCT FROM 50
      OR score->>'evidence_fingerprint' IS NOT DISTINCT FROM original_fingerprint THEN
      RAISE EXCEPTION 'Changed authoritative moderation must yield a fresh 50-point assessment.';
    END IF;
    UPDATE private.company_trust_reassessment_queue_v1 SET due_at=pg_catalog.statement_timestamp() WHERE company_id=company;
    PERFORM private.process_company_trust_reassessment_queue_v1();
    SELECT a.assessment_id INTO assessment FROM private.company_internal_trust_assessments_v2 a
    WHERE a.company_id=company AND a.evidence_fingerprint=score->>'evidence_fingerprint';
    IF assessment IS NULL OR private.company_internal_trust_assessment_state_v2(assessment)<>'valid' THEN
      RAISE EXCEPTION 'The changed evidence must persist and validate.';
    END IF;

    UPDATE public.companies SET verification_status='pending' WHERE company_id=company;
    score:=private.calculate_company_internal_trust_v2(company);
    IF score->>'state' IS DISTINCT FROM 'verification_required' OR score->'trust_score' IS DISTINCT FROM 'null'::jsonb
      OR private.company_internal_trust_assessment_state_v2(assessment)<>'invalidated' THEN
      RAISE EXCEPTION 'Verification revocation must invalidate a previously available score before Cron runs.';
    END IF;
    UPDATE private.company_trust_reassessment_queue_v1 SET due_at=pg_catalog.statement_timestamp() WHERE company_id=company;
    PERFORM private.process_company_trust_reassessment_queue_v1();
    SELECT a.assessment_id INTO revoked_assessment FROM private.company_internal_trust_assessments_v2 a
    WHERE a.company_id=company AND a.evidence_fingerprint=score->>'evidence_fingerprint' AND a.availability='unavailable';
    IF revoked_assessment IS NULL OR private.company_internal_trust_assessment_state_v2(revoked_assessment)<>'valid' THEN
      RAISE EXCEPTION 'The current unavailable snapshot must remain recognizable.';
    END IF;
    UPDATE public.companies SET verification_status='verified' WHERE company_id=company;
    IF private.company_internal_trust_assessment_state_v2(assessment)<>'valid' THEN
      RAISE EXCEPTION 'Reinstatement with identical authoritative evidence must restore the prior snapshot.';
    END IF;

    -- Simulate a legacy identity mismatch: shift B belongs to the same application.
    UPDATE public.disputes SET assignment_id=shift_b WHERE dispute_id=report;
    evidence:=private.company_internal_trust_evidence_v2(company);
    score:=private.calculate_company_internal_trust_v2(company);
    IF evidence->>'dispute_unattributable_count' IS DISTINCT FROM '1'
      OR evidence->>'dispute_coverage_complete' IS DISTINCT FROM 'false'
      OR score->>'state' IS DISTINCT FROM 'dispute_evidence_unresolved'
      OR score->'trust_score' IS DISTINCT FROM 'null'::jsonb
      OR private.company_internal_trust_assessment_state_v2(assessment)<>'invalidated' THEN
      RAISE EXCEPTION 'Conflicting assignment IDs must invalidate the incident even when the application matches.';
    END IF;

    RAISE SQLSTATE 'PCT01' USING MESSAGE='rollback_company_trust_evidence_fixture';
  EXCEPTION WHEN SQLSTATE 'PCT01' THEN
    IF SQLERRM IS DISTINCT FROM 'rollback_company_trust_evidence_fixture' THEN RAISE; END IF;
  END;
  IF EXISTS(SELECT 1 FROM public.companies c WHERE c.company_id=company)
    OR EXISTS(SELECT 1 FROM private.company_trust_reassessment_queue_v1 q WHERE q.company_id=company) THEN
    RAISE EXCEPTION 'Company Trust fixture rollback did not clear its rows.';
  END IF;
  RAISE NOTICE 'PASS: sufficient evidence, changed fingerprint, replay, verification revocation and assignment conflict.';
END;
$test$;
