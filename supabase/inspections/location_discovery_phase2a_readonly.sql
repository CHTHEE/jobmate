-- JobMate Phase 2A. Run each SELECT separately in Supabase SQL Editor.
-- Catalog metadata only. Section 3 is optional. Review and redact expressions
-- and function definitions privately before sharing any results.

-- 1a. Posting columns, defaults, and location candidates
SELECT n.nspname AS table_schema, c.relname AS table_name,
       a.attnum AS ordinal_position, a.attname AS column_name,
       pg_catalog.format_type(a.atttypid, a.atttypmod) AS data_type,
       tn.nspname AS type_schema, cols.is_nullable, cols.column_default,
       cols.is_identity, cols.is_generated, cols.generation_expression,
       (a.attname ~* '(location|address|(^|_)(lat|lng|lon)(_|$)|latitude|longitude|coord|geo|workplace|postal|postcode)'
        OR t.typname IN ('geometry', 'geography', 'point')
        OR bt.typname IN ('geometry', 'geography', 'point')) IS TRUE AS location_candidate
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.oid
JOIN pg_catalog.pg_type AS t ON t.oid = a.atttypid
JOIN pg_catalog.pg_namespace AS tn ON tn.oid = t.typnamespace
LEFT JOIN pg_catalog.pg_type AS bt ON bt.oid = t.typbasetype
LEFT JOIN information_schema.columns AS cols
  ON cols.table_schema = n.nspname AND cols.table_name = c.relname
 AND cols.column_name = a.attname
WHERE n.nspname = 'public' AND c.relname = 'job_postings'
  AND c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped
ORDER BY a.attnum;

-- 1b. Posting constraints and related foreign keys
SELECT n.nspname AS table_schema, c.relname AS table_name,
       k.conname AS constraint_name, k.contype AS constraint_type,
       k.convalidated AS validated, rn.nspname AS referenced_schema,
       rc.relname AS referenced_table,
       pg_catalog.pg_get_constraintdef(k.oid, true) AS definition
FROM pg_catalog.pg_constraint AS k
JOIN pg_catalog.pg_class AS c ON c.oid = k.conrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
LEFT JOIN pg_catalog.pg_class AS rc ON rc.oid = k.confrelid
LEFT JOIN pg_catalog.pg_namespace AS rn ON rn.oid = rc.relnamespace
WHERE n.nspname = 'public'
  AND (c.relname = 'job_postings' OR (k.contype = 'f' AND c.relname IN (
    'companies', 'company_memberships', 'company_verification_requests',
    'company_restrictions', 'job_moderation_state', 'job_moderation_history'
  )))
ORDER BY c.relname, k.contype, k.conname;

-- 1c. Posting indexes
SELECT n.nspname AS table_schema, c.relname AS table_name,
       idx.relname AS index_name, am.amname AS access_method,
       i.indisprimary AS is_primary, i.indisunique AS is_unique,
       i.indisvalid AS is_valid, i.indisready AS is_ready,
       pg_catalog.pg_get_expr(i.indpred, i.indrelid) AS predicate,
       pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
FROM pg_catalog.pg_index AS i
JOIN pg_catalog.pg_class AS c ON c.oid = i.indrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_class AS idx ON idx.oid = i.indexrelid
JOIN pg_catalog.pg_am AS am ON am.oid = idx.relam
WHERE n.nspname = 'public' AND c.relname = 'job_postings'
ORDER BY idx.relname;

-- 2. RPC signatures, overloads, and checked-in helper reference
WITH wanted(function_name) AS (
  VALUES ('list_published_jobs'), ('list_employer_job_postings'),
         ('save_employer_job_posting'), ('close_employer_job_posting'),
         ('can_manage_company_jobs')
),
found AS (
  SELECT p.*, n.nspname AS function_schema, l.lanname AS language_name
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
  WHERE n.nspname = 'public' AND p.prokind = 'f'
)
SELECT w.function_name, f.oid IS NOT NULL AS found_in_public,
       f.function_schema,
       pg_catalog.pg_get_function_identity_arguments(f.oid) AS identity_arguments,
       f.proargnames AS argument_names, f.pronargdefaults AS defaulted_input_count,
       pg_catalog.pg_get_function_result(f.oid) AS return_type,
       f.proretset AS returns_set, f.language_name,
       CASE f.provolatile WHEN 'i' THEN 'IMMUTABLE' WHEN 's' THEN 'STABLE'
                          WHEN 'v' THEN 'VOLATILE' END AS volatility,
       CASE f.prosecdef WHEN true THEN 'DEFINER'
                        WHEN false THEN 'INVOKER' END AS security_mode,
       (
         SELECT substring(setting FROM length('search_path=') + 1)
         FROM pg_catalog.unnest(f.proconfig) AS cfg(setting)
         WHERE split_part(setting, '=', 1) = 'search_path'
       ) AS function_search_path
