-- Disposable data only. Storage rows stand in for successful service uploads.
BEGIN;
ALTER TABLE public.notifications ADD CONSTRAINT fixture_invite_failure
 CHECK (notification_type <> 'workforce_chat_invitation' OR user_id <> '13000000-0000-4000-8000-000000000017');
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT set_config('followup.group',public.create_workforce_chat_group('Crew',ARRAY[workforce_fixture.id(11)],workforce_fixture.id(420))::text,false);
SELECT workforce_fixture.assert(public.create_workforce_chat_group('Crew',ARRAY[workforce_fixture.id(11)],workforce_fixture.id(420))::text
 = current_setting('followup.group'),'creation replay');
DO $$ BEGIN
 PERFORM public.add_workforce_chat_members(current_setting('followup.group')::uuid,ARRAY[workforce_fixture.id(17)],workforce_fixture.id(421));
 RAISE EXCEPTION 'Invitation failed but member was added';
EXCEPTION WHEN check_violation THEN NULL; END $$;
SELECT workforce_fixture.assert((SELECT count(*)=2 FROM public.list_workforce_chat_members(current_setting('followup.group')::uuid)),
 'notification failure rolls back membership and event');
SELECT public.add_workforce_chat_members(current_setting('followup.group')::uuid,ARRAY[workforce_fixture.id(12)],workforce_fixture.id(422));
SELECT public.add_workforce_chat_members(current_setting('followup.group')::uuid,ARRAY[workforce_fixture.id(12)],workforce_fixture.id(422));
DO $$ BEGIN
 PERFORM public.reserve_workforce_attachment_v1(current_setting('followup.group')::uuid,workforce_fixture.id(423),
  workforce_fixture.id(424),'notes.pdf','application/pdf',3,repeat('a',64),NULL);
 RAISE EXCEPTION 'Attachment writes enabled by install';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
RESET ROLE;
SELECT workforce_fixture.assert((SELECT count(*)=2 AND bool_and(user_id<>workforce_fixture.id(1))
 FROM public.notifications WHERE notification_type='workforce_chat_invitation'),'one invitation per worker and no creator invite');
UPDATE workforce_chat_private.attachment_release SET enabled=true;
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(11);
SELECT set_config('followup.period',membership_id::text,false) FROM public.list_my_workforce_chat_groups(1,NULL,NULL,current_setting('followup.group')::uuid);
SELECT public.reserve_workforce_attachment_v1(current_setting('followup.group')::uuid,workforce_fixture.id(423),
  workforce_fixture.id(424),'notes.pdf','application/pdf',3,repeat('a',64),NULL);
SELECT public.reserve_workforce_attachment_v1(current_setting('followup.group')::uuid,workforce_fixture.id(423),
  workforce_fixture.id(424),'notes.pdf','application/pdf',3,repeat('a',64),NULL);
DO $$ BEGIN
 PERFORM public.reserve_workforce_attachment_v1(current_setting('followup.group')::uuid,workforce_fixture.id(425),
  workforce_fixture.id(426),'../notes.pdf','application/pdf',5242881,repeat('a',64),NULL);
 RAISE EXCEPTION 'Invalid file reservation accepted';
EXCEPTION WHEN check_violation THEN NULL; END $$;
DO $$ BEGIN
 PERFORM public.send_workforce_attachment_v1(workforce_fixture.id(424));
 RAISE EXCEPTION 'Pending file sent';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
SELECT public.prepare_workforce_attachment_upload_v1(workforce_fixture.id(424));
SELECT set_config('followup.lease',public.prepare_workforce_attachment_validation_v1(workforce_fixture.id(424))->>'validation_token',false);
DO $$ BEGIN
 PERFORM public.prepare_workforce_attachment_validation_v1(workforce_fixture.id(424));
 RAISE EXCEPTION 'Second validation leased the same file';
EXCEPTION WHEN lock_not_available THEN NULL; END $$;
DO $$ BEGIN
 PERFORM public.finish_workforce_attachment_validation_v1(workforce_fixture.id(424),current_setting('followup.lease')::uuid,
  'validated',repeat('a',64),'application/pdf',3,'basic-type-validation-no-antivirus-v1');
 RAISE EXCEPTION 'Client supplied a validation verdict';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
RESET ROLE;
INSERT INTO storage.objects(bucket_id,name) SELECT 'jobmate-workforce-chat-files', storage_path FROM public.workforce_chat_attachments;
INSERT INTO storage.objects(bucket_id,name) SELECT 'jobmate-workforce-chat-files', replace(storage_path,'/file','/part.0') FROM public.workforce_chat_attachments;
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'quarantine inaccessible even under a broad permissive policy');
DO $$ BEGIN
 INSERT INTO storage.objects VALUES ('jobmate-workforce-chat-files','forged/file',NULL);
 RAISE EXCEPTION 'Direct Storage upload accepted';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
SET LOCAL ROLE service_role;
DO $$ BEGIN
 PERFORM public.finish_workforce_attachment_validation_v1(workforce_fixture.id(424),current_setting('followup.lease')::uuid,
  'validated',repeat('b',64),'application/pdf',3,'basic-type-validation-no-antivirus-v1');
 RAISE EXCEPTION 'Invalid digest accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;
