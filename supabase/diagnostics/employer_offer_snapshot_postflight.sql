-- Read-only structural verification. Save the body hash for guarded rollback.
BEGIN READ ONLY;
SET LOCAL search_path = '';
DO $check$
DECLARE
  endpoint regprocedure := pg_catalog.to_regprocedure(
    'public.get_employer_application_compensation_offer_v1(uuid)');
BEGIN
  IF endpoint IS NULL THEN RAISE EXCEPTION 'Employer offer snapshot endpoint is absent.'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid = endpoint AND p.prosecdef AND p.provolatile = 's'
      AND p.prorettype = 'jsonb'::regtype AND p.proargnames = ARRAY['p_application_id']
      AND p.proconfig = ARRAY['search_path=""']
      AND p.proowner = 'postgres'::regrole
  ) THEN RAISE EXCEPTION 'Unexpected employer offer snapshot signature or security configuration.'; END IF;
  IF NOT pg_catalog.has_function_privilege('authenticated', endpoint, 'execute')
     OR pg_catalog.has_function_privilege('anon', endpoint, 'execute')
     OR pg_catalog.has_function_privilege('service_role', endpoint, 'execute')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc p
       CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(p.proacl,
          pg_catalog.acldefault('f',p.proowner))) a
       WHERE p.oid = endpoint AND (a.grantee NOT IN (p.proowner, 'authenticated'::regrole)
          OR (a.grantee = 'authenticated'::regrole AND a.is_grantable))
     ) THEN RAISE EXCEPTION 'Unexpected employer offer snapshot execute grants.'; END IF;
END;
$check$;

-- Compare all ten dependency fingerprints and security settings against preflight.
SELECT p.oid::regprocedure AS signature,
       pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) AS definition_md5,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.provolatile, p.proacl, p.proconfig
FROM pg_catalog.pg_proc p
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE (n.nspname = 'private' AND p.proname IN (
    'guard_application_compensation_offer_pointer_v1', 'reject_application_compensation_offer_mutation_v1'
  )) OR (n.nspname = 'public' AND p.proname IN (
    'can_manage_company_jobs', 'list_job_applicants', 'respond_to_job_application',
    'issue_application_compensation_offer_v1', 'get_my_current_application_compensation_offer_v1',
    'accept_application_compensation_offer_v1', 'can_read_job_moderation_visibility',
    'can_read_company_job_visibility'
  ))
ORDER BY signature;

SELECT pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) AS installed_definition_md5,
       pg_catalog.pg_get_functiondef(p.oid) AS installed_definition
FROM pg_catalog.pg_proc p
WHERE p.oid = 'public.get_employer_application_compensation_offer_v1(uuid)'::regprocedure;
ROLLBACK;
