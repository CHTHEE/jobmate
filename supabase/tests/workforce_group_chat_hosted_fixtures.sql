-- Separately approved hosted QA only. Creates business fixtures for four
-- existing, freshly created synthetic Auth accounts. Never run for real users.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $fixtures$
DECLARE
  run_id text := current_setting('jobmate.workforce_chat_fixture_run', true);
  approved_ids jsonb := NULLIF(current_setting('jobmate.workforce_chat_fixture_ids', true), '')::jsonb;
  labels text[] := ARRAY['owner','part','full','foreign'];
  ids uuid[] := ARRAY[]::uuid[];
  label text;
  actor_id uuid;
  company_a uuid := pg_catalog.gen_random_uuid();
  company_b uuid := pg_catalog.gen_random_uuid();
  part_job uuid := pg_catalog.gen_random_uuid();
  full_job uuid := pg_catalog.gen_random_uuid();
  foreign_job uuid := pg_catalog.gen_random_uuid();
  scope_email text;
  actor_role text;
  i integer;
BEGIN
  IF current_user <> 'postgres'
    OR current_setting('jobmate.workforce_chat_fixture_reviewed', true) IS DISTINCT FROM 'yes'
    OR run_id IS NULL OR run_id !~ '^[a-z0-9]{12}$'
    OR pg_catalog.jsonb_typeof(approved_ids) IS DISTINCT FROM 'object'
    OR (SELECT count(*) FROM pg_catalog.jsonb_object_keys(approved_ids)) <> 4 THEN
    RAISE EXCEPTION 'Explicit database-owner review of the hosted synthetic run is required.';
  END IF;

  FOREACH label IN ARRAY labels LOOP
    actor_id := (approved_ids->>label)::uuid;
    IF actor_id IS NULL OR actor_id = ANY(ids) THEN
      RAISE EXCEPTION 'Supply four distinct synthetic Auth user IDs.';
    END IF;
    ids := pg_catalog.array_append(ids, actor_id);
  END LOOP;

  -- Lock only rows with the exact reserved fixture email. Locking public user
  -- rows also serializes concurrent relationship creation through their FKs.
  FOR i IN 1..4 LOOP
    actor_id := ids[i];
    scope_email := 'workforceqa-' || run_id || '-' || labels[i] || '@example.invalid';
    SELECT u.role::text INTO actor_role
      FROM auth.users a JOIN public.users u ON u.user_id = a.id
      WHERE a.id = actor_id AND a.email = scope_email AND a.email_confirmed_at IS NOT NULL
        AND a.created_at > pg_catalog.clock_timestamp() - interval '6 hours'
        AND a.role = 'authenticated' AND NOT COALESCE(a.is_anonymous, false)
        AND NOT (COALESCE(a.raw_app_meta_data, '{}'::jsonb) ?| ARRAY[
          'workforce_chat_qa_run','workforce_chat_qa_role','workforce_chat_qa_company_id'])
        AND u.status::text = 'active'
      FOR UPDATE OF a, u NOWAIT;
    IF NOT FOUND OR (i = 1 AND actor_role NOT IN ('job_seeker','employer'))
      OR (i <> 1 AND actor_role <> 'job_seeker') THEN
      RAISE EXCEPTION 'A fixture identity is not a fresh, confirmed synthetic JobMate account.';
    END IF;
  END LOOP;

  IF EXISTS (SELECT 1 FROM public.companies c WHERE c.created_by = ANY(ids)
       OR c.company_name IN ('Workforce QA ' || run_id || ' A','Workforce QA ' || run_id || ' B'))
    OR EXISTS (SELECT 1 FROM public.company_memberships m WHERE m.user_id = ANY(ids))
    OR EXISTS (SELECT 1 FROM public.job_postings j WHERE j.created_by = ANY(ids))
    OR EXISTS (SELECT 1 FROM public.job_applications a WHERE a.applicant_id = ANY(ids))
    OR EXISTS (SELECT 1 FROM public.notifications n WHERE n.user_id = ANY(ids))
    OR EXISTS (SELECT 1 FROM public.workforce_chat_members m WHERE m.user_id = ANY(ids)) THEN
    RAISE EXCEPTION 'The approved fixture accounts must have no prior business relationships or notifications.';
  END IF;

  UPDATE public.users SET role = 'employer' WHERE user_id = ids[1] AND role::text = 'job_seeker';
  INSERT INTO public.companies (company_id, company_name, verification_status, created_by)
    VALUES (company_a, 'Workforce QA ' || run_id || ' A', 'verified', ids[1]),
           (company_b, 'Workforce QA ' || run_id || ' B', 'not_submitted', ids[1]);
  IF (SELECT count(*) FROM public.company_restrictions WHERE company_id IN (company_a, company_b)
      AND restriction_status = 'active') <> 2 THEN
    RAISE EXCEPTION 'The deployed restriction trigger did not initialize both synthetic companies.';
  END IF;
  INSERT INTO public.company_memberships (user_id, company_id, member_role)
    VALUES (ids[1], company_a, 'owner');
  INSERT INTO public.job_postings (job_id, company_id, created_by, title, employment_type, work_arrangement, status)
    VALUES (part_job, company_a, ids[1], 'Synthetic QA part-time', 'part_time', 'remote', 'closed'),
           (full_job, company_a, ids[1], 'Synthetic QA full-time', 'full_time', 'remote', 'closed'),
           (foreign_job, company_b, ids[1], 'Synthetic QA outside-company', 'full_time', 'remote', 'closed');
  INSERT INTO public.job_applications (job_id, applicant_id, status)
    VALUES (part_job, ids[2], 'hired'), (full_job, ids[3], 'hired'), (foreign_job, ids[4], 'hired');

  FOR i IN 1..4 LOOP
    UPDATE auth.users SET raw_app_meta_data = COALESCE(raw_app_meta_data, '{}'::jsonb) || pg_catalog.jsonb_build_object(
      'workforce_chat_qa_run', run_id, 'workforce_chat_qa_role', labels[i],
      'workforce_chat_qa_company_id', CASE WHEN i = 4 THEN company_b ELSE company_a END)
    WHERE id = ids[i];
  END LOOP;
  -- Values below identify synthetic rows only. The harness never logs tokens.
  RAISE NOTICE 'Synthetic fixture run %, companyId %, foreignCompanyId %', run_id, company_a, company_b;
END;
$fixtures$;
COMMIT;
