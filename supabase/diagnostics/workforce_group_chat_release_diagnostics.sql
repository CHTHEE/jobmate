-- Read only. Replace both NULLs with the controlled group and worker UUIDs
-- in the SQL Editor. The result contains no IDs, titles, messages or secrets.
WITH input(group_id, worker_id) AS (VALUES (NULL::uuid, NULL::uuid)),
period AS (
  SELECT m.joined_at, m.removed_at FROM public.workforce_chat_members m
  JOIN input i ON i.group_id=m.conversation_id AND i.worker_id=m.user_id
  ORDER BY m.joined_at DESC LIMIT 1
),
worker_rows AS (
  SELECT n.notification_type, n.created_at, n.read_at,
    row_number() OVER (ORDER BY n.created_at DESC,n.notification_id) AS rank
  FROM public.notifications n JOIN input i ON i.worker_id=n.user_id
),
functions AS (
  SELECT x.stage, p.oid, pg_catalog.pg_get_functiondef(p.oid) AS definition
  FROM (VALUES
    ('invite','workforce_chat_private.invite_worker()'),
    ('list','public.list_my_notifications(integer,integer)'),
    ('claim','public.claim_expired_workforce_attachments_v1()'),
    ('complete','public.complete_workforce_attachment_cleanup_v1(uuid)')
  ) x(stage, signature)
  LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(x.signature)
)
SELECT jsonb_build_object(
  'input_set', (SELECT group_id IS NOT NULL AND worker_id IS NOT NULL FROM input),
  'latest_membership_found', EXISTS(SELECT FROM period),
  'latest_membership_active', EXISTS(SELECT FROM period WHERE removed_at IS NULL),
  'invitation_trigger', (SELECT jsonb_build_object('enabled',t.tgenabled,
      'uses_expected_function',t.tgfoid=pg_catalog.to_regprocedure('workforce_chat_private.invite_worker()'))
    FROM pg_catalog.pg_trigger t
    WHERE t.tgrelid='public.workforce_chat_members'::regclass AND t.tgname='workforce_chat_worker_invitation'),
  'invitation_rows', (SELECT jsonb_build_object(
    'total',count(*),
    'in_client_page',count(*) FILTER(WHERE rank<=50),
    'unread_in_client_page',count(*) FILTER(WHERE rank<=50 AND read_at IS NULL),
    'near_latest_join',count(*) FILTER(WHERE created_at >= (SELECT joined_at FROM period)
      AND created_at <= (SELECT joined_at + interval '5 seconds' FROM period)))
    FROM worker_rows WHERE notification_type='workforce_chat_invitation'),
  'routines', (SELECT jsonb_object_agg(stage,jsonb_build_object(
    'exists',oid IS NOT NULL,'definition_md5',md5(replace(definition,E'\r\n',E'\n')),
    'authenticated_execute',pg_catalog.has_function_privilege('authenticated',oid,'EXECUTE'),
    'service_execute',pg_catalog.has_function_privilege('service_role',oid,'EXECUTE')))
    FROM functions),
  'attachment_writes_enabled',(SELECT enabled FROM workforce_chat_private.attachment_release WHERE singleton),
  'cleanup_eligible_count',(SELECT count(*) FROM public.workforce_chat_attachments a
    WHERE NOT a.cleanup_done AND a.expires_at<now()
      AND COALESCE(a.validation_lease_until,'-infinity'::timestamptz)<now()
      AND COALESCE(a.upload_lease_until,'-infinity'::timestamptz)<now())
) AS evidence;
