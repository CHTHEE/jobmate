-- READ ONLY. Run after company_internal_trust_evidence_validity_v1_candidate.sql.
-- Check the repair and its immediate dependencies without reading business data.
WITH expected(signature,language,result_type,body_md5,settings) AS (
  VALUES
    ('private.company_internal_trust_evidence_v2(uuid)','sql','jsonb',
      'ce4999268911b44d826ab2c9bfeeff8c',ARRAY['search_path=""']),
    ('private.company_internal_trust_assessment_state_v2(uuid)','plpgsql','text',
      '1c88e76a361cd1efa4696cedb1fed0c2',ARRAY['search_path=""']),
    ('private.calculate_company_internal_trust_v2(uuid)','plpgsql','jsonb',
      'bd87be17ebce2fbc476c660348933e62',ARRAY['search_path=""']),
    ('private.process_company_trust_reassessment_queue_v1()','plpgsql','void',
      'f0bf28b137bb6e4c845a1d2b28917d49',ARRAY['search_path=""','lock_timeout=1s'])
), contracts AS (
  SELECT e.*,p.oid,p.proowner,p.proacl,p.prosecdef,p.provolatile,p.proconfig,
    p.prorettype,p.proretset,l.lanname,
    pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')) AS actual_md5
  FROM expected e LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
  LEFT JOIN pg_catalog.pg_language l ON l.oid=p.prolang
), checks AS (
  SELECT c.signature AS check_name,
    CASE WHEN c.oid IS NOT NULL AND c.proowner='postgres'::regrole AND c.prosecdef
      AND c.lanname=c.language AND c.prorettype=pg_catalog.to_regtype(c.result_type)
      AND NOT c.proretset AND c.provolatile::text=CASE WHEN c.result_type='void' THEN 'v' ELSE 's' END
      AND c.proconfig=c.settings AND c.actual_md5=c.body_md5
      AND NOT pg_catalog.has_function_privilege('anon',c.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('authenticated',c.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',c.oid,'EXECUTE')
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
        COALESCE(c.proacl,pg_catalog.acldefault('f',c.proowner))) acl
        WHERE acl.grantee<>c.proowner OR acl.grantor<>c.proowner)
      THEN 'PASS' ELSE 'FAIL' END AS state,
    pg_catalog.jsonb_build_object('expected_md5',c.body_md5,'actual_md5',c.actual_md5)::text AS detail
  FROM contracts c
  UNION ALL
  SELECT 'Stage 4 remains inactive',CASE WHEN pg_catalog.to_regprocedure(
    'private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NULL THEN 'PASS' ELSE 'FAIL' END,
    'The Company Trust repair must precede Stage 4.'
  UNION ALL
  SELECT 'Evidence and replay regression','REVIEW',
    'Run company_internal_trust_evidence_validity_v1_test.sql only in a disposable isolated environment.'
)
SELECT check_name,state,detail FROM checks
ORDER BY CASE state WHEN 'FAIL' THEN 0 WHEN 'REVIEW' THEN 2 ELSE 1 END,check_name;
