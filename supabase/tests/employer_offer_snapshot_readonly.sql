-- Optional operator regression after postflight. Use existing approved QA fixtures.
-- Run privately in the intended SQL Editor session after explicit approval.
-- Supply an array of cases. Each case has actor, application, and either denied: true
-- or expected: the exact JSON projection. Repeat an authorized case before and
-- after existing UI revision/response flows and update expected from approved evidence.
-- For restricted postings/companies, use the expected result of both existing
-- authenticated posting read predicates for the authorized employer.
BEGIN READ ONLY;
SET LOCAL search_path = '';
SET LOCAL ROLE anon;
DO $anon$
BEGIN
  IF pg_catalog.has_function_privilege(current_user,
    'public.get_employer_application_compensation_offer_v1(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Anonymous role has an unexpected snapshot execute grant.';
  END IF;
  BEGIN
    PERFORM public.get_employer_application_compensation_offer_v1(NULL);
    RAISE EXCEPTION 'Anonymous caller reached the offer snapshot endpoint.';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$anon$;
RESET ROLE;
SET LOCAL ROLE authenticated;
DO $test$
DECLARE
  cases jsonb := '[]'::jsonb;
  item jsonb;
  result jsonb;
  i integer := 0;
BEGIN
  IF pg_catalog.jsonb_array_length(cases) = 0 THEN
    RAISE EXCEPTION 'Supply reviewed QA cases before running this read-only test.';
  END IF;
  FOR item IN SELECT value FROM pg_catalog.jsonb_array_elements(cases) LOOP
    i := i + 1;
    IF item->>'actor' IS NULL OR item->>'application' IS NULL
       OR (COALESCE((item->>'denied')::boolean,false) = (item ? 'expected')) THEN
      RAISE EXCEPTION 'Incomplete fixture at case %.', i;
    END IF;
    PERFORM pg_catalog.set_config('request.jwt.claim.sub', (item->>'actor')::uuid::text, true);
    PERFORM pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
      'sub', (item->>'actor')::uuid, 'role', 'authenticated')::text, true);
    BEGIN
      result := public.get_employer_application_compensation_offer_v1((item->>'application')::uuid);
      IF COALESCE((item->>'denied')::boolean,false)
         OR result IS DISTINCT FROM item->'expected' THEN
        RAISE EXCEPTION 'Unexpected offer result at case %.', i;
      END IF;
    EXCEPTION WHEN insufficient_privilege THEN
      IF NOT COALESCE((item->>'denied')::boolean,false) THEN
        RAISE EXCEPTION 'Unexpected offer denial at case %.', i;
      END IF;
    END;
  END LOOP;
  RAISE NOTICE '% read-only offer access cases passed.', i;
END;
$test$;
ROLLBACK;
