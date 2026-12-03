-- Before installation, expect PASS dependencies and all six objects ABSENT.
-- After installation, expect PASS dependencies and all six objects PASS.
-- Runs no business RPCs and reads no user or profile records.
WITH required(relation_name,column_name,type_group) AS (
  VALUES
    ('public.users','user_id','uuid'), ('public.users','name','text'),
    ('public.users','role','label'), ('public.users','status','label'),
    ('public.users','profile_image_url','text'),
    ('public.job_seeker_profiles','user_id','uuid'),
    ('public.job_seeker_profiles','headline','text'),
    ('public.job_seeker_profiles','bio','text'),
    ('public.employer_profiles','user_id','uuid'),
    ('public.employer_profiles','job_title','text'),
    ('public.employer_profiles','bio','text'),
    ('public.employer_profiles','department','text'),
    ('public.employer_profiles','professional_experience','text'),
    ('public.job_seeker_skills','user_id','uuid'),
    ('public.job_seeker_skills','skill_name','text'),
    ('public.job_seeker_skills','proficiency','text'),
    ('public.job_seeker_education','user_id','uuid'),
    ('public.job_seeker_education','institution','text'),
    ('public.job_seeker_education','qualification','text'),
    ('public.job_seeker_education','field_of_study','text'),
    ('public.job_seeker_education','started_on','date'),
    ('public.job_seeker_education','completed_on','date'),
    ('public.job_seeker_education','is_current','boolean'),
    ('public.job_seeker_work_experiences','user_id','uuid'),
    ('public.job_seeker_work_experiences','job_title','text'),
    ('public.job_seeker_work_experiences','employer_name','text'),
    ('public.job_seeker_work_experiences','started_on','date'),
    ('public.job_seeker_work_experiences','ended_on','date'),
    ('public.job_seeker_work_experiences','is_current','boolean'),
    ('public.job_applications','application_id','uuid'),
    ('public.job_applications','applicant_id','uuid'),
    ('public.job_applications','job_id','uuid'),
    ('public.job_postings','job_id','uuid'),
    ('public.job_postings','company_id','uuid'),
    ('storage.buckets','id','text'), ('storage.buckets','public','boolean'),
    ('storage.objects','bucket_id','text'), ('storage.objects','name','text'),
    ('storage.objects','owner_id','text')
), expected_functions(signature,body_md5,authenticated_execute,result,definer,volatility) AS (
  VALUES
    ('public.get_my_people_profile_visibility_v1()','3c40e9a236e76951f7dc93b3717224b9',true,'boolean',true,'s'),
    ('public.set_my_people_profile_visibility_v1(boolean,uuid)','d66b7674fcf12e289a971a7b336f8206',true,'boolean',true,'v'),
    ('private.public_people_profile_rows_v1(uuid,text)','2d3c52eb274c570c59fd49b3645b4b9d',false,
      'TABLE(user_id uuid, display_name text, role text, headline text, avatar_path text)',false,'s'),
    ('public.search_public_people_v1(text)','4c56021f64e55caf0dc6b7047dadf20f',true,
      'TABLE(user_id uuid, display_name text, role text, headline text, avatar_path text)',true,'s'),
    ('public.get_public_people_profile_v1(uuid)','dab6f88162cb9a34aa8f097e8150653b',true,
      'TABLE(user_id uuid, display_name text, role text, headline text, avatar_path text, about_me text, skills jsonb, education jsonb, work_experience jsonb, department text, professional_experience text, reputation_core_average numeric, reputation_rated_application_count integer)',true,'s')
), optional_reputation(signature,result) AS (
  VALUES
    ('public.get_my_worker_reputation()',
      'TABLE(core_average numeric, published_application_count integer, rated_application_count integer, verified_completed_shift_count integer)'),
    ('public.get_applicant_reputation_for_company_v1(uuid)',
      'TABLE(application_id uuid, core_average numeric, published_application_count integer, rated_application_count integer, verified_completed_shift_count integer)'),
    ('public.get_admin_job_seeker_reputation_v1(uuid)',
      'TABLE(target_user_id uuid, core_average numeric, published_application_count integer, rated_application_count integer, verified_completed_shift_count integer)'),
    ('public.can_manage_company_jobs(uuid)','boolean')
), visibility_objects AS (
  SELECT pg_catalog.to_regclass('private.people_profile_visibility_v1') AS table_oid,
         pg_catalog.to_regtype('private.people_profile_visibility_v1') AS type_oid,
         pg_catalog.to_regclass('private.people_profile_visibility_public_v1') AS index_oid
), function_counts AS (
  SELECT n.nspname,p.proname,pg_catalog.count(*) AS matches
  FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname IN ('public','private')
  GROUP BY n.nspname,p.proname
)
SELECT 'column' AS check_name, r.relation_name||'.'||r.column_name AS object_name,
  CASE WHEN (CASE WHEN r.type_group='boolean' THEN a.atttypid='pg_catalog.bool'::pg_catalog.regtype
    ELSE t.typname=r.type_group OR r.type_group IN ('text','label')
      AND (t.typname IN ('text','varchar') OR r.type_group='label' AND t.typtype='e')
  END) THEN 'PASS' ELSE 'FAIL' END AS state,
  pg_catalog.format('Expected %s; found %s (catalog %s)',r.type_group,
    COALESCE(pg_catalog.format_type(a.atttypid,a.atttypmod),'missing'),
    COALESCE(t.typname::text,'missing')) AS detail