FROM wanted AS w
LEFT JOIN found AS f ON f.proname = w.function_name
ORDER BY w.function_name, identity_arguments;

-- 3. OPTIONAL. Review posting RPC definitions privately and redact before sharing.
SELECT n.nspname AS function_schema, p.proname AS function_name,
       pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_catalog.pg_get_functiondef(p.oid) AS function_definition
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.prokind = 'f'
  AND p.proname IN (
    'list_published_jobs', 'list_employer_job_postings',
    'save_employer_job_posting', 'close_employer_job_posting'
  )
ORDER BY p.proname, identity_arguments;

-- 4a. RLS and policy expressions
SELECT n.nspname AS table_schema, c.relname AS table_name,
       c.relrowsecurity AS rls_enabled, c.relforcerowsecurity AS rls_forced,
       p.policyname AS policy_name, p.permissive AS policy_mode,
       p.cmd AS command, p.roles AS policy_roles,
       p.qual AS using_expression, p.with_check AS with_check_expression
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
LEFT JOIN pg_catalog.pg_policies AS p
  ON p.schemaname = n.nspname AND p.tablename = c.relname
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
  AND c.relname IN (
    'job_postings', 'companies', 'company_memberships',
    'company_verification_requests', 'company_restrictions',
    'job_moderation_state', 'job_moderation_history'
  )
ORDER BY c.relname, p.policyname;

-- 4b. Effective table privileges
SELECT n.nspname AS table_schema, c.relname AS table_name,
       r.rolname AS api_role, r.rolbypassrls AS role_has_bypassrls,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'USAGE') AS schema_usage,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'SELECT') AS table_select,
       pg_catalog.has_any_column_privilege(r.oid, c.oid, 'SELECT') AS any_column_select,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'INSERT') AS table_insert,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'UPDATE') AS table_update,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'DELETE') AS table_delete,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'TRUNCATE') AS table_truncate,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'REFERENCES') AS table_references,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'TRIGGER') AS table_trigger
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
CROSS JOIN pg_catalog.pg_roles AS r
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
  AND c.relname IN (
    'job_postings', 'companies', 'company_memberships',
    'company_verification_requests', 'company_restrictions',
    'job_moderation_state', 'job_moderation_history'
  )
  AND r.rolname IN ('anon', 'authenticated', 'service_role')
ORDER BY c.relname, r.rolname;

-- 4c. Effective posting column privileges
SELECT n.nspname AS table_schema, c.relname AS table_name,
       a.attname AS column_name, r.rolname AS api_role,
       pg_catalog.has_column_privilege(r.oid, c.oid, a.attnum, 'SELECT') AS can_select,
       pg_catalog.has_column_privilege(r.oid, c.oid, a.attnum, 'INSERT') AS can_insert,
       pg_catalog.has_column_privilege(r.oid, c.oid, a.attnum, 'UPDATE') AS can_update
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.oid
CROSS JOIN pg_catalog.pg_roles AS r
WHERE n.nspname = 'public' AND c.relname = 'job_postings'
  AND c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped
  AND r.rolname IN ('anon', 'authenticated', 'service_role')
ORDER BY a.attnum, r.rolname;

-- 4d. Effective schema USAGE and function EXECUTE per RPC overload
SELECT n.nspname AS function_schema, p.proname AS function_name,
       pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       r.rolname AS api_role,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'USAGE') AS schema_usage,
       pg_catalog.has_function_privilege(r.oid, p.oid, 'EXECUTE') AS effective_execute,
       p.prosecdef AS security_definer
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
CROSS JOIN pg_catalog.pg_roles AS r
WHERE n.nspname = 'public' AND p.prokind = 'f'
  AND p.proname IN (
    'list_published_jobs', 'list_employer_job_postings',
    'save_employer_job_posting', 'close_employer_job_posting',
    'can_manage_company_jobs'
  )
  AND r.rolname IN ('anon', 'authenticated', 'service_role')
ORDER BY p.proname, identity_arguments, r.rolname;

