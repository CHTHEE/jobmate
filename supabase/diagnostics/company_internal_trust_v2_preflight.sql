-- READ ONLY. Run immediately before company_internal_trust_v2_shadow_candidate.sql.
-- Catalog metadata only; no calculator, attestation, assessment, or business RPC
-- is executed. PASS is compatibility evidence, not formula/JWT approval.
WITH required_relations(relation_name,private_evidence) AS (
  VALUES
    ('public.users',false),('public.administrator_profiles',false),
    ('public.companies',false),('public.company_memberships',false),
    ('public.job_postings',false),('public.job_moderation_state',false),
    ('public.job_applications',false),('public.job_engagement_closures',false),
    ('public.work_assignments',false),('public.disputes',false),
    ('private.dispute_incidents_v1',true),
    ('private.dispute_incident_links_v1',true),
    ('private.dispute_report_decisions_v1',true),
    ('private.dispute_finding_events_v1',true),
    ('private.dispute_appeals_v1',true),
    ('private.dispute_appeal_reviews_v1',true),
    ('private.company_internal_trust_assessments_v1',true)
), required_columns(relation_name,column_name,expected_type,required_not_null) AS (
  VALUES
    ('public.users','user_id','uuid',true),('public.users','role',NULL,true),
    ('public.users','status',NULL,true),
    ('public.administrator_profiles','user_id','uuid',true),
    ('public.administrator_profiles','can_manage_admin_permissions','boolean',true),
    ('public.administrator_profiles','can_view_internal_trust_scores','boolean',true),
    ('public.companies','company_id','uuid',true),
    ('public.companies','created_by','uuid',false),
    ('public.companies','verification_status',NULL,true),
    ('public.company_memberships','company_id','uuid',true),
    ('public.company_memberships','user_id','uuid',true),
    ('public.job_postings','job_id','uuid',true),
    ('public.job_postings','company_id','uuid',true),
    ('public.job_postings','status',NULL,true),
    ('public.job_moderation_state','job_id','uuid',true),
    ('public.job_moderation_state','moderation_status','text',true),
    ('public.job_moderation_state','updated_at','timestamp with time zone',true),
    ('public.job_applications','application_id','uuid',true),
    ('public.job_applications','job_id','uuid',true),
    ('public.job_applications','applicant_id','uuid',true),
    ('public.job_engagement_closures','application_id','uuid',true),
    ('public.job_engagement_closures','closed_at','timestamp with time zone',true),
    ('public.work_assignments','assignment_id','uuid',true),
    ('public.work_assignments','application_id','uuid',true),
    ('public.disputes','dispute_id','uuid',true),
    ('public.disputes','company_id','uuid',true),
    ('public.disputes','worker_id','uuid',true),
    ('public.disputes','application_id','uuid',false),
    ('public.disputes','assignment_id','uuid',false),
    ('public.disputes','status',NULL,true),
    ('public.disputes','created_at','timestamp with time zone',true),
    ('private.dispute_incidents_v1','incident_id','uuid',true),
    ('private.dispute_incidents_v1','application_id','uuid',false),
    ('private.dispute_incidents_v1','assignment_id','uuid',false),
    ('private.dispute_incidents_v1','company_id','uuid',true),
    ('private.dispute_incidents_v1','worker_id','uuid',true),
    ('private.dispute_incident_links_v1','dispute_id','uuid',true),
    ('private.dispute_incident_links_v1','incident_id','uuid',true),
    ('private.dispute_report_decisions_v1','dispute_id','uuid',true),
    ('private.dispute_report_decisions_v1','incident_id','uuid',true),
    ('private.dispute_report_decisions_v1','outcome','text',true),
    ('private.dispute_report_decisions_v1','decided_at','timestamp with time zone',true),
    ('private.dispute_finding_events_v1','incident_id','uuid',true),
    ('private.dispute_finding_events_v1','revision','integer',true),
    ('private.dispute_finding_events_v1','outcome','text',true),
    ('private.dispute_finding_events_v1','decided_at','timestamp with time zone',true),
    ('private.dispute_appeals_v1','appeal_id','uuid',true),
    ('private.dispute_appeals_v1','incident_id','uuid',true),
    ('private.dispute_appeals_v1','requested_at','timestamp with time zone',true),
    ('private.dispute_appeal_reviews_v1','appeal_id','uuid',true),
    ('private.dispute_appeal_reviews_v1','review_action','text',true),
    ('private.dispute_appeal_reviews_v1','replacement_outcome','text',false),
    ('private.dispute_appeal_reviews_v1','reviewed_at','timestamp with time zone',true)
), dependencies(signature,expected_md5,language,volatility,public_endpoint) AS (
  VALUES
    ('private.prevent_company_internal_trust_history_mutation_v1()',
      'ef068173e0efbd6ebdf01dba7cb158ae','plpgsql','v',false),
    ('private.company_internal_trust_assessment_state_v1(uuid)',
      '0bdee238b38df0e65e6cb6144a004ae0','plpgsql','s',false),
    ('private.dispute_effective_report_classified_v1(uuid,uuid)',
      '20862d8c3d820b24e3ebf440cb6c4369','sql','s',false)
), targets(object_kind,identifier) AS (
  VALUES
    ('relation','private.company_internal_trust_dispute_coverage_v2'),
    ('relation','private.company_internal_trust_assessments_v2'),
    ('relation','private.company_internal_trust_dispute_coverage_time_v2'),
    ('relation','private.company_internal_trust_assessment_time_v2'),
    ('function','private.company_internal_trust_dispute_fingerprint_v2(uuid)'),
    ('function','private.company_internal_trust_evidence_v2(uuid)'),
    ('function','private.calculate_company_internal_trust_v2(uuid)'),
    ('function','private.company_internal_trust_assessment_state_v2(uuid)'),
    ('function','public.attest_company_dispute_coverage_v2(uuid,text)'),
    ('function','public.assess_company_internal_trust_v2(uuid,text)'),
    ('function','public.get_admin_company_internal_trust_v2(uuid)'),
    ('function','public.list_admin_company_internal_trust_history_v2(uuid,integer,integer)')
), columns AS (
  SELECT e.*,a.attname,a.atttypid,a.atttypmod,a.attnotnull
  FROM required_columns e LEFT JOIN pg_catalog.pg_attribute a
    ON a.attrelid=pg_catalog.to_regclass(e.relation_name)
   AND a.attname=e.column_name AND a.attnum>0 AND NOT a.attisdropped
), routines AS (
  SELECT e.*,p.oid,p.proowner,p.prosecdef,p.provolatile,p.proconfig,p.proacl,
    l.lanname,CASE WHEN p.oid IS NULL THEN NULL ELSE
      pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')) END AS actual_md5
  FROM dependencies e LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure(e.signature)
  LEFT JOIN pg_catalog.pg_language l ON l.oid=p.prolang
), checks AS (
  SELECT 'execution_actor' AS section,'current_user' AS object_name,
    CASE WHEN current_user='postgres' THEN 'PASS' ELSE 'FAIL' END AS state,
    pg_catalog.jsonb_build_object('expected','postgres','actual',current_user)::text AS details
  UNION ALL
  SELECT 'required_relation',r.relation_name,
    CASE WHEN c.oid IS NOT NULL AND c.relkind IN ('r','p') THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(c.relowner),
      'rls',c.relrowsecurity,'acl',c.relacl::text)::text
  FROM required_relations r LEFT JOIN pg_catalog.pg_class c
    ON c.oid=pg_catalog.to_regclass(r.relation_name)
  UNION ALL
  SELECT 'required_column',c.relation_name||'.'||c.column_name,
    CASE WHEN c.attname IS NOT NULL
      AND (c.expected_type IS NULL OR c.atttypid=pg_catalog.to_regtype(c.expected_type))
      AND (NOT c.required_not_null OR c.attnotnull) THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('expected_type',c.expected_type,
      'actual_type',CASE WHEN c.attname IS NULL THEN NULL
        ELSE pg_catalog.format_type(c.atttypid,c.atttypmod) END,
      'required_not_null',c.required_not_null,'actual_not_null',c.attnotnull)::text
  FROM columns c
  UNION ALL
  SELECT 'dependency_function',r.signature,
    CASE WHEN r.oid IS NOT NULL AND pg_catalog.pg_get_userbyid(r.proowner)='postgres'
      AND r.lanname=r.language AND r.prosecdef AND r.provolatile::text=r.volatility
      AND r.proconfig=ARRAY['search_path=""'] AND r.actual_md5=r.expected_md5
      AND NOT pg_catalog.has_function_privilege('anon',r.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('authenticated',r.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',r.oid,'EXECUTE')
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('expected_md5',r.expected_md5,'actual_md5',r.actual_md5,
      'owner',pg_catalog.pg_get_userbyid(r.proowner),'language',r.lanname,
      'security_definer',r.prosecdef,'volatility',r.provolatile,
      'settings',r.proconfig,'acl',r.proacl::text)::text
  FROM routines r
  UNION ALL
  SELECT 'private_evidence_acl',r.relation_name,
    CASE WHEN c.oid IS NOT NULL AND pg_catalog.pg_get_userbyid(c.relowner)='postgres'
      AND c.relrowsecurity
      AND NOT pg_catalog.has_table_privilege('anon',c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      AND NOT pg_catalog.has_table_privilege('authenticated',c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      AND NOT pg_catalog.has_table_privilege('service_role',c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      THEN 'PASS' ELSE 'FAIL' END,
    'Private evidence must remain owner-only and RLS-protected.'
  FROM required_relations r LEFT JOIN pg_catalog.pg_class c
    ON c.oid=pg_catalog.to_regclass(r.relation_name)
  WHERE r.private_evidence
  UNION ALL
  SELECT 'first_install',t.identifier,
    CASE WHEN (t.object_kind='relation' AND pg_catalog.to_regclass(t.identifier) IS NULL)
      OR (t.object_kind='function' AND pg_catalog.to_regprocedure(t.identifier) IS NULL)
      THEN 'PASS' ELSE 'FAIL' END,
    'V2 targets must be absent before first installation.'
  FROM targets t
  UNION ALL
  SELECT 'eligibility_inactive','private.reputation_eligible_employer_evaluations_v2(uuid,uuid)',
    CASE WHEN pg_catalog.to_regprocedure(
      'private.reputation_eligible_employer_evaluations_v2(uuid,uuid)') IS NULL
      THEN 'PASS' ELSE 'FAIL' END,
    'Reputation exclusion must remain absent during V2 shadow deployment.'
  UNION ALL
  SELECT 'runtime_verification','evidence semantics, JWT, conflicts and concurrency','REVIEW',
    'Catalog checks do not prove real-data coverage, correction races, JWT authorization, or idempotency.'
)
SELECT section,object_name,state,details FROM checks
ORDER BY CASE state WHEN 'FAIL' THEN 0 WHEN 'REVIEW' THEN 1 ELSE 2 END,
  section,object_name;
