-- READ ONLY. Catalog-only compatibility check, including absent and partial installations.
-- PASS is a catalog match. REVIEW requires definition or runtime review before rollout.
WITH expected_tables(name) AS (VALUES
  ('private.dispute_incidents_v1'),('private.dispute_incident_links_v1'),
  ('private.dispute_incident_link_events_v1'),('private.dispute_report_decisions_v1'),
  ('private.dispute_finding_events_v1'),('private.dispute_appeals_v1'),
  ('private.dispute_appeal_reviews_v1'),('private.dispute_coverage_attestations_v1'),
  ('private.dispute_finalization_authorizations_v1'),
  ('private.dispute_mediation_groups_v1'),('private.dispute_mediation_participants_v1'),
  ('private.dispute_mediation_participant_events_v1'),('private.dispute_mediation_messages_v1')),
expected_functions(signature,api_execute,definer) AS (VALUES
  ('private.prevent_dispute_decision_mutation_v1()',false,true),
  ('private.dispute_effective_report_classified_v1(uuid,uuid)',false,true),
  ('private.dispute_coverage_fingerprint_v1(uuid)',false,true),
  ('private.dispute_trust_evidence_v1(uuid)',false,true),
  ('private.dispute_penalty_rate_v1(bigint,bigint,boolean)',false,false),
  ('private.calculate_job_seeker_trust_score_v2(uuid)',false,true),
  ('public.link_dispute_incident_v1(uuid,uuid,text)',true,true),
  ('public.act_on_dispute(uuid,text,text)',true,true),
  ('public.finalize_dispute_finding_v1(uuid,text,text)',true,true),
  ('public.finalize_dispute_finding_v1(uuid,text,text,text)',true,true),
  ('public.classify_historical_dispute_finding_v1(uuid,text,text)',true,true),
  ('public.request_dispute_appeal_v1(uuid,text)',true,true),
  ('public.review_dispute_appeal_v1(uuid,text,text,text)',true,true),
  ('public.attest_worker_dispute_coverage_v1(uuid,text)',true,true),
  ('public.get_dispute_case_v1(uuid)',true,true),
  ('private.dispute_mediation_access_v1(uuid,boolean)',false,true),
  ('private.guard_mediation_incident_relink_v1()',false,true),
  ('public.create_dispute_mediation_v1(uuid,uuid)',true,true),
  ('public.set_dispute_mediation_participant_v1(uuid,uuid,boolean)',true,true),
  ('public.send_dispute_mediation_message_v1(uuid,uuid,text)',true,true),
  ('public.get_dispute_mediation_v1(uuid)',true,true),
  ('public.list_dispute_mediation_messages_v1(uuid,integer,timestamptz,uuid)',true,true),
  ('public.archive_dispute_mediation_v1(uuid)',true,true)),
reviewed_bodies(signature,arg_names,result_type,body_md5) AS (VALUES
  ('private.prevent_dispute_decision_mutation_v1()',ARRAY[]::text[],'trigger','f2b2121141b9e04f851b3f8e27d89e2b'),
  ('public.act_on_dispute(uuid,text,text)',ARRAY['p_id','p_action','p_note'],'text','c3b4327d5206039db38bfc92fa2f70bd'),
  ('public.link_dispute_incident_v1(uuid,uuid,text)',ARRAY['p_dispute_id','p_incident_id','p_reason'],'uuid','8059e99864264a6503cdc82554b8eca7'),
  ('public.finalize_dispute_finding_v1(uuid,text,text,text)',ARRAY['p_dispute_id','p_outcome','p_reason','p_terminal_action'],'jsonb','118e5b6e94ea3f389f9879c7c1b7ea06'),
  ('public.finalize_dispute_finding_v1(uuid,text,text)',ARRAY['p_dispute_id','p_outcome','p_reason'],'jsonb','2f5af458ef2450f3ee91d0b66ed59bc0'),
  ('public.get_dispute_case_v1(uuid)',ARRAY['p_dispute_id'],'jsonb','5771c427992598c55573089e0aee6a05'),
  ('private.guard_mediation_incident_relink_v1()',ARRAY[]::text[],'trigger','a5fc700e70500232fee16ab47461a62c'),
  ('private.dispute_mediation_access_v1(uuid,boolean)',ARRAY['p_group_id','p_send'],'boolean','a99c4f4f23db0e912277ae0dee3927a6'),
  ('public.create_dispute_mediation_v1(uuid,uuid)',ARRAY['p_dispute_id','p_employer_id'],'uuid','c523dfbc24832a6a5f2bdb621540c71e'),
  ('public.set_dispute_mediation_participant_v1(uuid,uuid,boolean)',ARRAY['p_group_id','p_user_id','p_active'],'void','99f671a277b3bec0c4a74d2cd73f0ef0'),
  ('public.send_dispute_mediation_message_v1(uuid,uuid,text)',ARRAY['p_group_id','p_client_request_id','p_body'],'uuid','fb8c474f0aa0ab4ccdebd90434b06dee'),
  ('public.get_dispute_mediation_v1(uuid)',ARRAY['p_dispute_id'],'jsonb','5d74e5f8353dc22d4c7b898f8474185a'),
  ('public.list_dispute_mediation_messages_v1(uuid,integer,timestamptz,uuid)',ARRAY['p_group_id','p_limit','p_before','p_before_id'],
    'TABLE(message_id uuid, sender_id uuid, body text, sent_at timestamp with time zone)','67677574764307d38fea6ea7a39f9470'),
  ('public.archive_dispute_mediation_v1(uuid)',ARRAY['p_group_id'],'void','db011ceb23e27650012047d4c4d3d7ad')),
