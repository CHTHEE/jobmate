-- Dashboard candidate. After approval, enable the commented SET LOCAL in a copy.
BEGIN;
-- SET LOCAL jobmate.employer_offer_snapshot_reviewed = 'yes';
SET LOCAL search_path = '';

DO $install$
DECLARE
  expected record;
  f pg_catalog.pg_proc%ROWTYPE;
  relation regclass;
  offer_table regclass := pg_catalog.to_regclass('private.application_compensation_offers_v1');
  event_table regclass := pg_catalog.to_regclass('private.application_compensation_offer_events_v1');
  application_table regclass := pg_catalog.to_regclass('public.job_applications');
  posting_table regclass := pg_catalog.to_regclass('public.job_postings');
  pointer_column text;
BEGIN
  IF pg_catalog.current_setting('jobmate.employer_offer_snapshot_reviewed', true)
        IS DISTINCT FROM 'yes' OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Employer offer snapshot installation requires database-owner review.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'get_employer_application_compensation_offer_v1') THEN
    RAISE EXCEPTION 'Employer offer snapshot endpoint already exists.';
  END IF;

  FOR expected IN SELECT * FROM (VALUES
    ('private.reject_application_compensation_offer_mutation_v1()', '83483611a1c03deff53cc45ead981230', 'v', ARRAY['postgres']),
    ('private.guard_application_compensation_offer_pointer_v1()', 'b7495b861f1c1be908d2dfa41c3afe19', 'v', ARRAY['postgres']),
    ('public.can_manage_company_jobs(uuid)', '7c41597c243580062e49efd25af2f9f0', 's', ARRAY['authenticated','postgres','service_role']),
    ('public.respond_to_job_application(uuid,text)', 'c9c2bbb3b58d9f3045c3e5459ce143d8', 'v', ARRAY['authenticated','postgres','service_role']),
    ('public.list_job_applicants(uuid)', '12449347e7520304277cf0f1c6c1975b', 's', ARRAY['authenticated','postgres','service_role']),
    ('public.issue_application_compensation_offer_v1(uuid,uuid,text)', 'c527fe43385a025647171f7602974f15', 'v', ARRAY['authenticated','postgres']),
    ('public.get_my_current_application_compensation_offer_v1(uuid)', '035b9c742aae3f4bb033fd1148b2988c', 's', ARRAY['authenticated','postgres']),
    ('public.accept_application_compensation_offer_v1(uuid,uuid,integer)', '08b9d830f18812fe44b1acc5d035d823', 'v', ARRAY['authenticated','postgres']),
    ('public.can_read_job_moderation_visibility(uuid,uuid)', '2b2966203f3a909827ce3fb381863470', 's', ARRAY['authenticated','postgres','service_role']),
    ('public.can_read_company_job_visibility(uuid,uuid)', '99be39e4905567cc49e2412f4227a645', 's', ARRAY['authenticated','postgres','service_role'])
  ) AS evidence(signature, definition_md5, volatility, grantees) LOOP
    SELECT p.* INTO f FROM pg_catalog.pg_proc p
    WHERE p.oid = pg_catalog.to_regprocedure(expected.signature);
    IF NOT FOUND OR pg_catalog.md5(pg_catalog.pg_get_functiondef(f.oid))
          IS DISTINCT FROM expected.definition_md5
       OR f.proowner <> 'postgres'::regrole OR NOT f.prosecdef
       OR f.provolatile::text IS DISTINCT FROM expected.volatility
       OR f.proconfig IS DISTINCT FROM ARRAY['search_path=""']
       OR ARRAY(
         SELECT pg_catalog.pg_get_userbyid(a.grantee)::text
         FROM pg_catalog.aclexplode(COALESCE(f.proacl, pg_catalog.acldefault('f',f.proowner))) a
         ORDER BY pg_catalog.pg_get_userbyid(a.grantee)::text COLLATE pg_catalog."C"
       ) IS DISTINCT FROM expected.grantees
       OR EXISTS (
         SELECT 1 FROM pg_catalog.aclexplode(f.proacl) a
         WHERE a.grantor <> f.proowner OR a.privilege_type <> 'EXECUTE' OR a.is_grantable
       ) THEN
      RAISE EXCEPTION 'Reviewed definition or security settings changed: %', expected.signature;
    END IF;
  END LOOP;

  FOREACH relation IN ARRAY ARRAY[offer_table, event_table] LOOP
    IF relation IS NULL OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_class c
      WHERE c.oid = relation AND c.relkind = 'r' AND c.relowner = 'postgres'::regrole
        AND c.relrowsecurity AND NOT c.relforcerowsecurity
    ) OR EXISTS (
      SELECT 1 FROM pg_catalog.pg_policy p WHERE p.polrelid = relation
    ) OR EXISTS (
      SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) AS api(role_name)
      WHERE pg_catalog.has_any_column_privilege(api.role_name::name, relation,
        'SELECT,INSERT,UPDATE,REFERENCES')
        OR pg_catalog.has_table_privilege(api.role_name::name, relation, 'DELETE,TRUNCATE,TRIGGER')
    ) THEN
      RAISE EXCEPTION 'Expected owner-only private offer storage with RLS.';
    END IF;
  END LOOP;

  FOR expected IN SELECT * FROM (VALUES
    (offer_table, 'offer_id', 'uuid'::regtype, true),
    (offer_table, 'application_id', 'uuid'::regtype, true),
    (offer_table, 'offer_version', 'integer'::regtype, true),
    (offer_table, 'salary_min_sen', 'bigint'::regtype, false),
    (offer_table, 'salary_max_sen', 'bigint'::regtype, false),
    (offer_table, 'currency', 'text'::regtype, true),
    (offer_table, 'salary_period', 'text'::regtype, true),
    (offer_table, 'issued_at', 'timestamp with time zone'::regtype, true),
    (application_table, 'current_compensation_offer_id', 'uuid'::regtype, false),
    (application_table, 'accepted_compensation_offer_id', 'uuid'::regtype, false)
  ) AS columns(relation, column_name, data_type, required) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute a WHERE a.attrelid = expected.relation
        AND a.attname = expected.column_name AND a.attnum > 0 AND NOT a.attisdropped
        AND a.atttypid = expected.data_type AND a.attnotnull = expected.required
    ) THEN
      RAISE EXCEPTION 'Reviewed offer column changed: %.%', expected.relation, expected.column_name;
    END IF;
  END LOOP;

  FOREACH pointer_column IN ARRAY ARRAY['current_compensation_offer_id','accepted_compensation_offer_id'] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid = application_table AND c.confrelid = offer_table
        AND c.contype = 'f' AND c.convalidated AND c.confdeltype = 'r'
        AND c.conkey = ARRAY[
          (SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid = application_table AND attname = 'application_id'),
          (SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid = application_table AND attname = pointer_column)]
        AND c.confkey = ARRAY[
          (SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid = offer_table AND attname = 'application_id'),
          (SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid = offer_table AND attname = 'offer_id')]
    ) THEN
      RAISE EXCEPTION 'Reviewed composite offer pointer constraint changed: %', pointer_column;
    END IF;
  END LOOP;

  FOR expected IN SELECT * FROM (VALUES
    (application_table, 'private.guard_application_compensation_offer_pointer_v1()', 4, true),
    (application_table, 'private.guard_application_compensation_offer_pointer_v1()', 16, true),
    (offer_table, 'private.reject_application_compensation_offer_mutation_v1()', 8, false),
    (offer_table, 'private.reject_application_compensation_offer_mutation_v1()', 16, false),
    (event_table, 'private.reject_application_compensation_offer_mutation_v1()', 8, false),
    (event_table, 'private.reject_application_compensation_offer_mutation_v1()', 16, false)
  ) AS triggers(relation, signature, operation, pointer_guard) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_trigger g
      WHERE g.tgrelid = expected.relation AND NOT g.tgisinternal
        AND g.tgfoid = pg_catalog.to_regprocedure(expected.signature)
        AND g.tgenabled IN ('O','A')
        AND (NOT expected.pointer_guard OR (g.tgtype & 3) = 3)
        AND (g.tgtype & expected.operation) = expected.operation
    ) THEN
      RAISE EXCEPTION 'Reviewed offer integrity trigger is missing or disabled: % on %',
        expected.signature, expected.relation;
    END IF;
  END LOOP;

  -- Direct calls below mirror the two restrictive SELECT policies. Mutation
  -- status flags are not a substitute for the deployed read predicates.
  FOR expected IN SELECT * FROM (VALUES
    ('job_postings_moderation_visibility', 'can_read_job_moderation_visibility'),
    ('jobmate_company_restriction_visibility', 'can_read_company_job_visibility')
  ) AS visibility(policy_name, function_name) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_policy p
      JOIN pg_catalog.pg_class c ON c.oid = p.polrelid
      WHERE p.polrelid = posting_table AND c.relrowsecurity
        AND p.polname = expected.policy_name AND p.polcmd = 'r' AND NOT p.polpermissive
        AND p.polroles = ARRAY['authenticated'::regrole::oid]
        AND pg_catalog.pg_get_expr(p.polqual, p.polrelid)
            = 'public.' || expected.function_name || '(job_id, company_id)'
    ) OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid = pg_catalog.to_regprocedure('public.' || expected.function_name || '(uuid,uuid)')
        AND p.prorettype = 'boolean'::regtype AND p.provolatile IN ('s','i') AND p.prosecdef
        AND EXISTS (
          SELECT 1 FROM pg_catalog.unnest(p.proconfig) AS setting(value)
          WHERE setting.value LIKE 'search_path=%'
        )
    ) THEN
      RAISE EXCEPTION 'Reviewed restrictive posting read policy changed: %', expected.policy_name;
    END IF;
  END LOOP;
