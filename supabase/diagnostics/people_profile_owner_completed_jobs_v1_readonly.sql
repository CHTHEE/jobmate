-- Before installation expect six PASS and one ABSENT. After installation expect seven PASS.
-- Catalog only. This query does not read profiles, applications or work records.
WITH required(relation_name,column_name,type_group) AS (
  VALUES
    ('public.job_engagement_closures','application_id','uuid'),
    ('public.job_applications','application_id','uuid'),
    ('public.job_applications','applicant_id','uuid'),
    ('public.job_applications','job_id','uuid'),
    ('public.job_applications','status','label')
)
SELECT r.relation_name||'.'||r.column_name AS object_name,
  CASE WHEN EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_type t ON t.oid=a.atttypid
    WHERE a.attrelid=pg_catalog.to_regclass(r.relation_name)
      AND a.attname=r.column_name AND a.attnum>0 AND NOT a.attisdropped
      AND (t.typname=r.type_group OR r.type_group='label'
        AND (t.typname IN ('text','varchar') OR t.typtype='e'))
  ) THEN 'PASS' ELSE 'FAIL' END AS state
FROM required r
UNION ALL
SELECT 'private.public_people_profile_rows_v1(uuid,text)',
  CASE WHEN EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid=pg_catalog.to_regprocedure('private.public_people_profile_rows_v1(uuid,text)')
      AND p.proowner='postgres'::pg_catalog.regrole
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))='2d3c52eb274c570c59fd49b3645b4b9d'
  ) THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'public.get_my_people_profile_completed_jobs_v1(uuid)',
  CASE WHEN p.oid IS NULL AND NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc other
    WHERE other.pronamespace=pg_catalog.to_regnamespace('public')
      AND other.proname='get_my_people_profile_completed_jobs_v1'
  ) THEN 'ABSENT'
    WHEN p.proowner='postgres'::pg_catalog.regrole AND p.prosecdef AND p.provolatile='s'
      AND p.proconfig=ARRAY['search_path=""']::text[]
      AND pg_catalog.pg_get_function_result(p.oid)='bigint'
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))='90482f1e555c2830d7c98ce4c6500fae'
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
        WHERE a.grantor<>p.proowner OR (a.grantee<>p.proowner AND
          (a.grantee<>'authenticated'::pg_catalog.regrole OR a.is_grantable))
      )
    THEN 'PASS' ELSE 'FAIL' END
FROM (VALUES (pg_catalog.to_regprocedure('public.get_my_people_profile_completed_jobs_v1(uuid)'))) f(oid)
LEFT JOIN pg_catalog.pg_proc p ON p.oid=f.oid
ORDER BY object_name;
