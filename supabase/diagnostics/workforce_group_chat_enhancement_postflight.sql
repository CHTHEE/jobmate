-- Read-only verification after enabling the enhancement.
WITH new_rpc(signature) AS (VALUES
  ('public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)'),
  ('public.list_workforce_chat_eligible_workers_v1(uuid,integer,uuid,text)'),
  ('public.list_workforce_chat_members_v1(uuid)'),
  ('public.get_workforce_chat_group_info_v1(uuid)'),
  ('public.get_workforce_chat_group_photo_v1(uuid,uuid)'),
  ('public.update_workforce_chat_group_v1(uuid,uuid,bigint,text,text,text,text,boolean)'),
  ('public.list_my_workforce_chat_groups_v1(integer,timestamptz,uuid,uuid,boolean)'))
SELECT 'versioned RPCs authenticated only' AS check_name,
  COALESCE(bool_and(pg_catalog.has_function_privilege('authenticated',pg_catalog.to_regprocedure(signature),'EXECUTE')
    AND NOT pg_catalog.has_function_privilege('anon',pg_catalog.to_regprocedure(signature),'EXECUTE')
    AND NOT pg_catalog.has_function_privilege('service_role',pg_catalog.to_regprocedure(signature),'EXECUTE')),false)
    AND count(pg_catalog.to_regprocedure(signature)) = 7 AS passed
FROM new_rpc
UNION ALL SELECT 'event RLS and read-only grants',
  EXISTS (SELECT 1 FROM pg_catalog.pg_class WHERE oid = pg_catalog.to_regclass('public.workforce_chat_events') AND relrowsecurity)
  AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname = 'public' AND tablename = 'workforce_chat_events'
    AND policyname = 'workforce_chat_event_period_select' AND cmd = 'SELECT' AND qual LIKE '%can_read_message%')
  AND pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.workforce_chat_events'), 'SELECT')
  AND NOT pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.workforce_chat_events'), 'INSERT,UPDATE,DELETE')
  AND NOT pg_catalog.has_table_privilege('anon', pg_catalog.to_regclass('public.workforce_chat_events'), 'SELECT')
UNION ALL SELECT 'event and legacy message Realtime',
  (SELECT count(*) = 2 FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime'
    AND schemaname = 'public' AND tablename IN ('workforce_chat_messages','workforce_chat_events'))
UNION ALL SELECT 'membership event triggers enabled',
  (SELECT count(*) = 3 FROM pg_catalog.pg_trigger WHERE NOT tgisinternal AND tgenabled = 'O'
    AND tgrelid IN (pg_catalog.to_regclass('public.workforce_chat_groups'),pg_catalog.to_regclass('public.workforce_chat_members'))
    AND tgname IN ('workforce_chat_event_created','workforce_chat_event_added','workforce_chat_event_removed'))
UNION ALL SELECT 'private writer inaccessible',
  COALESCE(NOT pg_catalog.has_function_privilege('authenticated',
    pg_catalog.to_regprocedure('workforce_chat_private.append_event(uuid,text,uuid,uuid,text)'), 'EXECUTE'),false)
UNION ALL SELECT 'photo and settings receipts RPC-only',
  (SELECT count(*) = 2 AND bool_and(relrowsecurity
    AND NOT pg_catalog.has_table_privilege('anon',oid,'SELECT,INSERT,UPDATE,DELETE')
    AND NOT pg_catalog.has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE')
    AND NOT pg_catalog.has_table_privilege('service_role',oid,'SELECT,INSERT,UPDATE,DELETE'))
    FROM pg_catalog.pg_class WHERE oid IN (pg_catalog.to_regclass('public.workforce_chat_group_photos'),
      pg_catalog.to_regclass('public.workforce_chat_group_requests')))
  AND NOT EXISTS (SELECT FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime'
    AND schemaname = 'public' AND tablename IN ('workforce_chat_group_photos','workforce_chat_group_requests','workforce_chat_groups'))
UNION ALL SELECT 'archive guards enabled',
  (SELECT count(*) = 3 FROM pg_catalog.pg_trigger WHERE NOT tgisinternal AND tgenabled = 'O'
    AND tgrelid IN ('public.workforce_chat_messages'::regclass,'public.workforce_chat_members'::regclass)
    AND tgname IN ('workforce_chat_archive_message_guard','workforce_chat_archive_add_guard','workforce_chat_archive_remove_guard'))
UNION ALL SELECT 'legacy chat contracts retained',
  (SELECT count(pg_catalog.to_regprocedure(signature)) = 8 AND bool_and(
    pg_catalog.has_function_privilege('authenticated',pg_catalog.to_regprocedure(signature),'EXECUTE'))
    FROM (VALUES ('public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid)'),
      ('public.list_workforce_chat_messages(uuid,uuid,integer,bigint)'), ('public.list_workforce_chat_members(uuid)'),
      ('public.list_workforce_chat_eligible_workers(uuid,integer,uuid)'),
      ('public.create_workforce_chat_group(text,uuid[],uuid)'),
      ('public.send_workforce_chat_message(uuid,uuid,uuid,text)'),
      ('public.add_workforce_chat_members(uuid,uuid[],uuid)'),
      ('public.remove_workforce_chat_member(uuid,uuid)')) legacy(signature));
