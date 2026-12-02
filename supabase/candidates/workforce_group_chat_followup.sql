-- Follow-up for the installed workforce foundation and enhancement.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $review$
BEGIN
 IF current_user <> 'postgres' OR current_setting('jobmate.workforce_chat_followup_reviewed',true) IS DISTINCT FROM 'yes' THEN
   RAISE EXCEPTION 'Workforce follow-up requires database-owner review.';
 END IF;
 IF to_regprocedure('public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)') IS NULL
   OR NOT pg_catalog.has_function_privilege('authenticated',
      'public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)','EXECUTE')
   OR NOT EXISTS (SELECT FROM pg_catalog.pg_trigger WHERE tgname='workforce_chat_event_added'
      AND tgrelid='public.workforce_chat_members'::regclass AND tgenabled='O')
   OR (SELECT count(*) FROM pg_catalog.pg_trigger WHERE tgenabled='O' AND
      ((tgrelid='public.workforce_chat_messages'::regclass AND tgname='workforce_chat_archive_message_guard')
       OR (tgrelid='public.workforce_chat_members'::regclass
         AND tgname IN ('workforce_chat_archive_add_guard','workforce_chat_archive_remove_guard')))) <> 3
   OR NOT EXISTS (SELECT FROM pg_catalog.pg_class WHERE oid=to_regclass('storage.objects') AND relrowsecurity) THEN
   RAISE EXCEPTION 'The enabled workforce group enhancement is required.';
 END IF;
END;
$review$;

CREATE FUNCTION workforce_chat_private.invite_worker()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  -- The existing mutation owns the group lock. Retries reuse the existing
  -- membership row and do not enter this trigger.
  INSERT INTO public.notifications(user_id,notification_type,title,message,created_at)
  SELECT NEW.user_id,'workforce_chat_invitation','Workforce group invitation',
    'An employer added you to one of their company’s workforce groups. Open Messages to view your groups.',
    pg_catalog.clock_timestamp()
  FROM public.workforce_chat_groups g JOIN public.users u ON u.user_id=NEW.user_id
  WHERE g.conversation_id=NEW.conversation_id AND g.created_by=auth.uid()
    AND g.created_by<>NEW.user_id AND u.status::text='active' AND u.role::text='job_seeker'
    AND pg_catalog.has_function_privilege('authenticated',
      'public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)','EXECUTE')
    AND workforce_chat_private.manager_authorized(g.company_id)
    AND workforce_chat_private.company_open(g.company_id);
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION workforce_chat_private.invite_worker() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER workforce_chat_worker_invitation AFTER INSERT ON public.workforce_chat_members
  FOR EACH ROW EXECUTE FUNCTION workforce_chat_private.invite_worker();

CREATE TABLE workforce_chat_private.attachment_release (
  singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
  enabled boolean NOT NULL DEFAULT false
);
INSERT INTO workforce_chat_private.attachment_release DEFAULT VALUES;
REVOKE ALL ON workforce_chat_private.attachment_release FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION workforce_chat_private.latest_archive(p_conversation uuid)
RETURNS bigint LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT COALESCE((SELECT max(sequence) FROM public.workforce_chat_events
   WHERE conversation_id=p_conversation AND event_kind='archived'),0);
$$;
CREATE INDEX workforce_chat_attachment_archive_epoch ON public.workforce_chat_events(conversation_id,sequence DESC)
  WHERE event_kind='archived';

CREATE FUNCTION workforce_chat_private.attachment_writes_enabled(p_conversation uuid,p_epoch bigint)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT FROM workforce_chat_private.attachment_release WHERE singleton AND enabled FOR SHARE)
   AND pg_catalog.has_function_privilege('authenticated',
     'public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)','EXECUTE')
   AND EXISTS(SELECT FROM public.workforce_chat_groups WHERE conversation_id=p_conversation AND archived_at IS NULL)
   AND p_epoch=workforce_chat_private.latest_archive(p_conversation);
$$;

