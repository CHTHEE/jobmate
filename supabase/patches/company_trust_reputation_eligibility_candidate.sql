-- PREPARED ONLY. Stage D is intentionally blocked by two FALSE approval gates.
-- Do not enable until the Company Trust factor policy and deployment package
-- receive separate owner approval after shadow-impact review.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL check_function_bodies=on;

DO $preflight$
DECLARE
  v_policy_approved boolean:=false;
  v_deployment_approved boolean:=false;
  v_baseline record;
BEGIN
  IF NOT v_policy_approved OR NOT v_deployment_approved THEN
    RAISE EXCEPTION 'NOT AUTHORIZED: Company Trust Reputation eligibility remains review-only.';
  END IF;
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'Apply the approved eligibility package as postgres.';
  END IF;
  IF pg_catalog.to_regclass('private.company_internal_trust_assessments_v2') IS NULL
    OR pg_catalog.to_regprocedure('private.company_internal_trust_assessment_state_v2(uuid)') IS NULL
    OR pg_catalog.to_regprocedure('private.reputation_released_evaluations_v1(uuid,uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'Reviewed Company Trust V2 shadow and Reputation release contracts are required.';
  END IF;
  IF (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.company_internal_trust_assessment_state_v2(uuid)'))
      IS DISTINCT FROM '1c88e76a361cd1efa4696cedb1fed0c2'
    OR (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.company_internal_trust_evidence_v2(uuid)'))
      IS DISTINCT FROM 'ce4999268911b44d826ab2c9bfeeff8c'
    OR (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.calculate_company_internal_trust_v2(uuid)'))
      IS DISTINCT FROM 'bd87be17ebce2fbc476c660348933e62' THEN
    RAISE EXCEPTION 'The reviewed Company Trust V2 evidence-validity repair is required.';
  END IF;
  IF pg_catalog.to_regprocedure('private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NOT NULL
    OR pg_catalog.to_regprocedure('public.get_my_worker_reputation_breakdown_v1()') IS NOT NULL
    OR pg_catalog.to_regprocedure('public.get_admin_job_seeker_reputation_breakdown_v1(uuid)') IS NOT NULL
    OR pg_catalog.to_regprocedure('public.list_admin_reputation_exclusions_v1(uuid,integer,integer)') IS NOT NULL THEN
    RAISE EXCEPTION 'A Company Trust eligibility target already exists.';
  END IF;
  IF (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))
      FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(
        'private.reputation_released_evaluations_v1(uuid,uuid,text)'))
      IS DISTINCT FROM '21ccbc4925c3390542869d390f0c2027' THEN
    RAISE EXCEPTION 'The reviewed Reputation release contract differs.';
  END IF;
  -- Require the same baseline that the targeted rollback can restore.
  FOR v_baseline IN SELECT * FROM (VALUES
    ('public.get_my_worker_reputation()','9791b05e38e84dd141f9ad9c4129a9a0',
      'TABLE(core_average numeric, published_application_count integer, rated_application_count integer, verified_completed_shift_count integer)',true),
    ('public.get_applicant_reputation_for_company_v1(uuid)','e0d24f3409c5729411ae5f8e279ad36d',
      'TABLE(application_id uuid, core_average numeric, published_application_count integer, rated_application_count integer, verified_completed_shift_count integer)',true),
    ('public.get_admin_job_seeker_reputation_v1(uuid)','dd64d4d3313c98a2d395ac3e613a72e8',
      'TABLE(target_user_id uuid, core_average numeric, published_application_count integer, rated_application_count integer, verified_completed_shift_count integer)',true),
    ('private.calculate_job_seeker_trust_score_v1(uuid)','b06fb8b1aa0e46c83a45cd69677e1290','jsonb',false)
  ) e(signature,body_md5,result_type,public_endpoint) LOOP
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_language l ON l.oid=p.prolang
      WHERE p.oid=pg_catalog.to_regprocedure(v_baseline.signature)
        AND p.proowner='postgres'::regrole AND p.prosecdef AND p.provolatile='s'
        AND p.prokind='f' AND NOT p.proisstrict AND l.lanname='plpgsql'
        AND p.proconfig=ARRAY['search_path=""']
        AND pg_catalog.pg_get_function_result(p.oid)=v_baseline.result_type
        AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=v_baseline.body_md5
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=v_baseline.public_endpoint
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
        AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
          COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
          WHERE a.grantor<>p.proowner OR (a.grantee<>p.proowner
            AND NOT (v_baseline.public_endpoint AND a.grantee='authenticated'::regrole
              AND NOT a.is_grantable)))) THEN
      RAISE EXCEPTION 'Reviewed Stage 4 rollback baseline differs for %.',v_baseline.signature;
    END IF;
  END LOOP;
END;
$preflight$;

-- Unassessed, insufficient-history, or invalidated Company Trust does not imply
-- a score below 50 and therefore preserves legacy release eligibility. A valid
-- below-50 assessment remains authoritative while reassessment is pending.
CREATE FUNCTION private.reputation_eligible_employer_evaluations_v2(
  p_worker_id uuid,p_application_id uuid DEFAULT NULL)
RETURNS TABLE(evaluation_id uuid,application_id uuid,company_id uuid,worker_id uuid,
  reputation_eligible boolean,eligibility_reason text,
  assessment_state text,company_trust_score numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT r.evaluation_id,r.application_id,r.company_id,r.worker_id,
    CASE WHEN a.assessment_state IN ('valid','reassessment_pending')
      AND a.trust_score<50 THEN false ELSE true END AS reputation_eligible,
    CASE
      WHEN a.assessment_id IS NULL THEN 'trust_unassessed'
      WHEN a.assessment_state='invalidated' THEN 'trust_assessment_invalidated'
      WHEN a.assessment_state IN ('valid','reassessment_pending') AND a.trust_score<50
        THEN 'company_trust_below_50'
      WHEN a.assessment_state='reassessment_pending' THEN 'company_trust_reassessment_pending'
      ELSE 'company_trust_eligible' END AS eligibility_reason,
    COALESCE(a.assessment_state,'never_assessed'),
    CASE WHEN a.assessment_state IN ('valid','reassessment_pending') THEN a.trust_score END
  FROM private.reputation_released_evaluations_v1(p_worker_id,NULL,'employer_to_worker') r
  LEFT JOIN LATERAL (
    SELECT assessment.assessment_id,assessment.trust_score,
      private.company_internal_trust_assessment_state_v2(assessment.assessment_id)
        AS assessment_state
    FROM private.company_internal_trust_assessments_v2 assessment
    WHERE assessment.company_id=r.company_id AND assessment.availability='available'
      AND assessment.formula_version='company-trust-m-d-v2-shadow'
      AND private.company_internal_trust_assessment_state_v2(assessment.assessment_id)
        IN ('valid','reassessment_pending')
    ORDER BY assessment.assessed_at DESC,assessment.assessment_id DESC LIMIT 1
  ) a ON true
  WHERE p_application_id IS NULL OR r.application_id=p_application_id;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_worker_reputation()
RETURNS TABLE(core_average numeric,published_application_count integer,
  rated_application_count integer,verified_completed_shift_count integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.users u
    WHERE u.user_id=auth.uid() AND u.role='job_seeker'::public.user_role
      AND u.status='active'::public.account_status) THEN
    RAISE EXCEPTION 'An active Job Seeker account is required.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  WITH released AS (
    SELECT * FROM private.reputation_eligible_employer_evaluations_v2(auth.uid(),NULL)
  ), per_application AS (
    SELECT e.application_id,pg_catalog.avg(r.rating)
      FILTER(WHERE s.skill_group='core' AND NOT r.not_observed) AS average_rating
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r
      ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    WHERE e.reputation_eligible GROUP BY e.application_id
  ), evaluation_summary AS (
    SELECT pg_catalog.round(pg_catalog.avg(p.average_rating),2) AS average_rating,
      (SELECT pg_catalog.count(*)::integer FROM released) AS published_count,
      pg_catalog.count(*) FILTER(WHERE p.average_rating IS NOT NULL)::integer AS rated_count
    FROM per_application p
  ), shift_summary AS (
    SELECT pg_catalog.count(*)::integer AS verified_count
    FROM public.work_assignments a JOIN public.job_applications app ON app.application_id=a.application_id
    JOIN public.job_postings j ON j.job_id=app.job_id
    WHERE a.worker_id=auth.uid() AND a.status='completed'
      AND a.verification_status='verified' AND a.verified_at IS NOT NULL
      AND app.status='hired' AND app.applicant_id=a.worker_id
      AND j.company_id=a.company_id AND a.job_id=app.job_id
      AND NOT EXISTS(SELECT 1 FROM public.disputes d
        WHERE d.status IN ('open','investigating','pending_information')
          AND (d.assignment_id=a.assignment_id OR d.application_id=a.application_id))
  )
  SELECT e.average_rating,e.published_count,e.rated_count,s.verified_count
  FROM evaluation_summary e CROSS JOIN shift_summary s;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_applicant_reputation_for_company_v1(p_application_id uuid)
RETURNS TABLE(application_id uuid,core_average numeric,published_application_count integer,
  rated_application_count integer,verified_completed_shift_count integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_worker_id uuid; v_company_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_application_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.users actor
    WHERE actor.user_id=auth.uid() AND actor.role::text='employer' AND actor.status::text='active') THEN
    RAISE EXCEPTION 'Applicant Reputation is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  SELECT a.applicant_id,j.company_id INTO v_worker_id,v_company_id
  FROM public.job_applications a JOIN public.job_postings j ON j.job_id=a.job_id
  WHERE a.application_id=p_application_id;
  IF NOT FOUND OR public.can_manage_company_jobs(v_company_id) IS NOT TRUE OR NOT EXISTS(
    SELECT 1 FROM public.users worker WHERE worker.user_id=v_worker_id
      AND worker.role::text='job_seeker' AND worker.status::text='active') THEN
    RAISE EXCEPTION 'Applicant Reputation is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  WITH released AS (
    SELECT * FROM private.reputation_eligible_employer_evaluations_v2(v_worker_id,NULL)
  ), per_application AS (
    SELECT e.application_id,pg_catalog.avg(r.rating)
      FILTER(WHERE s.skill_group='core' AND NOT r.not_observed) AS average_rating
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    WHERE e.reputation_eligible GROUP BY e.application_id
  ), evaluation_summary AS (
    SELECT pg_catalog.round(pg_catalog.avg(p.average_rating),2) AS average_rating,
      (SELECT pg_catalog.count(*)::integer FROM released) AS published_count,
      pg_catalog.count(*) FILTER(WHERE p.average_rating IS NOT NULL)::integer AS rated_count
    FROM per_application p
  ), shift_summary AS (
    SELECT pg_catalog.count(*)::integer AS verified_count FROM public.work_assignments a
    JOIN public.job_applications app ON app.application_id=a.application_id
    JOIN public.job_postings j ON j.job_id=app.job_id
    WHERE a.worker_id=v_worker_id AND a.status='completed'
      AND a.verification_status='verified' AND a.verified_at IS NOT NULL
      AND app.status='hired' AND app.applicant_id=a.worker_id
      AND j.company_id=a.company_id AND a.job_id=app.job_id
      AND NOT EXISTS(SELECT 1 FROM public.disputes d
        WHERE d.status IN ('open','investigating','pending_information')
          AND (d.assignment_id=a.assignment_id OR d.application_id=a.application_id))
  )
  SELECT p_application_id,e.average_rating,e.published_count,e.rated_count,s.verified_count
  FROM evaluation_summary e CROSS JOIN shift_summary s;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_admin_job_seeker_reputation_v1(p_target_user_id uuid)
