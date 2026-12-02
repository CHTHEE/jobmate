-- Approved containment only. Preserve group data and existing chat objects.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $containment$
BEGIN
  IF current_user <> 'postgres'
    OR current_setting('jobmate.workforce_chat_disable_reviewed', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'Workforce chat containment requires database-owner review.';
  END IF;
END;
$containment$;

REVOKE EXECUTE ON FUNCTION public.list_workforce_chat_eligible_workers(uuid,integer,uuid),
  public.create_workforce_chat_group(text,uuid[],uuid), public.list_workforce_chat_members(uuid),
  public.add_workforce_chat_members(uuid,uuid[],uuid), public.remove_workforce_chat_member(uuid,uuid),
  public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid),
  public.list_workforce_chat_messages(uuid,uuid,integer,bigint),
  public.send_workforce_chat_message(uuid,uuid,uuid,text), public.mark_workforce_chat_read(uuid,uuid,uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE SELECT ON public.workforce_chat_messages FROM PUBLIC, anon, authenticated, service_role;

DO $verify$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'workforce_chat_messages') THEN
    ALTER PUBLICATION supabase_realtime DROP TABLE public.workforce_chat_messages;
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('list_workforce_chat_eligible_workers','create_workforce_chat_group',
        'list_workforce_chat_members','add_workforce_chat_members','remove_workforce_chat_member',
        'list_my_workforce_chat_groups','list_workforce_chat_messages','send_workforce_chat_message',
        'mark_workforce_chat_read')
      AND pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
  ) OR pg_catalog.has_any_column_privilege('authenticated', 'public.workforce_chat_messages', 'SELECT')
    OR EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'workforce_chat_messages') THEN
    RAISE EXCEPTION 'Workforce chat containment did not close all authenticated paths.';
  END IF;
END;
$verify$;
COMMIT;
