-- Manual rollback. The reviewed V2 endpoints and business records are preserved.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';

DO $preflight$
BEGIN
  IF current_user<>'postgres' OR EXISTS(SELECT 1 FROM (VALUES
    ('private.calculate_job_seeker_trust_score_v3(uuid)','c3209ca0ee0f62e7c39bbc1fc8dcc02c','sql',false),
    ('public.get_admin_job_seeker_internal_trust_v3(uuid)','e8ff7d59db48969769bb4b2b7e5bdd02','plpgsql',true),
    ('public.get_my_job_seeker_trust_score_v3()','43dff68e7132120159198fadde8f8755','plpgsql',true),
    ('public.get_admin_job_seeker_internal_trust_v2(uuid)','a911fba892d706759f78f32c6233622e','plpgsql',true),
    ('public.get_my_job_seeker_trust_score_v2()','8485ebe65adffdc5bca977063560aa17','plpgsql',true)
  ) e(signature,body_md5,language,client_execute)
    LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
    LEFT JOIN pg_catalog.pg_language l ON l.oid=p.prolang
    WHERE (p.oid IS NOT NULL AND p.proowner='postgres'::regrole
      AND p.prosecdef AND p.provolatile='s' AND p.prokind='f' AND NOT p.proretset AND NOT p.proisstrict
      AND p.prorettype='jsonb'::regtype AND l.lanname=e.language AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=e.body_md5
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=e.client_execute
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
        COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) g
        WHERE g.grantor<>p.proowner OR (g.grantee<>p.proowner AND
          (NOT e.client_execute OR g.grantee<>'authenticated'::regrole OR g.is_grantable)))) IS NOT TRUE
  ) THEN RAISE EXCEPTION 'Job Seeker Trust rollback baseline differs.'; END IF;
END;
$preflight$;

DROP FUNCTION public.get_admin_job_seeker_internal_trust_v3(uuid);
DROP FUNCTION public.get_my_job_seeker_trust_score_v3();
DROP FUNCTION private.calculate_job_seeker_trust_score_v3(uuid);

DO $postcheck$
BEGIN
  IF current_user<>'postgres' OR EXISTS(SELECT 1 FROM (VALUES
    ('public.get_admin_job_seeker_internal_trust_v2(uuid)','a911fba892d706759f78f32c6233622e','plpgsql',true),
    ('public.get_my_job_seeker_trust_score_v2()','8485ebe65adffdc5bca977063560aa17','plpgsql',true)
  ) e(signature,body_md5,language,client_execute)
    LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
    LEFT JOIN pg_catalog.pg_language l ON l.oid=p.prolang
    WHERE (p.oid IS NOT NULL AND p.proowner='postgres'::regrole
      AND p.prosecdef AND p.provolatile='s' AND p.prokind='f' AND NOT p.proretset AND NOT p.proisstrict
      AND p.prorettype='jsonb'::regtype AND l.lanname=e.language AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=e.body_md5
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=e.client_execute
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
        COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) g
        WHERE g.grantor<>p.proowner OR (g.grantee<>p.proowner AND
          (NOT e.client_execute OR g.grantee<>'authenticated'::regrole OR g.is_grantable)))) IS NOT TRUE
  ) THEN RAISE EXCEPTION 'Job Seeker Trust V2 rollback verification failed.'; END IF;
END;
$postcheck$;

NOTIFY pgrst,'reload schema';
COMMIT;
