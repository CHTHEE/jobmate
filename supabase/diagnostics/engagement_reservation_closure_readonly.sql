-- Run only with approval on the confirmed hosted project. Keep results private.
BEGIN TRANSACTION READ ONLY;
SET LOCAL statement_timeout = '15s';

-- Replace the example job title and both timestamps in each query with an approved test shift.
SELECT a.application_id, a.job_id, a.company_id, a.assignment_id,
       a.scheduled_start AT TIME ZONE 'Asia/Kuala_Lumpur' AS start_myt,
       a.scheduled_end AT TIME ZONE 'Asia/Kuala_Lumpur' AS end_myt,
       a.status, a.verification_status, a.verified_at
FROM public.work_assignments a
JOIN public.job_postings j ON j.job_id = a.job_id
WHERE j.title = 'EXAMPLE: approved test shift'
  AND a.scheduled_start = TIMESTAMPTZ '2099-01-01 09:00:00+08'
  AND a.scheduled_end = TIMESTAMPTZ '2099-01-01 09:15:00+08'
ORDER BY a.application_id, a.assignment_id;

-- Replace NULL with the confirmed application UUID or leave it NULL to use
-- the exact shift above only when it identifies a single application.
WITH input AS (
  SELECT NULL::uuid AS application_id
), matching AS (
  SELECT DISTINCT a.application_id
  FROM public.work_assignments a
  JOIN public.job_postings j ON j.job_id = a.job_id
  WHERE j.title = 'EXAMPLE: approved test shift'
    AND a.scheduled_start = TIMESTAMPTZ '2099-01-01 09:00:00+08'
    AND a.scheduled_end = TIMESTAMPTZ '2099-01-01 09:15:00+08'
), target AS (
  SELECT application_id FROM input WHERE application_id IS NOT NULL
  UNION ALL
  SELECT application_id FROM matching
  WHERE (SELECT application_id FROM input) IS NULL
    AND (SELECT count(*) FROM matching) = 1
)
SELECT t.application_id, app.status AS application_status, j.company_id,
       c.closed_at,
       (SELECT count(*) FROM public.job_engagement_closure_requests q
        WHERE q.application_id = t.application_id AND q.status = 'pending')
         AS pending_worker_closure_requests,
       (SELECT count(*) FROM public.disputes d
        WHERE d.status IN ('open', 'investigating', 'pending_information')
          AND (d.application_id = t.application_id OR EXISTS (
            SELECT 1 FROM public.work_assignments a
            WHERE a.application_id = t.application_id AND a.assignment_id = d.assignment_id
          ))) AS unresolved_disputes,
       (SELECT coalesce(jsonb_agg(jsonb_build_object(
          'assignment_id', a.assignment_id,
          'start_myt', a.scheduled_start AT TIME ZONE 'Asia/Kuala_Lumpur',
          'end_myt', a.scheduled_end AT TIME ZONE 'Asia/Kuala_Lumpur',
          'status', a.status, 'verification_status', a.verification_status,
          'verified_at', a.verified_at,
          'audited_cancellation', EXISTS (
            SELECT 1 FROM public.work_assignment_cancellations x
            WHERE x.assignment_id = a.assignment_id),
          'confirmed_absent', EXISTS (
            SELECT 1 FROM public.work_attendance_resolutions x
            WHERE x.assignment_id = a.assignment_id AND x.decision = 'confirmed_absent')
        ) ORDER BY a.scheduled_start, a.assignment_id), '[]'::jsonb)
        FROM public.work_assignments a WHERE a.application_id = t.application_id) AS shifts,
       (SELECT coalesce(jsonb_agg(jsonb_build_object(
          'request_id', r.request_id, 'actor_id', r.actor_id,
          'company_id', r.company_id, 'created_at', r.created_at,
          'start_myt', r.scheduled_start AT TIME ZONE 'Asia/Kuala_Lumpur',
          'end_myt', r.scheduled_end AT TIME ZONE 'Asia/Kuala_Lumpur',
          'start_has_passed', r.scheduled_start <= statement_timestamp(),
          'linked_assignment_id', r.assignment_id, 'cancelled_at', r.cancelled_at,
          'blocks_closure', r.assignment_id IS NULL AND r.cancelled_at IS NULL,
          'same_slot_assignment_ids', ARRAY(
            SELECT a.assignment_id FROM public.work_assignments a
            WHERE a.application_id = r.application_id
              AND a.scheduled_start = r.scheduled_start AND a.scheduled_end = r.scheduled_end
            ORDER BY a.assignment_id
          )
        ) ORDER BY r.scheduled_start, r.created_at, r.request_id), '[]'::jsonb)
        FROM public.work_assignment_creation_requests r
        WHERE r.application_id = t.application_id) AS reservations
FROM target t
JOIN public.job_applications app ON app.application_id = t.application_id
JOIN public.job_postings j ON j.job_id = app.job_id
LEFT JOIN public.job_engagement_closures c ON c.application_id = t.application_id;

-- Compare hosted bodies and grants with the reviewed definitions before any
-- deployment or record correction. Missing functions are reported explicitly.
WITH expected(signature) AS (VALUES
  ('public.get_my_job_engagement_closure_status(uuid)'),
  ('public.close_job_engagement(uuid,text)'),
  ('private.record_job_engagement_closure(uuid,uuid,text)'),
  ('public.can_manage_company_jobs(uuid)'),
  ('public.cancel_work_assignment_request(uuid,text)'),
  ('public.lookup_work_assignment_request(uuid)'),
  ('public.reserve_work_assignment_request(uuid,timestamptz,timestamptz,text)'),
  ('public.create_work_assignment_request(uuid,uuid,timestamptz,timestamptz,text)'),
  ('public.reserve_work_assignment_request_v2(uuid,timestamptz,timestamptz,text,numeric,numeric)'),
  ('public.create_work_assignment_request_v2(uuid,uuid,timestamptz,timestamptz,text,numeric,numeric)'),
  ('public.create_work_assignment_v2(uuid,timestamptz,timestamptz,text,numeric,numeric)'),
  ('public.list_pending_work_assignment_reservations(uuid)'),
  ('private.validate_work_shift_schedule(timestamptz,timestamptz)')
)
SELECT e.signature, p.oid IS NOT NULL AS installed,
       pg_catalog.pg_get_userbyid(p.proowner) AS owner, p.proacl,
       pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
       pg_catalog.pg_get_functiondef(p.oid) AS definition
FROM expected e
LEFT JOIN pg_catalog.pg_proc p ON p.oid = pg_catalog.to_regprocedure(e.signature)
ORDER BY e.signature;

ROLLBACK;