RETURNS TABLE(target_user_id uuid,core_average numeric,published_application_count integer,
  rated_application_count integer,verified_completed_shift_count integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF auth.uid() IS NULL OR p_target_user_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.users actor JOIN public.administrator_profiles ap ON ap.user_id=actor.user_id
    WHERE actor.user_id=auth.uid() AND actor.role='administrator'::public.user_role
      AND actor.status='active'::public.account_status
      AND (ap.can_manage_admin_permissions OR ap.can_manage_user_accounts)) THEN
    RAISE EXCEPTION 'Job Seeker Reputation is unavailable to this account.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.users target WHERE target.user_id=p_target_user_id
    AND target.role='job_seeker'::public.user_role) THEN
    RAISE EXCEPTION 'Job Seeker Reputation target is unavailable.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  WITH released AS (
    SELECT * FROM private.reputation_eligible_employer_evaluations_v2(p_target_user_id,NULL)
  ), per_application AS (
    SELECT e.application_id,pg_catalog.avg(r.rating)
      FILTER(WHERE s.skill_group='core' AND NOT r.not_observed) AS average_rating
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    WHERE e.reputation_eligible GROUP BY e.application_id
  ), evaluation_summary AS (
    SELECT pg_catalog.round(pg_catalog.avg(p.average_rating),2) AS average_rating,
      (SELECT pg_catalog.count(*)::integer FROM released) AS published_count,
      pg_catalog.count(*) FILTER(WHERE p.average_rating IS NOT NULL)::integer AS rated_count
    FROM per_application p
  ), shift_summary AS (
    SELECT pg_catalog.count(*)::integer AS verified_count FROM public.work_assignments a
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
  v_evidence jsonb; v_completion numeric; v_attendance numeric; v_c_state text; v_a_state text;
BEGIN
  IF p_worker_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.users u
    WHERE u.user_id=p_worker_id AND u.role::text='job_seeker' AND u.status::text='active') THEN
    RAISE EXCEPTION 'An active Job Seeker subject is required.' USING ERRCODE='42501';
  END IF;
  WITH released AS (
    SELECT * FROM private.reputation_eligible_employer_evaluations_v2(p_worker_id,NULL)
  ), per_application AS (
    SELECT e.application_id,pg_catalog.avg(r.rating)
      FILTER(WHERE s.skill_group='core' AND NOT r.not_observed) AS core_average
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    WHERE e.reputation_eligible GROUP BY e.application_id
  )
  SELECT pg_catalog.avg(p.core_average),(SELECT pg_catalog.count(*)::integer FROM released),
    pg_catalog.count(*) FILTER(WHERE p.core_average IS NOT NULL)::integer
  INTO v_average,v_published,v_rated FROM per_application p;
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
      THEN 'insufficient_history' WHEN v_c_state='unresolved_evidence' OR v_a_state='unresolved_evidence'
      THEN 'temporarily_blocked_evidence' ELSE 'missing_authoritative_contract' END,
    'score',private.job_seeker_trust_formula_v1(v_evaluation,v_completion,v_attendance,NULL),
    'evidence_as_of',pg_catalog.statement_timestamp(),'evidence_contract_version','js-ca-evidence-v1',
    'factors',pg_catalog.jsonb_build_object(
      'evaluation',pg_catalog.jsonb_build_object('state',CASE WHEN v_rated>0 THEN 'available' ELSE 'insufficient_evidence' END,
        'score',v_evaluation,'core_average',pg_catalog.round(v_average,2),
        'published_application_count',v_published,'rated_application_count',v_rated,
        'minimum_rated_applications',1,'normalization','25 * (mean_core_rating - 1)',
        'reason',CASE WHEN v_rated=0 THEN 'no_eligible_released_core_ratings' END),
      'completion',pg_catalog.jsonb_build_object('state',CASE v_c_state
          WHEN 'candidate_available' THEN 'available' WHEN 'insufficient_evidence' THEN 'insufficient_history'
          WHEN 'unresolved_evidence' THEN 'temporarily_blocked_evidence' ELSE 'unclassifiable_evidence' END,
        'score',v_completion,'reason',CASE WHEN v_c_state='candidate_available' THEN NULL ELSE v_c_state END,
        'policy_version','js-ca-mvp-v1-provisional','policy_state','provisional_fyp_decision',
        'implementation_state','numeric_original_and_resolution_adapter_implemented',
        'source_contract_state',v_evidence->>'source_mapping_state',
        'candidate_score',v_evidence#>'{candidate_factors,completion,score}',
        'candidate_state',v_evidence#>>'{candidate_factors,completion,state}','evidence',v_evidence->'completion'),
      'attendance',pg_catalog.jsonb_build_object('state',CASE v_a_state
          WHEN 'candidate_available' THEN 'available' WHEN 'insufficient_evidence' THEN 'insufficient_history'
          WHEN 'unresolved_evidence' THEN 'temporarily_blocked_evidence' ELSE 'unclassifiable_evidence' END,
        'score',v_attendance,'reason',CASE WHEN v_a_state='candidate_available' THEN NULL ELSE v_a_state END,
        'policy_version','js-ca-mvp-v1-provisional','policy_state','provisional_fyp_decision',
        'implementation_state','numeric_original_and_resolution_adapter_implemented',
        'source_contract_state',v_evidence->>'source_mapping_state',
        'candidate_score',v_evidence#>'{candidate_factors,attendance,score}',
        'candidate_state',v_evidence#>>'{candidate_factors,attendance,state}','evidence',v_evidence->'attendance'),
      'dispute',pg_catalog.jsonb_build_object('state','missing_authoritative_contract','score',NULL,
        'reason','confirmed_fault_attribution_unavailable')),
    'missing_factors',pg_catalog.to_jsonb(pg_catalog.array_remove(ARRAY[
      CASE WHEN v_rated=0 THEN 'evaluation' END,CASE WHEN v_completion IS NULL THEN 'completion' END,
      CASE WHEN v_attendance IS NULL THEN 'attendance' END,'dispute']::text[],NULL)));
END;
$function$;

CREATE FUNCTION public.get_my_worker_reputation_breakdown_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.users u WHERE u.user_id=auth.uid()
    AND u.role::text='job_seeker' AND u.status::text='active') THEN
    RAISE EXCEPTION 'An active Job Seeker account is required.' USING ERRCODE='42501';
  END IF;
  WITH released AS (
    SELECT * FROM private.reputation_eligible_employer_evaluations_v2(auth.uid(),NULL)
  ), criteria AS (
    SELECT s.skill_id,s.label,s.skill_group,pg_catalog.round(pg_catalog.avg(r.rating),2) AS average,
      pg_catalog.count(r.rating)::integer AS sample_count
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    WHERE e.reputation_eligible AND NOT r.not_observed
    GROUP BY s.skill_id,s.label,s.skill_group
  )
  SELECT pg_catalog.jsonb_build_object(
    'contract_version','worker-reputation-breakdown-v1',
    'published_application_count',(SELECT pg_catalog.count(*) FROM released),
    'eligible_application_count',(SELECT pg_catalog.count(*) FROM released e WHERE e.reputation_eligible),
    'excluded_application_count',(SELECT pg_catalog.count(*) FROM released e WHERE NOT e.reputation_eligible),
    'criteria',COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'skill_id',c.skill_id,'label',c.label,'group',c.skill_group,
      'average',c.average,'sample_count',c.sample_count) ORDER BY c.skill_group,c.label)
      FROM criteria c),'[]'::jsonb)) INTO v_result;
  RETURN v_result;