END;
$install$;

CREATE FUNCTION public.get_employer_application_compensation_offer_v1(p_application_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $read$
DECLARE
  v_status text;
  v_offer uuid;
  v_terms jsonb;
BEGIN
  SELECT a.status, a.current_compensation_offer_id INTO v_status, v_offer
  FROM public.job_applications a
  JOIN public.job_postings j ON j.job_id = a.job_id
  WHERE a.application_id = p_application_id
    AND a.status IN ('offered', 'hired', 'declined', 'withdrawn')
    AND auth.uid() IS NOT NULL
    AND public.can_manage_company_jobs(j.company_id) IS TRUE
    AND public.can_read_job_moderation_visibility(j.job_id, j.company_id) IS TRUE
    AND public.can_read_company_job_visibility(j.job_id, j.company_id) IS TRUE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Offer is unavailable to this account.' USING ERRCODE = '42501';
  END IF;

  IF v_status = 'offered' AND v_offer IS NOT NULL THEN
    SELECT pg_catalog.jsonb_build_object(
      'offer_version', o.offer_version, 'salary_min_sen', o.salary_min_sen::text,
      'salary_max_sen', o.salary_max_sen::text, 'currency', o.currency,
      'salary_period', o.salary_period, 'issued_at', o.issued_at
    ) INTO STRICT v_terms
    FROM private.application_compensation_offers_v1 o
    WHERE o.application_id = p_application_id AND o.offer_id = v_offer;
  END IF;
  RETURN pg_catalog.jsonb_build_object('response_status', v_status, 'compensation', v_terms);
END;
$read$;

REVOKE ALL ON FUNCTION public.get_employer_application_compensation_offer_v1(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_employer_application_compensation_offer_v1(uuid)
  TO authenticated;
DO $grants$
DECLARE
  endpoint constant regprocedure := 'public.get_employer_application_compensation_offer_v1(uuid)'::regprocedure;
BEGIN
  IF NOT pg_catalog.has_function_privilege('authenticated', endpoint, 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', endpoint, 'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role', endpoint, 'EXECUTE')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc p
       CROSS JOIN LATERAL pg_catalog.aclexplode(p.proacl) a
       WHERE p.oid = endpoint AND (a.grantee NOT IN (p.proowner, 'authenticated'::regrole)
         OR (a.grantee = 'authenticated'::regrole AND a.is_grantable))
     ) THEN
    RAISE EXCEPTION 'Unexpected employer offer snapshot execute grant.';
  END IF;
END;
$grants$;

COMMENT ON FUNCTION public.get_employer_application_compensation_offer_v1(uuid)
  IS 'JobMate employer offer snapshot v1. Read-only outstanding compensation projection.';
NOTIFY pgrst, 'reload schema';
COMMIT;