baseline_relations(name) AS (VALUES
  ('public.disputes'),('public.dispute_status_history'),('public.users'),
  ('public.administrator_profiles'),('public.company_memberships'),
  ('public.companies'),('public.job_applications'),('public.job_postings'),('public.work_assignments')),
baseline_helpers(signature,definer,result_type) AS (VALUES
  ('private.dispute_can_read(uuid,boolean)',true,'boolean'),
  ('private.dispute_notify(uuid,text,text)',true,'void'),
  ('private.job_seeker_trust_formula_v1(numeric,numeric,numeric,numeric)',false,NULL),
  ('private.job_seeker_ca_scores_v1(jsonb,timestamptz)',false,NULL),
  ('private.job_seeker_work_evidence_v1(uuid,timestamptz)',true,NULL),
  ('private.calculate_job_seeker_trust_score_v1(uuid)',true,NULL)),
required_columns(relname,colname,type_name) AS (VALUES
  ('public.disputes','dispute_id','uuid'),('public.disputes','category','text'),
  ('public.disputes','application_id','uuid'),('public.disputes','assignment_id','uuid'),
  ('public.disputes','worker_id','uuid'),('public.disputes','company_id','uuid'),
  ('public.disputes','status','text'),('public.disputes','created_at','timestamptz'),
  ('public.disputes','updated_at','timestamptz'),('public.users','user_id','uuid'),
  ('public.users','role','public.user_role'),('public.users','status','public.account_status'),
  ('public.administrator_profiles','user_id','uuid'),
  ('public.administrator_profiles','can_manage_disputes','boolean'),
  ('public.company_memberships','user_id','uuid'),('public.company_memberships','company_id','uuid'),
  ('public.companies','company_id','uuid'),('public.job_applications','application_id','uuid'),
  ('public.job_applications','applicant_id','uuid'),('public.job_applications','job_id','uuid'),
  ('public.job_postings','job_id','uuid'),('public.job_postings','company_id','uuid'),
  ('public.work_assignments','assignment_id','uuid'),('public.work_assignments','worker_id','uuid'),
  ('public.work_assignments','company_id','uuid')),
expected_keys(relname,key_type,column_names) AS (VALUES
  ('private.dispute_incident_links_v1','p',ARRAY['dispute_id']),
  ('private.dispute_report_decisions_v1','p',ARRAY['dispute_id']),
  ('private.dispute_finalization_authorizations_v1','p',ARRAY['dispute_id']),
  ('private.dispute_finding_events_v1','u',ARRAY['incident_id','revision']),
  ('private.dispute_mediation_groups_v1','u',ARRAY['incident_id']),
  ('private.dispute_mediation_participants_v1','p',ARRAY['group_id','user_id']),
  ('private.dispute_mediation_messages_v1','u',ARRAY['group_id','sender_id','client_request_id'])),
