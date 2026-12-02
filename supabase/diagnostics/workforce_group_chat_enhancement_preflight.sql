-- Read-only metadata and avatar bucket configuration. No business rows.
WITH expected(signature) AS (VALUES
  ('public.create_workforce_chat_group(text,uuid[],uuid)'),
  ('public.add_workforce_chat_members(uuid,uuid[],uuid)'),
  ('public.remove_workforce_chat_member(uuid,uuid)'),
  ('public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid)'),
  ('public.list_workforce_chat_messages(uuid,uuid,integer,bigint)'),
  ('public.send_workforce_chat_message(uuid,uuid,uuid,text)'),
  ('public.mark_workforce_chat_read(uuid,uuid,uuid)'),
  ('public.list_workforce_chat_eligible_workers(uuid,integer,uuid)'),
  ('public.list_workforce_chat_members(uuid)'),
  ('workforce_chat_private.eligible_workers(uuid)'),
  ('workforce_chat_private.lock_group(uuid,uuid,boolean)'),
  ('workforce_chat_private.manager_authorized(uuid)'),
  ('workforce_chat_private.company_open(uuid)'),
  ('workforce_chat_private.manager_company()'),
  ('workforce_chat_private.current_period(uuid)'),
  ('workforce_chat_private.can_read_message(uuid,bigint)'))
SELECT 'legacy routines' AS section, jsonb_agg(jsonb_build_object(
  'signature',signature, 'definition_md5',md5(pg_catalog.replace(pg_catalog.pg_get_functiondef(p.oid), E'\r\n', E'\n')),
  'owner',pg_catalog.pg_get_userbyid(p.proowner),'acl',p.proacl) ORDER BY signature) AS detail
FROM expected LEFT JOIN pg_catalog.pg_proc p ON p.oid = pg_catalog.to_regprocedure(signature)
UNION ALL SELECT 'existing group triggers', COALESCE(jsonb_agg(jsonb_build_object(
  'definition',pg_catalog.pg_get_triggerdef(t.oid),'enabled',t.tgenabled) ORDER BY t.tgname),'[]'::jsonb)
FROM pg_catalog.pg_trigger t WHERE NOT t.tgisinternal
  AND t.tgrelid IN ('public.workforce_chat_groups'::regclass,'public.workforce_chat_members'::regclass,
    'public.workforce_chat_messages'::regclass)
UNION ALL SELECT 'realtime tables', COALESCE(jsonb_agg(to_jsonb(p) ORDER BY p.schemaname,p.tablename),'[]'::jsonb)
FROM pg_catalog.pg_publication_tables p WHERE pubname = 'supabase_realtime'
  AND schemaname = 'public' AND (tablename LIKE 'chat_%' OR tablename LIKE 'workforce_chat_%')
UNION ALL SELECT 'avatar bucket', COALESCE(jsonb_agg(jsonb_build_object('id',id,'public',public)),'[]'::jsonb)
FROM storage.buckets WHERE id = 'jobmate-avatars'
UNION ALL SELECT 'enhancement objects', jsonb_build_object(
  'event_table',pg_catalog.to_regclass('public.workforce_chat_events'),
  'photo_table',pg_catalog.to_regclass('public.workforce_chat_group_photos'),
  'request_table',pg_catalog.to_regclass('public.workforce_chat_group_requests'),
  'settings',pg_catalog.to_regprocedure('public.update_workforce_chat_group_v1(uuid,uuid,bigint,text,text,text,text,boolean)'),
  'timeline',pg_catalog.to_regprocedure('public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)'),
  'eligible',pg_catalog.to_regprocedure('public.list_workforce_chat_eligible_workers_v1(uuid,integer,uuid,text)'),
  'roster',pg_catalog.to_regprocedure('public.list_workforce_chat_members_v1(uuid)'));