END;
$function$;

CREATE FUNCTION public.get_admin_job_seeker_reputation_breakdown_v1(p_target_user_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL OR p_target_user_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
    WHERE u.user_id=auth.uid() AND u.role::text='administrator' AND u.status::text='active'
      AND (ap.can_manage_admin_permissions OR ap.can_manage_user_accounts)) THEN
    RAISE EXCEPTION 'Job Seeker Reputation breakdown is unavailable.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.users target
    WHERE target.user_id=p_target_user_id AND target.role::text='job_seeker') THEN
    RAISE EXCEPTION 'Job Seeker Reputation breakdown is unavailable.' USING ERRCODE='42501';
  END IF;
  WITH released AS (
    SELECT * FROM private.reputation_eligible_employer_evaluations_v2(p_target_user_id,NULL)
  ), criteria AS (
    SELECT s.skill_id,s.label,s.skill_group,pg_catalog.round(pg_catalog.avg(r.rating),2) AS average,
      pg_catalog.count(r.rating)::integer AS sample_count
    FROM released e JOIN public.application_soft_skill_evaluation_ratings r ON r.evaluation_id=e.evaluation_id
    JOIN public.evaluation_skill_library s ON s.skill_id=r.skill_id
    WHERE e.reputation_eligible AND NOT r.not_observed
    GROUP BY s.skill_id,s.label,s.skill_group
  )
  SELECT pg_catalog.jsonb_build_object(
    'contract_version','admin-job-seeker-reputation-breakdown-v1','target_user_id',p_target_user_id,
    'published_application_count',(SELECT pg_catalog.count(*) FROM released),
    'eligible_application_count',(SELECT pg_catalog.count(*) FROM released e WHERE e.reputation_eligible),
    'excluded_application_count',(SELECT pg_catalog.count(*) FROM released e WHERE NOT e.reputation_eligible),
    'criteria',COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'skill_id',c.skill_id,'label',c.label,'group',c.skill_group,
      'average',c.average,'sample_count',c.sample_count) ORDER BY c.skill_group,c.label)
      FROM criteria c),'[]'::jsonb)) INTO v_result;
  RETURN v_result;
