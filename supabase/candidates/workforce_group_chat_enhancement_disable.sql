-- Data-preserving containment. Roll enhanced Flutter clients back first.
-- Leave the archive write guards enabled for previously archived groups.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $review$
BEGIN
  IF current_user <> 'postgres'
    OR current_setting('jobmate.workforce_chat_enhancement_disable_reviewed', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'Workforce enhancement containment requires database-owner review.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime'
    AND schemaname = 'public' AND tablename = 'workforce_chat_events') THEN
    ALTER PUBLICATION supabase_realtime DROP TABLE public.workforce_chat_events;
  END IF;
END;
$review$;
ALTER TABLE public.workforce_chat_groups DISABLE TRIGGER workforce_chat_event_created;
ALTER TABLE public.workforce_chat_members DISABLE TRIGGER workforce_chat_event_added;
ALTER TABLE public.workforce_chat_members DISABLE TRIGGER workforce_chat_event_removed;
REVOKE SELECT ON public.workforce_chat_events FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint),
  public.list_workforce_chat_eligible_workers_v1(uuid,integer,uuid,text), public.list_workforce_chat_members_v1(uuid),
  public.get_workforce_chat_group_info_v1(uuid), public.get_workforce_chat_group_photo_v1(uuid,uuid),
  public.update_workforce_chat_group_v1(uuid,uuid,bigint,text,text,text,text,boolean),
  public.list_my_workforce_chat_groups_v1(integer,timestamptz,uuid,uuid,boolean)
  FROM authenticated;
COMMIT;