expected_triggers(relname,trigger_name,signature) AS (VALUES
  ('private.dispute_incidents_v1','dispute_incident_identity_immutable_v1','private.prevent_dispute_decision_mutation_v1()'),
  ('private.dispute_report_decisions_v1','dispute_report_decision_immutable_v1','private.prevent_dispute_decision_mutation_v1()'),
  ('private.dispute_finding_events_v1','dispute_finding_immutable_v1','private.prevent_dispute_decision_mutation_v1()'),
  ('private.dispute_incident_links_v1','dispute_mediation_relink_guard_v1','private.guard_mediation_incident_relink_v1()'),
  ('private.dispute_mediation_messages_v1','dispute_mediation_message_immutable_v1','private.prevent_dispute_decision_mutation_v1()'),
  ('private.dispute_mediation_participant_events_v1','dispute_mediation_participant_audit_immutable_v1','private.prevent_dispute_decision_mutation_v1()')),
checks(check_name,state,details) AS (
  SELECT 'Protected table: '||t.name,
    CASE WHEN c.oid IS NOT NULL AND c.relkind='r' AND c.relrowsecurity
      AND pg_catalog.pg_get_userbyid(c.relowner)='postgres'
      AND NOT EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
        WHERE pg_catalog.has_table_privilege(r.role_name,c.oid,
          'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
          OR pg_catalog.has_any_column_privilege(r.role_name,c.oid,
            'SELECT,INSERT,UPDATE,REFERENCES')) THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(c.relowner),
      'rls',c.relrowsecurity,'acl',c.relacl::text)::text
  FROM expected_tables t LEFT JOIN pg_catalog.pg_class c ON c.oid=pg_catalog.to_regclass(t.name)
  UNION ALL
  SELECT 'Function security: '||f.signature,
    CASE WHEN p.oid IS NOT NULL AND p.prokind='f'
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
      AND p.prosecdef=f.definer
      AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE') IS FALSE
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')=f.api_execute
      AND pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')=
        (f.signature='public.act_on_dispute(uuid,text,text)')
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(coalesce(p.proacl,
        pg_catalog.acldefault('f',p.proowner))) acl
        WHERE acl.privilege_type='EXECUTE' AND acl.grantee<>p.proowner
          AND NOT (NOT acl.is_grantable AND (
            (f.api_execute
              AND acl.grantee=pg_catalog.to_regrole('authenticated'))
            OR (f.signature='public.act_on_dispute(uuid,text,text)'
              AND acl.grantee=pg_catalog.to_regrole('service_role')))))
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(p.proowner),
      'definer',p.prosecdef,'settings',p.proconfig,'acl',p.proacl::text)::text
  FROM expected_functions f LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure(f.signature)
  UNION ALL
  SELECT 'Original Dispute status history remains',
    CASE WHEN pg_catalog.to_regclass('public.dispute_status_history') IS NOT NULL
      AND pg_catalog.to_regprocedure('public.act_on_dispute(uuid,text,text)') IS NOT NULL
      THEN 'PASS' ELSE 'FAIL' END,
    'The lifecycle signature remains; its guarded replacement must preserve nonterminal history and notifications.'
  UNION ALL
  SELECT 'Baseline table with RLS: '||b.name,
    CASE WHEN c.relkind='r' AND c.relrowsecurity THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('kind',c.relkind,'rls',c.relrowsecurity)::text
  FROM baseline_relations b LEFT JOIN pg_catalog.pg_class c
    ON c.oid=pg_catalog.to_regclass(b.name)
  UNION ALL
  SELECT 'Protected private schema',
    CASE WHEN n.oid IS NOT NULL AND pg_catalog.pg_get_userbyid(n.nspowner)='postgres'
      AND NOT EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
        WHERE pg_catalog.has_schema_privilege(r.role_name,n.oid,'CREATE'))
      THEN 'PASS' ELSE 'FAIL' END,
    'The incident candidate requires a postgres-owned private schema without API-role CREATE.'
  FROM (VALUES (1)) seed(n) LEFT JOIN pg_catalog.pg_namespace n ON n.nspname='private'
  UNION ALL
  SELECT 'Baseline column: '||r.relname||'.'||r.colname,
    CASE WHEN a.atttypid=pg_catalog.to_regtype(r.type_name) THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('expected',r.type_name,
      'actual',pg_catalog.format_type(a.atttypid,a.atttypmod))::text
  FROM required_columns r LEFT JOIN pg_catalog.pg_attribute a
    ON a.attrelid=pg_catalog.to_regclass(r.relname) AND a.attname=r.colname
      AND a.attnum>0 AND NOT a.attisdropped
  UNION ALL
  SELECT 'Baseline helper: '||b.signature,
    CASE WHEN p.oid IS NOT NULL AND p.prokind='f'
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
      AND p.prosecdef=b.definer AND p.proconfig=ARRAY['search_path=""']
      AND (b.result_type IS NULL OR p.prorettype=pg_catalog.to_regtype(b.result_type))
      AND NOT EXISTS(SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
        WHERE pg_catalog.has_function_privilege(r.role_name,p.oid,'EXECUTE'))
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('owner',pg_catalog.pg_get_userbyid(p.proowner),
      'definer',p.prosecdef,'settings',p.proconfig,'acl',p.proacl::text,
      'body_md5',pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')))::text
  FROM baseline_helpers b LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure(b.signature)
  UNION ALL
  SELECT 'Reviewed body and wire contract: '||b.signature,
    CASE WHEN p.oid IS NULL OR p.prokind<>'f'
      OR coalesce(p.proargnames[1:p.pronargs],ARRAY[]::text[]) IS DISTINCT FROM b.arg_names
      OR pg_catalog.pg_get_function_result(p.oid) IS DISTINCT FROM b.result_type THEN 'FAIL'
      WHEN installed.body_md5=b.body_md5 THEN 'PASS'
      WHEN b.signature='private.guard_mediation_incident_relink_v1()'
        AND installed.body_md5='929af64736594d777c72315c0acab3c9'
        AND pg_catalog.to_regclass('private.dispute_correction_relink_authorizations_v1') IS NOT NULL
        AND pg_catalog.to_regclass('private.dispute_correction_reviews_v1') IS NOT NULL THEN 'PASS'
      WHEN b.signature='public.act_on_dispute(uuid,text,text)'
        AND installed.body_md5='c73214fb71264db7cc3e25b06e37ffe1' THEN 'FAIL'
      ELSE 'REVIEW' END,
    pg_catalog.jsonb_build_object('expected_body_md5',b.body_md5,
      'actual_body_md5',installed.body_md5,'result',pg_catalog.pg_get_function_result(p.oid),
      'input_names',p.proargnames[1:p.pronargs],
      'legacy_lifecycle',b.signature='public.act_on_dispute(uuid,text,text)'
        AND installed.body_md5='c73214fb71264db7cc3e25b06e37ffe1')::text
  FROM reviewed_bodies b LEFT JOIN pg_catalog.pg_proc p
    ON p.oid=pg_catalog.to_regprocedure(b.signature)
  CROSS JOIN LATERAL (SELECT pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n')) AS body_md5) installed
  UNION ALL
  SELECT 'Key: '||e.relname||' ('||pg_catalog.array_to_string(e.column_names,', ')||')',
    CASE WHEN EXISTS(SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid=pg_catalog.to_regclass(e.relname) AND c.contype::text=e.key_type
        AND c.convalidated AND NOT c.condeferrable AND ARRAY(
          SELECT a.attname::text FROM pg_catalog.unnest(c.conkey) WITH ORDINALITY AS col(attnum,idx)
          JOIN pg_catalog.pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=col.attnum
          ORDER BY col.idx)=e.column_names) THEN 'PASS' ELSE 'FAIL' END,
    CASE e.key_type WHEN 'p' THEN 'Primary key' ELSE 'Unique constraint' END
  FROM expected_keys e
  UNION ALL
  SELECT 'Trigger: '||e.trigger_name,
    CASE WHEN t.oid IS NOT NULL AND NOT t.tgisinternal AND t.tgenabled IN ('O','A')
      AND t.tgfoid=pg_catalog.to_regprocedure(e.signature) THEN 'PASS' ELSE 'FAIL' END,
    CASE WHEN t.oid IS NOT NULL THEN pg_catalog.pg_get_triggerdef(t.oid) ELSE e.relname END
  FROM expected_triggers e LEFT JOIN pg_catalog.pg_trigger t
    ON t.tgrelid=pg_catalog.to_regclass(e.relname) AND t.tgname=e.trigger_name
  UNION ALL
  SELECT 'Employer membership contract',
    CASE WHEN count(*) FILTER (WHERE a.attname='member_role')=1 THEN 'REVIEW' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('columns',coalesce(pg_catalog.jsonb_object_agg(
      a.attname,pg_catalog.format_type(a.atttypid,a.atttypmod)),'{}'::jsonb),
      'review','The mediation candidate checks member_role and the user account status. Review any separate membership_status before enabling.')::text
  FROM pg_catalog.pg_attribute a
  WHERE a.attrelid=pg_catalog.to_regclass('public.company_memberships')
    AND a.attname IN ('member_role','membership_status') AND a.attnum>0 AND NOT a.attisdropped
  UNION ALL
  SELECT 'Existing Messages RPC: '||e.signature,
    CASE WHEN p.oid IS NOT NULL AND p.prokind='f' AND p.prosecdef
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('result',pg_catalog.pg_get_function_result(p.oid),
      'acl',p.proacl::text,'scope','Existing Application chat contract')::text
  FROM (VALUES ('public.get_or_create_chat_conversation(uuid)'),
    ('public.list_my_chat_conversations(integer,timestamptz,uuid,uuid)'),
    ('public.list_chat_messages(uuid,integer,bigint)'),('public.send_chat_message(uuid,uuid,text)'),
    ('public.mark_chat_conversation_read(uuid,uuid)')) e(signature)
  LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
  UNION ALL
  SELECT 'Realtime catalog: '||r.relname, 'REVIEW',
    pg_catalog.jsonb_build_object('publication_member',EXISTS(SELECT 1
      FROM pg_catalog.pg_publication_tables p WHERE p.pubname='supabase_realtime'
        AND p.schemaname=r.schema_name AND p.tablename=r.table_name),
      'authenticated_table_select',pg_catalog.has_table_privilege(
        'authenticated',pg_catalog.to_regclass(r.relname),'SELECT'),
      'select_policies',coalesce((SELECT pg_catalog.jsonb_agg(p.policyname ORDER BY p.policyname)
        FROM pg_catalog.pg_policies p WHERE p.schemaname=r.schema_name
          AND p.tablename=r.table_name AND p.cmd IN ('ALL','SELECT')),'[]'::jsonb))::text
  FROM (VALUES ('public','disputes','public.disputes'),
    ('public','dispute_status_history','public.dispute_status_history'),
    ('public','dispute_evidence','public.dispute_evidence'),
    ('public','dispute_evidence_history','public.dispute_evidence_history'),
    ('public','chat_messages','public.chat_messages'),
    ('private','dispute_mediation_messages_v1','private.dispute_mediation_messages_v1'))
    r(schema_name,table_name,relname)
  UNION ALL
  SELECT 'Coverage attestation stores evidence fingerprint',
    CASE WHEN a.attname='evidence_fingerprint'
      AND pg_catalog.format_type(a.atttypid,a.atttypmod)='text'
      AND a.attnotnull
      AND EXISTS(SELECT 1 FROM pg_catalog.pg_constraint con
        WHERE con.conrelid=a.attrelid
          AND con.contype='c' AND con.convalidated
          AND pg_catalog.pg_get_constraintdef(con.oid) LIKE
            '%evidence_fingerprint ~ ''^[0-9a-f]{32}$''%')
      THEN 'PASS' ELSE 'FAIL' END,
    pg_catalog.jsonb_build_object('type',pg_catalog.format_type(a.atttypid,a.atttypmod),
      'not_null',a.attnotnull,'constraint_definitions',coalesce((SELECT
        pg_catalog.jsonb_agg(pg_catalog.pg_get_constraintdef(con.oid)
          ORDER BY con.conname) FROM pg_catalog.pg_constraint con
        WHERE con.conrelid=a.attrelid
          AND con.contype='c'),'[]'::jsonb))::text
  FROM (VALUES (1)) seed(n) LEFT JOIN pg_catalog.pg_attribute a
    ON a.attrelid=pg_catalog.to_regclass(
      'private.dispute_coverage_attestations_v1')
      AND a.attname='evidence_fingerprint' AND a.attnum>0 AND NOT a.attisdropped
  UNION ALL
  SELECT 'One-use authorization and historical classification data','REVIEW',
    'Catalog inspection leaves row state unverified. Confirm terminal capability consumption and historical classification coverage in the separately approved verification workflow.'
  UNION ALL
  SELECT 'Manual data and role verification','REVIEW',
    'Catalog installation does not prove finalization, grouping, appeal, mediation or D behavior. Run isolated real-role tests; never fixture-test the active project.'
  UNION ALL
  SELECT 'Messages delta RPC: '||r.signature,
    CASE WHEN p.oid IS NOT NULL AND p.prosecdef
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
      AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
      THEN 'PASS' ELSE 'FAIL' END,
    'Additive Messages RPC requires authenticated EXECUTE and a fixed search path.'
  FROM (VALUES
    ('public.get_dispute_mediation_entry_v1(uuid)'),
    ('public.create_or_open_dispute_mediation_v1(uuid,uuid)'),
    ('public.list_jobmate_messages_v1(integer,timestamptz,uuid,uuid,boolean)'),
    ('public.list_jobmate_mediation_thread_v1(uuid,integer,bigint)'),
    ('public.send_jobmate_mediation_text_v1(uuid,uuid,text)'),
    ('public.mark_jobmate_mediation_read_v1(uuid,uuid)')
  ) r(signature) LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(r.signature)
  WHERE pg_catalog.to_regclass('public.jobmate_dispute_invalidations_v1') IS NOT NULL
  UNION ALL
  SELECT 'Messages delta Realtime privacy',
    CASE WHEN c.relrowsecurity
      AND (SELECT array_agg(a.attname::text ORDER BY a.attnum) FROM pg_catalog.pg_attribute a
        WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped)
        =ARRAY['kind','scope_id','changed_at']
      AND pg_catalog.has_table_privilege('authenticated',c.oid,'SELECT')
      AND NOT pg_catalog.has_table_privilege('authenticated',c.oid,'INSERT,UPDATE,DELETE,TRUNCATE')
      AND NOT pg_catalog.has_table_privilege('anon',c.oid,'SELECT')
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies p WHERE p.schemaname='public'
        AND p.tablename=c.relname AND p.cmd='SELECT' AND p.roles=ARRAY['authenticated'::name]
        AND p.qual IN ('private.can_read_dispute_invalidation_v1(kind, scope_id)',
          'can_read_dispute_invalidation_v1(kind, scope_id)'))
      AND (SELECT count(*) FROM pg_catalog.pg_policies p
        WHERE p.schemaname='public' AND p.tablename=c.relname)=1
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables p
        WHERE p.pubname='supabase_realtime' AND p.schemaname='public' AND p.tablename=c.relname)
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables p
        WHERE p.pubname='supabase_realtime'
          AND (p.schemaname='private' AND p.tablename LIKE 'dispute_mediation_%'
            OR p.schemaname='public' AND p.tablename IN ('disputes','dispute_evidence',
              'dispute_evidence_history','dispute_status_history')))
      THEN 'PASS' ELSE 'FAIL' END,
    'Only scoped invalidations are published. Dispute and mediation rows stay outside Realtime.'
  FROM pg_catalog.pg_class c WHERE c.oid=pg_catalog.to_regclass('public.jobmate_dispute_invalidations_v1')
  UNION ALL
  SELECT 'Messages delta sidecar: '||r.name,
    CASE WHEN c.relrowsecurity AND NOT EXISTS (
      SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) api(role_name)
      WHERE pg_catalog.has_any_column_privilege(api.role_name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')
        OR pg_catalog.has_table_privilege(api.role_name,c.oid,'DELETE,TRUNCATE,TRIGGER'))
      THEN 'PASS' ELSE 'FAIL' END,
    'Ordering and read receipts are protected by RLS and accessed through RPCs.'
  FROM (VALUES ('private.dispute_mediation_message_order_v1'),
    ('private.dispute_mediation_read_state_v1')) r(name)
  LEFT JOIN pg_catalog.pg_class c ON c.oid=pg_catalog.to_regclass(r.name)
  WHERE pg_catalog.to_regclass('public.jobmate_dispute_invalidations_v1') IS NOT NULL
)
SELECT check_name,state,details FROM checks ORDER BY check_name;
