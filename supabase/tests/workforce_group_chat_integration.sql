-- Run after the synthetic fixture and candidate on a disposable PostgreSQL DB.
-- Real SQL role/RLS tests with simulated Supabase JWT subject, then rollback.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert((SELECT array_agg(user_id ORDER BY user_id) FROM public.list_workforce_chat_eligible_workers(NULL,50,NULL))
  = ARRAY[workforce_fixture.id(11),workforce_fixture.id(12),workforce_fixture.id(17)], 'part and full time only');
DO $$
BEGIN
  PERFORM public.create_workforce_chat_group('Invalid', ARRAY[workforce_fixture.id(11),workforce_fixture.id(13)],workforce_fixture.id(401));
  RAISE EXCEPTION 'Cross-company creation succeeds';
EXCEPTION WHEN invalid_parameter_value THEN NULL;
END;
$$;
SELECT workforce_fixture.assert(NOT EXISTS (SELECT 1 FROM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL)), 'creation atomic');
SELECT set_config('workforce.test.group', public.create_workforce_chat_group('Crew',
  ARRAY[workforce_fixture.id(11),workforce_fixture.id(12)],workforce_fixture.id(402))::text, true);
SELECT workforce_fixture.assert(public.create_workforce_chat_group('Crew', ARRAY[workforce_fixture.id(12),workforce_fixture.id(11)],workforce_fixture.id(402))
  = current_setting('workforce.test.group')::uuid,'create replay uses canonical selection');
SELECT workforce_fixture.assert((SELECT count(*) FROM public.list_workforce_chat_members(current_setting('workforce.test.group')::uuid))=3,'group roster');

DO $$
BEGIN
  PERFORM public.add_workforce_chat_members(current_setting('workforce.test.group')::uuid,
    ARRAY[workforce_fixture.id(17),workforce_fixture.id(13)],workforce_fixture.id(403));
  RAISE EXCEPTION 'Cross-company add succeeds';
EXCEPTION WHEN invalid_parameter_value THEN NULL;
END;
$$;
SELECT workforce_fixture.assert((SELECT count(*) FROM public.list_workforce_chat_members(current_setting('workforce.test.group')::uuid))=3,'add atomic');
SELECT set_config('workforce.test.owner_period', membership_id::text, true)
FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid);
SELECT set_config('workforce.test.first_message', message_id::text, true)
FROM public.send_workforce_chat_message(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,workforce_fixture.id(404),'First period');
SELECT workforce_fixture.assert((SELECT message_id FROM public.send_workforce_chat_message(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,workforce_fixture.id(404),'First period'))
  = current_setting('workforce.test.first_message')::uuid,'message replay');
DO $$
BEGIN
  PERFORM public.send_workforce_chat_message(current_setting('workforce.test.group')::uuid,
    current_setting('workforce.test.owner_period')::uuid,workforce_fixture.id(404),'Changed content');
  RAISE EXCEPTION 'Changed body replay succeeds';
EXCEPTION WHEN invalid_parameter_value THEN NULL;
END;
$$;
RESET ROLE;
SELECT workforce_fixture.assert((SELECT count(*) FROM public.notifications WHERE notification_type='workforce_chat_message')=2,'notifications once to each worker');
SELECT workforce_fixture.assert(NOT EXISTS (SELECT 1 FROM public.notifications WHERE message LIKE '%First period%' OR message LIKE '%Crew%'),'notification privacy');

SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(11);
SELECT set_config('workforce.test.old_period',membership_id::text,true)
FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid);
SELECT workforce_fixture.assert((SELECT unread_count FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid))=1,'initial unread');
SELECT workforce_fixture.assert(public.mark_workforce_chat_read(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.old_period')::uuid,current_setting('workforce.test.first_message')::uuid)=1,'mark own cursor');
SELECT workforce_fixture.assert((SELECT unread_count FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid))=0,'worker read clears own inbox');
DO $$
BEGIN
  PERFORM public.list_workforce_chat_members(current_setting('workforce.test.group')::uuid);
  RAISE EXCEPTION 'Worker reads manager roster';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;

SELECT workforce_fixture.actor(12);
SELECT workforce_fixture.assert((SELECT unread_count FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid))=1,'independent cursor');
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert(public.remove_workforce_chat_member(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.old_period')::uuid),'owner removes worker');
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_messages)=0,'removed sees zero direct rows');
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL)),'removed inbox empty');
DO $$
BEGIN
  PERFORM public.list_workforce_chat_messages(current_setting('workforce.test.group')::uuid,current_setting('workforce.test.old_period')::uuid,50,NULL);
  RAISE EXCEPTION 'Removed reads prior history';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;

SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert(public.add_workforce_chat_members(current_setting('workforce.test.group')::uuid,
  ARRAY[workforce_fixture.id(11),workforce_fixture.id(17)],workforce_fixture.id(405)),'rejoin and add');
