-- Review the impact preview before approving this additive cutover.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $preflight$
DECLARE spec record;
BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_namespace n
      WHERE n.nspname='private' AND n.nspowner='postgres'::regrole)
    OR EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
      WHERE pg_catalog.has_schema_privilege(r.role_name,'private','CREATE')) THEN
    RAISE EXCEPTION 'The reviewed private schema is required.';
  END IF;
  FOR spec IN SELECT * FROM (VALUES
    ('public.get_admin_job_seeker_internal_trust_v2(uuid)','a911fba892d706759f78f32c6233622e','plpgsql',true,'jsonb'),
    ('public.get_my_job_seeker_trust_score_v2()','8485ebe65adffdc5bca977063560aa17','plpgsql',true,'jsonb'),
    ('private.dispute_effective_report_classified_v1(uuid,uuid)','20862d8c3d820b24e3ebf440cb6c4369','sql',false,'boolean')
  ) e(signature,body_md5,language,client_execute,result_type)
  LOOP
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_language l ON l.oid=p.prolang
      WHERE p.oid=pg_catalog.to_regprocedure(spec.signature) AND p.proowner='postgres'::regrole
        AND p.prosecdef AND p.provolatile='s' AND p.prokind='f' AND NOT p.proretset AND NOT p.proisstrict
        AND p.prorettype=pg_catalog.to_regtype(spec.result_type) AND l.lanname=spec.language
        AND p.proconfig=ARRAY['search_path=""']
        AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=spec.body_md5
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=spec.client_execute
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
        AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
          COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) g
          WHERE g.grantor<>p.proowner OR (g.grantee<>p.proowner AND
            (NOT spec.client_execute OR g.grantee<>'authenticated'::regrole OR g.is_grantable)))) THEN
      RAISE EXCEPTION 'Reviewed Job Seeker Trust dependency differs: %.',spec.signature;
    END IF;
  END LOOP;
  IF EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
    WHERE (n.nspname,p.proname) IN (('private','calculate_job_seeker_trust_score_v3'),
      ('public','get_admin_job_seeker_internal_trust_v3'),('public','get_my_job_seeker_trust_score_v3'))) THEN
    RAISE EXCEPTION 'Job Seeker Trust V3 function name already exists.';
  END IF;
  IF EXISTS(SELECT 1 FROM (VALUES ('public.job_engagement_closures'),('public.work_assignment_cancellations'),
      ('public.work_attendance_resolutions'),('private.dispute_incidents_v1'),('private.dispute_incident_links_v1'),
      ('private.dispute_finding_events_v1'),('private.dispute_correction_reviews_v1')) d(relation_name)
    LEFT JOIN pg_catalog.pg_class c ON c.oid=pg_catalog.to_regclass(d.relation_name)
    WHERE c.oid IS NULL OR c.relowner<>'postgres'::regrole OR NOT c.relrowsecurity
      OR EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
        WHERE pg_catalog.has_table_privilege(r.role_name,c.oid,'INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER')
          OR pg_catalog.has_any_column_privilege(r.role_name,c.oid,'INSERT, UPDATE'))) THEN
    RAISE EXCEPTION 'Reviewed evidence journals and their restricted write access are required.';
  END IF;

  -- Validate the canonical view structurally. Deparsed SQL can differ with search_path.
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_class c
      WHERE c.oid=pg_catalog.to_regclass('private.effective_work_attendance')
        AND c.relkind='v' AND c.relowner='postgres'::regrole
        AND NOT EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
          WHERE pg_catalog.has_any_column_privilege(r.role_name,c.oid,'SELECT')))
    OR EXISTS(SELECT 1 FROM (VALUES ('assignment_id','uuid'),('check_in_at','timestamptz'),
      ('check_out_at','timestamptz')) d(column_name,type_name)
      WHERE NOT EXISTS(SELECT 1 FROM pg_catalog.pg_attribute a
        WHERE a.attrelid=pg_catalog.to_regclass('private.effective_work_attendance')
          AND a.attname=d.column_name AND NOT a.attisdropped AND a.atttypid=pg_catalog.to_regtype(d.type_name)))
    OR EXISTS(SELECT 1 FROM (VALUES ('public.work_assignments'),('public.work_attendance'),
      ('public.work_attendance_resolutions')) s(relation_name)
      WHERE NOT EXISTS(SELECT 1 FROM pg_catalog.pg_rewrite r JOIN pg_catalog.pg_depend d
        ON d.classid='pg_catalog.pg_rewrite'::regclass AND d.objid=r.oid
        WHERE r.ev_class=pg_catalog.to_regclass('private.effective_work_attendance')
          AND r.rulename='_RETURN' AND d.refclassid='pg_catalog.pg_class'::regclass
          AND d.refobjid=pg_catalog.to_regclass(s.relation_name))) THEN
    RAISE EXCEPTION 'The reviewed private effective Attendance projection is required.';
  END IF;
