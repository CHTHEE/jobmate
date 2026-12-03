-- Remove only the endpoint installed by the matching candidate. No CASCADE.
BEGIN;
SET LOCAL search_path = '';
DO $rollback$
DECLARE
  approved boolean := false;
  installed_definition_md5 text := NULL; -- From this installation's postflight.
  endpoint regprocedure := pg_catalog.to_regprocedure(
    'public.get_employer_application_compensation_offer_v1(uuid)');
BEGIN
  IF NOT approved OR current_user <> 'postgres' OR installed_definition_md5 IS NULL THEN
    RAISE EXCEPTION 'Confirm rollback and provide the installed endpoint fingerprint.';
  END IF;
  IF endpoint IS NULL OR pg_catalog.md5(pg_catalog.pg_get_functiondef(endpoint))
      IS DISTINCT FROM installed_definition_md5
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc p
       WHERE p.oid = endpoint AND p.proowner = 'postgres'::regrole
     )
     OR pg_catalog.obj_description(endpoint, 'pg_proc') IS DISTINCT FROM
       'JobMate employer offer snapshot v1. Read-only outstanding compensation projection.' THEN
    RAISE EXCEPTION 'Employer offer snapshot differs from the reviewed installation.';
  END IF;
END;
$rollback$;
DROP FUNCTION public.get_employer_application_compensation_offer_v1(uuid);
NOTIFY pgrst, 'reload schema';
COMMIT;
