-- READ ONLY. Run independently in Supabase SQL Editor before deployment.
-- This file reads catalogs, never profiles, quota rows, or function bodies.
-- An absent candidate is expected at preflight. Check the target again after
-- an approved isolated deployment to verify effective privileges.

-- 1. Inspector role, platform version, and required built-ins.
SELECT current_user AS inspector_role, current_database() AS database_name,
       current_setting('server_version') AS server_version,
       current_setting('transaction_isolation') AS inspector_isolation,
       pg_catalog.has_database_privilege(current_database(), 'CREATE') AS inspector_database_create,
       CASE WHEN to_regnamespace('public') IS NOT NULL
            THEN pg_catalog.has_schema_privilege(to_regnamespace('public'), 'CREATE')
       END AS inspector_public_create,
       to_regprocedure('pg_catalog.pg_advisory_xact_lock(bigint)') IS NOT NULL AS advisory_lock_available,
       to_regprocedure('pg_catalog.hashtextextended(text,bigint)') IS NOT NULL AS hash_available,
       EXISTS (SELECT 1 FROM pg_catalog.pg_language WHERE lanname = 'plpgsql') AS plpgsql_available;

-- 2a. Required schema and private-schema collision check.
SELECT wanted.schema_name, n.oid IS NOT NULL AS present,
       pg_catalog.pg_get_userbyid(n.nspowner) AS owner, n.nspacl AS direct_acl
FROM (VALUES ('public'), ('workplace_search_private')) AS wanted(schema_name)
LEFT JOIN pg_catalog.pg_namespace AS n ON n.nspname = wanted.schema_name
ORDER BY wanted.schema_name;

-- 2b. Relation names inside the candidate schema and an existing public.users.
SELECT n.nspname AS schema_name, c.relname, c.relkind,
       pg_catalog.pg_get_userbyid(c.relowner) AS owner,
       c.relrowsecurity AS rls_enabled, c.relforcerowsecurity AS rls_forced,
       CASE WHEN c.relkind IN ('i', 'I') THEN pg_catalog.pg_get_indexdef(c.oid) END AS index_definition
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'workplace_search_private'
   OR (n.nspname = 'public' AND c.relname = 'users')
ORDER BY n.nspname, c.relname;

-- 2c. Candidate RPC name inventory, including overloads and other schemas.
SELECT n.nspname AS schema_name, p.proname, p.prokind,
       pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_catalog.pg_get_function_result(p.oid) AS result_type,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner,
       l.lanname AS language, p.provolatile AS volatility, p.prosecdef AS security_definer,
       ARRAY(SELECT setting FROM unnest(p.proconfig) AS s(setting)
             WHERE split_part(setting, '=', 1) = 'search_path') AS search_path_settings,
       p.proacl AS direct_acl
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
WHERE p.proname = 'reserve_workplace_place_search'
ORDER BY n.nspname, identity_arguments;

-- 3a. Role membership and public schema access for relevant roles.
-- pg_has_role(..., 'USAGE') describes immediately available role privileges.
SELECT wanted.role_name, r.oid IS NOT NULL AS present, r.rolsuper,
       r.rolinherit, r.rolbypassrls,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'USAGE') AS public_usage,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'CREATE') AS public_create,
       pg_catalog.pg_has_role(r.oid, svc.oid, 'MEMBER') AS service_role_member,
       pg_catalog.pg_has_role(r.oid, svc.oid, 'USAGE') AS service_role_privileges_available
FROM (VALUES ('anon'), ('authenticated'), ('service_role'), ('authenticator'))
  AS wanted(role_name)
LEFT JOIN pg_catalog.pg_roles AS r ON r.rolname = wanted.role_name
LEFT JOIN pg_catalog.pg_roles AS svc ON svc.rolname = 'service_role'
LEFT JOIN pg_catalog.pg_namespace AS n ON n.nspname = 'public'
ORDER BY wanted.role_name;

-- 3b. Direct membership edges reachable from relevant roles. Also show
-- members of service_role. Option columns are NULL on older PG versions.
SELECT member.rolname AS member_role, parent.rolname AS granted_role,
       m.admin_option, to_jsonb(m)->>'inherit_option' AS inherit_option,
       to_jsonb(m)->>'set_option' AS set_option
FROM pg_catalog.pg_auth_members AS m
JOIN pg_catalog.pg_roles AS member ON member.oid = m.member
JOIN pg_catalog.pg_roles AS parent ON parent.oid = m.roleid
WHERE parent.rolname = 'service_role'
   OR EXISTS (
        SELECT 1 FROM pg_catalog.pg_roles AS root
        WHERE root.rolname IN ('anon', 'authenticated', 'service_role', 'authenticator')
          AND (root.oid = member.oid OR pg_catalog.pg_has_role(root.oid, member.oid, 'MEMBER'))
      )
