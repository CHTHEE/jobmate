-- Read-only. Expected 6 PASS, 0 FAIL, 1 REVIEW.
BEGIN READ ONLY;
SET LOCAL search_path='';
WITH expected(signature,body_md5,language,client_execute) AS (VALUES
    ('private.calculate_job_seeker_trust_score_v3(uuid)','c3209ca0ee0f62e7c39bbc1fc8dcc02c','sql',false),
    ('public.get_admin_job_seeker_internal_trust_v3(uuid)','e8ff7d59db48969769bb4b2b7e5bdd02','plpgsql',true),
    ('public.get_my_job_seeker_trust_score_v3()','43dff68e7132120159198fadde8f8755','plpgsql',true),
    ('public.get_admin_job_seeker_internal_trust_v2(uuid)','a911fba892d706759f78f32c6233622e','plpgsql',true),
    ('public.get_my_job_seeker_trust_score_v2()','8485ebe65adffdc5bca977063560aa17','plpgsql',true)
), checks AS (
  SELECT e.signature AS check_name,
    CASE WHEN p.oid IS NOT NULL AND p.proowner='postgres'::regrole
      AND p.prosecdef AND p.provolatile='s' AND p.prokind='f' AND NOT p.proretset AND NOT p.proisstrict
      AND p.prorettype='jsonb'::regtype AND l.lanname=e.language AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=e.body_md5
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=e.client_execute
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
        COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) g
        WHERE g.grantor<>p.proowner OR (g.grantee<>p.proowner AND
          (NOT e.client_execute OR g.grantee<>'authenticated'::regrole OR g.is_grantable))) THEN 'PASS' ELSE 'FAIL' END AS state,
    pg_catalog.jsonb_build_object('expected_md5',e.body_md5,'actual_md5',pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')))::text AS detail
  FROM expected e LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
    LEFT JOIN pg_catalog.pg_language l ON l.oid=p.prolang
  UNION ALL
  SELECT 'effective Attendance dependency',CASE WHEN c.relkind='v' AND c.relowner='postgres'::regrole
    AND NOT EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
      WHERE pg_catalog.has_any_column_privilege(r.role_name,c.oid,'SELECT')) THEN 'PASS' ELSE 'FAIL' END,
    'Owner-only Attendance projection. The candidate checks column types and source dependencies.'
  FROM (VALUES ('private.effective_work_attendance')) d(relation_name)
  LEFT JOIN pg_catalog.pg_class c ON c.oid=pg_catalog.to_regclass(d.relation_name)
  UNION ALL
  SELECT 'Runtime verification','REVIEW','JWT, event mappings, corrections, and account transitions require runtime verification.'
)
SELECT check_name,state,detail FROM checks
ORDER BY CASE state WHEN 'FAIL' THEN 0 WHEN 'REVIEW' THEN 2 ELSE 1 END,check_name;
COMMIT;
