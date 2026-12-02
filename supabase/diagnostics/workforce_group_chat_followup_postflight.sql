SELECT 'private bucket and file limit' AS check_name, EXISTS(
  SELECT FROM storage.buckets WHERE id='jobmate-workforce-chat-files' AND NOT public AND file_size_limit=5242880
   AND allowed_mime_types @> ARRAY['application/octet-stream','image/jpeg','image/png','application/pdf',
     'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
     'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']::text[]
) AS passed
UNION ALL SELECT 'archive, membership and invitation triggers intact', (SELECT count(*)=5 FROM pg_trigger
 WHERE tgenabled='O' AND tgname IN ('workforce_chat_event_added','workforce_chat_archive_message_guard',
  'workforce_chat_archive_add_guard','workforce_chat_archive_remove_guard','workforce_chat_worker_invitation'))
UNION ALL SELECT 'all storage guards installed', (SELECT count(*)=6 FROM pg_policies WHERE schemaname='storage'
 AND tablename='objects' AND policyname LIKE 'workforce_chat_files_%')
UNION ALL SELECT 'period-scoped read-only metadata', (SELECT relrowsecurity FROM pg_class
 WHERE oid='public.workforce_chat_attachments'::regclass)
 AND has_table_privilege('authenticated','public.workforce_chat_attachments','SELECT')
 AND NOT has_table_privilege('authenticated','public.workforce_chat_attachments','INSERT,UPDATE,DELETE')
 AND NOT has_table_privilege('anon','public.workforce_chat_attachments','SELECT')
 AND EXISTS(SELECT FROM pg_policies WHERE tablename='workforce_chat_attachments'
  AND policyname='workforce_attachment_metadata_read' AND qual LIKE '%can_read_attachment%')
UNION ALL SELECT 'trusted validation and cleanup only', (SELECT bool_and(
 has_function_privilege('service_role',signature,'EXECUTE') AND
 NOT has_function_privilege('authenticated',signature,'EXECUTE') AND NOT has_function_privilege('anon',signature,'EXECUTE'))
 FROM (VALUES ('public.finish_workforce_attachment_validation_v1(uuid,uuid,text,text,text,bigint,text)'),
 ('public.claim_expired_workforce_attachments_v1()'),('public.complete_workforce_attachment_cleanup_v1(uuid)')) f(signature))
UNION ALL SELECT 'authenticated attachment RPCs only', (SELECT bool_and(
 has_function_privilege('authenticated',signature,'EXECUTE') AND
 NOT has_function_privilege('anon',signature,'EXECUTE') AND NOT has_function_privilege('service_role',signature,'EXECUTE'))
 FROM (VALUES ('public.get_workforce_attachment_v1(uuid)'),('public.send_workforce_attachment_v1(uuid)'),
 ('public.reserve_workforce_attachment_v1(uuid,uuid,uuid,text,text,bigint,text,text)'),
 ('public.prepare_workforce_attachment_upload_v1(uuid)'),('public.prepare_workforce_attachment_validation_v1(uuid)'),
 ('public.list_workforce_chat_attachments_timeline_v1(uuid,uuid,integer,bigint)'),
 ('public.list_pending_workforce_attachments_v1(uuid)')) f(signature))
UNION ALL SELECT 'attachment writes remain disabled', (SELECT NOT enabled FROM workforce_chat_private.attachment_release WHERE singleton);
