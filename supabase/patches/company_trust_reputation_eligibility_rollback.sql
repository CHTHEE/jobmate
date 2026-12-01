-- Manual Stage 4 rollback. Run only after the exact reviewed Stage 4 release.
-- Restores the four replaced definitions, preserves their reviewed ACLs, and
-- removes only the four functions added by Stage 4. No records are rewritten.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $preflight$
DECLARE v_routine record;
BEGIN
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'Run the reviewed Stage 4 rollback as postgres.';
  END IF;
  FOR v_routine IN SELECT * FROM (VALUES
    ('private.reputation_eligible_employer_evaluations_v2(uuid,uuid)','0f5a44acca0cd26652e3659d4767f91c',false),
    ('public.get_my_worker_reputation()','cbee8645e20e8debb42af3681eea0fed',true),
    ('public.get_applicant_reputation_for_company_v1(uuid)','80acd62f2b19d2d448c60e5b18af35a0',true),
    ('public.get_admin_job_seeker_reputation_v1(uuid)','80055b9ec5e28c6ea668a649e95981e5',true),
    ('private.calculate_job_seeker_trust_score_v1(uuid)','ac756e672fa01d7c7aaddfe83bd3b55d',false),
    ('public.get_my_worker_reputation_breakdown_v1()','ee05d6d01ae1d459d8a0b580728e7bff',true),
    ('public.get_admin_job_seeker_reputation_breakdown_v1(uuid)','ff4066e762d779616762c900342defd5',true),
    ('public.list_admin_reputation_exclusions_v1(uuid,integer,integer)','d196a547df31c1fc526e8902edc78851',true)
  ) e(signature,body_md5,public_endpoint) LOOP
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure(v_routine.signature)
        AND p.proowner='postgres'::regrole AND p.prosecdef AND p.provolatile='s'
        AND p.proconfig=ARRAY['search_path=""']
        AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=v_routine.body_md5
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=v_routine.public_endpoint
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
        AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
          COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
          WHERE a.grantor<>p.proowner OR (a.grantee<>p.proowner
            AND NOT (v_routine.public_endpoint AND a.grantee='authenticated'::regrole
              AND NOT a.is_grantable)))) THEN
      RAISE EXCEPTION 'Installed Stage 4 contract differs for %.',v_routine.signature;
    END IF;
  END LOOP;
END;
$preflight$;

CREATE OR REPLACE FUNCTION public.get_my_worker_reputation()
returns table(
  core_average numeric,
  published_application_count integer,
  rated_application_count integer,
  verified_completed_shift_count integer
)
language plpgsql stable security definer set search_path to '' as $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.users u where u.user_id=auth.uid()
      and u.role='job_seeker'::public.user_role
      and u.status='active'::public.account_status
  ) then
    raise exception 'An active Job Seeker account is required.' using errcode='42501';
  end if;

  return query
  with visible_evaluations as (
    select e.evaluation_id,e.application_id
    from public.application_soft_skill_evaluations e
    join public.job_applications a on a.application_id=e.application_id
    join public.job_postings j on j.job_id=a.job_id
    where e.worker_id=auth.uid() and e.direction='employer_to_worker'
      and a.applicant_id=e.worker_id and a.status='hired'
      and j.company_id=e.company_id
      and exists(select 1 from public.job_engagement_closures cl where cl.application_id=e.application_id)
      and exists (
        select 1 from public.application_soft_skill_evaluations other
        where other.application_id=e.application_id
          and other.company_id=e.company_id and other.worker_id=e.worker_id
          and other.direction='worker_to_company'
      )
      and not exists (
        select 1 from public.disputes d
        where d.status in ('open','investigating','pending_information')
          and (d.application_id=e.application_id or exists (
            select 1 from public.work_assignments da
            where da.application_id=e.application_id and da.assignment_id=d.assignment_id
          ))
      )
  ), per_application as (
    select v.application_id,
      pg_catalog.avg(r.rating) filter(where s.skill_group='core' and not r.not_observed) as core_average
    from visible_evaluations v
    join public.application_soft_skill_evaluation_ratings r on r.evaluation_id=v.evaluation_id
    join public.evaluation_skill_library s on s.skill_id=r.skill_id
    group by v.application_id
  ), evaluation_summary as (
    select pg_catalog.round(pg_catalog.avg(p.core_average),2) as core_average,
      pg_catalog.count(*)::integer as published_count,
      pg_catalog.count(*) filter(where p.core_average is not null)::integer as rated_count
    from per_application p
  ), shift_summary as (
    select pg_catalog.count(*)::integer as verified_count
    from public.work_assignments a
    join public.job_applications app on app.application_id=a.application_id
    join public.job_postings j on j.job_id=app.job_id
    where a.worker_id=auth.uid() and a.status='completed'
      and a.verification_status='verified' and a.verified_at is not null
      and app.status='hired' and app.applicant_id=a.worker_id
      and j.company_id=a.company_id and a.job_id=app.job_id
      and not exists (
        select 1 from public.disputes d
        where d.status in ('open','investigating','pending_information')
          and (d.assignment_id=a.assignment_id or d.application_id=a.application_id)
      )
  )
  select es.core_average,es.published_count,es.rated_count,ss.verified_count
  from evaluation_summary es cross join shift_summary ss;
