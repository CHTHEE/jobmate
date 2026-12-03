-- Review only. Additive Administrator read of explicitly linked dispute records.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

DO $preflight$
DECLARE v_deployment_approved boolean := true;
BEGIN
  IF v_deployment_approved IS NOT TRUE OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Explicit deployment approval and the postgres operator are required.';
  END IF;
  IF pg_catalog.to_regprocedure('auth.uid()') IS NULL OR NOT EXISTS (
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
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.pronamespace='public'::pg_catalog.regnamespace
      AND p.proname='get_admin_dispute_system_records_v1'
  ) THEN
    RAISE EXCEPTION 'Reviewed schema, identity or first-install requirements not met.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM (VALUES
    ('private.dispute_can_read(uuid,boolean)','e45dc60bc93bbd79dacce265c3312dcb','boolean'),
    ('private.compute_application_payable_bounds_v1(uuid)','f5da3ce528dfe4bc18e3b262f5d4c88c',
      'TABLE(payable_seconds numeric, payable_hours numeric, calculated_min_sen bigint, calculated_max_sen bigint, blocking_reason text)')
    ) e(signature,body_md5,return_type) WHERE NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid=pg_catalog.to_regprocedure(e.signature) AND p.prokind='f'
      AND p.proowner='postgres'::pg_catalog.regrole AND p.prosecdef
      AND p.provolatile='s' AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.pg_get_function_result(p.oid)=e.return_type
      AND pg_catalog.md5(pg_catalog.replace(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'),E'\r',E'\n'))=e.body_md5
      AND NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
    )
  ) THEN
    RAISE EXCEPTION 'Dispute authorization or payment authority differs from the reviewed contract.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c
    WHERE c.oid=pg_catalog.to_regclass('private.effective_work_attendance')
      AND c.relkind='v' AND c.relowner='postgres'::pg_catalog.regrole
      AND pg_catalog.md5(pg_catalog.pg_get_viewdef(c.oid,true))='085fb19aa45adce42720c9834db63a1d'
      AND NOT pg_catalog.has_table_privilege('anon',c.oid,'SELECT')
      AND NOT pg_catalog.has_table_privilege('authenticated',c.oid,'SELECT')
      AND NOT pg_catalog.has_table_privilege('service_role',c.oid,'SELECT')
  ) THEN
    RAISE EXCEPTION 'The reviewed effective attendance view is required.';
  END IF;
  IF EXISTS (
    SELECT 1 FROM (VALUES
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
    ) e(relation_name,column_name,type_name) WHERE NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_type t ON t.oid=a.atttypid
    WHERE a.attrelid=pg_catalog.to_regclass(e.relation_name)
      AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
      AND (t.typname=e.type_name OR e.type_name='label'
           AND (t.typname IN ('text','varchar') OR t.typtype='e'))
    )
  ) THEN
    RAISE EXCEPTION 'Required case records differ from the reviewed schema.';
  END IF;
END;
$preflight$;

