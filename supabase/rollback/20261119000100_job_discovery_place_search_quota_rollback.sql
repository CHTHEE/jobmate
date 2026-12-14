-- Disable the Job Seeker Edge Function first. Keep the shared quota history.
BEGIN;

DROP FUNCTION IF EXISTS public.reserve_job_discovery_place_search(uuid);

COMMIT;
