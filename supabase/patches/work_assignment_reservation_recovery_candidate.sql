-- REVIEW ONLY. Run the read-only diagnostic and review the hosted definitions
-- and effective privileges before explicitly approving a manual deployment.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = '';

DO $approval$
DECLARE
  approved constant boolean := false;
BEGIN
  IF NOT approved OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Explicit approval and the reviewed postgres owner are required.';
  END IF;
  IF pg_catalog.to_regprocedure('public.cancel_work_assignment_request(uuid,text)') IS NULL
     OR pg_catalog.to_regprocedure('public.can_manage_company_jobs(uuid)') IS NULL
     OR NOT pg_catalog.has_function_privilege(
         'authenticated', 'public.cancel_work_assignment_request(uuid,text)', 'EXECUTE')
     OR pg_catalog.has_table_privilege(
         'authenticated', 'public.work_assignment_creation_requests', 'SELECT') THEN
    RAISE EXCEPTION 'The existing reservation recovery contract or table permissions differ.';
  END IF;
END;
$approval$;

CREATE FUNCTION public.list_pending_work_assignment_reservations(p_application_id uuid)
RETURNS TABLE (
  request_id uuid,
  application_id uuid,
  scheduled_start timestamptz,
  scheduled_end timestamptz,
  workplace_location text,
  created_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_company_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '28000';
  END IF;
  SELECT j.company_id INTO v_company_id
  FROM public.job_applications a
  JOIN public.job_postings j ON j.job_id = a.job_id
  WHERE a.application_id = p_application_id AND a.status = 'hired';
  IF v_company_id IS NULL OR public.can_manage_company_jobs(v_company_id) IS NOT TRUE THEN
    RAISE EXCEPTION 'This engagement is unavailable to your company.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT r.request_id, r.application_id, r.scheduled_start, r.scheduled_end,
         r.workplace_location, r.created_at
  FROM public.work_assignment_creation_requests r
  WHERE r.application_id = p_application_id AND r.company_id = v_company_id
    AND r.assignment_id IS NULL AND r.cancelled_at IS NULL
  ORDER BY r.scheduled_start, r.created_at, r.request_id
  LIMIT 50;
END;
$function$;

REVOKE ALL ON FUNCTION public.list_pending_work_assignment_reservations(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_pending_work_assignment_reservations(uuid)
  TO authenticated;

DO $privileges$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    CROSS JOIN LATERAL pg_catalog.aclexplode(p.proacl) acl
    WHERE p.oid = 'public.list_pending_work_assignment_reservations(uuid)'::regprocedure
      AND acl.grantee NOT IN ('postgres'::regrole, 'authenticated'::regrole)
  ) OR pg_catalog.has_function_privilege(
      'anon', 'public.list_pending_work_assignment_reservations(uuid)', 'EXECUTE')
    OR pg_catalog.has_function_privilege(
      'service_role', 'public.list_pending_work_assignment_reservations(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Unexpected permission on reservation recovery listing.';
  END IF;
END;
$privileges$;

NOTIFY pgrst, 'reload schema';
COMMIT;