FROM required r
LEFT JOIN pg_catalog.pg_attribute a ON a.attrelid=pg_catalog.to_regclass(r.relation_name)
  AND a.attname=r.column_name AND a.attnum>0 AND NOT a.attisdropped
LEFT JOIN pg_catalog.pg_type t ON t.oid=a.atttypid
UNION ALL
SELECT 'unique user lookup', r.relation_name,
  CASE WHEN EXISTS (
    SELECT 1 FROM pg_catalog.pg_index i
    JOIN pg_catalog.pg_attribute a ON a.attrelid=i.indrelid AND a.attname='user_id'
    WHERE i.indrelid=pg_catalog.to_regclass(r.relation_name)
      AND i.indisvalid AND i.indisunique AND i.indnkeyatts=1
      AND i.indpred IS NULL AND i.indkey[0]=a.attnum
  ) THEN 'PASS' ELSE 'FAIL' END,
  NULL::text
FROM (VALUES ('public.users'),('public.job_seeker_profiles'),('public.employer_profiles')) r(relation_name)
UNION ALL
SELECT 'prerequisites','postgres and auth.uid()',
  CASE WHEN current_user='postgres' AND pg_catalog.to_regprocedure('auth.uid()') IS NOT NULL
    THEN 'PASS' ELSE 'FAIL' END,
  NULL::text
UNION ALL
SELECT 'schema security','private',
  CASE WHEN n.nspowner='postgres'::pg_catalog.regrole
    AND NOT EXISTS (
      SELECT 1 FROM pg_catalog.aclexplode(COALESCE(n.nspacl,pg_catalog.acldefault('n',n.nspowner))) a
      WHERE a.privilege_type='CREATE' AND a.grantee<>n.nspowner
    )
    AND NOT EXISTS (
      -- Test effective CREATE, including inherited access.
      SELECT 1 FROM pg_catalog.pg_roles r
      WHERE r.oid<>n.nspowner
        AND (NOT r.rolsuper OR r.rolname IN ('anon','authenticated','service_role','authenticator'))
        AND pg_catalog.has_schema_privilege(r.oid,n.oid,'CREATE')
    )
    THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN n.oid IS NULL THEN 'Schema missing'
       ELSE pg_catalog.format('Owner %s; %s ACL %s',pg_catalog.pg_get_userbyid(n.nspowner),
         CASE WHEN n.nspacl IS NULL THEN 'default' ELSE 'explicit' END,
         COALESCE(n.nspacl,pg_catalog.acldefault('n',n.nspowner))::text) END
FROM (VALUES ('private')) s(schema_name)
LEFT JOIN pg_catalog.pg_namespace n ON n.nspname=s.schema_name
UNION ALL
SELECT 'optional Reputation dependency',e.signature,
  CASE WHEN p.oid IS NULL OR NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
    THEN 'OPTIONAL_UNAVAILABLE'
    WHEN pg_catalog.pg_get_function_result(p.oid)=e.result AND p.prosecdef
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
    THEN 'PASS' ELSE 'FAIL' END,
  NULL::text
