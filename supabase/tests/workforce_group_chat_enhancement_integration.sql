-- Disposable fixture only. Auth subjects and role grants are simulated locally.
BEGIN;
ALTER TABLE public.workforce_chat_events ADD CONSTRAINT disposable_reject_event
  CHECK (target_id IS DISTINCT FROM '13000000-0000-4000-8000-000000000017'::uuid) NOT VALID;
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert((SELECT count(*) FROM public.list_workforce_chat_eligible_workers_v1(NULL,50,NULL,'front desk')) = 2,
  'title search returns each same-company hire once');
SELECT workforce_fixture.assert((SELECT jobs = '[{"title":"Front desk","employment_type":"full_time"},{"title":"Setup crew","employment_type":"part_time"}]'::jsonb
  AND avatar_path = workforce_fixture.id(11)::text || '/123.png'
  FROM public.list_workforce_chat_eligible_workers_v1(NULL,50,NULL,'part time')), 'deduplicated jobs and owned avatar');
SELECT workforce_fixture.assert((SELECT avatar_path IS NULL FROM public.list_workforce_chat_eligible_workers_v1(NULL,50,NULL,'full time')),
  'foreign-owned avatar rejected');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.list_workforce_chat_eligible_workers_v1(NULL,50,NULL,'Foreign secret')),
  'other company job not returned or searchable');
SELECT workforce_fixture.assert((SELECT count(*) FROM public.list_workforce_chat_eligible_workers_v1(workforce_fixture.id(11),1,NULL,'front desk')) = 1,
  'search is applied before pagination');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events), 'legacy history not backfilled');

SELECT set_config('workforce.test.enhanced_group', public.create_workforce_chat_group('New crew',
  ARRAY[workforce_fixture.id(11),workforce_fixture.id(12)],workforce_fixture.id(460))::text,true);
SELECT workforce_fixture.assert(public.create_workforce_chat_group('New crew', ARRAY[workforce_fixture.id(12),workforce_fixture.id(11)],workforce_fixture.id(460))
  = current_setting('workforce.test.enhanced_group')::uuid,'creation replay');
SELECT set_config('workforce.test.enhanced_owner_period',membership_id::text,true)
FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.enhanced_group')::uuid);
SELECT workforce_fixture.assert((SELECT array_agg(event_kind ORDER BY sequence) = ARRAY['created','added','added']
  AND bool_and(actor_id = workforce_fixture.id(1) AND actor_name = 'Owner')
  FROM public.workforce_chat_events),'atomic events with trusted actor');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.list_workforce_chat_eligible_workers_v1(
  NULL,50,current_setting('workforce.test.enhanced_group')::uuid,'front desk')), 'current members excluded from picker');
DO $$ BEGIN
  PERFORM public.add_workforce_chat_members(current_setting('workforce.test.enhanced_group')::uuid,
    ARRAY[workforce_fixture.id(17),workforce_fixture.id(13)],workforce_fixture.id(461));
  RAISE EXCEPTION 'Ineligible batch succeeded';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_events) = 3,'failed batch creates no events');
DO $$ BEGIN
  PERFORM public.add_workforce_chat_members(current_setting('workforce.test.enhanced_group')::uuid,
    ARRAY[workforce_fixture.id(17)],workforce_fixture.id(464));
  RAISE EXCEPTION 'Membership committed despite a failed event write';
EXCEPTION WHEN check_violation THEN NULL; END $$;
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_events) = 3
  AND (SELECT count(*) FROM public.list_workforce_chat_members_v1(
    current_setting('workforce.test.enhanced_group')::uuid)) = 3, 'event failure rolls back membership');
DO $$ BEGIN
  INSERT INTO public.workforce_chat_events DEFAULT VALUES;
  RAISE EXCEPTION 'Untrusted event insert succeeded';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
DO $$ BEGIN
  PERFORM workforce_chat_private.append_event(current_setting('workforce.test.enhanced_group')::uuid,'created',NULL,NULL);
  RAISE EXCEPTION 'Private writer callable';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SELECT public.send_workforce_chat_message(current_setting('workforce.test.enhanced_group')::uuid,
  current_setting('workforce.test.enhanced_owner_period')::uuid,workforce_fixture.id(462),'Ordinary message');

SELECT workforce_fixture.actor(11);
SELECT set_config('workforce.test.enhanced_old_period',membership_id::text,true)
FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.enhanced_group')::uuid);
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_events
  WHERE event_kind = 'added' AND target_id = workforce_fixture.id(11)) = 1,'own addition visible');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events WHERE event_kind = 'created'),
  'new worker sees events only from own addition');
SELECT workforce_fixture.assert((SELECT unread_count FROM public.list_my_workforce_chat_groups(
  1,NULL,NULL,current_setting('workforce.test.enhanced_group')::uuid)) = 1, 'only ordinary sends are unread');

SELECT workforce_fixture.actor(1);
SELECT public.remove_workforce_chat_member(current_setting('workforce.test.enhanced_group')::uuid,
  current_setting('workforce.test.enhanced_old_period')::uuid);
