-- Review-only postflight. SELECTs inspect catalogs and aggregate counts only.
-- Run after separately approved deployment, before enabling coordinate writers.

SELECT table_name, column_name, data_type, numeric_precision, numeric_scale,
       is_nullable
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('work_assignments', 'work_assignment_creation_requests')
  AND column_name IN ('workplace_latitude', 'workplace_longitude')
ORDER BY table_name, column_name;

SELECT c.conrelid::regclass AS relation, c.conname, c.convalidated,
       pg_catalog.pg_get_constraintdef(c.oid) AS definition
FROM pg_catalog.pg_constraint c
WHERE c.conrelid IN (
    'public.work_assignments'::regclass,
    'public.work_assignment_creation_requests'::regclass
  )
  AND c.conname IN (
    'work_assignments_workplace_coordinates_valid',
    'work_assignment_creation_requests_workplace_coordinates_valid'
  )
ORDER BY c.conname;

SELECT p.oid::regprocedure AS signature, p.prosecdef, p.proconfig, p.proacl,
       pg_catalog.pg_get_function_result(p.oid) AS result_type,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner,
       pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
       pg_catalog.has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute,
       EXISTS (
         SELECT 1 FROM pg_catalog.aclexplode(
           COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
         ) a WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
       ) AS public_execute
FROM pg_catalog.pg_proc p
JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
WHERE (n.nspname = 'public' AND p.proname IN (
         'reserve_work_assignment_request_v2', 'create_work_assignment_request_v2',
         'create_work_assignment_v2', 'list_my_work_assignments_lifecycle_v2',
         'list_company_work_assignments_lifecycle_v2',
         'reserve_work_assignment_request', 'create_work_assignment_request',
         'create_work_assignment'
       )) OR (n.nspname = 'private' AND p.proname = 'insert_work_assignment_with_workplace')
ORDER BY p.proname;

SELECT c.oid::regclass AS relation, c.relrowsecurity, r.role_name,
       pg_catalog.has_any_column_privilege(r.role_name, c.oid, 'SELECT') AS can_read,
       pg_catalog.has_any_column_privilege(r.role_name, c.oid, 'INSERT') AS can_insert,
       pg_catalog.has_any_column_privilege(r.role_name, c.oid, 'UPDATE') AS can_update,
       pg_catalog.has_table_privilege(r.role_name, c.oid, 'DELETE') AS can_delete
FROM pg_catalog.pg_class c
CROSS JOIN (VALUES ('anon'), ('authenticated')) r(role_name)
WHERE c.oid IN (
  'public.work_assignments'::regclass, 'public.work_assignment_creation_requests'::regclass,
  'public.work_assignment_shift_claims'::regclass, 'public.work_attendance'::regclass
)
ORDER BY c.oid::regclass::text, r.role_name;

-- Expect zero before enabling v2. Also use before considering RPC retirement.
SELECT
  (SELECT count(*) FROM public.work_assignments
   WHERE workplace_latitude IS NOT NULL) AS pinned_assignments,
  (SELECT count(*) FROM public.work_assignment_creation_requests
   WHERE workplace_latitude IS NOT NULL AND assignment_id IS NULL
     AND cancelled_at IS NULL) AS pending_pinned_requests;
