-- Disposable SQL only. Existing contracts are exercised as authenticated users.
BEGIN;
ALTER TABLE public.workforce_chat_events ADD CONSTRAINT disposable_reject_rename
  CHECK (detail IS DISTINCT FROM 'Reject name') NOT VALID;
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT set_config('workforce.settings.id',public.create_workforce_chat_group('Crew settings',
  ARRAY[workforce_fixture.id(11),workforce_fixture.id(12)],workforce_fixture.id(470))::text,true);
SELECT set_config('workforce.settings.owner_period',membership_id::text,true)
  FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.settings.id')::uuid);
SELECT set_config('workforce.settings.png',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',true);
SELECT set_config('workforce.settings.other_png',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNg+M/wHwAEAQH/cetH5QAAAABJRU5ErkJggg==',true);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(471),0,'Renamed crew','Hired event staff','replace',current_setting('workforce.settings.png'),NULL);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(471),0,'Renamed crew','Hired event staff','replace',current_setting('workforce.settings.png'),NULL);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(472),1,'Renamed crew','Hired event staff','replace',current_setting('workforce.settings.png'),NULL);
SELECT workforce_fixture.assert(public.create_workforce_chat_group('Crew settings',
  ARRAY[workforce_fixture.id(12),workforce_fixture.id(11)],workforce_fixture.id(470))::text =
  current_setting('workforce.settings.id'),'renaming preserves the original creation receipt');
SELECT workforce_fixture.assert((SELECT group_name = 'Renamed crew' AND description = 'Hired event staff' AND
  creator_name = 'Owner' AND member_count = 3 AND can_manage AND NOT archived AND settings_revision = 1
  FROM public.get_workforce_chat_group_info_v1(current_setting('workforce.settings.id')::uuid)), 'atomic canonical group settings');
SELECT set_config('workforce.settings.photo',photo_id::text,true)
  FROM public.get_workforce_chat_group_info_v1(current_setting('workforce.settings.id')::uuid);
SELECT workforce_fixture.assert((SELECT array_agg(event_kind ORDER BY sequence) =
  ARRAY['created','added','added','renamed','description_updated','photo_updated']
  AND bool_and(actor_id = workforce_fixture.id(1)) FROM public.workforce_chat_events
  WHERE conversation_id = current_setting('workforce.settings.id')::uuid), 'one event per real settings change');
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(471),0,'Different','Hired event staff','keep',NULL,NULL);
  RAISE EXCEPTION 'Conflicting request replay accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(473),1,'Bad checksum',NULL,'replace',replace(encode(
      set_byte(decode(current_setting('workforce.settings.png'),'base64'),29,0),'base64'),E'\n',''),NULL);
  RAISE EXCEPTION 'Corrupt PNG chunk accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(473),1,'Reject name',NULL,'replace',current_setting('workforce.settings.other_png'),NULL);
  RAISE EXCEPTION 'Fault-injected timeline write succeeded';
EXCEPTION WHEN check_violation THEN NULL; END $$;
SELECT workforce_fixture.assert((SELECT photo_id::text = current_setting('workforce.settings.photo') AND settings_revision = 1
  FROM public.get_workforce_chat_group_info_v1(current_setting('workforce.settings.id')::uuid)), 'failed event rolls back photo and metadata');
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(473),1,'Invalid image',NULL,'replace',repeat('A',76),NULL);
  RAISE EXCEPTION 'Malformed photo accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(473),1,'Oversized image',NULL,'replace',repeat('A',436912),NULL);
  RAISE EXCEPTION 'Oversized photo accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;

SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert((SELECT NOT can_manage AND photo_id IS NOT NULL FROM
  public.get_workforce_chat_group_info_v1(current_setting('workforce.settings.id')::uuid)), 'member can read allowed information');
SELECT workforce_fixture.assert(public.get_workforce_chat_group_photo_v1(current_setting('workforce.settings.id')::uuid,
  current_setting('workforce.settings.photo')::uuid) = current_setting('workforce.settings.png'), 'authorized member can fetch image');
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(473),1,'Unauthorized',NULL,'keep',NULL,NULL);
  RAISE EXCEPTION 'Worker changed settings';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
DO $$ BEGIN
  PERFORM png FROM public.workforce_chat_group_photos;
  RAISE EXCEPTION 'Photo payload available through direct SELECT';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SELECT set_config('workforce.settings.worker_period',membership_id::text,true)
  FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.settings.id')::uuid);
SELECT workforce_fixture.actor(2);
DO $$ BEGIN
  PERFORM public.get_workforce_chat_group_info_v1(current_setting('workforce.settings.id')::uuid);
  RAISE EXCEPTION 'Cross-company group information exposed';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SELECT workforce_fixture.actor(17);
DO $$ BEGIN
  PERFORM public.get_workforce_chat_group_photo_v1(current_setting('workforce.settings.id')::uuid,
    current_setting('workforce.settings.photo')::uuid);
  RAISE EXCEPTION 'Unselected worker can access a known photo ID';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;

SELECT workforce_fixture.actor(1);
SELECT set_config('workforce.settings.original_message', message_id::text,true)
  FROM public.send_workforce_chat_message(current_setting('workforce.settings.id')::uuid,
    current_setting('workforce.settings.owner_period')::uuid,workforce_fixture.id(474),'Before archive');
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(475),0,NULL,NULL,'keep',NULL,true);
  RAISE EXCEPTION 'A competing stale revision archived the group';