end
$function$;

CREATE OR REPLACE FUNCTION public.get_applicant_reputation_for_company_v1(p_application_id uuid)
RETURNS TABLE(
  application_id uuid,core_average numeric,published_application_count integer,
  rated_application_count integer,verified_completed_shift_count integer
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_worker_id uuid; v_company_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_application_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users actor WHERE actor.user_id=auth.uid()
      AND actor.role::text='employer' AND actor.status::text='active'
  ) THEN
    RAISE EXCEPTION 'Applicant Reputation is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  SELECT a.applicant_id,j.company_id INTO v_worker_id,v_company_id
  FROM public.job_applications a JOIN public.job_postings j ON j.job_id=a.job_id
  WHERE a.application_id=p_application_id;
  IF NOT FOUND OR public.can_manage_company_jobs(v_company_id) IS NOT TRUE OR NOT EXISTS (
    SELECT 1 FROM public.users worker WHERE worker.user_id=v_worker_id
      AND worker.role::text='job_seeker' AND worker.status::text='active'
  ) THEN
    RAISE EXCEPTION 'Applicant Reputation is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  WITH visible_evaluations AS (
    SELECT v.evaluation_id,v.application_id
    FROM private.reputation_released_evaluations_v1(v_worker_id,NULL,'employer_to_worker') v
  ), per_application AS (
    SELECT v.application_id,
      pg_catalog.avg(r.rating) FILTER (WHERE s.skill_group='core' AND NOT r.not_observed) AS average_rating
    FROM visible_evaluations v
    JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=v.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    GROUP BY v.application_id
  ), evaluation_summary AS (
    SELECT pg_catalog.round(pg_catalog.avg(p.average_rating),2) AS average_rating,
      pg_catalog.count(*)::integer AS published_count,
      pg_catalog.count(*) FILTER (WHERE p.average_rating IS NOT NULL)::integer AS rated_count
    FROM per_application p
  ), shift_summary AS (
    SELECT pg_catalog.count(*)::integer AS verified_count
    FROM public.work_assignments a
    JOIN public.job_applications app ON app.application_id=a.application_id
    JOIN public.job_postings j ON j.job_id=app.job_id
    WHERE a.worker_id=v_worker_id AND a.status='completed'
      AND a.verification_status='verified' AND a.verified_at IS NOT NULL
      AND app.status='hired' AND app.applicant_id=a.worker_id
      AND j.company_id=a.company_id AND a.job_id=app.job_id
      AND NOT EXISTS (
        SELECT 1 FROM public.disputes d WHERE d.status IN ('open','investigating','pending_information')
          AND (d.assignment_id=a.assignment_id OR d.application_id=a.application_id)
      )
  )
  SELECT p_application_id,e.average_rating,e.published_count,e.rated_count,s.verified_count
  FROM evaluation_summary e CROSS JOIN shift_summary s;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_admin_job_seeker_reputation_v1(p_target_user_id uuid)