END;
$function$;

CREATE FUNCTION public.list_admin_reputation_exclusions_v1(
  p_target_user_id uuid,p_limit integer DEFAULT 21,p_offset integer DEFAULT 0)
RETURNS TABLE(evaluation_id uuid,application_id uuid,company_id uuid,company_name text,
  job_title text,submitted_at timestamptz,exclusion_reason text,assessment_state text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_actor uuid:=auth.uid();
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 101 OR p_offset IS NULL OR p_offset<0 THEN
    RAISE EXCEPTION 'Invalid Reputation exclusion page.' USING ERRCODE='22023';
  END IF;
  IF v_actor IS NULL OR p_target_user_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.users u JOIN public.administrator_profiles ap ON ap.user_id=u.user_id
    WHERE u.user_id=v_actor AND u.role::text='administrator' AND u.status::text='active'
      AND (ap.can_manage_admin_permissions OR ap.can_view_internal_trust_scores))
    OR NOT EXISTS(SELECT 1 FROM public.users target
      WHERE target.user_id=p_target_user_id AND target.role::text='job_seeker')
    OR EXISTS(SELECT 1 FROM public.disputes d WHERE d.worker_id=p_target_user_id
      AND (d.submitted_by=v_actor OR EXISTS(SELECT 1 FROM public.companies c
        WHERE c.company_id=d.company_id AND c.created_by IS NOT DISTINCT FROM v_actor)
        OR EXISTS(SELECT 1 FROM public.company_memberships m
          WHERE m.company_id=d.company_id AND m.user_id=v_actor))) THEN
    RAISE EXCEPTION 'Reputation exclusions are unavailable to this account.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT e.evaluation_id,e.application_id,e.company_id,c.company_name::text,
    j.title::text,source.submitted_at,e.eligibility_reason,e.assessment_state
  FROM private.reputation_eligible_employer_evaluations_v2(p_target_user_id,NULL) e
  JOIN public.application_soft_skill_evaluations source ON source.evaluation_id=e.evaluation_id
  JOIN public.job_applications a ON a.application_id=e.application_id
  JOIN public.job_postings j ON j.job_id=a.job_id JOIN public.companies c ON c.company_id=e.company_id
  WHERE NOT e.reputation_eligible
    AND c.created_by IS DISTINCT FROM v_actor
    AND NOT EXISTS(SELECT 1 FROM public.company_memberships m
      WHERE m.company_id=e.company_id AND m.user_id=v_actor)
  ORDER BY source.submitted_at DESC,e.evaluation_id
  LIMIT p_limit OFFSET p_offset;
