-- Read-only catalog capture. Run as a database operator in the intended project.
-- Share catalog output through the team's approved channel. No business rows are read.
WITH target_tables AS (
  SELECT c.oid, n.nspname AS schema_name, c.relname AS name,
    pg_catalog.pg_get_userbyid(c.relowner) AS owner, c.relacl AS acl, c.relrowsecurity AS rls,
    c.relforcerowsecurity AS force_rls, c.relreplident AS replica_identity
  FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE c.relkind IN ('r','p','v','m') AND (
    n.nspname = 'public' AND (c.relname IN ('users','companies','company_memberships',
      'company_restrictions','job_postings','job_applications','notifications',
      'chat_conversations','chat_messages','chat_read_states','chat_basic_attachments')
      OR c.relname LIKE 'workforce_chat_%')
    OR n.nspname = 'storage' AND c.relname = 'objects')
), target_functions AS (
  SELECT n.nspname AS schema_name, p.oid::regprocedure::text AS identity,
    pg_catalog.pg_get_userbyid(p.proowner) AS owner, p.proacl AS acl,
    p.prosecdef AS security_definer, p.proconfig AS settings, pg_catalog.pg_get_functiondef(p.oid) AS definition
  FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
  WHERE p.prokind = 'f' AND (
    n.nspname IN ('jobmate_chat_private','workforce_chat_private')
    OR n.nspname = 'public' AND (p.proname IN ('can_manage_company_jobs',
      'list_employer_job_postings','list_job_applicants','respond_to_job_application',
      'update_job_application_status','list_my_notifications','mark_notification_read',
      'mark_my_notification_read','get_or_create_chat_conversation','list_my_chat_conversations',
      'list_chat_messages','list_chat_messages_basic_v1','send_chat_message',
      'mark_chat_conversation_read','reserve_chat_attachment_basic_v1','send_chat_attachment_basic_v1')
      OR p.proname LIKE '%workforce_chat%'))
), evidence AS (
  SELECT 'environment' AS section, pg_catalog.jsonb_build_object(
    'server_version', current_setting('server_version'), 'workforce_schema',
    pg_catalog.to_regnamespace('workforce_chat_private')::text) AS detail
  UNION ALL SELECT 'tables', COALESCE(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(t) - 'oid'
    ORDER BY t.schema_name, t.name), '[]'::jsonb) FROM target_tables t
  UNION ALL SELECT 'columns', COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'table', t.schema_name || '.' || t.name, 'name', a.attname, 'type',
    pg_catalog.format_type(a.atttypid,a.atttypmod), 'not_null', a.attnotnull, 'acl', a.attacl,
    'default', pg_catalog.pg_get_expr(d.adbin,d.adrelid)) ORDER BY t.schema_name,t.name,a.attnum), '[]'::jsonb)
    FROM target_tables t JOIN pg_catalog.pg_attribute a ON a.attrelid=t.oid AND a.attnum>0 AND NOT a.attisdropped
    LEFT JOIN pg_catalog.pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
  UNION ALL SELECT 'constraints', COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'table', t.schema_name || '.' || t.name, 'name', c.conname, 'validated', c.convalidated,
    'definition', pg_catalog.pg_get_constraintdef(c.oid)) ORDER BY t.schema_name,t.name,c.conname), '[]'::jsonb)
    FROM target_tables t JOIN pg_catalog.pg_constraint c ON c.conrelid=t.oid
  UNION ALL SELECT 'indexes', COALESCE(pg_catalog.jsonb_agg(pg_catalog.pg_get_indexdef(i.indexrelid)
    ORDER BY t.schema_name,t.name,i.indexrelid::regclass::text), '[]'::jsonb)
    FROM target_tables t JOIN pg_catalog.pg_index i ON i.indrelid=t.oid
  UNION ALL SELECT 'rls_policies', COALESCE(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(p)
    ORDER BY p.schemaname,p.tablename,p.policyname), '[]'::jsonb)
    FROM pg_catalog.pg_policies p JOIN target_tables t ON t.schema_name=p.schemaname AND t.name=p.tablename
  UNION ALL SELECT 'triggers', COALESCE(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'table', t.schema_name || '.' || t.name, 'enabled', g.tgenabled,
    'definition', pg_catalog.pg_get_triggerdef(g.oid), 'function',
    CASE WHEN NOT g.tgisinternal THEN pg_catalog.pg_get_functiondef(g.tgfoid) END)
    ORDER BY t.schema_name,t.name,g.tgname), '[]'::jsonb)
    FROM target_tables t JOIN pg_catalog.pg_trigger g ON g.tgrelid=t.oid
  UNION ALL SELECT 'functions', COALESCE(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(f)
    ORDER BY f.schema_name,f.identity), '[]'::jsonb) FROM target_functions f
  UNION ALL SELECT 'realtime', pg_catalog.jsonb_build_object('publication', (
    SELECT pg_catalog.to_jsonb(p) FROM pg_catalog.pg_publication p WHERE p.pubname='supabase_realtime'),
    'tables', COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_jsonb(pt) ORDER BY pt.schemaname,pt.tablename)
      FROM pg_catalog.pg_publication_tables pt WHERE pt.pubname='supabase_realtime' AND pt.schemaname='public'
        AND (pt.tablename LIKE 'chat_%' OR pt.tablename LIKE 'workforce_chat_%')),'[]'::jsonb))
)
SELECT section, detail FROM evidence ORDER BY section;
