  -- Read-only catalog diagnostic for Professional Sharing. Run before and after approved deployment.
  -- Before installation expect all dependencies PASS and the four install objects ABSENT.
  -- After installation expect all four install objects PASS. Runtime remains REVIEW.
  WITH baseline(signature,hashes,client_execute) AS (
    VALUES
        ('public.get_public_people_profile_v1(uuid)',ARRAY['dab6f88162cb9a34aa8f097e8150653b'],true),
        ('public.get_my_worker_reputation()',ARRAY['cbee8645e20e8debb42af3681eea0fed'],true),
        ('public.get_my_worker_reputation_breakdown_v1()',ARRAY['ee05d6d01ae1d459d8a0b580728e7bff'],true),
        ('private.reputation_released_evaluations_v1(uuid,uuid,text)',ARRAY['21ccbc4925c3390542869d390f0c2027'],false),
        ('private.reputation_eligible_employer_evaluations_v2(uuid,uuid)',
          ARRAY['0f5a44acca0cd26652e3659d4767f91c','aca49a01b377fabcb9ac53a56547d55b'],false)
  ), required_columns(relation_name,column_name,type_group) AS (
    VALUES
        ('public.users','user_id','uuid'),('public.users','role','label'),('public.users','status','label'),
        ('public.job_engagement_closures','application_id','uuid'),
        ('public.job_applications','job_id','uuid'),('public.job_applications','application_id','uuid'),
        ('public.job_applications','applicant_id','uuid'),('public.job_applications','status','label'),
        ('public.job_postings','job_id','uuid'),('public.job_postings','company_id','uuid'),
        ('public.work_assignments','assignment_id','uuid'),('public.work_assignments','application_id','uuid'),
        ('public.work_assignments','worker_id','uuid'),('public.work_assignments','job_id','uuid'),
        ('public.work_assignments','company_id','uuid'),('public.work_assignments','status','label'),
        ('public.work_assignments','verification_status','label'),('public.work_assignments','verified_at','timestamptz'),
        ('public.disputes','application_id','uuid'),('public.disputes','assignment_id','uuid'),
        ('public.disputes','status','label'),
        ('public.application_soft_skill_evaluation_ratings','evaluation_id','uuid'),
        ('public.application_soft_skill_evaluation_ratings','skill_id','label'),
        ('public.application_soft_skill_evaluation_ratings','rating','rating'),
        ('public.application_soft_skill_evaluation_ratings','not_observed','bool'),
        ('public.evaluation_skill_library','skill_id','label'),('public.evaluation_skill_library','skill_group','label'),
        ('public.evaluation_skill_library','label','label')
  ), installed(signature,body_md5,volatility) AS (
    VALUES
        ('public.get_my_people_profile_sharing_v1()','a73ffcf893529c95052cc69808a77fbb','s'),
        ('public.set_my_people_profile_sharing_v1(uuid,text,boolean)','10ef31a4527c301f286f1595b0978b20','v'),
        ('public.get_public_people_profile_v2(uuid)','d0c27753681be7a01cdda835c668a89d','s')
  ), checks AS (
    SELECT 'baseline' AS section,'auth.uid() / private schema' AS object_name,
      CASE WHEN pg_catalog.to_regprocedure('auth.uid()') IS NOT NULL AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_namespace n WHERE n.nspname='private'
          AND n.nspowner='postgres'::pg_catalog.regrole
          AND NOT EXISTS (
            SELECT 1 FROM pg_catalog.aclexplode(COALESCE(n.nspacl,pg_catalog.acldefault('n',n.nspowner))) a
            WHERE a.privilege_type='CREATE' AND a.grantee<>n.nspowner
          )
          AND NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_roles r
            WHERE r.oid<>n.nspowner
              AND (NOT r.rolsuper OR r.rolname IN ('anon','authenticated','service_role','authenticator'))
              AND pg_catalog.has_schema_privilege(r.oid,n.oid,'CREATE')
          )
      ) THEN 'PASS' ELSE 'FAIL' END AS state
    UNION ALL
    SELECT 'baseline',e.signature,
      CASE WHEN EXISTS (
        SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(e.signature)
          AND p.prokind='f' AND p.proowner='postgres'::pg_catalog.regrole AND p.prosecdef AND p.provolatile='s'
          AND p.proconfig=ARRAY['search_path=""']
          AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=ANY(e.hashes)
          AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=e.client_execute
          AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
          AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      ) THEN 'PASS' ELSE 'FAIL' END
    FROM baseline e
    UNION ALL
    SELECT 'baseline',e.relation_name||'.'||e.column_name,
      CASE WHEN EXISTS (
        SELECT 1 FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_type t ON t.oid=a.atttypid
        WHERE a.attrelid=pg_catalog.to_regclass(e.relation_name)
          AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
          AND (t.typname=e.type_group
            OR e.type_group='label' AND (t.typname IN ('text','varchar') OR t.typtype='e')
            OR e.type_group='rating' AND t.typname IN ('int2','int4','int8','numeric'))
      ) THEN 'PASS' ELSE 'FAIL' END
    FROM required_columns e
    UNION ALL
    SELECT 'baseline','closure-to-application foreign key',
      CASE WHEN EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid=pg_catalog.to_regclass('public.job_engagement_closures')
        AND c.confrelid=pg_catalog.to_regclass('public.job_applications')
        AND c.contype='f' AND c.convalidated
        AND pg_catalog.pg_get_constraintdef(c.oid) LIKE 'FOREIGN KEY (application_id) REFERENCES %job_applications(application_id)%'
      ) THEN 'PASS' ELSE 'FAIL' END
    UNION ALL
    SELECT 'install object',e.signature,
      CASE WHEN (
        SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc p
        WHERE p.pronamespace='public'::pg_catalog.regnamespace AND p.proname=pg_catalog.split_part(pg_catalog.split_part(e.signature,'(',1),'.',2)
      )=0 THEN 'ABSENT'
      WHEN (
        SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc p
        WHERE p.pronamespace='public'::pg_catalog.regnamespace AND p.proname=pg_catalog.split_part(pg_catalog.split_part(e.signature,'(',1),'.',2)
      )=1 AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(e.signature)
          AND p.prokind='f' AND p.proowner='postgres'::pg_catalog.regrole AND p.prosecdef
          AND p.provolatile::text=e.volatility AND p.prorettype='jsonb'::pg_catalog.regtype
          AND p.proconfig=ARRAY['search_path=""']
          AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=e.body_md5
          AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
          AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
          AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
          AND NOT EXISTS (
            SELECT 1 FROM pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
            WHERE a.grantor<>p.proowner OR (a.grantee<>p.proowner AND
              (a.grantee<>'authenticated'::pg_catalog.regrole OR a.is_grantable))
          )
      ) THEN 'PASS' ELSE 'FAIL' END
    FROM installed e
    UNION ALL
    SELECT 'install object','private.people_profile_professional_sharing_v1',
      CASE WHEN pg_catalog.to_regclass('private.people_profile_professional_sharing_v1') IS NULL
        AND pg_catalog.to_regtype('private.people_profile_professional_sharing_v1') IS NULL THEN 'ABSENT'
      WHEN EXISTS (
        SELECT 1 FROM pg_catalog.pg_class c
      WHERE c.oid=pg_catalog.to_regclass('private.people_profile_professional_sharing_v1')
        AND c.relkind='r' AND c.relowner='postgres'::pg_catalog.regrole AND c.relrowsecurity
        AND EXISTS (
          SELECT 1 FROM pg_catalog.pg_attribute u
          JOIN pg_catalog.pg_attribute target ON target.attrelid=pg_catalog.to_regclass('public.users')
            AND target.attname='user_id' AND target.attnum>0 AND NOT target.attisdropped
          WHERE u.attrelid=c.oid AND u.attname='user_id' AND u.attnum>0 AND NOT u.attisdropped
            AND u.atttypid='pg_catalog.uuid'::pg_catalog.regtype AND u.attnotnull
            AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint k
              WHERE k.conrelid=c.oid AND k.contype='p' AND k.conkey=ARRAY[u.attnum])
            AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint k
              WHERE k.conrelid=c.oid AND k.contype='f' AND k.convalidated AND k.confdeltype='c'
                AND k.confrelid=target.attrelid AND k.conkey=ARRAY[u.attnum] AND k.confkey=ARRAY[target.attnum])
        )
        AND (
          SELECT pg_catalog.count(*) FROM pg_catalog.pg_attribute a
          JOIN pg_catalog.pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
          WHERE a.attrelid=c.oid AND a.attname IN ('share_reputation','share_achievements')
            AND a.attnum>0 AND NOT a.attisdropped
            AND a.atttypid='pg_catalog.bool'::pg_catalog.regtype AND a.attnotnull
            AND pg_catalog.pg_get_expr(d.adbin,d.adrelid)='false'
        )=2
        AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy policy WHERE policy.polrelid=c.oid)
        AND NOT EXISTS (
          SELECT 1 FROM pg_catalog.aclexplode(COALESCE(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
          WHERE a.grantee<>c.relowner OR a.grantor<>c.relowner
        )
        AND NOT EXISTS (
          SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
          WHERE pg_catalog.has_table_privilege(r.role_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
            OR pg_catalog.has_any_column_privilege(r.role_name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')
        )
      ) THEN 'PASS' ELSE 'FAIL' END
    UNION ALL
    SELECT 'runtime','consent changes, authorization and aggregate equivalence','REVIEW'
  )
  SELECT section,object_name,state FROM checks ORDER BY section,object_name;