SELECT public.finish_workforce_attachment_validation_v1(workforce_fixture.id(424),current_setting('followup.lease')::uuid,
 'validated',repeat('a',64),'application/pdf',3,'basic-type-validation-no-antivirus-v1');
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(11);
SELECT set_config('followup.message',public.send_workforce_attachment_v1(workforce_fixture.id(424))->>'message_id',false);
SELECT workforce_fixture.assert(public.send_workforce_attachment_v1(workforce_fixture.id(424))->>'message_id'
 = current_setting('followup.message'),'attachment commit replay');
SELECT workforce_fixture.assert((SELECT count(*)=1 FROM storage.objects),'only committed file readable');
SELECT workforce_fixture.assert((SELECT body='Attachment: notes.pdf' AND caption IS NULL FROM public.list_workforce_chat_attachments_timeline_v1(
 current_setting('followup.group')::uuid,current_setting('followup.period')::uuid,1,NULL)),'attachment-only timeline');
SELECT public.reserve_workforce_attachment_v1(current_setting('followup.group')::uuid,workforce_fixture.id(427),
  workforce_fixture.id(428),'pending.pdf','application/pdf',3,repeat('a',64),'Draft caption');
SELECT set_config('followup.race',public.prepare_workforce_attachment_validation_v1(workforce_fixture.id(428))->>'validation_token',false);
SELECT workforce_fixture.actor(1);
SELECT public.update_workforce_chat_group_v1(current_setting('followup.group')::uuid,workforce_fixture.id(429),
  0,NULL,NULL,'keep',NULL,true);
SELECT workforce_fixture.assert((SELECT count(*)=1 FROM storage.objects),'archived historical read');
SELECT workforce_fixture.assert((SELECT unread_count=1 FROM public.list_my_workforce_chat_groups(
  1,NULL,NULL,current_setting('followup.group')::uuid)),'attachment adds one ordinary unread');
SELECT workforce_fixture.actor(11);
DO $$ BEGIN
 PERFORM public.send_workforce_attachment_v1(workforce_fixture.id(428));
 RAISE EXCEPTION 'Archived attachment sent';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
SET LOCAL ROLE service_role;
DO $$ BEGIN
 PERFORM public.finish_workforce_attachment_validation_v1(workforce_fixture.id(428),current_setting('followup.race')::uuid,
  'validated',repeat('a',64),'application/pdf',3,'basic-type-validation-no-antivirus-v1');
 RAISE EXCEPTION 'In-flight validation crossed archive';
EXCEPTION WHEN object_not_in_prerequisite_state OR insufficient_privilege THEN NULL; END $$;
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(1);
SELECT public.update_workforce_chat_group_v1(current_setting('followup.group')::uuid,workforce_fixture.id(430),
  1,NULL,NULL,'keep',NULL,false);
SELECT workforce_fixture.actor(11);
DO $$ BEGIN
 PERFORM public.prepare_workforce_attachment_validation_v1(workforce_fixture.id(428));
 RAISE EXCEPTION 'Restoration reopened the prior upload';
EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
SELECT workforce_fixture.actor(1);
SELECT public.remove_workforce_chat_member(current_setting('followup.group')::uuid,current_setting('followup.period')::uuid);
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'removed worker denied new downloads');
SELECT workforce_fixture.actor(1);
SELECT public.add_workforce_chat_members(current_setting('followup.group')::uuid,ARRAY[workforce_fixture.id(11)],workforce_fixture.id(431));
SELECT public.add_workforce_chat_members(current_setting('followup.group')::uuid,ARRAY[workforce_fixture.id(11)],workforce_fixture.id(431));
SELECT workforce_fixture.actor(11);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'rejoined worker denied old download');
SELECT workforce_fixture.actor(13);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'cross-company worker denied');
SELECT workforce_fixture.actor(17);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'unselected worker denied');
SET LOCAL ROLE anon;
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'anonymous access denied');
RESET ROLE;
UPDATE public.users SET status='suspended' WHERE user_id=workforce_fixture.id(12);
SET LOCAL ROLE authenticated;
SELECT workforce_fixture.actor(12);
SELECT workforce_fixture.assert(NOT EXISTS(SELECT FROM storage.objects),'suspended member denied');
RESET ROLE;
SELECT workforce_fixture.assert((SELECT count(*)=3 FROM public.notifications WHERE notification_type='workforce_chat_invitation'),
 'rejoin invites once');
SELECT workforce_fixture.assert((SELECT count(*)=2 FROM public.notifications WHERE notification_type='workforce_chat_message'),
 'ordinary fanout emitted exactly once');
UPDATE public.workforce_chat_attachments SET created_at=now()-interval '2 hours',expires_at=now()-interval '1 hour',
  upload_lease_until=NULL,validation_lease_until=NULL;
SET LOCAL ROLE service_role;
SELECT workforce_fixture.assert((SELECT count(*)=2 AND count(*) FILTER(WHERE (r->>'chunks_only')::boolean)=1
  FROM public.claim_expired_workforce_attachments_v1() r),'cleanup preserves committed file and reclaims expired reservations');
SELECT public.complete_workforce_attachment_cleanup_v1(workforce_fixture.id(428));
RESET ROLE;
COMMIT;