RETURNS TABLE(
  target_user_id uuid,core_average numeric,published_application_count integer,
  rated_application_count integer,verified_completed_shift_count integer
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF auth.uid() IS NULL OR p_target_user_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.users actor JOIN public.administrator_profiles ap
      ON ap.user_id=actor.user_id
    WHERE actor.user_id=auth.uid() AND actor.role='administrator'::public.user_role
      AND actor.status='active'::public.account_status AND (ap.can_manage_admin_permissions OR ap.can_manage_user_accounts)
  ) THEN
    RAISE EXCEPTION 'Job Seeker Reputation is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.users target WHERE target.user_id=p_target_user_id
    AND target.role='job_seeker'::public.user_role) THEN
    RAISE EXCEPTION 'Job Seeker Reputation target is unavailable.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  WITH visible_evaluations AS (
    SELECT v.evaluation_id,v.application_id
    FROM private.reputation_released_evaluations_v1(
      p_target_user_id,NULL,'employer_to_worker') v
  ), per_application AS (
    SELECT v.application_id,
      pg_catalog.avg(r.rating) FILTER (WHERE s.skill_group='core' AND NOT r.not_observed) AS average_rating
    FROM visible_evaluations v
    JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=v.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    GROUP BY v.application_id
  ), evaluation_summary AS (
    SELECT pg_catalog.round(pg_catalog.avg(p.average_rating),2) AS average_rating,
      pg_catalog.count(*)::integer AS published_count,
      pg_catalog.count(*) FILTER (WHERE p.average_rating IS NOT NULL)::integer AS rated_count
    FROM per_application p
  ), shift_summary AS (
    SELECT pg_catalog.count(*)::integer AS verified_count
    FROM public.work_assignments a
    JOIN public.job_applications app ON app.application_id=a.application_id
    JOIN public.job_postings j ON j.job_id=app.job_id
    WHERE a.worker_id=p_target_user_id AND a.status='completed'
      AND a.verification_status='verified' AND a.verified_at IS NOT NULL
      AND app.status='hired' AND app.applicant_id=a.worker_id
      AND j.company_id=a.company_id AND a.job_id=app.job_id
      AND NOT EXISTS(SELECT 1 FROM public.disputes d
        WHERE d.status IN ('open','investigating','pending_information')
          AND (d.assignment_id=a.assignment_id OR d.application_id=a.application_id))
  )
  SELECT p_target_user_id,e.average_rating,e.published_count,e.rated_count,s.verified_count
  FROM evaluation_summary e CROSS JOIN shift_summary s;
END;
$function$;

