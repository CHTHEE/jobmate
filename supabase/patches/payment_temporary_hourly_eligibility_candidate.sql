-- JobMate Temporary Hourly settlement expansion. Review-only.
-- Formatting-safe revision of payment_temporary_hourly_eligibility_candidate.sql.
-- Both old and new body hashes were verified offline against the exported
-- normalized_body_hex values. No change to the reviewed intended SQL bodies.
-- Apply only after explicit approval, target confirmation and client coordination.
-- No table DDL or business-data writes. Replaces two existing function bodies.
-- Keep historical Stage 3 and Stage 4 release artifacts intact.
BEGIN;
SET LOCAL search_path = pg_catalog;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  deployment_approved CONSTANT boolean := false;
  spec record;
  installed record;
  src text;
  definition text;
  new_src text;
  definitions text[] := ARRAY[]::text[];
  function_ids oid[] := ARRAY[]::oid[];
  original_acls text[] := ARRAY[]::text[];
  entry_index integer;
BEGIN
  IF NOT deployment_approved OR current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Review-only. Explicit deployment approval and the postgres operator are required.';
  END IF;

  FOR spec IN
    SELECT * FROM (VALUES
      ('private.compute_application_payable_bounds_v1(uuid)',
        '01cb236d60ca5e3145233800b9ab1c66',
        'f5da3ce528dfe4bc18e3b262f5d4c88c',
        false,
        'TABLE(payable_seconds numeric, payable_hours numeric, calculated_min_sen bigint, calculated_max_sen bigint, blocking_reason text)',
        concat(
          repeat(' ',2),
          'IF v_job.employment_type IS DISTINCT FROM ''part_time''',
          chr(10),
          repeat(' ',5),
          'OR v_job.salary_period IS DISTINCT FROM ''hourly''',
          chr(10),
          repeat(' ',5),
          'OR v_offer.employment_type IS DISTINCT FROM ''part_time''',
          chr(10),
          repeat(' ',5),
          'OR v_offer.salary_period IS DISTINCT FROM ''hourly'' THEN',
          chr(10),
          repeat(' ',4),
          'blocking_reason:=''Payment Handling currently supports Part-time Hourly Applications only.''; RETURN NEXT; RETURN;'
        ),
        concat(
          repeat(' ',2),
          'IF (v_job.employment_type IN (''part_time'',''temporary'')) IS NOT TRUE',
          chr(10),
          repeat(' ',5),
          'OR v_job.salary_period IS DISTINCT FROM ''hourly''',
          chr(10),
          repeat(' ',5),
          'OR v_offer.employment_type IS DISTINCT FROM v_job.employment_type',
          chr(10),
          repeat(' ',5),
          'OR v_offer.salary_period IS DISTINCT FROM ''hourly'' THEN',
          chr(10),
          repeat(' ',4),
          'blocking_reason:=''Payment Handling supports matching Part-time or Temporary Hourly terms only.''; RETURN NEXT; RETURN;'
        )),
      ('public.list_my_payment_settlements_v1()',
        '1efbba49fc637f43cdbfd8d9ba7f6f98',
        '524a04932b74c8ca4ed9d19535af31d2',
        true,
        'TABLE(application_id uuid, job_title text, company_name text, worker_name text, employment_type text, salary_period text, offer_id uuid, offer_version integer, salary_min_sen bigint, salary_max_sen bigint, payable_hours numeric, calculated_min_sen bigint, calculated_max_sen bigint, proposal_id uuid, proposal_version integer, proposed_base_sen bigint, proposal_status text, confirmed_base_sen bigint, payment_id uuid, bonus_sen bigint, payment_status text, recorded_at timestamp with time zone, blocking_reason text)',
        concat(
          repeat(' ',4),
          'AND o.employment_type=''part_time'' AND o.salary_period=''hourly'''
        ),
        concat(
          repeat(' ',4),
          'AND o.employment_type IN (''part_time'',''temporary'') AND o.salary_period=''hourly'''
        ))
    ) AS pairs(signature,old_md5,new_md5,client_callable,result_contract,old_fragment,new_fragment)
  LOOP
    SELECT p.*, l.lanname, pg_get_function_result(p.oid) AS result_contract
    INTO installed
    FROM pg_proc p JOIN pg_language l ON l.oid=p.prolang
    WHERE p.oid=to_regprocedure(spec.signature);
    IF NOT FOUND OR pg_get_userbyid(installed.proowner) <> 'postgres'
      OR installed.prokind <> 'f' OR installed.lanname <> 'plpgsql'
      OR NOT installed.prosecdef OR installed.provolatile <> 's'
      OR installed.proisstrict OR installed.pronargdefaults <> 0
      OR installed.result_contract IS DISTINCT FROM spec.result_contract
      OR installed.proconfig IS DISTINCT FROM ARRAY['search_path=""']
      OR installed.proacl IS NULL
      OR (installed.proacl @> ARRAY['postgres=X/postgres']::aclitem[]) IS NOT TRUE
      OR cardinality(installed.proacl) <> (CASE WHEN spec.client_callable THEN 2 ELSE 1 END)
      OR (spec.client_callable AND (installed.proacl @> ARRAY['authenticated=X/postgres']::aclitem[]) IS NOT TRUE)
      OR has_function_privilege('authenticated',installed.oid,'EXECUTE') IS DISTINCT FROM spec.client_callable
      OR has_function_privilege('anon',installed.oid,'EXECUTE')
      OR has_function_privilege('service_role',installed.oid,'EXECUTE') THEN
      RAISE EXCEPTION 'Function contract differs for %',spec.signature;
    END IF;

    src := replace(replace(installed.prosrc,E'\r\n',E'\n'),E'\r',E'\n');
    IF md5(src) IS DISTINCT FROM spec.old_md5
      OR length(src)-length(replace(src,spec.old_fragment,'')) <> length(spec.old_fragment) THEN
      RAISE EXCEPTION 'Installed body or exact fragment differs for %',spec.signature;
    END IF;
    new_src := replace(src,spec.old_fragment,spec.new_fragment);
    definition := replace(replace(pg_get_functiondef(installed.oid),E'\r\n',E'\n'),E'\r',E'\n');
    IF md5(new_src) IS DISTINCT FROM spec.new_md5
      OR length(definition)-length(replace(definition,spec.old_fragment,'')) <> length(spec.old_fragment) THEN
      RAISE EXCEPTION 'Prepared change does not match the reviewed result for %',spec.signature;
    END IF;
    definitions := array_append(definitions,replace(definition,spec.old_fragment,spec.new_fragment));
    function_ids := array_append(function_ids,installed.oid);
    original_acls := array_append(original_acls,installed.proacl::text);
  END LOOP;

  FOR entry_index IN 1..cardinality(definitions) LOOP
    EXECUTE definitions[entry_index];
    IF NOT EXISTS (
      SELECT 1 FROM pg_proc p
      WHERE p.oid=function_ids[entry_index]
        AND pg_get_userbyid(p.proowner)='postgres'
        AND p.proacl::text=original_acls[entry_index]
        AND replace(replace(pg_get_functiondef(p.oid),E'\r\n',E'\n'),E'\r',E'\n')=definitions[entry_index]
    ) THEN
      RAISE EXCEPTION 'Post-install contract mismatch for %',function_ids[entry_index]::regprocedure;
    END IF;
  END LOOP;
END;
$patch$;
COMMIT;
