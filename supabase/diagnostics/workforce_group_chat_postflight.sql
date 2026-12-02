-- Read-only expected state after reviewed installation.
WITH relations AS (
  SELECT c.oid, c.relname, c.relrowsecurity, c.relreplident
  FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname IN ('workforce_chat_groups','workforce_chat_members','workforce_chat_messages')
), endpoints(signature) AS (VALUES
  ('public.list_workforce_chat_eligible_workers(uuid,integer,uuid)'),
  ('public.create_workforce_chat_group(text,uuid[],uuid)'), ('public.list_workforce_chat_members(uuid)'),
  ('public.add_workforce_chat_members(uuid,uuid[],uuid)'), ('public.remove_workforce_chat_member(uuid,uuid)'),
  ('public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid)'),
  ('public.list_workforce_chat_messages(uuid,uuid,integer,bigint)'),
  ('public.send_workforce_chat_message(uuid,uuid,uuid,text)'), ('public.mark_workforce_chat_read(uuid,uuid,uuid)')
), functions AS (
  SELECT p.* FROM endpoints e JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
), checks AS (
  SELECT 'all group relations use RLS' AS check_name, count(*)=3 AND bool_and(relrowsecurity) AS passed FROM relations
  UNION ALL SELECT 'all client table writes denied', count(*)=9 AND bool_and(NOT (
    pg_catalog.has_table_privilege(r.name,t.oid,'INSERT,UPDATE,DELETE,TRUNCATE') OR
    pg_catalog.has_any_column_privilege(r.name,t.oid,'INSERT,UPDATE')))
    FROM relations t CROSS JOIN (VALUES ('anon'),('authenticated'),('service_role')) r(name)
  UNION ALL SELECT 'only authenticated message reads granted', count(*)=9 AND bool_and(
    pg_catalog.has_any_column_privilege(r.name,t.oid,'SELECT') =
    (r.name='authenticated' AND t.relname='workforce_chat_messages'))
    FROM relations t CROSS JOIN (VALUES ('anon'),('authenticated'),('service_role')) r(name)
  UNION ALL SELECT 'only period-scoped message select policy present', count(*)=1 AND bool_and(
    p.tablename='workforce_chat_messages' AND p.policyname='workforce_chat_message_period_select'
    AND p.cmd='SELECT' AND p.roles=ARRAY['authenticated']::name[]
    AND p.qual = 'workforce_chat_private.can_read_message(conversation_id, sequence)')
    FROM pg_catalog.pg_policies p JOIN relations t ON p.tablename=t.relname WHERE p.schemaname='public'
  UNION ALL SELECT 'authenticated-only public RPCs are postgres-owned definers with pinned path', count(*)=9 AND bool_and(
    p.prosecdef AND pg_catalog.pg_get_userbyid(p.proowner)='postgres' AND 'search_path=""'=ANY(p.proconfig)
    AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
    AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
    AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')) FROM functions p
  UNION ALL SELECT 'only RLS predicate executes in the private schema', count(*)=1 AND bool_and(p.proname='can_read_message')
    FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='workforce_chat_private' AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
  UNION ALL SELECT 'private schema and helpers exclude anon and service_role', count(*)=1 AND bool_and(
    pg_catalog.has_schema_privilege('authenticated',n.oid,'USAGE')
    AND NOT pg_catalog.has_schema_privilege('anon',n.oid,'USAGE,CREATE')
    AND NOT pg_catalog.has_schema_privilege('service_role',n.oid,'USAGE,CREATE')
    AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.pronamespace=n.oid AND (
      pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'))))
    FROM pg_catalog.pg_namespace n WHERE n.nspname='workforce_chat_private'
  UNION ALL SELECT 'workforce Realtime publishes inserts with default replica identity',
    count(*)=1 AND bool_and(p.pubinsert AND NOT p.puballtables AND pt.rowfilter IS NULL
      AND t.relreplident='d' AND pt.attnames=ARRAY['message_id','conversation_id','sender_id',
        'membership_id','body','client_request_id','sequence','sent_at']::name[])
    FROM pg_catalog.pg_publication p JOIN pg_catalog.pg_publication_tables pt USING (pubname)
    JOIN relations t ON t.relname=pt.tablename
    WHERE p.pubname='supabase_realtime' AND pt.schemaname='public' AND pt.tablename='workforce_chat_messages'
  UNION ALL SELECT 'only group messages published with private chat feeds present',
    COALESCE(array_agg(tablename::text ORDER BY tablename) =
      ARRAY['chat_conversations','chat_messages','workforce_chat_messages'], false)
    FROM pg_catalog.pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public'
      AND (tablename IN ('chat_conversations','chat_messages') OR tablename LIKE 'workforce_chat_%')
)
SELECT check_name, COALESCE(passed,false) AS passed FROM checks ORDER BY check_name;