FROM optional_reputation e
LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
UNION ALL
SELECT 'function',f.signature,
  CASE WHEN p.oid IS NULL AND c.matches IS NULL THEN 'ABSENT'
    WHEN c.matches=1 AND p.proowner='postgres'::pg_catalog.regrole
      AND p.prokind='f' AND p.prosecdef=f.definer AND p.provolatile::text=f.volatility
      AND p.proconfig=ARRAY['search_path=""']::text[]
      AND pg_catalog.pg_get_function_result(p.oid)=f.result
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=f.body_md5
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=f.authenticated_execute
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
        WHERE a.grantor<>p.proowner OR (a.grantee<>p.proowner AND
          (a.grantee<>'authenticated'::pg_catalog.regrole OR a.is_grantable OR NOT f.authenticated_execute))
      )
    THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN c.matches IS NOT NULL AND (p.oid IS NULL OR c.matches<>1)
    THEN 'Unexpected same-name function or overload'
    ELSE NULL::text END
FROM expected_functions f
LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(f.signature)
LEFT JOIN function_counts c ON c.nspname=pg_catalog.split_part(f.signature,'.',1)
  AND c.proname=pg_catalog.split_part(pg_catalog.split_part(f.signature,'.',2),'(',1)
UNION ALL
SELECT 'visibility storage','private.people_profile_visibility_v1',
  CASE WHEN s.table_oid IS NULL AND s.type_oid IS NULL AND s.index_oid IS NULL THEN 'ABSENT'
    WHEN c.relkind='r' AND c.relowner='postgres'::pg_catalog.regrole
      AND c.relrowsecurity AND NOT c.relforcerowsecurity
      AND pg_catalog.pg_get_expr(d.adbin,d.adrelid)='false'
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy p WHERE p.polrelid=c.oid)
      AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_constraint k
        WHERE k.conrelid=c.oid AND k.contype='p' AND k.conkey=ARRAY[u.attnum]
      )
      AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_constraint k
        JOIN pg_catalog.pg_attribute ref ON ref.attrelid=k.confrelid AND ref.attname='user_id'
        WHERE k.conrelid=c.oid AND k.contype='f' AND k.convalidated AND k.confdeltype='c'
          AND k.conkey=ARRAY[u.attnum] AND k.confkey=ARRAY[ref.attnum]
          AND k.confrelid=pg_catalog.to_regclass('public.users')
      )
      AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_index i
        WHERE i.indrelid=c.oid AND i.indisvalid AND i.indnkeyatts=1 AND i.indkey[0]=u.attnum
          AND i.indexrelid=s.index_oid
          AND pg_catalog.pg_get_expr(i.indpred,i.indrelid)='is_public'
      )
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.aclexplode(COALESCE(c.relacl,pg_catalog.acldefault('r',c.relowner))) a
        WHERE a.grantee<>c.relowner OR a.grantor<>c.relowner
      )
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_attribute a
        CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) acl
        WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped
          AND (acl.grantee<>c.relowner OR acl.grantor<>c.relowner)
      )
      AND NOT EXISTS (
        SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
        WHERE pg_catalog.has_table_privilege(r.role_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
          OR pg_catalog.has_any_column_privilege(r.role_name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')
      )
    THEN 'PASS' ELSE 'FAIL' END,
  CASE WHEN s.table_oid IS NULL AND (s.type_oid IS NOT NULL OR s.index_oid IS NOT NULL)
    THEN 'Unexpected visibility type or index'
    ELSE NULL::text END
FROM visibility_objects s
LEFT JOIN pg_catalog.pg_class c ON c.oid=s.table_oid
LEFT JOIN pg_catalog.pg_attribute u ON u.attrelid=c.oid AND u.attname='user_id'
  AND NOT u.attisdropped AND u.atttypid='pg_catalog.uuid'::pg_catalog.regtype AND u.attnotnull
LEFT JOIN pg_catalog.pg_attribute b ON b.attrelid=c.oid AND b.attname='is_public'
  AND NOT b.attisdropped AND b.atttypid='pg_catalog.bool'::pg_catalog.regtype AND b.attnotnull
LEFT JOIN pg_catalog.pg_attrdef d ON d.adrelid=c.oid AND d.adnum=b.attnum
ORDER BY check_name,object_name;
