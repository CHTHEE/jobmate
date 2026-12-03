-- Read-only catalog check. Run before and after approved installation.
WITH required_columns(relation_name,column_name,type_name) AS (
  VALUES
    ('public.users','user_id','uuid'),
    ('public.users','name','label'),
    ('public.disputes','dispute_id','uuid'),
    ('public.disputes','category','label'),
    ('public.disputes','application_id','uuid'),
    ('public.disputes','assignment_id','uuid'),
    ('public.disputes','worker_id','uuid'),
    ('public.disputes','company_id','uuid'),
    ('public.job_applications','application_id','uuid'),
    ('public.job_applications','job_id','uuid'),
    ('public.job_applications','applicant_id','uuid'),
    ('public.job_applications','status','label'),
    ('public.job_applications','applied_at','timestamptz'),
    ('public.job_applications','accepted_compensation_offer_id','uuid'),
    ('public.job_postings','job_id','uuid'),
    ('public.job_postings','company_id','uuid'),
    ('public.job_postings','title','label'),
    ('public.job_postings','employment_type','label'),
    ('public.companies','company_id','uuid'),
    ('public.companies','company_name','label'),
    ('public.work_assignments','assignment_id','uuid'),
    ('public.work_assignments','application_id','uuid'),
    ('public.work_assignments','job_id','uuid'),
    ('public.work_assignments','company_id','uuid'),
    ('public.work_assignments','worker_id','uuid'),
    ('public.work_assignments','scheduled_start','timestamptz'),
    ('public.work_assignments','scheduled_end','timestamptz'),
    ('public.work_assignments','status','label'),
    ('public.work_assignments','verification_status','label'),
    ('public.work_assignments','verified_at','timestamptz'),
    ('public.work_attendance','assignment_id','uuid'),
    ('public.work_attendance','check_in_at','timestamptz'),
    ('public.work_attendance','check_out_at','timestamptz'),
    ('private.effective_work_attendance','assignment_id','uuid'),
    ('private.effective_work_attendance','check_in_at','timestamptz'),
    ('private.effective_work_attendance','check_out_at','timestamptz'),
    ('public.work_attendance_resolutions','assignment_id','uuid'),
    ('public.work_attendance_resolutions','application_id','uuid'),
    ('public.work_attendance_resolutions','company_id','uuid'),
    ('public.work_attendance_resolutions','worker_id','uuid'),
    ('public.work_attendance_resolutions','decision','label'),
    ('public.work_attendance_resolutions','reason','label'),
    ('public.work_attendance_resolutions','resolved_at','timestamptz'),
    ('public.work_verification_history','assignment_id','uuid'),
    ('public.work_verification_history','verification_id','uuid'),
    ('public.work_verification_history','action','label'),
    ('public.work_verification_history','performed_by','uuid'),
    ('public.work_verification_history','note','label'),
    ('public.work_verification_history','created_at','timestamptz'),
    ('public.work_assignment_cancellations','assignment_id','uuid'),
    ('public.work_assignment_cancellations','cancelled_at','timestamptz'),
    ('public.work_assignment_cancellations','cancellation_reason','label'),
    ('public.job_engagement_closures','application_id','uuid'),
    ('public.job_engagement_closures','closed_by','uuid'),
    ('public.job_engagement_closures','closed_at','timestamptz'),
    ('public.job_engagement_closures','closure_reason','label'),
    ('private.application_compensation_offers_v1','application_id','uuid'),
    ('private.application_compensation_offers_v1','offer_id','uuid'),
    ('private.application_compensation_offers_v1','offer_version','int4'),
    ('private.application_compensation_offers_v1','employment_type','label'),
    ('private.application_compensation_offers_v1','salary_period','label'),
    ('private.application_compensation_offers_v1','salary_min_sen','int8'),
    ('private.application_compensation_offers_v1','salary_max_sen','int8'),
    ('private.application_compensation_offer_events_v1','application_id','uuid'),
    ('private.application_compensation_offer_events_v1','offer_id','uuid'),
    ('private.application_compensation_offer_events_v1','offer_version','int4'),
    ('private.application_compensation_offer_events_v1','actor_id','uuid'),
    ('private.application_compensation_offer_events_v1','event_type','label'),
    ('private.application_compensation_offer_events_v1','occurred_at','timestamptz'),
    ('private.application_payment_settlements_v1','application_id','uuid'),
    ('private.application_payment_settlements_v1','offer_id','uuid'),
    ('private.application_payment_settlements_v1','offer_version','int4'),
    ('private.application_payment_settlements_v1','payable_seconds','numeric'),
    ('private.application_payment_settlements_v1','calculated_min_sen','int8'),
    ('private.application_payment_settlements_v1','calculated_max_sen','int8'),
    ('private.application_payment_settlements_v1','proposal_id','uuid'),
    ('private.application_payment_settlements_v1','proposal_version','int4'),
    ('private.application_payment_settlements_v1','proposed_base_sen','int8'),
    ('private.application_payment_settlements_v1','proposal_status','label'),
    ('private.application_payment_settlements_v1','confirmed_base_sen','int8'),
    ('private.application_payment_settlements_v1','confirmed_at','timestamptz'),
    ('private.application_payment_events_v1','application_id','uuid'),
    ('private.application_payment_events_v1','offer_id','uuid'),
    ('private.application_payment_events_v1','offer_version','int4'),
    ('private.application_payment_events_v1','proposal_id','uuid'),
    ('private.application_payment_events_v1','proposal_version','int4'),
    ('private.application_payment_events_v1','event_type','label'),
    ('private.application_payment_events_v1','occurred_at','timestamptz'),
    ('private.application_demo_payments_v1','application_id','uuid'),
    ('private.application_demo_payments_v1','offer_id','uuid'),
    ('private.application_demo_payments_v1','offer_version','int4'),
    ('private.application_demo_payments_v1','payment_id','uuid'),
    ('private.application_demo_payments_v1','payment_status','label'),
    ('private.application_demo_payments_v1','bonus_sen','int8'),
    ('private.application_demo_payments_v1','total_sen','int8'),
    ('private.application_demo_payments_v1','recorded_at','timestamptz'),
    ('private.application_demo_payment_methods_v1','payment_id','uuid'),
    ('private.application_demo_payment_methods_v1','proposal_id','uuid'),
    ('private.application_demo_payment_methods_v1','method_type','label'),
    ('private.application_demo_payment_methods_v1','bank_name','label'),
    ('private.application_demo_payment_methods_v1','masked_identifier','label')
), required_routines(signature,body_md5,return_type) AS (
  VALUES
    ('private.dispute_can_read(uuid,boolean)','e45dc60bc93bbd79dacce265c3312dcb','boolean'),
    ('private.compute_application_payable_bounds_v1(uuid)','f5da3ce528dfe4bc18e3b262f5d4c88c',
      'TABLE(payable_seconds numeric, payable_hours numeric, calculated_min_sen bigint, calculated_max_sen bigint, blocking_reason text)')
)
SELECT 'baseline' AS section,'Restricted private schema and auth.uid()' AS object_name,
  CASE WHEN pg_catalog.to_regprocedure('auth.uid()') IS NOT NULL AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_namespace n
      WHERE n.nspname='private' AND n.nspowner='postgres'::pg_catalog.regrole
        AND NOT EXISTS (
          SELECT 1 FROM pg_catalog.aclexplode(COALESCE(n.nspacl,pg_catalog.acldefault('n',n.nspowner))) x
          WHERE x.privilege_type='CREATE' AND x.grantee<>n.nspowner
        )
        AND NOT EXISTS (
          SELECT 1 FROM pg_catalog.pg_roles r
          WHERE r.oid<>n.nspowner AND
            (NOT r.rolsuper OR r.rolname IN ('anon','authenticated','service_role','authenticator'))
            AND pg_catalog.has_schema_privilege(r.oid,n.oid,'CREATE')
        )
  ) THEN 'PASS' ELSE 'FAIL' END AS state
