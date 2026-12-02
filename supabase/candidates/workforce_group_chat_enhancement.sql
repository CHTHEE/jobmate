-- Separate guarded enhancement for the already installed workforce chat.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $review$
BEGIN
  IF current_user <> 'postgres'
    OR current_setting('jobmate.workforce_chat_enhancement_reviewed', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'Workforce enhancement requires database-owner review.';
  END IF;
  IF pg_catalog.to_regprocedure('public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid)') IS NULL
    OR pg_catalog.to_regprocedure('workforce_chat_private.current_period(uuid)') IS NULL
    OR pg_catalog.to_regprocedure('workforce_chat_private.can_read_message(uuid,bigint)') IS NULL
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication
      WHERE pubname = 'supabase_realtime' AND NOT puballtables AND pubinsert)
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'workforce_chat_messages')
    OR NOT pg_catalog.has_table_privilege('authenticated', 'public.workforce_chat_messages', 'SELECT')
    OR pg_catalog.has_table_privilege('authenticated', 'public.workforce_chat_groups', 'SELECT,INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('authenticated', 'public.workforce_chat_members', 'SELECT,INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('authenticated', 'public.workforce_chat_messages', 'INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('anon', 'public.workforce_chat_groups', 'SELECT,INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('anon', 'public.workforce_chat_members', 'SELECT,INSERT,UPDATE,DELETE')
    OR pg_catalog.has_table_privilege('anon', 'public.workforce_chat_messages', 'SELECT,INSERT,UPDATE,DELETE')
    OR EXISTS (SELECT FROM pg_catalog.pg_trigger WHERE NOT tgisinternal AND tgrelid IN (
      'public.workforce_chat_groups'::regclass, 'public.workforce_chat_members'::regclass,
      'public.workforce_chat_messages'::regclass))
    OR pg_catalog.to_regclass('storage.buckets') IS NULL
    OR pg_catalog.to_regclass('storage.objects') IS NULL THEN
    RAISE EXCEPTION 'Workforce enhancement requires the reviewed enabled baseline.';
  END IF;
END;
$review$;

ALTER TABLE public.workforce_chat_groups
  ADD COLUMN creation_name text CHECK (pg_catalog.char_length(creation_name) BETWEEN 1 AND 80),
  ADD COLUMN description text CHECK (pg_catalog.char_length(description) BETWEEN 1 AND 500),
  ADD COLUMN archived_at timestamptz,
  ADD COLUMN settings_revision bigint NOT NULL DEFAULT 0 CHECK (settings_revision >= 0);

-- One bounded current image per group. No public URL or caller-supplied path.
CREATE TABLE public.workforce_chat_group_photos (
  conversation_id uuid PRIMARY KEY REFERENCES public.workforce_chat_groups(conversation_id),
  photo_id uuid NOT NULL UNIQUE DEFAULT pg_catalog.gen_random_uuid(),
  png bytea NOT NULL CHECK (pg_catalog.octet_length(png) BETWEEN 57 AND 327680)
);
CREATE TABLE public.workforce_chat_group_requests (
  conversation_id uuid NOT NULL REFERENCES public.workforce_chat_groups(conversation_id),
  request_id uuid NOT NULL,
  payload_hash bytea NOT NULL CHECK (pg_catalog.octet_length(payload_hash) = 32),
  PRIMARY KEY (conversation_id,request_id)
);
ALTER TABLE public.workforce_chat_group_photos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workforce_chat_group_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workforce_chat_group_photos, public.workforce_chat_group_requests
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE public.workforce_chat_events (
  event_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.workforce_chat_groups(conversation_id),
  sequence bigint NOT NULL CHECK (sequence > 0),
  sent_at timestamptz NOT NULL,
  event_kind text NOT NULL CHECK (event_kind IN ('created','added','removed','rejoined','renamed',
    'description_updated','description_removed','photo_updated','photo_removed','archived','restored')),
  actor_id uuid NOT NULL,
  actor_name text NOT NULL CHECK (actor_name <> ''),
  target_id uuid,
  target_name text,
  target_membership_id uuid,
  detail text,
  CHECK ((event_kind NOT IN ('added','removed','rejoined') AND target_id IS NULL AND target_name IS NULL AND target_membership_id IS NULL)
    OR (event_kind IN ('added','removed','rejoined') AND target_id IS NOT NULL AND target_name IS NOT NULL AND target_membership_id IS NOT NULL)),
  CHECK ((event_kind = 'renamed' AND detail IS NOT NULL AND pg_catalog.char_length(detail) BETWEEN 1 AND 80)
    OR (event_kind <> 'renamed' AND detail IS NULL)),
  UNIQUE (conversation_id, sequence),
  FOREIGN KEY (target_membership_id, conversation_id, target_id)
    REFERENCES public.workforce_chat_members(membership_id, conversation_id, user_id)
    DEFERRABLE INITIALLY DEFERRED
);
CREATE UNIQUE INDEX workforce_chat_one_membership_event
  ON public.workforce_chat_events(conversation_id,target_membership_id,event_kind)
  WHERE target_membership_id IS NOT NULL;
CREATE UNIQUE INDEX workforce_chat_one_created_event
  ON public.workforce_chat_events(conversation_id) WHERE event_kind = 'created';

ALTER TABLE public.workforce_chat_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workforce_chat_events FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.workforce_chat_events TO authenticated;
CREATE POLICY workforce_chat_event_period_select ON public.workforce_chat_events
  FOR SELECT TO authenticated
  USING (pg_catalog.has_table_privilege('authenticated', 'public.workforce_chat_messages', 'SELECT')
    AND workforce_chat_private.can_read_message(conversation_id, sequence));

-- The existing RPCs serialize membership writes and sends on this same group.
-- The table stays separate so existing notification and read-count queries
-- continue to consider ordinary messages only.
CREATE FUNCTION workforce_chat_private.append_event(
  p_group uuid, p_kind text, p_target uuid, p_period uuid, p_detail text DEFAULT NULL
) RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE g public.workforce_chat_groups; v_actor text; v_target text;
BEGIN
  SELECT x.* INTO STRICT g FROM public.workforce_chat_groups x
    WHERE x.conversation_id = p_group FOR NO KEY UPDATE NOWAIT;
  IF auth.uid() IS DISTINCT FROM g.created_by
    OR NOT workforce_chat_private.manager_authorized(g.company_id)
    OR NOT workforce_chat_private.company_open(g.company_id) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT COALESCE(NULLIF(pg_catalog.btrim(u.name::text), ''), 'Group employer') INTO STRICT v_actor
    FROM public.users u WHERE u.user_id = auth.uid();
  IF p_target IS NOT NULL THEN
    SELECT COALESCE(NULLIF(pg_catalog.btrim(u.name::text), ''), 'Worker') INTO STRICT v_target
      FROM public.users u WHERE u.user_id = p_target;
  END IF;
  UPDATE public.workforce_chat_groups x
    SET last_sequence = x.last_sequence + 1,
        last_message_at = GREATEST(pg_catalog.clock_timestamp(), x.created_at, x.last_message_at)
    WHERE x.conversation_id = p_group RETURNING x.* INTO g;
  INSERT INTO public.workforce_chat_events
    (conversation_id, sequence, sent_at, event_kind, actor_id, actor_name, target_id, target_name, target_membership_id, detail)
    VALUES (p_group, g.last_sequence, g.last_message_at, p_kind, auth.uid(), v_actor, p_target, v_target, p_period, p_detail);
  RETURN g.last_sequence;
END;
$$;

CREATE FUNCTION workforce_chat_private.on_group_created()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM workforce_chat_private.append_event(NEW.conversation_id, 'created', NULL, NULL);
  RETURN NEW;
END;
$$;

CREATE FUNCTION workforce_chat_private.on_member_added()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_kind text;
BEGIN
  IF EXISTS (SELECT 1 FROM public.workforce_chat_groups g
    WHERE g.conversation_id = NEW.conversation_id AND g.created_by = NEW.user_id) THEN
    RETURN NEW;
  END IF;
  v_kind := CASE WHEN EXISTS (SELECT 1 FROM public.workforce_chat_members m
    WHERE m.conversation_id = NEW.conversation_id AND m.user_id = NEW.user_id AND m.removed_at IS NOT NULL)
    THEN 'rejoined' ELSE 'added' END;
  NEW.first_sequence := workforce_chat_private.append_event(
    NEW.conversation_id, v_kind, NEW.user_id, NEW.membership_id);
  NEW.last_read_sequence := NEW.first_sequence - 1;
  RETURN NEW;
END;
$$;

CREATE FUNCTION workforce_chat_private.on_member_removed()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM workforce_chat_private.append_event(NEW.conversation_id, 'removed', NEW.user_id, NEW.membership_id);
  RETURN NEW;
END;
$$;

CREATE TRIGGER workforce_chat_event_created AFTER INSERT ON public.workforce_chat_groups
  FOR EACH ROW EXECUTE FUNCTION workforce_chat_private.on_group_created();
CREATE TRIGGER workforce_chat_event_added BEFORE INSERT ON public.workforce_chat_members
  FOR EACH ROW EXECUTE FUNCTION workforce_chat_private.on_member_added();
CREATE TRIGGER workforce_chat_event_removed AFTER UPDATE OF removed_at ON public.workforce_chat_members
  FOR EACH ROW WHEN (OLD.removed_at IS NULL AND NEW.removed_at IS NOT NULL)
  EXECUTE FUNCTION workforce_chat_private.on_member_removed();

-- Existing mutation RPCs already hold this row lock. Its independent guard
-- protects legacy clients while still allowing immutable send replays and reads.
CREATE FUNCTION workforce_chat_private.require_group_writable(p_group uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_archived timestamptz;
BEGIN
  SELECT g.archived_at INTO STRICT v_archived FROM public.workforce_chat_groups g
    WHERE g.conversation_id = p_group FOR NO KEY UPDATE NOWAIT;
  IF v_archived IS NOT NULL THEN
    RAISE EXCEPTION 'Archived workforce groups are read-only.' USING ERRCODE = '55000';
  END IF;
END;
$$;

CREATE FUNCTION workforce_chat_private.on_group_message()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM workforce_chat_private.require_group_writable(NEW.conversation_id);
  RETURN NEW;
END;
$$;
CREATE TRIGGER workforce_chat_archive_message_guard BEFORE INSERT ON public.workforce_chat_messages
  FOR EACH ROW EXECUTE FUNCTION workforce_chat_private.on_group_message();
CREATE TRIGGER workforce_chat_archive_add_guard BEFORE INSERT ON public.workforce_chat_members
  FOR EACH ROW EXECUTE FUNCTION workforce_chat_private.on_group_message();
CREATE TRIGGER workforce_chat_archive_remove_guard BEFORE UPDATE OF removed_at ON public.workforce_chat_members
  FOR EACH ROW WHEN (OLD.removed_at IS NULL AND NEW.removed_at IS NOT NULL)
  EXECUTE FUNCTION workforce_chat_private.on_group_message();

CREATE FUNCTION workforce_chat_private.assert_group_info_access(p_group uuid)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT pg_catalog.has_function_privilege('authenticated',
    'public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid)', 'EXECUTE')
    OR NOT EXISTS (SELECT FROM workforce_chat_private.current_period(p_group)) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.get_workforce_chat_group_info_v1(p_conversation_id uuid)
RETURNS TABLE (conversation_id uuid, group_name text, description text, company_name text,
  creator_name text, created_at timestamptz, member_count bigint, archived boolean,
  can_manage boolean, settings_revision bigint, photo_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM workforce_chat_private.assert_group_info_access(p_conversation_id);
  RETURN QUERY
  SELECT g.conversation_id, g.group_name, g.description, c.company_name::text,
    COALESCE(NULLIF(pg_catalog.btrim(u.name::text), ''), 'Group employer'),
    g.created_at, (SELECT pg_catalog.count(*) FROM public.workforce_chat_members m
      WHERE m.conversation_id = g.conversation_id AND m.removed_at IS NULL),
    g.archived_at IS NOT NULL, g.created_by = auth.uid(), g.settings_revision, p.photo_id
  FROM public.workforce_chat_groups g JOIN public.companies c USING (company_id)
  JOIN public.users u ON u.user_id = g.created_by
  LEFT JOIN public.workforce_chat_group_photos p USING (conversation_id)
  WHERE g.conversation_id = p_conversation_id;
END;
$$;

CREATE FUNCTION public.get_workforce_chat_group_photo_v1(p_conversation_id uuid, p_photo_id uuid)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_png bytea;
BEGIN
  PERFORM workforce_chat_private.assert_group_info_access(p_conversation_id);
  SELECT png INTO v_png FROM public.workforce_chat_group_photos
    WHERE conversation_id = p_conversation_id AND photo_id = p_photo_id;
  RETURN pg_catalog.replace(pg_catalog.encode(v_png, 'base64'), E'\n', '');
END;
$$;

CREATE FUNCTION workforce_chat_private.png_uint(p_png bytea, p_at integer)
RETURNS bigint LANGUAGE sql IMMUTABLE STRICT SET search_path = '' AS $$
  SELECT (pg_catalog.get_byte(p_png,p_at)::bigint << 24)
    + (pg_catalog.get_byte(p_png,p_at+1) << 16)
    + (pg_catalog.get_byte(p_png,p_at+2) << 8)
    + pg_catalog.get_byte(p_png,p_at+3);
$$;

CREATE FUNCTION workforce_chat_private.png_crc(
  p_png bytea, p_at integer, p_count integer, p_lookup bigint[]
) RETURNS bigint LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = '' AS $$
DECLARE v_crc bigint := 4294967295; v_index integer;
BEGIN
  FOR v_index IN p_at..p_at+p_count-1 LOOP
    v_crc := (v_crc >> 8) # p_lookup[1 + ((v_crc # pg_catalog.get_byte(p_png,v_index)) & 255)::integer];
  END LOOP;
  RETURN v_crc # 4294967295;
END;
$$;

-- Accept only bounded, 8-bit, noninterlaced RGB/RGBA PNG thumbnails with
-- an IHDR, contiguous image data and an IEND. The UI decodes and re-encodes
-- source images. Ancillary metadata and animation chunks are not stored.
CREATE FUNCTION workforce_chat_private.validate_group_png(p_data text)
RETURNS bytea LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE v_png bytea; v_end integer; v_at integer := 33;
  v_len bigint; v_type bytea; v_idat boolean := false; v_chunks integer := 0;
  v_lookup bigint[] := '{}'; v_value bigint; v_index integer; v_bit integer;
BEGIN
  IF p_data IS NULL OR pg_catalog.length(p_data) NOT BETWEEN 76 AND 436908
    OR p_data !~ '^[A-Za-z0-9+/]+={0,2}$' THEN
    RAISE EXCEPTION 'Choose a valid group photo.' USING ERRCODE = '22023';
  END IF;
  v_png := pg_catalog.decode(p_data, 'base64');
  v_end := pg_catalog.octet_length(v_png);
  IF v_end NOT BETWEEN 57 AND 327680 OR
    substring(v_png from 1 for 16) <> pg_catalog.decode('89504e470d0a1a0a0000000d49484452','hex') THEN
    RAISE EXCEPTION 'Choose a valid group photo.' USING ERRCODE = '22023';
  END IF;
  IF workforce_chat_private.png_uint(v_png,16) NOT BETWEEN 1 AND 256 OR
    workforce_chat_private.png_uint(v_png,20) NOT BETWEEN 1 AND 256 OR
    pg_catalog.get_byte(v_png,24) <> 8 OR pg_catalog.get_byte(v_png,25) NOT IN (2,6) OR
    substring(v_png from 27 for 3) <> pg_catalog.decode('000000','hex') THEN
    RAISE EXCEPTION 'Choose a valid group photo.' USING ERRCODE = '22023';
  END IF;
  FOR v_index IN 0..255 LOOP
    v_value := v_index;
    FOR v_bit IN 1..8 LOOP
      v_value := (v_value >> 1) # CASE WHEN (v_value & 1) = 1 THEN 3988292384 ELSE 0 END;
    END LOOP;
    v_lookup := pg_catalog.array_append(v_lookup,v_value);
  END LOOP;
  IF workforce_chat_private.png_crc(v_png,12,17,v_lookup) <> workforce_chat_private.png_uint(v_png,29) THEN
    RAISE EXCEPTION 'Choose a valid group photo.' USING ERRCODE = '22023';
  END IF;
  WHILE v_at <= v_end - 12 AND v_chunks < 1024 LOOP
    v_chunks := v_chunks + 1;
    v_len := workforce_chat_private.png_uint(v_png,v_at);
    EXIT WHEN v_len > v_end - v_at - 12;
    EXIT WHEN workforce_chat_private.png_crc(v_png,v_at+4,v_len::integer+4,v_lookup)
      <> workforce_chat_private.png_uint(v_png,v_at+v_len::integer+8);
    v_type := substring(v_png from v_at+5 for 4);
    IF v_type = pg_catalog.decode('49444154','hex') AND v_len > 0 THEN
      IF NOT v_idat AND (v_len < 2 OR pg_catalog.get_byte(v_png,v_at+8) NOT IN (8,24,40,56,72,88,104,120)
        OR pg_catalog.get_byte(v_png,v_at+9) & 32 <> 0
        OR (pg_catalog.get_byte(v_png,v_at+8)*256+pg_catalog.get_byte(v_png,v_at+9)) % 31 <> 0) THEN
        EXIT;
      END IF;
      v_idat := true;
    ELSIF v_type = pg_catalog.decode('49454e44','hex') AND v_len = 0 AND v_idat AND v_at + 12 = v_end THEN
      RETURN v_png;
    ELSE
      EXIT;
    END IF;
    v_at := v_at + v_len::integer + 12;
  END LOOP;
  RAISE EXCEPTION 'Choose a valid group photo.' USING ERRCODE = '22023';
END;
$$;

CREATE FUNCTION public.update_workforce_chat_group_v1(
  p_conversation_id uuid, p_request_id uuid, p_expected_revision bigint, p_name text,
  p_description text, p_photo_action text, p_photo_png text, p_archive boolean
) RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  g public.workforce_chat_groups := workforce_chat_private.lock_group(p_conversation_id,NULL,true);
  v_name text := workforce_chat_private.trim_text(p_name);
  v_description text := NULLIF(workforce_chat_private.trim_text(p_description),'');
  v_png bytea; v_hash bytea; v_previous bytea;
  v_photo_changed boolean := false;
BEGIN
  PERFORM workforce_chat_private.assert_group_info_access(p_conversation_id);
  IF p_request_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision < 0 OR
    p_photo_action IS NULL OR p_photo_action NOT IN ('keep','replace','remove') OR
    (p_photo_action = 'replace') <> (p_photo_png IS NOT NULL) OR
    (p_archive IS NOT NULL AND (p_name IS NOT NULL OR p_description IS NOT NULL OR p_photo_action <> 'keep')) OR
    (p_archive IS NULL AND (v_name IS NULL OR pg_catalog.char_length(v_name) NOT BETWEEN 1 AND 80
      OR pg_catalog.char_length(v_description) > 500)) THEN
    RAISE EXCEPTION 'Invalid group settings.' USING ERRCODE = '22023';
  END IF;
  IF p_photo_action = 'replace' THEN
    v_png := workforce_chat_private.validate_group_png(p_photo_png);
  END IF;
  v_hash := pg_catalog.sha256(pg_catalog.convert_to(pg_catalog.jsonb_build_array(
    p_expected_revision,v_name,v_description,p_photo_action,
    pg_catalog.encode(pg_catalog.sha256(v_png),'hex'),p_archive)::text,'UTF8'));
  SELECT payload_hash INTO v_previous FROM public.workforce_chat_group_requests
    WHERE conversation_id = p_conversation_id AND request_id = p_request_id;
  IF FOUND THEN
    IF v_previous <> v_hash THEN RAISE EXCEPTION 'Group settings request conflict.' USING ERRCODE = '22023'; END IF;
    RETURN true;
  END IF;
  IF p_expected_revision <> g.settings_revision THEN
    RAISE EXCEPTION 'Group settings have changed.' USING ERRCODE = '40001';
  END IF;
  IF p_archive IS NOT NULL THEN
    IF (g.archived_at IS NOT NULL) <> p_archive THEN
      UPDATE public.workforce_chat_groups SET archived_at = CASE WHEN p_archive THEN pg_catalog.clock_timestamp() END,
        settings_revision = g.settings_revision + 1 WHERE conversation_id = p_conversation_id;
      PERFORM workforce_chat_private.append_event(p_conversation_id,
        CASE WHEN p_archive THEN 'archived' ELSE 'restored' END,NULL,NULL);
    END IF;
  ELSE
    PERFORM workforce_chat_private.require_group_writable(p_conversation_id);
    IF p_photo_action = 'replace' THEN
      INSERT INTO public.workforce_chat_group_photos AS p (conversation_id,png) VALUES (p_conversation_id,v_png)
        ON CONFLICT (conversation_id) DO UPDATE SET png = excluded.png, photo_id = pg_catalog.gen_random_uuid()
        WHERE p.png IS DISTINCT FROM excluded.png;
      v_photo_changed := FOUND;
    ELSIF p_photo_action = 'remove' THEN
      DELETE FROM public.workforce_chat_group_photos WHERE conversation_id = p_conversation_id;
      v_photo_changed := FOUND;
    END IF;
    IF g.group_name IS DISTINCT FROM v_name OR g.description IS DISTINCT FROM v_description OR v_photo_changed THEN
      UPDATE public.workforce_chat_groups SET group_name = v_name, description = v_description,
        creation_name = CASE WHEN g.group_name IS DISTINCT FROM v_name
          THEN COALESCE(g.creation_name,g.group_name) ELSE g.creation_name END,
        settings_revision = g.settings_revision + 1 WHERE conversation_id = p_conversation_id;
      IF g.group_name IS DISTINCT FROM v_name THEN
        PERFORM workforce_chat_private.append_event(p_conversation_id,'renamed',NULL,NULL,v_name);
      END IF;
      IF g.description IS DISTINCT FROM v_description THEN
        PERFORM workforce_chat_private.append_event(p_conversation_id,
          CASE WHEN v_description IS NULL THEN 'description_removed' ELSE 'description_updated' END,NULL,NULL);
      END IF;
      IF v_photo_changed THEN
        PERFORM workforce_chat_private.append_event(p_conversation_id,
          CASE WHEN p_photo_action = 'remove' THEN 'photo_removed' ELSE 'photo_updated' END,NULL,NULL);
      END IF;
    END IF;
  END IF;
  INSERT INTO public.workforce_chat_group_requests VALUES (p_conversation_id,p_request_id,v_hash);
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION workforce_chat_private.assert_group_info_access(uuid),
  workforce_chat_private.png_uint(bytea,integer),
  workforce_chat_private.png_crc(bytea,integer,integer,bigint[]), workforce_chat_private.validate_group_png(text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_workforce_chat_group_info_v1(uuid),
  public.get_workforce_chat_group_photo_v1(uuid,uuid),
  public.update_workforce_chat_group_v1(uuid,uuid,bigint,text,text,text,text,boolean)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_workforce_chat_group_info_v1(uuid),
  public.get_workforce_chat_group_photo_v1(uuid,uuid),
  public.update_workforce_chat_group_v1(uuid,uuid,bigint,text,text,text,text,boolean)
  TO authenticated;

CREATE FUNCTION public.list_workforce_chat_timeline_v1(
  p_conversation_id uuid, p_membership_id uuid, p_limit integer, p_before_sequence bigint
)
RETURNS TABLE (message_id uuid, conversation_id uuid, sender_id uuid, sender_name text,
  body text, sent_at timestamptz, sequence bigint, event_kind text, target_name text, event_detail text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_floor bigint;
BEGIN
  IF NOT pg_catalog.has_function_privilege('authenticated',
    'public.list_workforce_chat_messages(uuid,uuid,integer,bigint)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT m.first_sequence INTO v_floor FROM workforce_chat_private.current_period(p_conversation_id) m
    WHERE m.membership_id = p_membership_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501'; END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_before_sequence < 1 THEN
    RAISE EXCEPTION 'Invalid workforce history page.' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY SELECT t.* FROM (
    (SELECT x.* , NULL::text, NULL::text, NULL::text FROM public.list_workforce_chat_messages(
      p_conversation_id, p_membership_id, p_limit, p_before_sequence) x)
    UNION ALL
    (SELECT e.event_id, e.conversation_id, e.actor_id, e.actor_name, NULL::text,
      e.sent_at, e.sequence, e.event_kind, e.target_name, e.detail
      FROM public.workforce_chat_events e WHERE e.conversation_id = p_conversation_id
        AND e.sequence >= v_floor AND (p_before_sequence IS NULL OR e.sequence < p_before_sequence)
      ORDER BY e.sequence DESC LIMIT p_limit)
  ) t ORDER BY t.sequence DESC LIMIT p_limit;
END;
$$;

CREATE FUNCTION workforce_chat_private.projection_company(p_conversation_id uuid)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_company uuid;
BEGIN
  IF p_conversation_id IS NULL THEN RETURN workforce_chat_private.manager_company(); END IF;
  SELECT g.company_id INTO v_company FROM public.workforce_chat_groups g
    CROSS JOIN LATERAL workforce_chat_private.current_period(g.conversation_id) own
    WHERE g.conversation_id = p_conversation_id AND g.created_by = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501'; END IF;
  RETURN v_company;
END;
$$;

CREATE FUNCTION workforce_chat_private.project_worker_jobs(p_company uuid, p_user uuid)
RETURNS TABLE (title text, employment_type text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT DISTINCT pg_catalog.btrim(j.title::text), j.employment_type::text
  FROM public.job_applications a JOIN public.job_postings j ON j.job_id = a.job_id
  WHERE a.applicant_id = p_user AND a.status::text = 'hired' AND j.company_id = p_company
    AND j.employment_type::text IN ('part_time','full_time')
    AND NULLIF(pg_catalog.btrim(j.title::text), '') IS NOT NULL;
$$;

-- Return only an owned object path in the existing public avatar bucket.
-- Flutter reconstructs the URL for its configured project and never sends an
-- external profile URL to the client. Absent or unverified objects fall back.
CREATE FUNCTION workforce_chat_private.project_worker_avatar(p_user uuid, p_url text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT o.name FROM storage.objects o JOIN storage.buckets b ON b.id = o.bucket_id
  WHERE b.id = 'jobmate-avatars' AND b.public AND o.owner_id = p_user::text
    AND o.name = substring(p_url from
      ('^https?://[^/?#]+/storage/v1/object/public/jobmate-avatars/(' || p_user::text || '/[0-9]{1,20}\.(jpg|png|webp))$'));
$$;

CREATE FUNCTION public.list_workforce_chat_eligible_workers_v1(
  p_after_user_id uuid, p_limit integer, p_conversation_id uuid, p_search text
)
RETURNS TABLE (user_id uuid, display_name text, avatar_path text, jobs jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_company uuid;
  v_search text := pg_catalog.lower(pg_catalog.btrim(COALESCE(p_search, '')));
BEGIN
  IF NOT pg_catalog.has_function_privilege('authenticated',
    'public.list_workforce_chat_eligible_workers(uuid,integer,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  v_company := workforce_chat_private.projection_company(p_conversation_id);
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR pg_catalog.char_length(v_search) > 120 THEN
    RAISE EXCEPTION 'Invalid worker page.' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  SELECT p.user_id, p.display_name, workforce_chat_private.project_worker_avatar(p.user_id, u.profile_image_url::text),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_jsonb(j) ORDER BY j.title, j.employment_type)
      FROM workforce_chat_private.project_worker_jobs(v_company, p.user_id) j), '[]'::jsonb)
  FROM (
    SELECT w.* FROM workforce_chat_private.eligible_workers(v_company) w
    WHERE (p_after_user_id IS NULL OR w.user_id > p_after_user_id)
      AND NOT EXISTS (SELECT 1 FROM public.workforce_chat_members m
        WHERE m.conversation_id = p_conversation_id AND m.user_id = w.user_id AND m.removed_at IS NULL)
      AND (v_search = '' OR pg_catalog.strpos(pg_catalog.lower(w.display_name), v_search) > 0
        OR EXISTS (SELECT 1 FROM workforce_chat_private.project_worker_jobs(v_company, w.user_id) j
          WHERE pg_catalog.strpos(pg_catalog.lower(j.title), v_search) > 0))
    ORDER BY w.user_id LIMIT p_limit
  ) p JOIN public.users u ON u.user_id = p.user_id ORDER BY p.user_id;
END;
$$;

CREATE FUNCTION public.list_workforce_chat_members_v1(p_conversation_id uuid)
RETURNS TABLE (user_id uuid, display_name text, membership_id uuid, avatar_path text, jobs jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_company uuid;
BEGIN
  IF p_conversation_id IS NULL OR NOT pg_catalog.has_function_privilege('authenticated',
    'public.list_workforce_chat_members(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  v_company := workforce_chat_private.projection_company(p_conversation_id);
  RETURN QUERY SELECT m.user_id, m.display_name, m.membership_id,
    workforce_chat_private.project_worker_avatar(m.user_id, u.profile_image_url::text),
    CASE WHEN u.role::text = 'job_seeker' AND u.status::text = 'active' THEN
      COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_jsonb(j) ORDER BY j.title, j.employment_type)
        FROM workforce_chat_private.project_worker_jobs(v_company, m.user_id) j), '[]'::jsonb)
      ELSE '[]'::jsonb END
  FROM public.list_workforce_chat_members(p_conversation_id) m JOIN public.users u ON u.user_id = m.user_id
  ORDER BY (m.user_id = auth.uid()) DESC, m.display_name, m.user_id;
END;
$$;

REVOKE ALL ON FUNCTION workforce_chat_private.append_event(uuid,text,uuid,uuid,text),
  workforce_chat_private.require_group_writable(uuid), workforce_chat_private.on_group_message(),
  workforce_chat_private.on_group_created(), workforce_chat_private.on_member_added(),
  workforce_chat_private.on_member_removed(), workforce_chat_private.projection_company(uuid),
  workforce_chat_private.project_worker_jobs(uuid,uuid), workforce_chat_private.project_worker_avatar(uuid,text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint),
  public.list_workforce_chat_eligible_workers_v1(uuid,integer,uuid,text), public.list_workforce_chat_members_v1(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_workforce_chat_timeline_v1(uuid,uuid,integer,bigint),
  public.list_workforce_chat_eligible_workers_v1(uuid,integer,uuid,text), public.list_workforce_chat_members_v1(uuid)
  TO authenticated;

ALTER PUBLICATION supabase_realtime ADD TABLE public.workforce_chat_events;

-- A filter is applied before pagination. The legacy inbox continues to list
-- both states and its most recent ordinary message.
CREATE FUNCTION workforce_chat_private.list_group_inbox(
  p_limit integer, p_before_activity_at timestamptz, p_before_conversation_id uuid,
  p_conversation_id uuid, p_archived boolean
)
RETURNS TABLE (conversation_id uuid, group_name text, company_name text, membership_id uuid,
  created_at timestamptz, activity_at timestamptz, last_message_preview text, last_message_at timestamptz,
  last_sequence bigint, unread_count bigint, can_send boolean, read_only_reason text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.users u WHERE u.user_id = auth.uid()
    AND u.status::text = 'active' AND u.role::text IN ('employer','job_seeker')) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
    OR (p_before_activity_at IS NULL) <> (p_before_conversation_id IS NULL) THEN
    RAISE EXCEPTION 'Invalid workforce conversation page.' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  SELECT g.conversation_id, g.group_name, c.company_name::text, m.membership_id,
    m.joined_at, activity.at, pg_catalog.left(last_message.body, 160), last_message.sent_at,
    COALESCE(last_message.sequence, 0),
    (SELECT pg_catalog.count(*) FROM public.workforce_chat_messages x
      WHERE x.conversation_id = g.conversation_id AND x.sequence > m.last_read_sequence
        AND x.sequence >= m.first_sequence AND x.sender_id <> auth.uid()), g.archived_at IS NULL,
    CASE WHEN g.archived_at IS NOT NULL THEN 'group_archived'::text END
  FROM public.workforce_chat_members candidate
  JOIN public.workforce_chat_groups g USING (conversation_id)
  JOIN public.companies c ON c.company_id = g.company_id
  CROSS JOIN LATERAL workforce_chat_private.current_period(g.conversation_id) m
  LEFT JOIN LATERAL (
    SELECT x.body, x.sent_at, x.sequence FROM public.workforce_chat_messages x
    WHERE x.conversation_id = g.conversation_id AND x.sequence >= m.first_sequence
    ORDER BY x.sequence DESC LIMIT 1
  ) last_message ON true
  CROSS JOIN LATERAL (SELECT GREATEST(m.joined_at, last_message.sent_at) AS at) activity
  WHERE candidate.user_id = auth.uid() AND candidate.removed_at IS NULL
    AND (p_conversation_id IS NULL OR g.conversation_id = p_conversation_id)
    AND (p_archived IS NULL OR (g.archived_at IS NOT NULL) = p_archived)
    AND (p_before_activity_at IS NULL OR (activity.at, g.conversation_id) < (p_before_activity_at,p_before_conversation_id))
  ORDER BY activity.at DESC, g.conversation_id DESC LIMIT p_limit;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_my_workforce_chat_groups(
  p_limit integer, p_before_activity_at timestamptz, p_before_conversation_id uuid, p_conversation_id uuid
)
RETURNS TABLE (conversation_id uuid, group_name text, company_name text, membership_id uuid,
  created_at timestamptz, activity_at timestamptz, last_message_preview text, last_message_at timestamptz,
  last_sequence bigint, unread_count bigint, can_send boolean, read_only_reason text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT * FROM workforce_chat_private.list_group_inbox($1,$2,$3,$4,NULL);
$$;

CREATE FUNCTION public.list_my_workforce_chat_groups_v1(
  p_limit integer, p_before_activity_at timestamptz, p_before_conversation_id uuid, p_conversation_id uuid,
  p_archived boolean
)
RETURNS TABLE (conversation_id uuid, group_name text, company_name text, membership_id uuid,
  created_at timestamptz, activity_at timestamptz, last_message_preview text, last_message_at timestamptz,
  last_sequence bigint, unread_count bigint, can_send boolean, read_only_reason text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT pg_catalog.has_function_privilege('authenticated',
    'public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY SELECT * FROM workforce_chat_private.list_group_inbox($1,$2,$3,$4,$5);
END;
$$;
REVOKE ALL ON FUNCTION workforce_chat_private.list_group_inbox(integer,timestamptz,uuid,uuid,boolean),
  public.list_my_workforce_chat_groups_v1(integer,timestamptz,uuid,uuid,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_my_workforce_chat_groups_v1(integer,timestamptz,uuid,uuid,boolean) TO authenticated;

-- Keep immutable creation replays working after a group is renamed.
CREATE OR REPLACE FUNCTION public.create_workforce_chat_group(p_name text, p_worker_ids uuid[], p_client_request_id uuid)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_company uuid := workforce_chat_private.manager_company();
  v_workers uuid[] := workforce_chat_private.worker_ids(p_worker_ids);
  v_name text := workforce_chat_private.trim_text(p_name);
  g public.workforce_chat_groups;
BEGIN
  IF pg_catalog.current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Workforce group writes require read committed.' USING ERRCODE = '25001';
  END IF;
  IF v_name IS NULL OR pg_catalog.char_length(v_name) NOT BETWEEN 1 AND 80
    OR p_client_request_id IS NULL THEN
    RAISE EXCEPTION 'Invalid workforce group details.' USING ERRCODE = '22023';
  END IF;
  PERFORM workforce_chat_private.lock_company(v_company);
  PERFORM u.user_id FROM public.users u WHERE u.user_id = auth.uid() FOR UPDATE NOWAIT;
  -- Lock all of the caller's affiliations before re-deriving the company.
  PERFORM cm.company_id FROM public.company_memberships cm WHERE cm.user_id = auth.uid()
    ORDER BY cm.company_id FOR SHARE NOWAIT;
  IF workforce_chat_private.manager_company() IS DISTINCT FROM v_company THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT x.* INTO g FROM public.workforce_chat_groups x
    WHERE x.created_by = auth.uid() AND x.create_request_id = p_client_request_id;
  IF FOUND THEN
    IF g.company_id IS DISTINCT FROM v_company OR COALESCE(g.creation_name,g.group_name) IS DISTINCT FROM v_name
      OR v_workers IS DISTINCT FROM (SELECT pg_catalog.array_agg(m.user_id ORDER BY m.user_id)
        FROM public.workforce_chat_members m WHERE m.conversation_id = g.conversation_id
          AND m.added_request_id = p_client_request_id AND m.user_id <> auth.uid()) THEN
      RAISE EXCEPTION 'Workforce group request conflict.' USING ERRCODE = '22023';
    END IF;
    RETURN g.conversation_id;
  END IF;
  PERFORM workforce_chat_private.lock_eligible_workers(v_company, v_workers);
  INSERT INTO public.workforce_chat_groups (company_id, created_by, create_request_id, group_name)
    VALUES (v_company, auth.uid(), p_client_request_id, v_name) RETURNING * INTO g;
  INSERT INTO public.workforce_chat_members
    (conversation_id, user_id, added_request_id, first_sequence, last_read_sequence)
  SELECT g.conversation_id, worker.id, p_client_request_id, 1, 0
    FROM pg_catalog.unnest(pg_catalog.array_append(v_workers, auth.uid())) AS worker(id);
  RETURN g.conversation_id;
END;
$$;

COMMIT;