CREATE FUNCTION workforce_chat_private.can_read_attachment(p_conversation uuid,p_message uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT pg_catalog.has_function_privilege('authenticated',
   'public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)','EXECUTE')
   AND EXISTS(SELECT FROM public.workforce_chat_messages m
     WHERE m.conversation_id=p_conversation AND m.message_id=p_message
       AND workforce_chat_private.can_read_message(m.conversation_id,m.sequence));
$$;
REVOKE ALL ON FUNCTION workforce_chat_private.latest_archive(uuid),
  workforce_chat_private.attachment_writes_enabled(uuid,bigint),
  workforce_chat_private.can_read_attachment(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION workforce_chat_private.can_read_attachment(uuid,uuid) TO authenticated;

ALTER TABLE public.workforce_chat_messages ADD CONSTRAINT workforce_chat_attachment_message_binding
  UNIQUE (message_id, conversation_id, sender_id, client_request_id);

CREATE TABLE public.workforce_chat_attachments (
  attachment_id uuid PRIMARY KEY,
  conversation_id uuid NOT NULL REFERENCES public.workforce_chat_groups(conversation_id),
  sender_id uuid NOT NULL REFERENCES public.users(user_id),
  client_request_id uuid NOT NULL,
  membership_id uuid NOT NULL,
  archive_sequence bigint NOT NULL CHECK (archive_sequence >= 0),
  message_id uuid UNIQUE,
  caption text CHECK (caption IS NULL OR (pg_catalog.char_length(caption) BETWEEN 1 AND 4000 AND workforce_chat_private.trim_text(caption) <> '')),
  original_name text NOT NULL CHECK (
    pg_catalog.char_length(original_name) BETWEEN 1 AND 255
    AND pg_catalog.btrim(original_name) <> ''
    AND original_name !~ '[[:cntrl:]/\\]'),
  mime_type text NOT NULL CHECK (mime_type IN (
    'image/jpeg','image/png','application/pdf',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',

    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')),
  size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 5242880),
  sha256 text CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  expected_sha256 text NOT NULL CHECK (expected_sha256 ~ '^[0-9a-f]{64}$'),
  storage_path text NOT NULL UNIQUE CHECK (
    storage_path = conversation_id::text || '/' || sender_id::text || '/' || attachment_id::text || '/file'),
  state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','validating','validated','rejected','committed','expired')),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  expires_at timestamptz NOT NULL,
  validated_at timestamptz,
  validator_version text,
  validation_scope text NOT NULL DEFAULT 'basic-type-validation-no-antivirus-v1' CHECK (validation_scope='basic-type-validation-no-antivirus-v1'),
  validation_token uuid,
  validation_lease_until timestamptz,
  upload_lease_until timestamptz,
  cleanup_done boolean NOT NULL DEFAULT false,
  upload_attempts integer NOT NULL DEFAULT 0 CHECK (upload_attempts BETWEEN 0 AND 160),
  validation_attempts integer NOT NULL DEFAULT 0 CHECK (validation_attempts BETWEEN 0 AND 4),
  CHECK (expires_at > created_at),
  CHECK ((state = 'committed') = (message_id IS NOT NULL)),
  CHECK (state NOT IN ('validated','committed') OR (validated_at IS NOT NULL AND validator_version IS NOT NULL AND sha256 IS NOT NULL)),
  UNIQUE (conversation_id, sender_id, client_request_id),
  FOREIGN KEY (membership_id, conversation_id, sender_id)
    REFERENCES public.workforce_chat_members(membership_id,conversation_id,user_id),
  -- Composite key prevents linking another conversation's/actor's message.
  FOREIGN KEY (message_id, conversation_id, sender_id, client_request_id)
    REFERENCES public.workforce_chat_messages(message_id, conversation_id, sender_id, client_request_id)
);
ALTER TABLE public.workforce_chat_attachments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workforce_chat_attachments FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.workforce_chat_attachments TO authenticated;
CREATE POLICY workforce_attachment_metadata_read ON public.workforce_chat_attachments
  FOR SELECT TO authenticated USING (state = 'committed'
    AND workforce_chat_private.can_read_attachment(conversation_id,message_id));

INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES ('jobmate-workforce-chat-files','jobmate-workforce-chat-files',false,5242880,ARRAY[
  'application/octet-stream', -- opaque immutable quarantine chunks, never client-readable
  'image/jpeg','image/png','application/pdf',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',

  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']);

-- Restrictive checks protect against unrelated broad permissive Storage rules.
-- No direct client upload/overwrite/delete. Trusted service-role bypass is an
-- explicit server trust boundary; do not give its key to Flutter.
CREATE POLICY workforce_chat_files_client_insert_deny ON storage.objects AS RESTRICTIVE
  FOR INSERT TO anon, authenticated WITH CHECK (bucket_id <> 'jobmate-workforce-chat-files');
CREATE POLICY workforce_chat_files_client_update_deny ON storage.objects AS RESTRICTIVE
  FOR UPDATE TO anon, authenticated USING (bucket_id <> 'jobmate-workforce-chat-files')
  WITH CHECK (bucket_id <> 'jobmate-workforce-chat-files');
CREATE POLICY workforce_chat_files_client_delete_deny ON storage.objects AS RESTRICTIVE
  FOR DELETE TO anon, authenticated USING (bucket_id <> 'jobmate-workforce-chat-files');
-- Quarantined bytes remain unreadable until atomically linked to a message.
CREATE POLICY workforce_chat_files_read_boundary ON storage.objects AS RESTRICTIVE
  FOR SELECT TO authenticated USING (bucket_id <> 'jobmate-workforce-chat-files' OR EXISTS (
    SELECT 1 FROM public.workforce_chat_attachments a WHERE a.storage_path = objects.name
      AND a.state = 'committed'
      AND workforce_chat_private.can_read_attachment(a.conversation_id,a.message_id)));
CREATE POLICY workforce_chat_files_anon_read_deny ON storage.objects AS RESTRICTIVE
  FOR SELECT TO anon USING (bucket_id <> 'jobmate-workforce-chat-files');
CREATE POLICY workforce_chat_files_participant_read ON storage.objects
  FOR SELECT TO authenticated USING (bucket_id = 'jobmate-workforce-chat-files' AND EXISTS (
    SELECT 1 FROM public.workforce_chat_attachments a WHERE a.storage_path = objects.name
      AND a.state = 'committed'
      AND workforce_chat_private.can_read_attachment(a.conversation_id,a.message_id)));

CREATE INDEX workforce_chat_attachments_owner_pending_idx ON public.workforce_chat_attachments(sender_id, created_at);
CREATE INDEX workforce_chat_attachments_cleanup_idx ON public.workforce_chat_attachments(expires_at)
  WHERE NOT cleanup_done;

CREATE FUNCTION workforce_chat_private.attachment_json(a public.workforce_chat_attachments)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
 SELECT pg_catalog.jsonb_build_object('attachment_id',a.attachment_id,
 'conversation_id',a.conversation_id,'sender_id',a.sender_id,
 'client_request_id',a.client_request_id,'message_id',a.message_id,
 'validation_scope',a.validation_scope,'caption',a.caption,'original_name',a.original_name,'mime_type',a.mime_type,
 'size_bytes',a.size_bytes,'state',a.state,'sha256',a.sha256,'expected_sha256',a.expected_sha256,
 'storage_path',CASE WHEN a.state='committed' THEN a.storage_path ELSE NULL END);
$$;
REVOKE ALL ON FUNCTION workforce_chat_private.attachment_json(public.workforce_chat_attachments)
 FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.get_workforce_attachment_v1(p_attachment_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.workforce_chat_attachments;
BEGIN
 SELECT x.* INTO a FROM public.workforce_chat_attachments x WHERE x.attachment_id=p_attachment_id;
 IF NOT FOUND OR a.sender_id IS DISTINCT FROM auth.uid() OR NOT EXISTS (
   SELECT FROM workforce_chat_private.current_period(a.conversation_id) p WHERE p.membership_id=a.membership_id
 ) THEN RAISE EXCEPTION 'Attachment unavailable.' USING ERRCODE='42501'; END IF;
 RETURN workforce_chat_private.attachment_json(a) || pg_catalog.jsonb_build_object('can_upload',
   workforce_chat_private.attachment_writes_enabled(a.conversation_id,a.archive_sequence));
END; $$;

CREATE FUNCTION workforce_chat_private.lock_attachment(p_attachment_id uuid)
RETURNS public.workforce_chat_attachments LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.workforce_chat_attachments;
BEGIN
 SELECT x.* INTO a FROM public.workforce_chat_attachments x WHERE x.attachment_id=p_attachment_id;
 IF NOT FOUND OR a.sender_id IS DISTINCT FROM auth.uid() THEN
   RAISE EXCEPTION 'Attachment unavailable.' USING ERRCODE='42501'; END IF;
 PERFORM workforce_chat_private.lock_group(a.conversation_id,a.membership_id,false);
 SELECT x.* INTO STRICT a FROM public.workforce_chat_attachments x WHERE x.attachment_id=p_attachment_id FOR UPDATE NOWAIT;
 RETURN a;
END; $$;
REVOKE ALL ON FUNCTION workforce_chat_private.lock_attachment(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.reserve_workforce_attachment_v1(p_conversation_id uuid,p_client_request_id uuid,
 p_attachment_id uuid,p_original_name text,p_mime_type text,p_size_bytes bigint,p_sha256 text,p_caption text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.workforce_chat_attachments; v_period uuid; v_epoch bigint;
 v_caption text := NULLIF(p_caption,'');
BEGIN
 SELECT membership_id INTO v_period FROM workforce_chat_private.current_period(p_conversation_id);
 PERFORM workforce_chat_private.lock_group(p_conversation_id,v_period,false);
 v_epoch := workforce_chat_private.latest_archive(p_conversation_id);
 -- Serialize reservation quotas for the same actor across groups.
 PERFORM u.user_id FROM public.users u WHERE u.user_id=auth.uid() FOR NO KEY UPDATE NOWAIT;
 SELECT x.* INTO a FROM public.workforce_chat_attachments x WHERE x.conversation_id=p_conversation_id
   AND x.sender_id=auth.uid() AND x.client_request_id=p_client_request_id;
 IF FOUND THEN
   IF (a.attachment_id,a.original_name,a.mime_type,a.size_bytes,a.expected_sha256,a.caption,a.membership_id)
      IS DISTINCT FROM (p_attachment_id,p_original_name,p_mime_type,p_size_bytes,p_sha256,v_caption,v_period) THEN
     RAISE EXCEPTION 'Request conflict.' USING ERRCODE='22023'; END IF;
   RETURN public.get_workforce_attachment_v1(a.attachment_id);
 END IF;
 IF NOT workforce_chat_private.attachment_writes_enabled(p_conversation_id,v_epoch) THEN
   RAISE EXCEPTION 'Attachment writes are unavailable.' USING ERRCODE='55000'; END IF;
 IF p_client_request_id IS NULL OR p_attachment_id IS NULL OR
   EXISTS(SELECT FROM public.workforce_chat_messages m WHERE m.conversation_id=p_conversation_id
     AND m.sender_id=auth.uid() AND m.client_request_id=p_client_request_id) THEN
   RAISE EXCEPTION 'Request conflict.' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM public.workforce_chat_attachments x WHERE x.sender_id=auth.uid()
     AND x.state IN ('pending','validating','validated') AND x.expires_at>pg_catalog.clock_timestamp()) >= 8 OR
    (SELECT count(*) FROM public.workforce_chat_attachments x WHERE x.sender_id=auth.uid()
     AND x.created_at>pg_catalog.clock_timestamp()-INTERVAL '1 day') >= 100 THEN
   RAISE EXCEPTION 'Attachment quota reached.' USING ERRCODE='54000'; END IF;
 INSERT INTO public.workforce_chat_attachments(attachment_id,conversation_id,sender_id,client_request_id,
   membership_id,archive_sequence,original_name,mime_type,size_bytes,expected_sha256,caption,storage_path,expires_at)
 VALUES(p_attachment_id,p_conversation_id,auth.uid(),p_client_request_id,v_period,v_epoch,p_original_name,p_mime_type,
   p_size_bytes,p_sha256,v_caption,p_conversation_id::text||'/'||auth.uid()::text||'/'||p_attachment_id::text||'/file',
   pg_catalog.clock_timestamp()+INTERVAL '1 hour');
 RETURN public.get_workforce_attachment_v1(p_attachment_id);
END; $$;

CREATE FUNCTION public.prepare_workforce_attachment_validation_v1(p_attachment_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.workforce_chat_attachments := workforce_chat_private.lock_attachment(p_attachment_id);
BEGIN
 IF NOT workforce_chat_private.attachment_writes_enabled(a.conversation_id,a.archive_sequence) THEN
   RAISE EXCEPTION 'Attachment is read-only.' USING ERRCODE='55000'; END IF;
 IF a.state IN ('validated','committed') THEN RETURN workforce_chat_private.attachment_json(a); END IF;
 IF a.state NOT IN ('pending','validating') OR a.expires_at<=pg_catalog.clock_timestamp() THEN
   RAISE EXCEPTION 'Attachment expired or rejected.' USING ERRCODE='55000'; END IF;
 IF a.validation_lease_until>pg_catalog.clock_timestamp() THEN
   RAISE EXCEPTION 'Validation in progress.' USING ERRCODE='55P03'; END IF;
 IF a.validation_attempts>=4 THEN RAISE EXCEPTION 'Validation attempt limit reached.' USING ERRCODE='54000'; END IF;
 UPDATE public.workforce_chat_attachments SET state='validating',validation_token=pg_catalog.gen_random_uuid(),
   validation_lease_until=pg_catalog.clock_timestamp()+INTERVAL '2 minutes',
   upload_lease_until=GREATEST(upload_lease_until,pg_catalog.clock_timestamp()+INTERVAL '10 minutes'),
   validation_attempts=validation_attempts+1 WHERE attachment_id=p_attachment_id RETURNING * INTO a;
 RETURN workforce_chat_private.attachment_json(a)||pg_catalog.jsonb_build_object('validation_token',a.validation_token);
END; $$;

CREATE FUNCTION public.prepare_workforce_attachment_upload_v1(p_attachment_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.workforce_chat_attachments := workforce_chat_private.lock_attachment(p_attachment_id);
BEGIN
 IF NOT workforce_chat_private.attachment_writes_enabled(a.conversation_id,a.archive_sequence)
   OR a.state<>'pending' OR a.expires_at<=pg_catalog.clock_timestamp() THEN
   RAISE EXCEPTION 'Upload unavailable.' USING ERRCODE='55000'; END IF;
 IF a.upload_attempts>=160 THEN RAISE EXCEPTION 'Upload attempt limit reached.' USING ERRCODE='54000'; END IF;
 UPDATE public.workforce_chat_attachments SET upload_lease_until=pg_catalog.clock_timestamp()+INTERVAL '10 minutes',
   upload_attempts=upload_attempts+1 WHERE attachment_id=p_attachment_id;
 RETURN public.get_workforce_attachment_v1(p_attachment_id);
END; $$;

CREATE FUNCTION public.send_workforce_attachment_v1(p_attachment_id uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.workforce_chat_attachments := workforce_chat_private.lock_attachment(p_attachment_id); m record;
BEGIN
 IF a.state='committed' THEN
   SELECT x.* INTO STRICT m FROM public.workforce_chat_messages x WHERE x.message_id=a.message_id;
 ELSE
   IF NOT workforce_chat_private.attachment_writes_enabled(a.conversation_id,a.archive_sequence)
     OR a.state<>'validated' OR a.expires_at<=pg_catalog.clock_timestamp() THEN
     RAISE EXCEPTION 'Attachment is unavailable or not validated.' USING ERRCODE='55000'; END IF;
   IF EXISTS(SELECT FROM public.workforce_chat_messages x WHERE x.conversation_id=a.conversation_id
     AND x.sender_id=a.sender_id AND x.client_request_id=a.client_request_id) THEN
     RAISE EXCEPTION 'Request conflict.' USING ERRCODE='22023'; END IF;
   SELECT * INTO STRICT m FROM public.send_workforce_chat_message(a.conversation_id,a.membership_id,
     a.client_request_id,COALESCE(a.caption,'Attachment: '||a.original_name));
   UPDATE public.workforce_chat_attachments SET state='committed',message_id=m.message_id
     WHERE attachment_id=a.attachment_id RETURNING * INTO a;
 END IF;
 RETURN pg_catalog.jsonb_build_object('message_id',m.message_id,'conversation_id',m.conversation_id,
   'sender_id',m.sender_id,'body',m.body,'sent_at',m.sent_at,'sequence',m.sequence,
   'caption',a.caption,'attachment',workforce_chat_private.attachment_json(a));
END; $$;

CREATE FUNCTION public.list_workforce_chat_attachments_timeline_v1(
 p_conversation_id uuid,p_membership_id uuid,p_limit integer,p_before_sequence bigint)
RETURNS TABLE(message_id uuid,conversation_id uuid,sender_id uuid,sender_name text,body text,
 sent_at timestamptz,sequence bigint,event_kind text,target_name text,event_detail text,caption text,attachment jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT pg_catalog.has_function_privilege('authenticated',
    'public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint)','EXECUTE') THEN
   RAISE EXCEPTION 'Attachment timeline unavailable.' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT m.*,a.caption,CASE WHEN a.attachment_id IS NULL THEN NULL
   ELSE workforce_chat_private.attachment_json(a) END
 FROM public.list_workforce_chat_timeline_v1(p_conversation_id,p_membership_id,p_limit,p_before_sequence) m
 LEFT JOIN public.workforce_chat_attachments a ON m.event_kind IS NULL AND a.message_id=m.message_id AND a.state='committed'
 ORDER BY m.sequence DESC;
END; $$;

CREATE FUNCTION public.list_pending_workforce_attachments_v1(p_conversation_id uuid)
RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE v_period uuid;
BEGIN
 SELECT membership_id INTO v_period FROM workforce_chat_private.current_period(p_conversation_id);
 IF NOT FOUND THEN RAISE EXCEPTION 'Attachment unavailable.' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT workforce_chat_private.attachment_json(a) FROM public.workforce_chat_attachments a
 WHERE a.conversation_id=p_conversation_id AND a.sender_id=auth.uid() AND a.membership_id=v_period
   AND workforce_chat_private.attachment_writes_enabled(a.conversation_id,a.archive_sequence)
   AND a.expires_at>pg_catalog.clock_timestamp() AND a.state IN ('pending','validating','validated','rejected')
 ORDER BY a.created_at DESC LIMIT 8;
END; $$;

CREATE FUNCTION public.finish_workforce_attachment_validation_v1(p_attachment_id uuid,p_validation_token uuid,
 p_verdict text,p_sha256 text,p_mime_type text,p_size_bytes bigint,p_validator_version text)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.workforce_chat_attachments; v_group uuid;
BEGIN
 SELECT x.conversation_id INTO v_group FROM public.workforce_chat_attachments x WHERE x.attachment_id=p_attachment_id;
 PERFORM g.conversation_id FROM public.workforce_chat_groups g WHERE g.conversation_id=v_group FOR NO KEY UPDATE NOWAIT;
 SELECT x.* INTO a FROM public.workforce_chat_attachments x WHERE x.attachment_id=p_attachment_id FOR UPDATE NOWAIT;
 IF NOT FOUND OR NOT workforce_chat_private.attachment_writes_enabled(a.conversation_id,a.archive_sequence)
   OR NOT EXISTS (SELECT FROM public.workforce_chat_members m JOIN public.users u USING (user_id)
     JOIN public.workforce_chat_groups g ON g.conversation_id=m.conversation_id
     WHERE m.membership_id=a.membership_id AND m.removed_at IS NULL AND u.status::text='active'
     AND workforce_chat_private.company_open(g.company_id)
     AND CASE WHEN u.user_id=g.created_by THEN u.role::text='employer' AND EXISTS (
       SELECT FROM public.company_memberships cm WHERE cm.user_id=u.user_id AND cm.company_id=g.company_id
         AND cm.member_role::text IN ('owner','employer') AND (NOT (to_jsonb(cm) ? 'membership_status')
           OR to_jsonb(cm)->>'membership_status'='active'))
       ELSE u.role::text='job_seeker' END) OR a.state<>'validating' OR a.validation_token IS DISTINCT FROM p_validation_token
   OR a.validation_lease_until<=pg_catalog.clock_timestamp() OR a.expires_at<=pg_catalog.clock_timestamp() THEN
   RAISE EXCEPTION 'Stale validation.' USING ERRCODE='55000'; END IF;
 IF p_verdict NOT IN ('validated','rejected') OR p_verdict IS NULL OR p_sha256 IS NULL
   OR p_sha256!~'^[0-9a-f]{64}$' OR p_validator_version IS NULL
   OR pg_catalog.char_length(p_validator_version) NOT BETWEEN 1 AND 200
   OR p_mime_type IS DISTINCT FROM a.mime_type OR p_size_bytes IS DISTINCT FROM a.size_bytes
   OR (p_verdict='validated' AND (p_sha256 IS DISTINCT FROM a.expected_sha256 OR p_validator_version IS DISTINCT FROM 'basic-type-validation-no-antivirus-v1'))
   OR (a.sha256 IS NOT NULL AND a.sha256 IS DISTINCT FROM p_sha256) THEN
   RAISE EXCEPTION 'Invalid validation receipt.' USING ERRCODE='22023'; END IF;
 UPDATE public.workforce_chat_attachments SET state=p_verdict,sha256=p_sha256,
   validated_at=pg_catalog.clock_timestamp(),validator_version=p_validator_version,
   validation_token=NULL,validation_lease_until=NULL WHERE attachment_id=p_attachment_id;
END; $$;

CREATE FUNCTION public.claim_expired_workforce_attachments_v1()
RETURNS SETOF jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 RETURN QUERY WITH candidates AS (SELECT a.attachment_id FROM public.workforce_chat_attachments a
   WHERE NOT a.cleanup_done AND a.expires_at<pg_catalog.clock_timestamp()
     AND COALESCE(a.validation_lease_until,'-infinity'::timestamptz)<pg_catalog.clock_timestamp()
     AND COALESCE(a.upload_lease_until,'-infinity'::timestamptz)<pg_catalog.clock_timestamp()
   ORDER BY a.expires_at LIMIT 50 FOR UPDATE SKIP LOCKED), expired AS (
   UPDATE public.workforce_chat_attachments a SET state=CASE WHEN a.state='committed' THEN 'committed' ELSE 'expired' END,
     validation_token=NULL,validation_lease_until=NULL
   FROM candidates c WHERE a.attachment_id=c.attachment_id RETURNING a.*)
 SELECT pg_catalog.jsonb_build_object('attachment_id',e.attachment_id,'storage_path',e.storage_path,
   'size_bytes',e.size_bytes,'chunks_only',e.state='committed') FROM expired e;
END; $$;
CREATE FUNCTION public.complete_workforce_attachment_cleanup_v1(p_attachment_id uuid)
RETURNS void LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
 UPDATE public.workforce_chat_attachments SET cleanup_done=true WHERE attachment_id=p_attachment_id AND state IN ('expired','committed');
$$;

REVOKE ALL ON FUNCTION public.get_workforce_attachment_v1(uuid),
 public.reserve_workforce_attachment_v1(uuid,uuid,uuid,text,text,bigint,text,text),
 public.prepare_workforce_attachment_validation_v1(uuid),public.prepare_workforce_attachment_upload_v1(uuid),
 public.send_workforce_attachment_v1(uuid),public.list_workforce_chat_attachments_timeline_v1(uuid,uuid,integer,bigint),
 public.list_pending_workforce_attachments_v1(uuid),
 public.finish_workforce_attachment_validation_v1(uuid,uuid,text,text,text,bigint,text),
 public.claim_expired_workforce_attachments_v1(),public.complete_workforce_attachment_cleanup_v1(uuid)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_workforce_attachment_v1(uuid),
 public.reserve_workforce_attachment_v1(uuid,uuid,uuid,text,text,bigint,text,text),
 public.prepare_workforce_attachment_validation_v1(uuid),public.prepare_workforce_attachment_upload_v1(uuid),
 public.send_workforce_attachment_v1(uuid),public.list_workforce_chat_attachments_timeline_v1(uuid,uuid,integer,bigint),
 public.list_pending_workforce_attachments_v1(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.finish_workforce_attachment_validation_v1(uuid,uuid,text,text,text,bigint,text),
 public.claim_expired_workforce_attachments_v1(),public.complete_workforce_attachment_cleanup_v1(uuid) TO service_role;
COMMIT;
