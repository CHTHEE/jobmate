-- Read-only hosted evidence for the ten reviewed dependencies.
-- Run as the database operator in the intended project.
-- No application or compensation rows are returned.
BEGIN READ ONLY;
SET LOCAL search_path = '';

SELECT n.nspname, p.oid::pg_catalog.regprocedure AS signature,
       pg_catalog.md5(pg_catalog.pg_get_functiondef(p.oid)) AS definition_md5,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner, p.prosecdef,
       p.provolatile, p.proacl, p.proconfig,
       pg_catalog.pg_get_functiondef(p.oid) AS definition
FROM pg_catalog.pg_proc p
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE p.prokind = 'f' AND (
  p.proname LIKE '%compensation_offer%'
  OR (n.nspname = 'public' AND p.proname IN (
    'can_manage_company_jobs', 'list_job_applicants', 'respond_to_job_application',
    'can_read_job_moderation_visibility', 'can_read_company_job_visibility'
  ))
)
ORDER BY n.nspname, signature;

WITH relations AS (
  SELECT c.oid, n.nspname, c.relname, c.relowner, c.relacl, c.relrowsecurity,
         c.relforcerowsecurity, c.relkind
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE (n.nspname = 'public' AND c.relname IN (
    'job_applications', 'job_postings', 'companies', 'company_memberships',
    'company_restrictions', 'job_moderation_state', 'users'
  )) OR (c.relname LIKE '%compensation_offer%' AND c.relkind IN ('r','p','v'))
)
SELECT r.nspname, r.relname, r.relkind,
       pg_catalog.pg_get_userbyid(r.relowner) AS owner, r.relacl,
       r.relrowsecurity, r.relforcerowsecurity,
       (SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'name', a.attname, 'type', pg_catalog.format_type(a.atttypid,a.atttypmod),
          'nullable', NOT a.attnotnull, 'acl', a.attacl) ORDER BY a.attnum)
        FROM pg_catalog.pg_attribute a WHERE a.attrelid = r.oid
          AND a.attnum > 0 AND NOT a.attisdropped) AS columns,
       (SELECT pg_catalog.jsonb_agg(pg_catalog.pg_get_constraintdef(k.oid) ORDER BY k.conname)
        FROM pg_catalog.pg_constraint k WHERE k.conrelid = r.oid) AS constraints,
       (SELECT pg_catalog.jsonb_agg(pg_catalog.to_jsonb(p) ORDER BY p.policyname)
        FROM pg_catalog.pg_policies p WHERE p.schemaname = r.nspname
          AND p.tablename = r.relname) AS policies,
       (SELECT pg_catalog.jsonb_agg(i.indexdef ORDER BY i.indexname)
        FROM pg_catalog.pg_indexes i WHERE i.schemaname = r.nspname
          AND i.tablename = r.relname) AS indexes
FROM relations r ORDER BY r.nspname, r.relname;

SELECT g.tgrelid::regclass AS relation, g.tgenabled,
       g.tgfoid::regprocedure AS trigger_function,
       pg_catalog.pg_get_triggerdef(g.oid) AS trigger_definition
FROM pg_catalog.pg_trigger g
JOIN pg_catalog.pg_proc p ON p.oid = g.tgfoid
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE NOT g.tgisinternal AND n.nspname = 'private'
  AND p.proname IN ('guard_application_compensation_offer_pointer_v1',
                   'reject_application_compensation_offer_mutation_v1')
ORDER BY relation, g.tgname;
ROLLBACK;