END;
$preflight$;

DO $approval$
DECLARE
  v_deployment_approved constant boolean := true;
  v_target_compatibility_reviewed constant boolean := true;
BEGIN
  IF current_user<>'postgres' OR NOT v_deployment_approved OR NOT v_target_compatibility_reviewed THEN
    RAISE EXCEPTION 'Review-only: explicit deployment approval and target review are required.';
  END IF;
END;
$approval$;

CREATE FUNCTION private.calculate_job_seeker_trust_score_v3(p_worker_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  WITH subject AS (
    SELECT u.user_id,u.status='active'::public.account_status AS eligible
    FROM public.users u WHERE u.user_id=p_worker_id AND u.role='job_seeker'::public.user_role
  ), hired AS (
    SELECT a.application_id,a.job_id,s.user_id,j.company_id,c.application_id IS NOT NULL AS closed
    FROM subject s JOIN public.job_applications a ON a.applicant_id=s.user_id AND a.status='hired'
    JOIN public.job_postings j ON j.job_id=a.job_id
    LEFT JOIN public.job_engagement_closures c ON c.application_id=a.application_id
    WHERE s.eligible
  ), work AS (
    SELECT h.application_id,h.closed,w.assignment_id,
      CASE WHEN (w.worker_id,w.job_id,w.company_id) IS DISTINCT FROM (h.user_id,h.job_id,h.company_id)
        OR (r.assignment_id IS NOT NULL AND (r.worker_id,r.application_id,r.company_id)
          IS DISTINCT FROM (h.user_id,h.application_id,h.company_id))
        OR NOT pg_catalog.isfinite(w.scheduled_start) OR NOT pg_catalog.isfinite(w.scheduled_end)
        OR w.scheduled_end<=w.scheduled_start THEN 'invalid'
        WHEN w.status='cancelled' AND e.assignment_id IS NULL AND EXISTS(
          SELECT 1 FROM public.work_assignment_cancellations c WHERE c.assignment_id=w.assignment_id) THEN 'neutral'
        WHEN r.decision='confirmed_absent' AND r.original_assignment_status='scheduled'
          AND w.status='scheduled' AND w.verification_status='not_submitted' AND w.verified_at IS NULL
          AND e.assignment_id IS NULL AND r.corrected_check_in_at IS NULL AND r.corrected_check_out_at IS NULL
          THEN 'neutral'
        WHEN w.status='completed' AND w.verification_status='verified'
          AND pg_catalog.isfinite(w.verified_at) AND w.verified_at<=pg_catalog.statement_timestamp()
          AND pg_catalog.isfinite(e.check_in_at) AND pg_catalog.isfinite(e.check_out_at)
          AND e.check_out_at<=w.verified_at
          AND LEAST(w.scheduled_end,e.check_out_at)>GREATEST(w.scheduled_start,e.check_in_at)
          THEN 'verified' ELSE 'invalid' END AS qualification
    FROM hired h JOIN public.work_assignments w ON w.application_id=h.application_id
    LEFT JOIN private.effective_work_attendance e ON e.assignment_id=w.assignment_id
    LEFT JOIN public.work_attendance_resolutions r ON r.assignment_id=w.assignment_id
  ), engagement_rewards AS (
    SELECT w.application_id FROM work w WHERE w.closed GROUP BY w.application_id
    HAVING pg_catalog.bool_or(w.qualification='verified') AND NOT pg_catalog.bool_or(w.qualification='invalid')
  ), terminal_reports AS (
    SELECT i.incident_id,d.dispute_id,d.status,
      (d.category,d.application_id,d.assignment_id,d.worker_id,d.company_id) IS NOT DISTINCT FROM
        (i.category,i.application_id,i.assignment_id,i.worker_id,i.company_id)
        AND a.applicant_id=i.worker_id AND j.company_id=i.company_id
        AND (i.assignment_id IS NULL OR ((w.worker_id,w.job_id,w.company_id) IS NOT DISTINCT FROM
          (i.worker_id,a.job_id,i.company_id) AND (i.application_id IS NULL OR i.application_id=w.application_id)))
        AND private.dispute_effective_report_classified_v1(d.dispute_id,i.incident_id) IS TRUE AS attributable
    FROM subject s JOIN private.dispute_incidents_v1 i ON i.worker_id=s.user_id
    JOIN private.dispute_incident_links_v1 l ON l.incident_id=i.incident_id
    JOIN public.disputes d ON d.dispute_id=l.dispute_id
    LEFT JOIN public.work_assignments w ON w.assignment_id=i.assignment_id
    LEFT JOIN public.job_applications a ON a.application_id=CASE WHEN i.assignment_id IS NULL
      THEN i.application_id ELSE w.application_id END
    LEFT JOIN public.job_postings j ON j.job_id=a.job_id
    WHERE s.eligible AND d.status IN ('resolved','rejected')
  ), confirmed_incidents AS (
    SELECT r.incident_id FROM terminal_reports r GROUP BY r.incident_id
    HAVING (pg_catalog.bool_and(r.attributable IS TRUE) FILTER (WHERE r.status='resolved')) IS TRUE
  ), dispute_points AS (
    SELECT CASE WHEN EXISTS(SELECT 1 FROM private.dispute_correction_reviews_v1 c
        WHERE c.new_incident_id=i.incident_id AND c.action='approved') THEN 0
        ELSE CASE initial.outcome WHEN 'job_seeker_at_fault' THEN -10 WHEN 'both_at_fault' THEN -5 ELSE 0 END
      END AS original_points,
      CASE effective.outcome WHEN 'job_seeker_at_fault' THEN -10 WHEN 'both_at_fault' THEN -5 ELSE 0 END AS current_points
    FROM confirmed_incidents i
    JOIN LATERAL (SELECT f.dispute_id,f.outcome FROM private.dispute_finding_events_v1 f
      WHERE f.incident_id=i.incident_id ORDER BY f.revision DESC LIMIT 1) effective ON true
    JOIN LATERAL (SELECT f.outcome FROM private.dispute_finding_events_v1 f
      WHERE f.incident_id=i.incident_id ORDER BY f.revision LIMIT 1) initial ON true
    WHERE EXISTS(SELECT 1 FROM terminal_reports r WHERE r.incident_id=i.incident_id
      AND r.dispute_id=effective.dispute_id AND r.attributable IS TRUE)
  ), tally AS (
    SELECT s.eligible,(SELECT count(*) FROM engagement_rewards) AS completed,
      (SELECT count(DISTINCT w.assignment_id) FROM work w WHERE w.qualification='verified') AS verified,
      (SELECT count(*) FROM dispute_points d WHERE d.current_points<0) AS confirmed_disputes,
      (SELECT COALESCE(sum(d.original_points),0) FROM dispute_points d) AS initial_dispute_points,
      (SELECT count(*) FROM dispute_points d WHERE d.original_points<>d.current_points) AS adjustments,
      (SELECT COALESCE(sum(d.current_points-d.original_points),0) FROM dispute_points d) AS adjustment_points
    FROM subject s
  )
  SELECT pg_catalog.jsonb_build_object('state',CASE WHEN t.eligible THEN 'available' ELSE 'account_ineligible' END,
    'trust_score',CASE WHEN t.eligible THEN LEAST(100,GREATEST(0,
      70+2*t.completed+t.verified+t.initial_dispute_points+t.adjustment_points)) END,
    'breakdown',CASE WHEN t.eligible THEN pg_catalog.jsonb_build_object(
      'initial_score',70,'completed_engagement_count',t.completed,'engagement_points',2*t.completed,
      'verified_attendance_count',t.verified,'attendance_points',t.verified,
      'late_attendance_points',NULL,'no_show_points',NULL,
      'confirmed_dispute_count',t.confirmed_disputes,'dispute_points',t.initial_dispute_points,
      'adjustment_count',t.adjustments,'adjustment_points',t.adjustment_points) ELSE '{}'::jsonb END,
    'calculated_at',pg_catalog.statement_timestamp())
  FROM tally t;
$function$;

CREATE FUNCTION public.get_admin_job_seeker_internal_trust_v3(p_target_user_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_actor uuid:=auth.uid(); v_result jsonb;
BEGIN
  IF v_actor IS NULL OR p_target_user_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.users actor JOIN public.administrator_profiles ap ON ap.user_id=actor.user_id
    WHERE actor.user_id=v_actor AND actor.role='administrator'::public.user_role
      AND actor.status='active'::public.account_status
      AND (ap.can_manage_admin_permissions OR ap.can_view_internal_trust_scores)
  ) THEN
    RAISE EXCEPTION 'Internal Trust Score is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.users target WHERE target.user_id=p_target_user_id
      AND target.role='job_seeker'::public.user_role)
    OR EXISTS(SELECT 1 FROM public.disputes d WHERE d.worker_id=p_target_user_id
      AND (d.submitted_by=v_actor
        OR EXISTS(SELECT 1 FROM public.companies c
          WHERE c.company_id=d.company_id AND c.created_by IS NOT DISTINCT FROM v_actor)
        OR EXISTS(SELECT 1 FROM public.company_memberships m
          WHERE m.company_id=d.company_id AND m.user_id=v_actor))) THEN
    RAISE EXCEPTION 'Internal Trust Score target is unavailable.' USING ERRCODE='42501';
  END IF;
  v_result:=private.calculate_job_seeker_trust_score_v3(p_target_user_id);
  RETURN v_result||pg_catalog.jsonb_build_object('target_user_id',p_target_user_id,
    'contract_version','admin-job-seeker-trust-event-read-v3','calculation_version','job-seeker-trust-events-v3',
    'availability',CASE WHEN v_result->>'state'='available' THEN 'available' ELSE 'unavailable' END,
    'provisional',true,'certification_state','provisional_not_certified');
