-- Read-only. Execute as postgres and keep this private. No worker names or evidence IDs are returned.
-- The proposed score uses the same source as the candidate.
BEGIN READ ONLY;
SET LOCAL search_path='';
WITH proposed AS MATERIALIZED (
  SELECT worker.user_id,proposal.result
  FROM public.users worker CROSS JOIN LATERAL (
    WITH subject AS (
    SELECT u.user_id,u.status='active'::public.account_status AS eligible
    FROM public.users u WHERE u.user_id=worker.user_id AND u.role='job_seeker'::public.user_role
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
  FROM tally t
  ) proposal(result)
  WHERE worker.role='job_seeker'::public.user_role
), comparison AS MATERIALIZED (
  SELECT p.*,CASE WHEN p.result->>'state'='available' THEN
    private.calculate_job_seeker_trust_score_v2(p.user_id) END AS legacy_result
  FROM proposed p
)
SELECT c.user_id,c.result->>'state' AS v3_state,
  c.legacy_result->>'state' AS legacy_state,(c.legacy_result->>'score')::numeric AS legacy_score,
  (c.result->>'trust_score')::integer AS proposed_score,c.result->'breakdown' AS contributing_events,
  (c.result->>'trust_score')::numeric-(c.legacy_result->>'score')::numeric AS score_delta
FROM comparison c ORDER BY c.user_id;
COMMIT;