CREATE OR REPLACE FUNCTION private.calculate_job_seeker_trust_score_v1(p_worker_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_average numeric; v_evaluation numeric; v_published integer; v_rated integer;
  v_evidence jsonb; v_completion numeric; v_attendance numeric;
  v_c_state text; v_a_state text;
BEGIN
  -- This internal arbitrary-subject entry is owner-only, including via inherited
  -- EXECUTE grants. It is not exposed in public or granted to API/service roles.
  IF p_worker_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.users u
    WHERE u.user_id=p_worker_id AND u.role::text='job_seeker' AND u.status::text='active') THEN
    RAISE EXCEPTION 'An active Job Seeker subject is required.' USING ERRCODE='42501';
  END IF;
  WITH released AS (
    SELECT e.evaluation_id,e.application_id
    FROM private.reputation_released_evaluations_v1(p_worker_id,NULL,'employer_to_worker') e
  ), per_application AS (
    SELECT e.application_id,pg_catalog.avg(r.rating)
      FILTER (WHERE s.skill_group='core' AND NOT r.not_observed) AS core_average
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    GROUP BY e.application_id
  )
  SELECT pg_catalog.avg(p.core_average),pg_catalog.count(*)::integer,
    pg_catalog.count(*) FILTER (WHERE p.core_average IS NOT NULL)::integer
  INTO v_average,v_published,v_rated FROM per_application p;
  -- One Core-rated Application defines E mathematically, not statistical reliability.
  -- Normalize before final rounding; do not normalize the rounded display average.
  v_evaluation:=CASE WHEN v_rated>0 THEN pg_catalog.round((v_average-1)*25,2) END;
  v_evidence:=private.job_seeker_work_evidence_v1(p_worker_id,pg_catalog.statement_timestamp());
  v_c_state:=v_evidence#>>'{candidate_factors,completion,state}';
  v_a_state:=v_evidence#>>'{candidate_factors,attendance,state}';
  v_completion:=CASE WHEN v_c_state='candidate_available'
    THEN (v_evidence#>>'{candidate_factors,completion,score}')::numeric END;
  v_attendance:=CASE WHEN v_a_state='candidate_available'
    THEN (v_evidence#>>'{candidate_factors,attendance,score}')::numeric END;
  RETURN pg_catalog.jsonb_build_object(
    'formula_version','js-trust-v1-internal-partial','formula','0.40E + 0.35C + 0.25A - 0.10D',
    'state',CASE WHEN v_rated=0 OR v_c_state='insufficient_evidence' OR v_a_state='insufficient_evidence'
      THEN 'insufficient_history'
      WHEN v_c_state='unresolved_evidence' OR v_a_state='unresolved_evidence'
      THEN 'temporarily_blocked_evidence'
      ELSE 'missing_authoritative_contract' END,
    'score',private.job_seeker_trust_formula_v1(v_evaluation,v_completion,v_attendance,NULL),
    'evidence_as_of',pg_catalog.statement_timestamp(),'evidence_contract_version','js-ca-evidence-v1',
    'factors',pg_catalog.jsonb_build_object(
      'evaluation',pg_catalog.jsonb_build_object('state',CASE WHEN v_rated>0 THEN 'available' ELSE 'insufficient_evidence' END,
        'score',v_evaluation,'core_average',pg_catalog.round(v_average,2),
        'published_application_count',v_published,'rated_application_count',v_rated,
        'minimum_rated_applications',1,'normalization','25 * (mean_core_rating - 1)',
        'reason',CASE WHEN v_rated=0 THEN 'no_released_core_ratings' END),
      'completion',pg_catalog.jsonb_build_object('state',CASE v_c_state
          WHEN 'candidate_available' THEN 'available' WHEN 'insufficient_evidence' THEN 'insufficient_history'
          WHEN 'unresolved_evidence' THEN 'temporarily_blocked_evidence' ELSE 'unclassifiable_evidence' END,
        'score',v_completion,'reason',CASE WHEN v_c_state='candidate_available' THEN NULL ELSE v_c_state END,
        'policy_version','js-ca-mvp-v1-provisional',
        'policy_state','provisional_fyp_decision','implementation_state','numeric_original_and_resolution_adapter_implemented',
        'source_contract_state',v_evidence->>'source_mapping_state',
        'candidate_score',v_evidence#>'{candidate_factors,completion,score}',
        'candidate_state',v_evidence#>>'{candidate_factors,completion,state}','evidence',v_evidence->'completion'),
      'attendance',pg_catalog.jsonb_build_object('state',CASE v_a_state
          WHEN 'candidate_available' THEN 'available' WHEN 'insufficient_evidence' THEN 'insufficient_history'
          WHEN 'unresolved_evidence' THEN 'temporarily_blocked_evidence' ELSE 'unclassifiable_evidence' END,
        'score',v_attendance,'reason',CASE WHEN v_a_state='candidate_available' THEN NULL ELSE v_a_state END,
        'policy_version','js-ca-mvp-v1-provisional',
        'policy_state','provisional_fyp_decision','implementation_state','numeric_original_and_resolution_adapter_implemented',
        'source_contract_state',v_evidence->>'source_mapping_state',
        'candidate_score',v_evidence#>'{candidate_factors,attendance,score}',
        'candidate_state',v_evidence#>>'{candidate_factors,attendance,state}','evidence',v_evidence->'attendance'),
      'dispute',pg_catalog.jsonb_build_object('state','missing_authoritative_contract','score',NULL,
        'reason','confirmed_fault_attribution_unavailable')),
    'missing_factors',pg_catalog.to_jsonb(pg_catalog.array_remove(ARRAY[
      CASE WHEN v_rated=0 THEN 'evaluation' END,
      CASE WHEN v_completion IS NULL THEN 'completion' END,
      CASE WHEN v_attendance IS NULL THEN 'attendance' END,
      'dispute']::text[],NULL)));
END;
$function$;

-- RESTRICT stops the whole rollback if a later deployment depends on these objects.
DROP FUNCTION public.list_admin_reputation_exclusions_v1(uuid,integer,integer) RESTRICT;
DROP FUNCTION public.get_admin_job_seeker_reputation_breakdown_v1(uuid) RESTRICT;
DROP FUNCTION public.get_my_worker_reputation_breakdown_v1() RESTRICT;
DROP FUNCTION private.reputation_eligible_employer_evaluations_v2(uuid,uuid) RESTRICT;

DO $postcheck$
DECLARE v_routine record;
BEGIN
  FOR v_routine IN SELECT * FROM (VALUES
    ('public.get_my_worker_reputation()','9791b05e38e84dd141f9ad9c4129a9a0'),
    ('public.get_applicant_reputation_for_company_v1(uuid)','e0d24f3409c5729411ae5f8e279ad36d'),
    ('public.get_admin_job_seeker_reputation_v1(uuid)','dd64d4d3313c98a2d395ac3e613a72e8'),
    ('private.calculate_job_seeker_trust_score_v1(uuid)','b06fb8b1aa0e46c83a45cd69677e1290')
  ) e(signature,body_md5) LOOP
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure(v_routine.signature)
        AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=v_routine.body_md5) THEN
      RAISE EXCEPTION 'Restored Stage 4 baseline differs for %.',v_routine.signature;
    END IF;
  END LOOP;
END;
$postcheck$;

NOTIFY pgrst,'reload schema';
COMMIT;