ORDER BY member_role, granted_role;

-- 3c. Creation defaults for global and relevant schema scopes.
-- Match creator_role against the actual migration role before interpreting.
SELECT owner.rolname AS creator_role, COALESCE(n.nspname, '(global)') AS scope,
       d.defaclobjtype AS object_kind,
       CASE WHEN acl.grantee = 0::oid THEN 'PUBLIC'
            ELSE pg_catalog.pg_get_userbyid(acl.grantee) END AS grantee,
       acl.privilege_type, acl.is_grantable
FROM pg_catalog.pg_default_acl AS d
JOIN pg_catalog.pg_roles AS owner ON owner.oid = d.defaclrole
LEFT JOIN pg_catalog.pg_namespace AS n ON n.oid = d.defaclnamespace
LEFT JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) AS acl ON true
WHERE d.defaclobjtype IN ('n', 'r', 'f')
  AND (d.defaclnamespace = 0::oid OR n.nspname IN ('public', 'workplace_search_private'))
ORDER BY creator_role, scope, object_kind, grantee, acl.privilege_type;

-- 3d. Existing candidate RPC's effective callers, if it already exists.
SELECT r.rolname AS role_name, pg_catalog.pg_get_userbyid(p.proowner) AS function_owner,
       pg_catalog.pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'USAGE') AS schema_usage,
       pg_catalog.has_function_privilege(r.oid, p.oid, 'EXECUTE') AS effective_execute,
       r.rolsuper
FROM pg_catalog.pg_proc AS p
JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
CROSS JOIN pg_catalog.pg_roles AS r
WHERE n.nspname = 'public' AND p.proname = 'reserve_workplace_place_search'
  AND (r.rolname IN ('anon', 'authenticated', 'service_role', 'authenticator')
       OR pg_catalog.has_function_privilege(r.oid, p.oid, 'EXECUTE'))
ORDER BY identity_arguments, role_name;

-- 3e. Existing private schema and reservation access, if present.
SELECT r.rolname AS role_name,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'USAGE') AS private_usage,
       pg_catalog.has_schema_privilege(r.oid, n.oid, 'CREATE') AS private_create,
       c.oid IS NOT NULL AS reservations_exists,
       pg_catalog.has_any_column_privilege(r.oid, c.oid, 'SELECT') AS reservation_read,
       pg_catalog.has_any_column_privilege(r.oid, c.oid, 'INSERT') AS reservation_insert,
       pg_catalog.has_any_column_privilege(r.oid, c.oid, 'UPDATE') AS reservation_update,
       pg_catalog.has_table_privilege(r.oid, c.oid, 'DELETE,TRUNCATE') AS reservation_delete_or_truncate
FROM pg_catalog.pg_namespace AS n
LEFT JOIN pg_catalog.pg_class AS c
  ON c.relnamespace = n.oid AND c.relname = 'reservations' AND c.relkind IN ('r', 'p')
CROSS JOIN pg_catalog.pg_roles AS r
WHERE n.nspname = 'workplace_search_private'
  AND r.rolname IN ('anon', 'authenticated', 'service_role', 'authenticator')
ORDER BY role_name;

-- 4a. Profile contract and enum values. No reads from public.users.
WITH RECURSIVE types AS (
  SELECT a.attname, a.attnotnull, a.atttypid AS type_oid, a.atttypmod, 0 AS depth
  FROM pg_catalog.pg_attribute AS a
  WHERE a.attrelid = to_regclass('public.users') AND NOT a.attisdropped
    AND a.attnum > 0 AND a.attname IN ('user_id', 'role', 'status')
  UNION ALL
  SELECT x.attname, x.attnotnull, t.typbasetype, t.typtypmod, x.depth + 1
  FROM types AS x JOIN pg_catalog.pg_type AS t ON t.oid = x.type_oid
  WHERE t.typtype = 'd'
)
SELECT x.attname AS column_name, x.attnotnull AS column_not_null,
       x.depth AS domain_depth, n.nspname AS type_schema,
       pg_catalog.format_type(x.type_oid, x.atttypmod) AS data_type,
       t.typtype AS type_kind,
       ARRAY(SELECT e.enumlabel FROM pg_catalog.pg_enum AS e
             WHERE e.enumtypid = t.oid ORDER BY e.enumsortorder) AS enum_labels,
       ARRAY(SELECT pg_catalog.pg_get_constraintdef(k.oid)
             FROM pg_catalog.pg_constraint AS k WHERE k.contypid = t.oid) AS domain_constraints