END;
$function$;

ALTER FUNCTION private.reputation_eligible_employer_evaluations_v2(uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.get_my_worker_reputation() OWNER TO postgres;
ALTER FUNCTION public.get_applicant_reputation_for_company_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.get_admin_job_seeker_reputation_v1(uuid) OWNER TO postgres;
ALTER FUNCTION private.calculate_job_seeker_trust_score_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.get_my_worker_reputation_breakdown_v1() OWNER TO postgres;
ALTER FUNCTION public.get_admin_job_seeker_reputation_breakdown_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.list_admin_reputation_exclusions_v1(uuid,integer,integer) OWNER TO postgres;

REVOKE ALL ON FUNCTION private.reputation_eligible_employer_evaluations_v2(uuid,uuid),
  private.calculate_job_seeker_trust_score_v1(uuid),
  public.get_my_worker_reputation(),public.get_applicant_reputation_for_company_v1(uuid),
  public.get_admin_job_seeker_reputation_v1(uuid),
  public.get_my_worker_reputation_breakdown_v1(),
  public.get_admin_job_seeker_reputation_breakdown_v1(uuid),
  public.list_admin_reputation_exclusions_v1(uuid,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_my_worker_reputation(),
  public.get_applicant_reputation_for_company_v1(uuid),
  public.get_admin_job_seeker_reputation_v1(uuid),
  public.get_my_worker_reputation_breakdown_v1(),
  public.get_admin_job_seeker_reputation_breakdown_v1(uuid),
  public.list_admin_reputation_exclusions_v1(uuid,integer,integer)
  TO authenticated;

DO $postinstall$
DECLARE v_contract record; v_oid oid;
BEGIN
  FOR v_contract IN SELECT * FROM (VALUES
    ('private.reputation_eligible_employer_evaluations_v2(uuid,uuid)',
      '0f5a44acca0cd26652e3659d4767f91c',false),
    ('public.get_my_worker_reputation()',
      'cbee8645e20e8debb42af3681eea0fed',true),
    ('public.get_applicant_reputation_for_company_v1(uuid)',
      '80acd62f2b19d2d448c60e5b18af35a0',true),
    ('public.get_admin_job_seeker_reputation_v1(uuid)',
      '80055b9ec5e28c6ea668a649e95981e5',true),
    ('private.calculate_job_seeker_trust_score_v1(uuid)',
      'ac756e672fa01d7c7aaddfe83bd3b55d',false),
    ('public.get_my_worker_reputation_breakdown_v1()',
      'ee05d6d01ae1d459d8a0b580728e7bff',true),
    ('public.get_admin_job_seeker_reputation_breakdown_v1(uuid)',
      'ff4066e762d779616762c900342defd5',true),
    ('public.list_admin_reputation_exclusions_v1(uuid,integer,integer)',
      'd196a547df31c1fc526e8902edc78851',true)
  ) x(signature,body_md5,public_endpoint) LOOP
    v_oid:=pg_catalog.to_regprocedure(v_contract.signature);
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=v_oid AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
        AND p.prosecdef AND p.provolatile='s'
        AND p.proconfig=ARRAY['search_path=""']
        AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=v_contract.body_md5) THEN
      RAISE EXCEPTION 'Installed eligibility function differs: %.',v_contract.signature;
    END IF;
    IF pg_catalog.has_function_privilege('anon',v_oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role',v_oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('authenticated',v_oid,'EXECUTE')
        IS DISTINCT FROM v_contract.public_endpoint
      OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
        CROSS JOIN LATERAL pg_catalog.aclexplode(
          COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
        WHERE p.oid=v_oid AND (a.grantor<>p.proowner OR (a.grantee<>p.proowner
          AND NOT (v_contract.public_endpoint AND a.grantee='authenticated'::regrole
            AND NOT a.is_grantable)))) THEN
      RAISE EXCEPTION 'Installed eligibility EXECUTE ACL differs: %.',v_contract.signature;
    END IF;
  END LOOP;
END;
$postinstall$;

NOTIFY pgrst,'reload schema';
COMMIT;