SELECT workforce_fixture.assert(public.add_workforce_chat_members(current_setting('workforce.test.group')::uuid,
  ARRAY[workforce_fixture.id(17),workforce_fixture.id(11)],workforce_fixture.id(405)),'add replay');
SELECT workforce_fixture.assert(public.remove_workforce_chat_member(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.old_period')::uuid),'old removal replay');
SELECT workforce_fixture.actor(11);
SELECT set_config('workforce.test.new_period',membership_id::text,true)
FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid);
SELECT workforce_fixture.assert(current_setting('workforce.test.new_period')<>current_setting('workforce.test.old_period'),'new period ID');
SELECT workforce_fixture.assert((SELECT last_message_preview IS NULL AND unread_count=0
  FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('workforce.test.group')::uuid)),'no previous preview or unread');
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_messages)=0,'no previous direct rows');
DO $$
BEGIN
  PERFORM public.send_workforce_chat_message(current_setting('workforce.test.group')::uuid,
    current_setting('workforce.test.old_period')::uuid,workforce_fixture.id(406),'Stale retry');
  RAISE EXCEPTION 'Old membership sends';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
SELECT workforce_fixture.assert((SELECT sequence FROM public.send_workforce_chat_message(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.new_period')::uuid,workforce_fixture.id(407),'New period'))=2,'worker sends in new period');
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_messages)=1,'current period only');

SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert((SELECT sequence FROM public.list_workforce_chat_messages(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,1,NULL))=2,'history descending');
SELECT workforce_fixture.assert((SELECT sequence FROM public.list_workforce_chat_messages(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,1,2))=1,'older page');
SELECT workforce_fixture.assert(public.mark_workforce_chat_read(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,(SELECT message_id FROM public.list_workforce_chat_messages(
    current_setting('workforce.test.group')::uuid,current_setting('workforce.test.owner_period')::uuid,1,NULL)))=2,'newer mark');
SELECT workforce_fixture.assert(public.mark_workforce_chat_read(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,current_setting('workforce.test.first_message')::uuid)=2,'read cursor never regresses');

RESET ROLE;
ALTER TABLE public.notifications ADD CHECK (notification_type <> 'workforce_chat_message') NOT VALID;
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM public.send_workforce_chat_message(current_setting('workforce.test.group')::uuid,
    current_setting('workforce.test.owner_period')::uuid,workforce_fixture.id(409),'Atomic failure');
  RAISE EXCEPTION 'Send succeeds despite notification insert failure';
EXCEPTION WHEN check_violation THEN NULL;
END;
$$;
SELECT workforce_fixture.assert((SELECT sequence FROM public.list_workforce_chat_messages(current_setting('workforce.test.group')::uuid,
  current_setting('workforce.test.owner_period')::uuid,1,NULL))=2,'notification failure rolls back message');
SELECT workforce_fixture.assert((SELECT last_sequence FROM public.list_my_workforce_chat_groups(1,NULL,NULL,
  current_setting('workforce.test.group')::uuid))=2,'notification failure rolls back group sequence');
RESET ROLE;
ALTER TABLE public.notifications DROP CONSTRAINT notifications_notification_type_check;
SET LOCAL ROLE authenticated;

SELECT workforce_fixture.actor(2);
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_messages)=0,'foreign employer sees zero direct rows');
DO $$
BEGIN
  PERFORM public.add_workforce_chat_members(current_setting('workforce.test.group')::uuid,ARRAY[workforce_fixture.id(13)],workforce_fixture.id(408));
  RAISE EXCEPTION 'Foreign employer can manage';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
SELECT workforce_fixture.actor(3);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL)),'company peer gains no access');
DO $$
BEGIN
  DELETE FROM public.workforce_chat_messages;
  RAISE EXCEPTION 'Authenticated client can mutate messages';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
RESET ROLE;
UPDATE public.users SET status='suspended' WHERE user_id=workforce_fixture.id(11);
UPDATE public.company_memberships SET membership_status='revoked' WHERE user_id=workforce_fixture.id(1);
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert((SELECT count(*) FROM public.workforce_chat_messages)=0,'suspended session denied direct SELECT');
DO $$
BEGIN
  PERFORM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL);
  RAISE EXCEPTION 'Suspended session reads group inbox';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
SELECT workforce_fixture.actor(1);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL)), 'revoked Employer loses group');
DO $$
BEGIN
  PERFORM public.list_workforce_chat_members(current_setting('workforce.test.group')::uuid);
  RAISE EXCEPTION 'Revoked Employer reads roster';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
BEGIN
  PERFORM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL);
  RAISE EXCEPTION 'Anonymous RPC executable';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END;
$$;
ROLLBACK;