END;
$function$;

CREATE FUNCTION public.get_my_job_seeker_trust_score_v3()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_actor uuid:=auth.uid(); v_result jsonb;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required.' USING ERRCODE='28000'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users u WHERE u.user_id=v_actor
    AND u.role='job_seeker'::public.user_role AND u.status='active'::public.account_status) THEN
    RAISE EXCEPTION 'An active Job Seeker account is required.' USING ERRCODE='42501';
  END IF;
  v_result:=private.calculate_job_seeker_trust_score_v3(v_actor);
  RETURN pg_catalog.jsonb_build_object('contract_version','job-seeker-trust-self-event-read-v3',
    'calculation_version','job-seeker-trust-events-v3','state','available','availability','available',
    'trust_score',v_result->'trust_score','provisional',true,'certification_state','provisional_not_certified');
END;
$function$;

REVOKE ALL ON FUNCTION private.calculate_job_seeker_trust_score_v3(uuid),
  public.get_admin_job_seeker_internal_trust_v3(uuid),public.get_my_job_seeker_trust_score_v3()
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_admin_job_seeker_internal_trust_v3(uuid),
  public.get_my_job_seeker_trust_score_v3() TO authenticated;

DO $postinstall$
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
  ) THEN RAISE EXCEPTION 'Job Seeker Trust V3 catalog assertion failed.'; END IF;
END;
$postinstall$;

NOTIFY pgrst,'reload schema';
COMMIT;