-- 5a. Installed versus available PostGIS
SELECT 'postgis' AS extension_name, e.oid IS NOT NULL AS is_installed,
       e.extversion AS installed_version, n.nspname AS installed_schema,
       a.name IS NOT NULL AS is_available_on_server,
       a.default_version AS available_default_version
FROM (VALUES ('postgis')) AS wanted(extension_name)
LEFT JOIN pg_catalog.pg_extension AS e ON e.extname = wanted.extension_name
LEFT JOIN pg_catalog.pg_namespace AS n ON n.oid = e.extnamespace
LEFT JOIN pg_catalog.pg_available_extensions AS a ON a.name = wanted.extension_name;

-- 5b. Existing posting spatial columns
SELECT n.nspname AS table_schema, c.relname AS table_name,
       a.attname AS column_name,
       pg_catalog.format_type(a.atttypid, a.atttypmod) AS declared_type,
       tn.nspname AS underlying_type_schema,
       spatial_type.typname AS underlying_type, e.extname AS owning_extension
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.oid
JOIN pg_catalog.pg_type AS declared_type ON declared_type.oid = a.atttypid
JOIN pg_catalog.pg_type AS spatial_type
  ON spatial_type.oid = COALESCE(NULLIF(declared_type.typbasetype, 0::oid), declared_type.oid)
JOIN pg_catalog.pg_namespace AS tn ON tn.oid = spatial_type.typnamespace
LEFT JOIN pg_catalog.pg_depend AS d
  ON d.classid = 'pg_catalog.pg_type'::regclass AND d.objid = spatial_type.oid
 AND d.refclassid = 'pg_catalog.pg_extension'::regclass AND d.deptype = 'e'
LEFT JOIN pg_catalog.pg_extension AS e ON e.oid = d.refobjid
WHERE n.nspname = 'public' AND c.relname = 'job_postings'
  AND c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped
  AND (e.extname = 'postgis'
       OR (tn.nspname = 'pg_catalog' AND spatial_type.typname = 'point'))
ORDER BY a.attnum;

-- 5c. Posting indexes with spatial access methods or location-related definitions
SELECT idx.relname AS index_name, am.amname AS access_method,
       i.indisvalid AS is_valid, i.indisready AS is_ready,
       pg_catalog.pg_get_indexdef(i.indexrelid) AS definition
FROM pg_catalog.pg_index AS i
JOIN pg_catalog.pg_class AS c ON c.oid = i.indrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_class AS idx ON idx.oid = i.indexrelid
JOIN pg_catalog.pg_am AS am ON am.oid = idx.relam
WHERE n.nspname = 'public' AND c.relname = 'job_postings'
  AND (
    am.amname IN ('gist', 'spgist', 'brin')
    OR pg_catalog.pg_get_indexdef(i.indexrelid)
       ~* '(geography|geometry|location|latitude|longitude)'
  )
ORDER BY idx.relname;

-- 6. Related company, verification, and moderation metadata
WITH wanted(object_name) AS (
  VALUES ('job_postings'), ('companies'), ('company_memberships'),
         ('company_verification_requests'), ('company_restrictions'),
         ('job_moderation_state'), ('job_moderation_history')
),
public_objects AS (
  SELECT c.oid, c.relname, c.relkind
  FROM pg_catalog.pg_class AS c
  JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
)
SELECT 'public' AS object_schema, w.object_name, c.oid IS NOT NULL AS object_found,
       CASE c.relkind WHEN 'r' THEN 'table' WHEN 'p' THEN 'partitioned table'
                      WHEN 'v' THEN 'view' WHEN 'm' THEN 'materialized view'
                      WHEN 'f' THEN 'foreign table' END AS object_type,
       a.attname AS column_name,
       pg_catalog.format_type(a.atttypid, a.atttypmod) AS data_type
FROM wanted AS w
LEFT JOIN public_objects AS c ON c.relname = w.object_name
LEFT JOIN pg_catalog.pg_attribute AS a
  ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
 AND a.attname IN (
   'job_id', 'company_id', 'user_id', 'member_role', 'status',
   'verification_status', 'restriction_status', 'moderation_status',
   'salary_visible', 'application_deadline', 'work_arrangement'
 )
ORDER BY w.object_name, a.attname;

-- 7. Coordinate coverage aggregate is pending deployed schema evidence.
-- If there is no applicable workplace coordinate representation, the aggregate
-- is not applicable. This file contains no queries against application rows.
