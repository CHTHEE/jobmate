-- READ ONLY. Run after company_internal_trust_v2_shadow_candidate.sql.
-- Catalog PASS does not activate Reputation exclusion or prove real-JWT behavior.
WITH expected(signature,result_type,language,volatility,expected_md5,public_endpoint) AS (
  VALUES
    ('private.company_internal_trust_dispute_fingerprint_v2(uuid)','text','sql','s',
      'd4e8e3750bab053e17e6d1f13b449bcc',false),
    ('private.company_internal_trust_evidence_v2(uuid)','jsonb','sql','s',
      '29302f6fe2902cbc65f6058f9f76b481',false),
    ('private.calculate_company_internal_trust_v2(uuid)','jsonb','plpgsql','s',
      'bd87be17ebce2fbc476c660348933e62',false),
    ('private.company_internal_trust_assessment_state_v2(uuid)','text','plpgsql','s',
      '98ab889cc36b44a3cc5674cbf6c6b2a7',false),
    ('public.attest_company_dispute_coverage_v2(uuid,text)','uuid','plpgsql','v',
      '28a2cb70f2fc8c0d3fcc63b619523ff7',true),
    ('public.assess_company_internal_trust_v2(uuid,text)','uuid','plpgsql','v',
      '2e65580811caefe4bdbd656fa419b679',true),
    ('public.get_admin_company_internal_trust_v2(uuid)','jsonb','plpgsql','s',
      'b2a7ade89ab83a697ac90cc2acbd368a',true),
    ('public.list_admin_company_internal_trust_history_v2(uuid,integer,integer)',
      'record','plpgsql','s','23911602e21460634d53d877381a60ec',true)
), routines AS (
  SELECT e.*,p.oid,p.proowner,p.prosecdef,p.provolatile,p.proconfig,p.proacl,
    p.prorettype,l.lanname,
    CASE WHEN p.oid IS NULL THEN NULL ELSE
      pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')) END AS actual_md5
  FROM expected e LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure(e.signature)
  LEFT JOIN pg_catalog.pg_language l ON l.oid=p.prolang
), storage(relation_name) AS (
  VALUES ('private.company_internal_trust_dispute_coverage_v2'),
    ('private.company_internal_trust_assessments_v2')
), triggers(relation_name,trigger_name) AS (
  VALUES
    ('private.company_internal_trust_dispute_coverage_v2',
      'company_internal_trust_dispute_coverage_immutable_v2'),
    ('private.company_internal_trust_dispute_coverage_v2',
      'company_internal_trust_dispute_coverage_no_truncate_v2'),
    ('private.company_internal_trust_assessments_v2',
      'company_internal_trust_assessment_immutable_v2'),
    ('private.company_internal_trust_assessments_v2',
      'company_internal_trust_assessment_no_truncate_v2')
), checks AS (
  SELECT 'function_contract' AS section,r.signature AS object_name,
    CASE WHEN r.oid IS NOT NULL AND pg_catalog.pg_get_userbyid(r.proowner)='postgres'
      AND r.prosecdef AND r.provolatile::text=r.volatility
      AND r.proconfig=ARRAY['search_path=""'] AND r.prorettype=pg_catalog.to_regtype(r.result_type)
      AND r.lanname=r.language AND r.actual_md5=r.expected_md5
      THEN 'PASS' ELSE 'FAIL' END AS state,
    pg_catalog.jsonb_build_object('expected_md5',r.expected_md5,
      'actual_md5',r.actual_md5,'result',pg_catalog.pg_get_function_result(r.oid),
      'owner',pg_catalog.pg_get_userbyid(r.proowner),'language',r.lanname,
      'security_definer',r.prosecdef,'volatility',r.provolatile,
      'settings',r.proconfig)::text AS details
  FROM routines r
  UNION ALL
  SELECT 'execute_acl',r.signature,
    CASE WHEN r.oid IS NOT NULL
      AND NOT pg_catalog.has_function_privilege('anon',r.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',r.oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('authenticated',r.oid,'EXECUTE')=r.public_endpoint
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(
        COALESCE(r.proacl,pg_catalog.acldefault('f',r.proowner))) acl
        WHERE acl.privilege_type='EXECUTE' AND (acl.grantee=0
          OR acl.grantee NOT IN (r.proowner,pg_catalog.to_regrole('authenticated'))
          OR acl.grantor<>r.proowner
          OR (acl.grantee<>r.proowner AND acl.is_grantable)))
      THEN 'PASS' ELSE 'FAIL' END,
    'Private helpers are owner-only; reviewed public endpoints are authenticated-only.'
  FROM routines r
  UNION ALL
  SELECT 'private_storage',s.relation_name,
    CASE WHEN c.oid IS NOT NULL AND pg_catalog.pg_get_userbyid(c.relowner)='postgres'
      AND c.relrowsecurity
      AND NOT pg_catalog.has_table_privilege('anon',c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      AND NOT pg_catalog.has_table_privilege('authenticated',c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      AND NOT pg_catalog.has_table_privilege('service_role',c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(c.relowner),
      'rls',c.relrowsecurity,'acl',c.relacl::text)::text
  FROM storage s LEFT JOIN pg_catalog.pg_class c
    ON c.oid=pg_catalog.to_regclass(s.relation_name)
  UNION ALL
  SELECT 'append_only_trigger',t.relation_name||'.'||t.trigger_name,
    CASE WHEN EXISTS(SELECT 1 FROM pg_catalog.pg_trigger g
      WHERE g.tgrelid=pg_catalog.to_regclass(t.relation_name)
        AND g.tgname=t.trigger_name AND g.tgenabled='O')
      THEN 'PASS' ELSE 'FAIL' END,
    'Append-only mutation protection must remain enabled.'
  FROM triggers t
  UNION ALL
  SELECT 'v1_preserved',v.signature,
    CASE WHEN p.oid IS NOT NULL AND pg_catalog.md5(pg_catalog.replace(
      p.prosrc,E'\r\n',E'\n'))=v.expected_md5 THEN 'PASS' ELSE 'FAIL' END,
    'The deployed V1 assessment contract must remain unchanged.'
  FROM (VALUES
    ('private.company_internal_trust_evidence_v1(uuid)',
      '689a3f4a128ba2cb4a61f4dd78869409'),
    ('private.calculate_company_internal_trust_v1(uuid)',
      '354df215941153552c592dbf34bdd4e6'),
    ('private.company_internal_trust_assessment_state_v1(uuid)',
      '0bdee238b38df0e65e6cb6144a004ae0')
  ) v(signature,expected_md5)
  LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.signature)
  UNION ALL
  SELECT 'eligibility_inactive','private.reputation_eligible_employer_evaluations_v2(uuid,uuid)',
    CASE WHEN pg_catalog.to_regprocedure(
      'private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NULL
      THEN 'PASS' ELSE 'FAIL' END,
    'V2 shadow installation must not activate Reputation exclusion.'
  UNION ALL
  SELECT 'runtime_verification','formula, JWT, conflicts, freshness and concurrency','REVIEW',
    'Verify controlled evidence, 80% coverage, three-engagement minimum, duplicate incidents, appeals, corrections, idempotency and redaction.'
)
SELECT section,object_name,state,details FROM checks
ORDER BY CASE state WHEN 'FAIL' THEN 0 WHEN 'REVIEW' THEN 1 ELSE 2 END,
  section,object_name;