UNION ALL
SELECT 'baseline',e.signature,CASE WHEN EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid=pg_catalog.to_regprocedure(e.signature) AND p.prokind='f'
      AND p.proowner='postgres'::pg_catalog.regrole AND p.prosecdef
      AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.pg_get_function_result(p.oid)=e.return_type
      AND pg_catalog.md5(pg_catalog.replace(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'),E'\r',E'\n'))=e.body_md5
      AND NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
) THEN 'PASS' ELSE 'FAIL' END
FROM required_routines e
UNION ALL
SELECT 'baseline','private.effective_work_attendance',CASE WHEN EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c
    WHERE c.oid=pg_catalog.to_regclass('private.effective_work_attendance')
      AND c.relkind='v' AND c.relowner='postgres'::pg_catalog.regrole
      AND pg_catalog.md5(pg_catalog.pg_get_viewdef(c.oid,true))='085fb19aa45adce42720c9834db63a1d'
      AND NOT pg_catalog.has_table_privilege('anon',c.oid,'SELECT')
      AND NOT pg_catalog.has_table_privilege('authenticated',c.oid,'SELECT')
      AND NOT pg_catalog.has_table_privilege('service_role',c.oid,'SELECT')
) THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'baseline',e.relation_name||'.'||e.column_name,CASE WHEN EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_type t ON t.oid=a.atttypid
    WHERE a.attrelid=pg_catalog.to_regclass(e.relation_name)
      AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
      AND (t.typname=e.type_name OR e.type_name='label'
           AND (t.typname IN ('text','varchar') OR t.typtype='e'))
) THEN 'PASS' ELSE 'FAIL' END
FROM required_columns e
UNION ALL
SELECT 'install','public.get_admin_dispute_system_records_v1(uuid,text,integer)',
  CASE WHEN NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.pronamespace='public'::pg_catalog.regnamespace
      AND p.proname='get_admin_dispute_system_records_v1'
  ) THEN 'ABSENT' WHEN (
    SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc p
    WHERE p.pronamespace='public'::pg_catalog.regnamespace AND p.proname='get_admin_dispute_system_records_v1'
  )=1 AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid=pg_catalog.to_regprocedure('public.get_admin_dispute_system_records_v1(uuid,text,integer)')
      AND p.prokind='f' AND p.prorettype='jsonb'::pg_catalog.regtype
      AND p.proargnames=ARRAY['p_dispute_id','p_section','p_shift_page']::text[]
      AND p.pronargdefaults=1
      AND p.proowner='postgres'::pg_catalog.regrole AND p.prosecdef
      AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))='0f27a02d38b65261017456769a0a8361'
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) x
        WHERE x.grantor<>p.proowner OR (x.grantee<>p.proowner AND
          (x.grantee<>'authenticated'::pg_catalog.regrole OR x.is_grantable))
      )
  ) THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'runtime','Real JWT, case conflicts, shift scope and pagination, payment snapshot equivalence','REVIEW'
ORDER BY section,object_name;