CREATE FUNCTION public.get_admin_dispute_system_records_v1(
  p_dispute_id uuid,p_section text,p_shift_page integer DEFAULT 0
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  d public.disputes%ROWTYPE;
  a public.job_applications%ROWTYPE;
  w public.work_assignments%ROWTYPE;
  j public.job_postings%ROWTYPE;
  offer record;
  result jsonb;
  invalid_resolution_count bigint;
  shift_page_size CONSTANT integer := 8;
BEGIN
  IF auth.uid() IS NULL OR private.dispute_can_read(p_dispute_id,true) IS NOT TRUE THEN
    RAISE EXCEPTION 'Dispute system records are unavailable.' USING ERRCODE='42501';
  END IF;
  IF p_section IS NULL OR p_section NOT IN ('application','offer','attendance','closure','payment') THEN
    RAISE EXCEPTION 'Invalid system record section.' USING ERRCODE='22023';
  END IF;

  SELECT * INTO STRICT d FROM public.disputes WHERE dispute_id=p_dispute_id;
  IF p_shift_page IS NULL OR p_shift_page<0
     OR (p_shift_page>0 AND (p_section<>'attendance' OR d.assignment_id IS NOT NULL)) THEN
    RAISE EXCEPTION 'Invalid shift page.' USING ERRCODE='22023';
  END IF;
  IF (p_section='payment' AND d.category IS DISTINCT FROM 'payment')
     OR (p_section IN ('attendance','closure') AND d.category NOT IN ('work','payment')) THEN
    RAISE EXCEPTION 'This section is restricted to the relevant dispute categories.' USING ERRCODE='42501';
  END IF;

  IF d.assignment_id IS NOT NULL THEN
    SELECT * INTO w FROM public.work_assignments x
    WHERE x.assignment_id=d.assignment_id AND x.worker_id=d.worker_id AND x.company_id=d.company_id;
    IF NOT FOUND OR (d.application_id IS NOT NULL AND d.application_id IS DISTINCT FROM w.application_id) THEN
      RAISE EXCEPTION 'The case assignment could not be verified.' USING ERRCODE='42501';
    END IF;
  END IF;
  SELECT * INTO a FROM public.job_applications x
  WHERE x.application_id=COALESCE(d.application_id,w.application_id) AND x.applicant_id=d.worker_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'The case application could not be verified.' USING ERRCODE='42501';
  END IF;
  SELECT * INTO j FROM public.job_postings x WHERE x.job_id=a.job_id AND x.company_id=d.company_id;
  IF NOT FOUND OR (d.assignment_id IS NOT NULL AND w.job_id IS DISTINCT FROM j.job_id) THEN
    RAISE EXCEPTION 'The case job could not be verified.' USING ERRCODE='42501';
  END IF;

  IF p_section='application' THEN
    SELECT pg_catalog.jsonb_build_object(
      'job_title',j.title,'company',c.company_name,'worker',u.name,'employment_type',j.employment_type,
      'application_status',a.status,'applied_at',a.applied_at)
    INTO result FROM public.companies c CROSS JOIN public.users u
    WHERE c.company_id=d.company_id AND u.user_id=d.worker_id;

  ELSIF p_section='attendance' THEN
    WITH scoped_shifts AS MATERIALIZED (
      SELECT s.assignment_id,s.scheduled_start,s.scheduled_end,s.status,s.verification_status,s.verified_at
      FROM public.work_assignments s
      WHERE s.application_id=a.application_id AND s.worker_id=d.worker_id
        AND s.company_id=d.company_id AND s.job_id=j.job_id
        AND (d.assignment_id IS NULL OR s.assignment_id=d.assignment_id)
    ), totals AS (
      SELECT pg_catalog.count(*) AS total,
        pg_catalog.count(*) FILTER (WHERE s.status='completed') AS completed,
        pg_catalog.count(*) FILTER (WHERE s.status='completed'
          AND s.verification_status='verified' AND s.verified_at IS NOT NULL) AS verified,
        pg_catalog.count(*) FILTER (WHERE s.status='cancelled') AS cancelled,
        pg_catalog.count(*) FILTER (WHERE r.decision='confirmed_absent') AS confirmed_absent,
        pg_catalog.count(*) FILTER (WHERE r.assignment_id IS NOT NULL
          AND ROW(r.application_id,r.company_id,r.worker_id)
            IS DISTINCT FROM ROW(a.application_id,d.company_id,d.worker_id)) AS invalid_resolutions
      FROM scoped_shifts s
      LEFT JOIN public.work_attendance_resolutions r USING (assignment_id)
    ), page AS MATERIALIZED (
      SELECT s.* FROM scoped_shifts s
      WHERE (SELECT t.invalid_resolutions=0 FROM totals t)
      ORDER BY s.scheduled_start,s.assignment_id
      LIMIT shift_page_size OFFSET (p_shift_page::bigint * shift_page_size)
    ), details AS (
      SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'scheduled_start',s.scheduled_start,'scheduled_end',s.scheduled_end,'work_status',s.status,
        'attendance_status',CASE WHEN r.decision='confirmed_absent' THEN 'confirmed_absent'
          WHEN s.status='cancelled' THEN 'cancelled'
          WHEN r.decision='corrected' THEN 'corrected'
          WHEN effective.check_out_at IS NOT NULL THEN 'clocked_out'
          WHEN effective.check_in_at IS NOT NULL THEN 'clocked_in' ELSE 'no_attendance_recorded' END,
        'recorded_check_in',original.check_in_at,'recorded_check_out',original.check_out_at,
        'corrected_check_in',CASE WHEN r.decision='corrected' THEN effective.check_in_at END,
        'corrected_check_out',CASE WHEN r.decision='corrected' THEN effective.check_out_at END,
        'resolution',r.decision,'resolved_at',r.resolved_at,'resolution_reason',r.reason,
        'cancelled_at',x.cancelled_at,'cancellation_reason',x.cancellation_reason,
        'verification_status',s.verification_status,'verified_at',s.verified_at,
        'verified_by',verifier.name,'verification_history',COALESCE(activities.data,'[]'::jsonb))
        ORDER BY s.scheduled_start,s.assignment_id) AS shifts
      FROM page s
      LEFT JOIN public.work_attendance original USING (assignment_id)
      LEFT JOIN private.effective_work_attendance effective USING (assignment_id)
      LEFT JOIN public.work_attendance_resolutions r USING (assignment_id)
      LEFT JOIN public.work_assignment_cancellations x USING (assignment_id)
      LEFT JOIN LATERAL (
        SELECT u.name FROM public.work_verification_history h JOIN public.users u ON u.user_id=h.performed_by
        WHERE h.assignment_id=s.assignment_id AND h.action='verified' AND s.verification_status='verified'
        ORDER BY h.created_at DESC,h.verification_id DESC LIMIT 1
      ) verifier ON true
      LEFT JOIN LATERAL (
        SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('at',h.created_at,'action',h.action,
          'actor',u.name,'reason',h.note) ORDER BY h.created_at DESC,h.verification_id DESC) AS data
        FROM (
          SELECT h.created_at,h.verification_id,h.action,h.performed_by,h.note
          FROM public.work_verification_history h WHERE h.assignment_id=s.assignment_id
          ORDER BY h.created_at DESC,h.verification_id DESC LIMIT 10
        ) h LEFT JOIN public.users u ON u.user_id=h.performed_by
      ) activities ON true
    )
    SELECT pg_catalog.jsonb_build_object(
      'scope',CASE WHEN d.assignment_id IS NULL THEN 'application' ELSE 'assignment' END,
      'summary',CASE WHEN d.assignment_id IS NULL THEN pg_catalog.jsonb_build_object(
        'total',t.total,'completed',t.completed,'verified',t.verified,
        'cancelled',t.cancelled,'confirmed_absent',t.confirmed_absent) END,
      'shifts',COALESCE(details.shifts,'[]'::jsonb),
      'has_more',t.total>(p_shift_page::bigint+1)*shift_page_size),
      t.invalid_resolutions
    INTO result,invalid_resolution_count FROM totals t CROSS JOIN details;
    IF invalid_resolution_count>0 THEN
      RAISE EXCEPTION 'The case attendance resolution could not be verified.' USING ERRCODE='42501';
    END IF;

  ELSIF p_section='closure' THEN
    SELECT pg_catalog.jsonb_build_object(
      'status',CASE WHEN c.application_id IS NULL THEN 'open' ELSE 'closed' END,
      'closed_at',c.closed_at,'closed_by',u.name,'reason',c.closure_reason)
    INTO result FROM (SELECT a.application_id AS application_id) source
    LEFT JOIN public.job_engagement_closures c USING (application_id)
    LEFT JOIN public.users u ON u.user_id=c.closed_by;

  ELSIF p_section IN ('offer','payment') THEN
    SELECT o.offer_id,o.offer_version,o.employment_type,o.salary_period,
      o.salary_min_sen,o.salary_max_sen,e.occurred_at AS accepted_at
    INTO offer
    FROM private.application_compensation_offers_v1 o
    JOIN private.application_compensation_offer_events_v1 e
      ON e.application_id=o.application_id AND e.offer_id=o.offer_id AND e.offer_version=o.offer_version
    WHERE o.application_id=a.application_id AND o.offer_id=a.accepted_compensation_offer_id
      AND e.event_type='accepted' AND e.actor_id=d.worker_id;

    IF FOUND AND p_section='offer' THEN
      result:=pg_catalog.jsonb_build_object(
        'offer_version',offer.offer_version,'employment_type',offer.employment_type,
        'salary_period',offer.salary_period,'accepted_at',offer.accepted_at,
        'salary_min_sen',offer.salary_min_sen::text,'salary_max_sen',offer.salary_max_sen::text);
    ELSIF FOUND AND p_section='payment' THEN
      SELECT pg_catalog.jsonb_build_object(
        'bounds_source',CASE WHEN s.application_id IS NOT NULL THEN 'saved_salary_snapshot'
                             ELSE 'current_payment_calculation' END,
        'payable_hours',CASE WHEN s.application_id IS NOT NULL THEN pg_catalog.round(s.payable_seconds / 3600,4)
                              ELSE b.payable_hours END,
        'calculated_min_sen',COALESCE(s.calculated_min_sen,b.calculated_min_sen)::text,
        'calculated_max_sen',COALESCE(s.calculated_max_sen,b.calculated_max_sen)::text,
        'blocking_reason',b.blocking_reason,
        'proposal_version',s.proposal_version,'proposed_base_sen',s.proposed_base_sen::text,
        'proposal_status',s.proposal_status,'proposed_at',events.proposed_at,
        'responded_at',COALESCE(s.confirmed_at,events.declined_at),
        'confirmed_base_sen',s.confirmed_base_sen::text,'payment_status',p.payment_status,
        'payment_reference',p.payment_id,'bonus_sen',p.bonus_sen::text,'total_sen',p.total_sen::text,
        'recorded_at',p.recorded_at,'method_type',m.method_type,'bank_name',m.bank_name,
        'masked_identifier',CASE WHEN m.masked_identifier ~ '^\*{4}[0-9]{4}$' THEN m.masked_identifier END)
      INTO result FROM (SELECT a.application_id AS application_id) source
      LEFT JOIN private.application_payment_settlements_v1 s ON s.application_id=source.application_id
        AND s.offer_id=offer.offer_id AND s.offer_version=offer.offer_version
      LEFT JOIN private.application_demo_payments_v1 p ON p.application_id=source.application_id
        AND p.offer_id=offer.offer_id AND p.offer_version=offer.offer_version AND p.payment_status='demo_recorded'
      LEFT JOIN private.application_demo_payment_methods_v1 m ON m.payment_id=p.payment_id
        AND m.proposal_id=s.proposal_id
      LEFT JOIN LATERAL (
        SELECT pg_catalog.max(e.occurred_at) FILTER (WHERE e.event_type='proposed') AS proposed_at,
          pg_catalog.max(e.occurred_at) FILTER (WHERE e.event_type='declined') AS declined_at
        FROM private.application_payment_events_v1 e WHERE e.application_id=s.application_id
          AND e.offer_id=s.offer_id AND e.offer_version=s.offer_version
          AND e.proposal_id=s.proposal_id AND e.proposal_version=s.proposal_version
      ) events ON true
      LEFT JOIN LATERAL (
        SELECT b.* FROM private.compute_application_payable_bounds_v1(source.application_id) b
        WHERE s.application_id IS NULL
      ) b ON true;
    END IF;
  END IF;

  RETURN pg_catalog.jsonb_build_object('dispute_id',d.dispute_id,'section',p_section,'record',result);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_admin_dispute_system_records_v1(uuid,text,integer) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_admin_dispute_system_records_v1(uuid,text,integer) TO authenticated;

DO $postinstall$
BEGIN
  IF NOT EXISTS (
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
  ) THEN
    RAISE EXCEPTION 'Dispute system records post-install contract check failed.';
  END IF;
END;
$postinstall$;
COMMIT;
