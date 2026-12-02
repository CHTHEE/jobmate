-- READ ONLY. Execute in the explicitly identified project; no fixture writes.
WITH required_relations(name) AS (VALUES
  ('public.disputes'),('public.dispute_status_history'),('public.users'),
  ('public.administrator_profiles'),('public.company_memberships'),
  ('public.companies'),('public.job_applications'),('public.job_postings'),
  ('public.work_assignments')),
required_functions(signature,definer) AS (VALUES
  ('private.dispute_can_read(uuid,boolean)',true),
  ('public.act_on_dispute(uuid,text,text)',true),
  ('private.job_seeker_trust_formula_v1(numeric,numeric,numeric,numeric)',false),
  ('private.job_seeker_ca_scores_v1(jsonb,timestamptz)',false),
  ('private.job_seeker_work_evidence_v1(uuid,timestamptz)',true),
  ('private.calculate_job_seeker_trust_score_v1(uuid)',true)),
targets(name) AS (VALUES
  ('private.dispute_incidents_v1'),('private.dispute_incident_links_v1'),
  ('private.dispute_incident_link_events_v1'),('private.dispute_report_decisions_v1'),
  ('private.dispute_finding_events_v1'),('private.dispute_appeals_v1'),
  ('private.dispute_appeal_reviews_v1'),('private.dispute_coverage_attestations_v1'),
  ('private.dispute_finalization_authorizations_v1'),
  ('private.dispute_mediation_groups_v1'),('private.dispute_mediation_participants_v1'),
  ('private.dispute_mediation_participant_events_v1'),('private.dispute_mediation_messages_v1')),
target_functions(schema_name,function_name) AS (VALUES
  ('private','prevent_dispute_decision_mutation_v1'),
  ('private','dispute_effective_report_classified_v1'),
  ('private','dispute_coverage_fingerprint_v1'),
  ('private','dispute_trust_evidence_v1'),
  ('private','dispute_penalty_rate_v1'),
  ('private','calculate_job_seeker_trust_score_v2'),
  ('private','dispute_mediation_access_v1'),
  ('private','guard_mediation_incident_relink_v1'),
  ('public','link_dispute_incident_v1'),
  ('public','finalize_dispute_finding_v1'),
  ('public','request_dispute_appeal_v1'),
  ('public','review_dispute_appeal_v1'),
  ('public','attest_worker_dispute_coverage_v1'),
  ('public','classify_historical_dispute_finding_v1'),
  ('public','get_dispute_case_v1'),
  ('public','create_dispute_mediation_v1'),
  ('public','set_dispute_mediation_participant_v1'),
  ('public','send_dispute_mediation_message_v1'),
  ('public','get_dispute_mediation_v1'),
  ('public','list_dispute_mediation_messages_v1'),
  ('public','archive_dispute_mediation_v1')),
checks(check_name,state,details) AS (
  SELECT 'Execution role postgres',
    CASE WHEN current_user='postgres' THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('current_user',current_user,
      'session_user',session_user)::text
  UNION ALL
  SELECT 'Required table: '||r.name,
    CASE WHEN c.relkind='r' AND c.relrowsecurity THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(c.relowner),
      'rls',c.relrowsecurity,'definition_columns',coalesce((SELECT pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object('name',a.attname,
          'type',pg_catalog.format_type(a.atttypid,a.atttypmod),
          'not_null',a.attnotnull) ORDER BY a.attnum)
        FROM pg_catalog.pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0
          AND NOT a.attisdropped),'[]'::jsonb))::text
  FROM required_relations r LEFT JOIN pg_catalog.pg_class c
    ON c.oid=pg_catalog.to_regclass(r.name)
  UNION ALL
  SELECT 'Required function: '||r.signature,
    CASE WHEN p.oid IS NOT NULL AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
      AND p.proconfig=ARRAY['search_path=""']
      AND p.prosecdef=r.definer THEN 'REVIEW' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(p.proowner),
      'definer',p.prosecdef,'settings',p.proconfig,'acl',p.proacl::text,
      'definition',CASE WHEN p.oid IS NOT NULL THEN pg_catalog.pg_get_functiondef(p.oid) END)::text
  FROM required_functions r LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure(r.signature)
  UNION ALL
  SELECT 'New table absent: '||t.name,
    CASE WHEN pg_catalog.to_regclass(t.name) IS NULL THEN 'PASS' ELSE 'FAIL' END,
    'An existing target requires definition reconciliation; do not overwrite.'
  FROM targets t
  UNION ALL
  SELECT 'New function name absent: '||t.schema_name||'.'||t.function_name,
    CASE WHEN NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname=t.schema_name AND p.proname=t.function_name)
      THEN 'PASS' ELSE 'FAIL' END,
    'Any existing signature under the target name is a collision; stop before either candidate.'
  FROM target_functions t
  UNION ALL
  SELECT 'Superseded D tables absent',
    CASE WHEN pg_catalog.to_regclass('private.job_seeker_trust_incidents') IS NULL
      AND pg_catalog.to_regclass('private.job_seeker_trust_finding_events') IS NULL
      THEN 'PASS' ELSE 'FAIL' END,
    'The old D candidate must not be combined with the incident-linked contract.'
  UNION ALL
  SELECT 'Legacy lifecycle definition matches reviewed pre-install source',
    CASE WHEN p.oid IS NOT NULL
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=
        'c73214fb71264db7cc3e25b06e37ffe1'
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('actual_body_md5',
      pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')),
      'expected_body_md5','c73214fb71264db7cc3e25b06e37ffe1')::text
  FROM (VALUES (1)) seed(n) LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure('public.act_on_dispute(uuid,text,text)')
  UNION ALL
  SELECT 'Existing case distribution','REVIEW',
    (SELECT pg_catalog.jsonb_build_object('total',pg_catalog.count(*),
      'open',pg_catalog.count(*) FILTER (WHERE d.status IN
        ('open','investigating','pending_information')),
      'closed_without_structured_finding',pg_catalog.count(*) FILTER
        (WHERE d.status IN ('resolved','rejected')))::text FROM public.disputes d)
  UNION ALL
  SELECT 'Existing Chat structure','REVIEW',
    pg_catalog.jsonb_build_object('conversations',pg_catalog.to_regclass('public.chat_conversations')::text,
      'messages',pg_catalog.to_regclass('public.chat_messages')::text,
      'note','Application-scoped Chat cannot be repurposed as a multi-party Dispute group')::text
  UNION ALL
  SELECT 'Project identity, backup and isolated tests','REVIEW',
    'Confirm Dashboard project ref and backup/recovery plan externally. No SQL SELECT proves isolation or runtime authorization.'
)
SELECT check_name,state,details FROM checks ORDER BY check_name;