FROM types AS x
JOIN pg_catalog.pg_type AS t ON t.oid = x.type_oid
JOIN pg_catalog.pg_namespace AS n ON n.oid = t.typnamespace
ORDER BY column_name, domain_depth;

-- 4b. Profile uniqueness/type checks, RLS policy definitions, and triggers.
SELECT c.conname AS constraint_name, c.convalidated, pg_catalog.pg_get_constraintdef(c.oid) AS definition
FROM pg_catalog.pg_constraint AS c
WHERE c.conrelid = to_regclass('public.users')
ORDER BY c.conname;

SELECT pg_catalog.pg_get_indexdef(i.indexrelid) AS index_definition, i.indisvalid
FROM pg_catalog.pg_index AS i
WHERE i.indrelid = to_regclass('public.users') AND i.indisunique
ORDER BY i.indexrelid;

SELECT policyname, permissive, roles, cmd, qual AS using_expression, with_check
FROM pg_catalog.pg_policies
WHERE (schemaname = 'public' AND tablename = 'users')
   OR (schemaname = 'workplace_search_private' AND tablename = 'reservations')
ORDER BY schemaname, tablename, policyname;

SELECT n.nspname AS schema_name, c.relname AS table_name, t.tgname,
       t.tgenabled, pg_catalog.pg_get_triggerdef(t.oid, true) AS definition
FROM pg_catalog.pg_trigger AS t
JOIN pg_catalog.pg_class AS c ON c.oid = t.tgrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE NOT t.tgisinternal
  AND ((n.nspname = 'public' AND c.relname = 'users')
       OR n.nspname = 'workplace_search_private')
ORDER BY schema_name, table_name, t.tgname;

-- 4c. Profile column grants. A true UPDATE is an investigation prompt.
-- RLS, triggers and RPCs must prevent unauthorized role/status changes.
SELECT r.rolname AS role_name, a.attname AS column_name,
       pg_catalog.has_column_privilege(r.oid, a.attrelid, a.attnum, 'SELECT') AS can_select,
       pg_catalog.has_column_privilege(r.oid, a.attrelid, a.attnum, 'UPDATE') AS can_update,
       pg_catalog.has_column_privilege(r.oid, a.attrelid, a.attnum, 'INSERT') AS can_insert
FROM pg_catalog.pg_attribute AS a
CROSS JOIN pg_catalog.pg_roles AS r
WHERE a.attrelid = to_regclass('public.users') AND NOT a.attisdropped
  AND a.attnum > 0 AND a.attname IN ('user_id', 'role', 'status')
  AND r.rolname IN ('anon', 'authenticated', 'service_role')
ORDER BY role_name, column_name;

-- 5a. Registered dependencies of existing candidate objects, in either direction.
WITH targets AS (
  SELECT 'pg_catalog.pg_proc'::regclass AS class_id, p.oid AS object_id
  FROM pg_catalog.pg_proc AS p JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'reserve_workplace_place_search'
  UNION ALL
  SELECT 'pg_catalog.pg_class'::regclass, c.oid
  FROM pg_catalog.pg_class AS c JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'workplace_search_private'
)
SELECT d.deptype,
       pg_catalog.pg_describe_object(d.classid, d.objid, d.objsubid) AS dependent_object,
       pg_catalog.pg_describe_object(d.refclassid, d.refobjid, d.refobjsubid) AS referenced_object
FROM pg_catalog.pg_depend AS d
WHERE EXISTS (
  SELECT 1 FROM targets AS t
  WHERE (d.classid = t.class_id AND d.objid = t.object_id)
     OR (d.refclassid = t.class_id AND d.refobjid = t.object_id)
)
ORDER BY dependent_object, referenced_object;

-- 5b. Database-wide DDL hooks may affect deployment. Names and event tags only.
SELECT evtname, evtevent, evtenabled, evttags, evtfoid::regprocedure AS handler
FROM pg_catalog.pg_event_trigger
ORDER BY evtname;

-- 6. Relevant catalog overrides. These are clues, not live gateway settings.
SELECT COALESCE(r.rolname, '(all roles)') AS role_scope,
       COALESCE(db.datname, '(all databases)') AS database_scope, setting
FROM pg_catalog.pg_db_role_setting AS s
LEFT JOIN pg_catalog.pg_roles AS r ON r.oid = s.setrole
LEFT JOIN pg_catalog.pg_database AS db ON db.oid = s.setdatabase
CROSS JOIN LATERAL unnest(s.setconfig) AS cfg(setting)
WHERE (s.setdatabase = 0::oid OR db.datname = current_database())
  AND (s.setrole = 0::oid OR r.rolname IN ('authenticator', 'service_role'))
  AND split_part(setting, '=', 1) IN ('default_transaction_isolation', 'pgrst.db_schemas')
ORDER BY role_scope, database_scope, setting;
