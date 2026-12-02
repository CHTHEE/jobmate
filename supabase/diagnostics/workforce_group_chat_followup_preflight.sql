-- Returns configuration and DDL only.
SELECT jsonb_build_object(
 'workforce_triggers', (SELECT jsonb_agg(jsonb_build_object('name',t.tgname,
    'enabled',t.tgenabled,'definition',pg_get_triggerdef(t.oid)) ORDER BY t.tgname)
    FROM pg_trigger t WHERE NOT t.tgisinternal AND t.tgrelid IN
      ('public.workforce_chat_members'::regclass,'public.workforce_chat_messages'::regclass)),
 'dependencies', (SELECT jsonb_object_agg(s.signature,md5(replace(pg_get_functiondef(to_regprocedure(s.signature)),E'\r\n',E'\n')))
    FROM (VALUES ('workforce_chat_private.current_period(uuid)'),
      ('workforce_chat_private.lock_group(uuid,uuid,boolean)'),
      ('workforce_chat_private.can_read_message(uuid,bigint)'),
      ('public.send_workforce_chat_message(uuid,uuid,uuid,text)'),
      ('public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)')) s(signature)),
 'storage_shape', (SELECT jsonb_agg(jsonb_build_object('table',table_name,'column',column_name,'type',udt_name))
    FROM information_schema.columns WHERE table_schema='storage' AND
     (table_name='objects' AND column_name IN ('bucket_id','name')
      OR table_name='buckets' AND column_name IN ('id','name','public','file_size_limit','allowed_mime_types'))),
 'storage_rls', (SELECT relrowsecurity FROM pg_class WHERE oid='storage.objects'::regclass),
 'notification_type', (SELECT udt_name FROM information_schema.columns WHERE table_schema='public'
   AND table_name='notifications' AND column_name='notification_type'),
 'notification_constraints', (SELECT jsonb_agg(pg_get_constraintdef(oid)) FROM pg_constraint
    WHERE conrelid='public.notifications'::regclass),
 'bucket_exists', EXISTS(SELECT FROM storage.buckets WHERE id='jobmate-workforce-chat-files'),
 'attachment_table', to_regclass('public.workforce_chat_attachments')
) AS evidence;