SELECT public.remove_workforce_chat_member(current_setting('workforce.test.enhanced_group')::uuid,
  current_setting('workforce.test.enhanced_old_period')::uuid);
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_events WHERE event_kind = 'removed') = 1,
  'removal replay does not emit');
SELECT workforce_fixture.assert((SELECT last_message_preview = 'Ordinary message' FROM public.list_my_workforce_chat_groups(
  1,NULL,NULL,current_setting('workforce.test.enhanced_group')::uuid)), 'legacy inbox still previews last ordinary message');
SELECT workforce_fixture.assert((SELECT event_kind = 'removed' FROM public.list_workforce_chat_timeline_v1(
  current_setting('workforce.test.enhanced_group')::uuid,current_setting('workforce.test.enhanced_owner_period')::uuid,1,NULL)),
  'newest timeline item is removal');
SELECT workforce_fixture.assert((SELECT body = 'Ordinary message' FROM public.list_workforce_chat_timeline_v1(
  current_setting('workforce.test.enhanced_group')::uuid,current_setting('workforce.test.enhanced_owner_period')::uuid,1,
    (SELECT max(sequence) FROM public.workforce_chat_events))), 'cursor crosses from event to ordinary message');

SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events),'removed cannot read event table');
DO $$ BEGIN
  PERFORM public.list_workforce_chat_timeline_v1(current_setting('workforce.test.enhanced_group')::uuid,
    current_setting('workforce.test.enhanced_old_period')::uuid,50,NULL);
  RAISE EXCEPTION 'Removed timeline visible';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;

SELECT workforce_fixture.actor(1);
SELECT public.add_workforce_chat_members(current_setting('workforce.test.enhanced_group')::uuid,
  ARRAY[workforce_fixture.id(11)],workforce_fixture.id(463));
SELECT public.add_workforce_chat_members(current_setting('workforce.test.enhanced_group')::uuid,
  ARRAY[workforce_fixture.id(11)],workforce_fixture.id(463));
SELECT workforce_fixture.actor(11);
SELECT set_config('workforce.test.enhanced_new_period',membership_id::text,true)
FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.enhanced_group')::uuid);
SELECT workforce_fixture.assert((SELECT count(*) = 1 AND bool_and(event_kind = 'rejoined' AND target_name = 'Part time')
  FROM public.list_workforce_chat_timeline_v1(current_setting('workforce.test.enhanced_group')::uuid,
    current_setting('workforce.test.enhanced_new_period')::uuid,50,NULL)), 'rejoined worker receives own event without older history');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_messages
  WHERE conversation_id = current_setting('workforce.test.enhanced_group')::uuid),'old message period remains inaccessible');
SELECT workforce_fixture.actor(17);
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events),'unselected worker denied');
SELECT workforce_fixture.actor(2);
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events),'foreign company denied');
DO $$ BEGIN
  PERFORM public.list_workforce_chat_eligible_workers_v1(NULL,50,current_setting('workforce.test.enhanced_group')::uuid,NULL);
  RAISE EXCEPTION 'Foreign company picker exposed';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SELECT workforce_fixture.actor(3);
DO $$ BEGIN
  PERFORM public.list_workforce_chat_members_v1(current_setting('workforce.test.enhanced_group')::uuid);
  RAISE EXCEPTION 'Peer Employer can read creator-only roster';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;

RESET ROLE;
UPDATE public.users SET status = 'suspended' WHERE user_id = workforce_fixture.id(11);
UPDATE storage.buckets SET public = false WHERE id = 'jobmate-avatars';
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events),'suspended member denied');
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert((SELECT count(*) = 3 AND bool_and(avatar_path IS NULL)
  FROM public.list_workforce_chat_members_v1(current_setting('workforce.test.enhanced_group')::uuid)), 'roster remains manageable and private avatars withheld');
SELECT public.remove_workforce_chat_member(current_setting('workforce.test.enhanced_group')::uuid,
  current_setting('workforce.test.enhanced_new_period')::uuid);
SELECT public.remove_workforce_chat_member(current_setting('workforce.test.enhanced_group')::uuid,membership_id)
  FROM public.list_workforce_chat_members_v1(current_setting('workforce.test.enhanced_group')::uuid)
  WHERE user_id = workforce_fixture.id(12);
SELECT workforce_fixture.assert((SELECT count(*) = 1
  FROM public.list_workforce_chat_members_v1(current_setting('workforce.test.enhanced_group')::uuid)), 'last worker can be removed');
RESET ROLE;
UPDATE public.company_restrictions SET restriction_status = 'restricted'
  WHERE company_id = workforce_fixture.id(101);
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events),'restricted company loses event access');
DO $$ BEGIN
  PERFORM public.list_workforce_chat_members_v1(current_setting('workforce.test.enhanced_group')::uuid);
  RAISE EXCEPTION 'Restricted company roster exposed';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
RESET ROLE;
SET CONSTRAINTS ALL IMMEDIATE;
SELECT workforce_fixture.assert((SELECT count(*) FROM public.notifications) = 3, 'no membership event notifications');
ROLLBACK;