EXCEPTION WHEN serialization_failure THEN NULL; END $$;
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(475),1,NULL,NULL,'keep',NULL,true);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(475),1,NULL,NULL,'keep',NULL,true);
SELECT workforce_fixture.assert((SELECT NOT can_send AND read_only_reason = 'group_archived' AND
  last_message_preview = 'Before archive' FROM public.list_my_workforce_chat_groups_v1(
    1,NULL,NULL,current_setting('workforce.settings.id')::uuid,true)), 'archive filter and ordinary preview');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.list_my_workforce_chat_groups_v1(
  1,NULL,NULL,current_setting('workforce.settings.id')::uuid,false)), 'archived group removed from active list');
SELECT workforce_fixture.assert((SELECT message_id::text = current_setting('workforce.settings.original_message')
  FROM public.send_workforce_chat_message(current_setting('workforce.settings.id')::uuid,
    current_setting('workforce.settings.owner_period')::uuid,workforce_fixture.id(474),'Before archive')),
  'existing send can reconcile during archive without new write');
DO $$ BEGIN
  PERFORM public.send_workforce_chat_message(current_setting('workforce.settings.id')::uuid,
    current_setting('workforce.settings.owner_period')::uuid,workforce_fixture.id(476),'Must fail');
  RAISE EXCEPTION 'Archived send succeeded';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
DO $$ BEGIN
  PERFORM public.add_workforce_chat_members(current_setting('workforce.settings.id')::uuid,
    ARRAY[workforce_fixture.id(17)],workforce_fixture.id(476));
  RAISE EXCEPTION 'Archived roster add succeeded';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
DO $$ BEGIN
  PERFORM public.remove_workforce_chat_member(current_setting('workforce.settings.id')::uuid,
    current_setting('workforce.settings.worker_period')::uuid);
  RAISE EXCEPTION 'Archived roster remove succeeded';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(476),2,'Archived write',NULL,'remove',NULL,NULL);
  RAISE EXCEPTION 'Archived metadata mutation succeeded';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
SELECT workforce_fixture.actor(11);
SELECT public.mark_workforce_chat_read(current_setting('workforce.settings.id')::uuid,
  current_setting('workforce.settings.worker_period')::uuid,current_setting('workforce.settings.original_message')::uuid);
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(476),2,NULL,NULL,'keep',NULL,false);
  RAISE EXCEPTION 'Worker restored archived group';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
RESET ROLE;
UPDATE public.company_restrictions SET restriction_status = 'restricted' WHERE company_id = workforce_fixture.id(101);
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
DO $$ BEGIN
  PERFORM public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
    workforce_fixture.id(476),2,NULL,NULL,'keep',NULL,false);
  RAISE EXCEPTION 'Restricted company restored archived group';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
RESET ROLE;
UPDATE public.company_restrictions SET restriction_status = 'active' WHERE company_id = workforce_fixture.id(101);
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(476),2,NULL,NULL,'keep',NULL,false);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(477),3,'Renamed crew',NULL,'replace',current_setting('workforce.settings.other_png'),NULL);
SELECT workforce_fixture.assert(public.get_workforce_chat_group_photo_v1(current_setting('workforce.settings.id')::uuid,
  current_setting('workforce.settings.photo')::uuid) IS NULL, 'replaced photo ID no longer resolves');
SELECT set_config('workforce.settings.new_photo',photo_id::text,true)
  FROM public.get_workforce_chat_group_info_v1(current_setting('workforce.settings.id')::uuid);
SELECT public.remove_workforce_chat_member(current_setting('workforce.settings.id')::uuid,
  current_setting('workforce.settings.worker_period')::uuid);
SELECT workforce_fixture.actor(11);
DO $$ BEGIN
  PERFORM public.get_workforce_chat_group_photo_v1(current_setting('workforce.settings.id')::uuid,
    current_setting('workforce.settings.new_photo')::uuid);
  RAISE EXCEPTION 'Removed worker can still access current photo';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SELECT workforce_fixture.actor(1);
SELECT public.update_workforce_chat_group_v1(current_setting('workforce.settings.id')::uuid,
  workforce_fixture.id(478),4,'Renamed crew',NULL,'remove',NULL,NULL);
SELECT public.add_workforce_chat_members(current_setting('workforce.settings.id')::uuid,
  ARRAY[workforce_fixture.id(11)],workforce_fixture.id(479));
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert((SELECT count(*) = 1 AND bool_and(event_kind = 'rejoined') FROM
  public.list_workforce_chat_timeline_v1(current_setting('workforce.settings.id')::uuid,
    (SELECT membership_id FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.settings.id')::uuid)),50,NULL)),
  'rejoin hides old settings events and old messages');
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert((SELECT count(*) FILTER (WHERE event_kind = 'archived') = 1
  AND count(*) FILTER (WHERE event_kind = 'restored') = 1
  AND count(*) FILTER (WHERE event_kind = 'photo_removed') = 1
  AND count(*) FILTER (WHERE event_kind = 'description_removed') = 1
  FROM public.workforce_chat_events WHERE conversation_id = current_setting('workforce.settings.id')::uuid),
  'archive, restore and clears are persistent typed events');
RESET ROLE;
SET CONSTRAINTS ALL IMMEDIATE;
SELECT workforce_fixture.assert((SELECT count(*) FROM public.notifications) = 3,'settings events do not notify');
ROLLBACK;
