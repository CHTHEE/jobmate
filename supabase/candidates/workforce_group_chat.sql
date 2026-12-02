-- Guarded review candidate. Apply only to an approved target after catalog review.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $release$
BEGIN
  IF current_user <> 'postgres'
    OR current_setting('jobmate.workforce_chat_reviewed', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'Workforce chat release requires database-owner review.';
  END IF;
  IF pg_catalog.to_regprocedure('public.can_manage_company_jobs(uuid)') IS NULL
    OR pg_catalog.to_regclass('public.company_restrictions') IS NULL
    OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication
      WHERE pubname = 'supabase_realtime' AND NOT puballtables AND pubinsert) THEN
    RAISE EXCEPTION 'Workforce chat baseline differs from the reviewed contract.';
  END IF;
END;
$release$;

CREATE SCHEMA workforce_chat_private AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA workforce_chat_private FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA workforce_chat_private TO authenticated;

-- Keep validation independent of the recruitment chat and its attachment surface.
CREATE FUNCTION workforce_chat_private.trim_text(p_value text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path = '' AS $$
  SELECT pg_catalog.btrim(p_value,
    U&'\0009\000A\000B\000C\000D\0020\0085\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000');
$$;

CREATE TABLE public.workforce_chat_groups (
  conversation_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(company_id) ON DELETE NO ACTION,
  created_by uuid NOT NULL REFERENCES public.users(user_id) ON DELETE NO ACTION,
  create_request_id uuid NOT NULL,
  group_name text NOT NULL CHECK (pg_catalog.char_length(group_name) BETWEEN 1 AND 80
    AND group_name = workforce_chat_private.trim_text(group_name)),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  last_sequence bigint NOT NULL DEFAULT 0 CHECK (last_sequence >= 0),
  last_message_at timestamptz,
  UNIQUE (created_by, create_request_id),
  CHECK ((last_sequence = 0 AND last_message_at IS NULL)
     OR (last_sequence > 0 AND last_message_at IS NOT NULL))
);

CREATE TABLE public.workforce_chat_members (
  membership_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.workforce_chat_groups(conversation_id) ON DELETE NO ACTION,
  user_id uuid NOT NULL REFERENCES public.users(user_id) ON DELETE NO ACTION,
  added_request_id uuid NOT NULL,
  joined_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  removed_at timestamptz,
  first_sequence bigint NOT NULL CHECK (first_sequence > 0),
  last_read_sequence bigint NOT NULL CHECK (last_read_sequence >= first_sequence - 1),
  UNIQUE (conversation_id, added_request_id, user_id),
  UNIQUE (membership_id, conversation_id, user_id)
);

CREATE UNIQUE INDEX workforce_chat_one_current_period
  ON public.workforce_chat_members(conversation_id, user_id) WHERE removed_at IS NULL;
CREATE INDEX workforce_chat_current_inbox
  ON public.workforce_chat_members(user_id, conversation_id) WHERE removed_at IS NULL;

CREATE TABLE public.workforce_chat_messages (
  message_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  conversation_id uuid NOT NULL,
  sender_id uuid NOT NULL,
  membership_id uuid NOT NULL,
  body text NOT NULL CHECK (pg_catalog.char_length(body) BETWEEN 1 AND 4000
    AND workforce_chat_private.trim_text(body) <> ''),
  client_request_id uuid NOT NULL,
  sequence bigint NOT NULL CHECK (sequence > 0),
  sent_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  UNIQUE (conversation_id, sequence),
  UNIQUE (conversation_id, sender_id, client_request_id),
  FOREIGN KEY (membership_id, conversation_id, sender_id)
    REFERENCES public.workforce_chat_members(membership_id, conversation_id, user_id) ON DELETE NO ACTION
);

ALTER TABLE public.workforce_chat_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workforce_chat_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workforce_chat_messages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workforce_chat_groups, public.workforce_chat_members,
  public.workforce_chat_messages FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION workforce_chat_private.company_open(p_company_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.companies c JOIN public.company_restrictions r USING (company_id)
    WHERE c.company_id = p_company_id AND c.verification_status::text = 'verified'
      AND r.restriction_status::text = 'active'
  );
$$;

CREATE FUNCTION workforce_chat_private.manager_authorized(p_company_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT public.can_manage_company_jobs(p_company_id) IS TRUE AND EXISTS (
    SELECT 1 FROM public.users u JOIN public.company_memberships cm ON cm.user_id = u.user_id
    WHERE u.user_id = auth.uid() AND u.status::text = 'active' AND u.role::text = 'employer'
      AND cm.company_id = p_company_id AND cm.member_role::text IN ('owner','employer')
      AND (NOT (pg_catalog.to_jsonb(cm) ? 'membership_status')
        OR pg_catalog.to_jsonb(cm)->>'membership_status' = 'active')
  );
$$;

-- Workers obtain no management authority through a hire or a seat in a group.
CREATE FUNCTION workforce_chat_private.manager_company()
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_companies uuid[];
BEGIN
  SELECT pg_catalog.array_agg(DISTINCT cm.company_id) INTO v_companies
  FROM public.company_memberships cm
  WHERE cm.user_id = auth.uid()
    AND workforce_chat_private.manager_authorized(cm.company_id)
    AND workforce_chat_private.company_open(cm.company_id);
  IF pg_catalog.cardinality(v_companies) IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  RETURN v_companies[1];
END;
$$;

CREATE FUNCTION workforce_chat_private.eligible_workers(p_company_id uuid)
RETURNS TABLE (user_id uuid, display_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT u.user_id, COALESCE(NULLIF(pg_catalog.btrim(u.name::text), ''), 'Worker')
  FROM public.users u
  WHERE u.role::text = 'job_seeker' AND u.status::text = 'active'
    AND EXISTS (
      SELECT 1 FROM public.job_applications a JOIN public.job_postings j ON j.job_id = a.job_id
      WHERE a.applicant_id = u.user_id AND j.company_id = p_company_id
        AND a.status::text = 'hired' AND j.employment_type::text IN ('part_time','full_time')
    );
$$;

CREATE FUNCTION workforce_chat_private.current_period(p_conversation_id uuid)
RETURNS SETOF public.workforce_chat_members
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT m.* FROM public.workforce_chat_members m
  JOIN public.workforce_chat_groups g USING (conversation_id)
  JOIN public.users u ON u.user_id = m.user_id
  WHERE m.conversation_id = p_conversation_id AND m.user_id = auth.uid()
    AND m.removed_at IS NULL AND u.status::text = 'active'
    AND workforce_chat_private.company_open(g.company_id)
    AND CASE WHEN g.created_by = u.user_id
      THEN workforce_chat_private.manager_authorized(g.company_id)
      ELSE u.role::text = 'job_seeker' END;
$$;

CREATE FUNCTION workforce_chat_private.can_read_message(p_conversation_id uuid, p_sequence bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM workforce_chat_private.current_period(p_conversation_id) m
    WHERE p_sequence >= m.first_sequence);
$$;

-- The append-only message feed uses the same period gate as history. Group
-- metadata, rosters, and read cursors are intentionally RPC-only.
CREATE POLICY workforce_chat_message_period_select ON public.workforce_chat_messages
  FOR SELECT TO authenticated
  USING (workforce_chat_private.can_read_message(conversation_id, sequence));
GRANT SELECT ON public.workforce_chat_messages TO authenticated;

CREATE FUNCTION workforce_chat_private.lock_company(p_company_id uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM c.company_id FROM public.companies c WHERE c.company_id = p_company_id FOR SHARE NOWAIT;
  PERFORM r.company_id FROM public.company_restrictions r WHERE r.company_id = p_company_id FOR SHARE NOWAIT;
  IF NOT workforce_chat_private.company_open(p_company_id) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
END;
$$;

-- Serialize mutations on the group before inspecting its current period or
-- sequence. Lock the supported account/company writers, then recheck access.
CREATE FUNCTION workforce_chat_private.lock_group(
  p_conversation_id uuid, p_membership_id uuid, p_manage boolean
)
RETURNS public.workforce_chat_groups
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE g public.workforce_chat_groups;
BEGIN
  IF pg_catalog.current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Workforce group writes require read committed.' USING ERRCODE = '25001';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM workforce_chat_private.current_period(p_conversation_id) m
    WHERE p_manage OR m.membership_id = p_membership_id) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  SELECT x.* INTO g FROM public.workforce_chat_groups x
    WHERE x.conversation_id = p_conversation_id FOR NO KEY UPDATE NOWAIT;
  IF NOT FOUND OR (p_manage AND g.created_by <> auth.uid()) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  PERFORM workforce_chat_private.lock_company(g.company_id);
  PERFORM u.user_id FROM public.users u WHERE u.user_id = auth.uid() FOR SHARE NOWAIT;
  -- Also stabilize authority for employer notification recipients on worker sends.
  PERFORM cm.user_id FROM public.company_memberships cm
    WHERE cm.company_id = g.company_id AND cm.user_id = g.created_by FOR SHARE NOWAIT;
  IF NOT EXISTS (SELECT 1 FROM workforce_chat_private.current_period(p_conversation_id) m
    WHERE p_manage OR m.membership_id = p_membership_id) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  RETURN g;
END;
$$;

CREATE FUNCTION workforce_chat_private.worker_ids(p_worker_ids uuid[])
RETURNS uuid[] LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE v_ids uuid[];
BEGIN
  SELECT pg_catalog.array_agg(DISTINCT id ORDER BY id) INTO v_ids
    FROM pg_catalog.unnest(p_worker_ids) AS worker(id) WHERE id IS NOT NULL;
  IF pg_catalog.cardinality(v_ids) IS NULL OR pg_catalog.cardinality(v_ids) > 100
    OR pg_catalog.cardinality(v_ids) <> pg_catalog.cardinality(p_worker_ids) THEN
    RAISE EXCEPTION 'Invalid workforce worker selection.' USING ERRCODE = '22023';
  END IF;
  RETURN v_ids;
END;
$$;

CREATE FUNCTION workforce_chat_private.lock_eligible_workers(p_company_id uuid, p_ids uuid[])
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_id uuid;
BEGIN
  FOREACH v_id IN ARRAY p_ids LOOP
    PERFORM a.application_id FROM public.job_applications a
    JOIN public.job_postings j ON j.job_id = a.job_id
    JOIN public.users u ON u.user_id = a.applicant_id
    WHERE u.user_id = v_id AND u.role::text = 'job_seeker' AND u.status::text = 'active'
      AND j.company_id = p_company_id AND a.status::text = 'hired'
      AND j.employment_type::text IN ('part_time','full_time')
    ORDER BY a.application_id LIMIT 1 FOR SHARE OF a, j, u NOWAIT;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'At least one worker is ineligible.' USING ERRCODE = '22023';
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_catalog.unnest(p_ids) AS worker(id)
    WHERE NOT EXISTS (SELECT 1 FROM workforce_chat_private.eligible_workers(p_company_id) e
      WHERE e.user_id = worker.id)) THEN
    RAISE EXCEPTION 'At least one worker is ineligible.' USING ERRCODE = '22023';
  END IF;
END;
$$;

CREATE FUNCTION public.list_workforce_chat_eligible_workers(p_after_user_id uuid, p_limit integer, p_conversation_id uuid)
RETURNS TABLE (user_id uuid, display_name text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_company uuid;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Invalid worker page.' USING ERRCODE = '22023';
  END IF;
  IF p_conversation_id IS NULL THEN
    v_company := workforce_chat_private.manager_company();
  ELSE
    SELECT g.company_id INTO v_company FROM public.workforce_chat_groups g
      CROSS JOIN LATERAL workforce_chat_private.current_period(g.conversation_id) own
      WHERE g.conversation_id = p_conversation_id AND g.created_by = auth.uid();
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN QUERY SELECT e.user_id, e.display_name FROM workforce_chat_private.eligible_workers(v_company) e
    WHERE p_after_user_id IS NULL OR e.user_id > p_after_user_id ORDER BY e.user_id LIMIT p_limit;
END;
$$;

CREATE FUNCTION public.create_workforce_chat_group(p_name text, p_worker_ids uuid[], p_client_request_id uuid)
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
    IF g.company_id IS DISTINCT FROM v_company OR g.group_name IS DISTINCT FROM v_name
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

CREATE FUNCTION public.list_workforce_chat_members(p_conversation_id uuid)
RETURNS TABLE (user_id uuid, display_name text, membership_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.workforce_chat_groups g
    CROSS JOIN LATERAL workforce_chat_private.current_period(g.conversation_id) own
    WHERE g.conversation_id = p_conversation_id AND g.created_by = auth.uid()) THEN
    RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY SELECT m.user_id, COALESCE(NULLIF(pg_catalog.btrim(u.name::text), ''), 'Group member'), m.membership_id
    FROM public.workforce_chat_members m JOIN public.users u ON u.user_id = m.user_id
    WHERE m.conversation_id = p_conversation_id AND m.removed_at IS NULL
    ORDER BY (m.user_id = auth.uid()) DESC, u.name, m.user_id;
END;
$$;

CREATE FUNCTION public.add_workforce_chat_members(p_conversation_id uuid, p_worker_ids uuid[], p_client_request_id uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  g public.workforce_chat_groups := workforce_chat_private.lock_group(p_conversation_id, NULL, true);
  v_workers uuid[] := workforce_chat_private.worker_ids(p_worker_ids);
  v_replay uuid[];
BEGIN
  IF p_client_request_id IS NULL OR p_client_request_id = g.create_request_id THEN
    RAISE EXCEPTION 'Invalid group membership request.' USING ERRCODE = '22023';
  END IF;
  SELECT pg_catalog.array_agg(m.user_id ORDER BY m.user_id) INTO v_replay FROM public.workforce_chat_members m
    WHERE m.conversation_id = p_conversation_id AND m.added_request_id = p_client_request_id;
  IF v_replay IS NOT NULL THEN
    IF v_replay IS DISTINCT FROM v_workers THEN
      RAISE EXCEPTION 'Group membership request conflict.' USING ERRCODE = '22023';
    END IF;
    RETURN true;
  END IF;
  IF EXISTS (SELECT 1 FROM public.workforce_chat_members m WHERE m.conversation_id = p_conversation_id
    AND m.removed_at IS NULL AND m.user_id = ANY (v_workers))
    OR (SELECT pg_catalog.count(*) FROM public.workforce_chat_members m WHERE m.conversation_id = p_conversation_id
      AND m.removed_at IS NULL) + pg_catalog.cardinality(v_workers) > 101 THEN
    RAISE EXCEPTION 'Invalid group membership or group limit exceeded.' USING ERRCODE = '22023';
  END IF;
  PERFORM workforce_chat_private.lock_eligible_workers(g.company_id, v_workers);
  INSERT INTO public.workforce_chat_members
    (conversation_id, user_id, added_request_id, first_sequence, last_read_sequence)
  SELECT p_conversation_id, worker.id, p_client_request_id, g.last_sequence + 1, g.last_sequence
    FROM pg_catalog.unnest(v_workers) AS worker(id);
  RETURN true;
END;
$$;

CREATE FUNCTION public.remove_workforce_chat_member(p_conversation_id uuid, p_membership_id uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE g public.workforce_chat_groups := workforce_chat_private.lock_group(p_conversation_id, NULL, true);
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.workforce_chat_members m WHERE m.membership_id = p_membership_id
    AND m.conversation_id = p_conversation_id AND m.user_id <> g.created_by) THEN
    RAISE EXCEPTION 'Group member unavailable.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.workforce_chat_members m SET removed_at = pg_catalog.clock_timestamp()
    WHERE m.membership_id = p_membership_id AND m.removed_at IS NULL;
  RETURN true;
END;
$$;

CREATE FUNCTION public.list_my_workforce_chat_groups(
  p_limit integer, p_before_activity_at timestamptz, p_before_conversation_id uuid, p_conversation_id uuid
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
        AND x.sequence >= m.first_sequence AND x.sender_id <> auth.uid()), true, NULL::text
  FROM public.workforce_chat_members candidate
  JOIN public.workforce_chat_groups g USING (conversation_id)
  JOIN public.companies c ON c.company_id = g.company_id
  CROSS JOIN LATERAL workforce_chat_private.current_period(g.conversation_id) m
  LEFT JOIN public.workforce_chat_messages last_message ON last_message.conversation_id = g.conversation_id
    AND last_message.sequence = g.last_sequence AND last_message.sequence >= m.first_sequence
  CROSS JOIN LATERAL (SELECT GREATEST(m.joined_at, last_message.sent_at) AS at) activity
  WHERE candidate.user_id = auth.uid() AND candidate.removed_at IS NULL
    AND (p_conversation_id IS NULL OR g.conversation_id = p_conversation_id)
    AND (p_before_activity_at IS NULL OR (activity.at, g.conversation_id) < (p_before_activity_at,p_before_conversation_id))
  ORDER BY activity.at DESC, g.conversation_id DESC LIMIT p_limit;
END;
$$;

CREATE FUNCTION public.list_workforce_chat_messages(
  p_conversation_id uuid, p_membership_id uuid, p_limit integer, p_before_sequence bigint
)
RETURNS TABLE (message_id uuid, conversation_id uuid, sender_id uuid, sender_name text,
  body text, sent_at timestamptz, sequence bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_floor bigint;
BEGIN
  SELECT m.first_sequence INTO v_floor FROM workforce_chat_private.current_period(p_conversation_id) m
    WHERE m.membership_id = p_membership_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workforce group unavailable.' USING ERRCODE = '42501'; END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_before_sequence < 1 THEN
    RAISE EXCEPTION 'Invalid workforce history page.' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY SELECT x.message_id, x.conversation_id, x.sender_id,
    COALESCE(NULLIF(pg_catalog.btrim(u.name::text), ''), 'Group member'), x.body, x.sent_at, x.sequence
    FROM public.workforce_chat_messages x JOIN public.users u ON u.user_id = x.sender_id
    WHERE x.conversation_id = p_conversation_id AND x.sequence >= v_floor
      AND (p_before_sequence IS NULL OR x.sequence < p_before_sequence)
    ORDER BY x.sequence DESC LIMIT p_limit;
END;
$$;

CREATE FUNCTION public.send_workforce_chat_message(
  p_conversation_id uuid, p_membership_id uuid, p_client_request_id uuid, p_body text
)
RETURNS TABLE (message_id uuid, conversation_id uuid, sender_id uuid, body text, sent_at timestamptz, sequence bigint)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  g public.workforce_chat_groups := workforce_chat_private.lock_group(p_conversation_id, p_membership_id, false);
  v_message public.workforce_chat_messages;
  v_recipients uuid[];
BEGIN
  IF p_client_request_id IS NULL OR p_body IS NULL OR pg_catalog.char_length(p_body) NOT BETWEEN 1 AND 4000
    OR workforce_chat_private.trim_text(p_body) = '' THEN
    RAISE EXCEPTION 'Invalid workforce message.' USING ERRCODE = '22023';
  END IF;
  SELECT x.* INTO v_message FROM public.workforce_chat_messages x
    WHERE x.conversation_id = p_conversation_id AND x.sender_id = auth.uid()
      AND x.client_request_id = p_client_request_id;
  IF FOUND THEN
    IF v_message.membership_id <> p_membership_id OR v_message.body IS DISTINCT FROM p_body THEN
      RAISE EXCEPTION 'Workforce message request conflict.' USING ERRCODE = '22023';
    END IF;
  ELSE
    SELECT pg_catalog.array_agg(locked.user_id) INTO v_recipients FROM (
      SELECT u.user_id FROM public.workforce_chat_members m JOIN public.users u USING (user_id)
      WHERE m.conversation_id = p_conversation_id AND m.removed_at IS NULL
        AND u.user_id <> auth.uid() AND u.status::text = 'active'
        AND CASE WHEN u.user_id = g.created_by THEN u.role::text = 'employer' AND EXISTS (
          SELECT 1 FROM public.company_memberships cm WHERE cm.company_id = g.company_id
            AND cm.user_id = u.user_id AND cm.member_role::text IN ('owner','employer')
            AND (NOT (pg_catalog.to_jsonb(cm) ? 'membership_status')
              OR pg_catalog.to_jsonb(cm)->>'membership_status' = 'active')
        ) ELSE u.role::text = 'job_seeker' END
      ORDER BY u.user_id FOR SHARE OF u NOWAIT
    ) locked;
    INSERT INTO public.workforce_chat_messages
      (conversation_id, sender_id, membership_id, body, client_request_id, sequence, sent_at)
    VALUES (p_conversation_id, auth.uid(), p_membership_id, p_body, p_client_request_id, g.last_sequence + 1,
      GREATEST(pg_catalog.clock_timestamp(), g.created_at, g.last_message_at)) RETURNING * INTO v_message;
    UPDATE public.workforce_chat_groups x SET last_sequence = v_message.sequence, last_message_at = v_message.sent_at
      WHERE x.conversation_id = p_conversation_id;
    INSERT INTO public.notifications (user_id, notification_type, title, message, created_at)
    SELECT recipient.id, 'workforce_chat_message', 'New group message',
      'You have a new workforce group message.', v_message.sent_at
    FROM pg_catalog.unnest(v_recipients) AS recipient(id);
  END IF;
  RETURN QUERY SELECT v_message.message_id, v_message.conversation_id, v_message.sender_id,
    v_message.body, v_message.sent_at, v_message.sequence;
END;
$$;

CREATE FUNCTION public.mark_workforce_chat_read(p_conversation_id uuid, p_membership_id uuid, p_message_id uuid)
RETURNS bigint LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_sequence bigint; v_cursor bigint;
BEGIN
  PERFORM workforce_chat_private.lock_group(p_conversation_id, p_membership_id, false);
  SELECT x.sequence INTO v_sequence FROM public.workforce_chat_messages x
  JOIN public.workforce_chat_members m ON m.membership_id = p_membership_id
  WHERE x.conversation_id = p_conversation_id AND x.message_id = p_message_id AND x.sequence >= m.first_sequence;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invalid workforce read cursor.' USING ERRCODE = '22023'; END IF;
  UPDATE public.workforce_chat_members m SET last_read_sequence = GREATEST(m.last_read_sequence, v_sequence)
    WHERE m.membership_id = p_membership_id RETURNING m.last_read_sequence INTO v_cursor;
  RETURN v_cursor;
END;
$$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA workforce_chat_private FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION workforce_chat_private.can_read_message(uuid,bigint) TO authenticated;
REVOKE ALL ON FUNCTION public.list_workforce_chat_eligible_workers(uuid,integer,uuid),
  public.create_workforce_chat_group(text,uuid[],uuid), public.list_workforce_chat_members(uuid),
  public.add_workforce_chat_members(uuid,uuid[],uuid), public.remove_workforce_chat_member(uuid,uuid),
  public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid),
  public.list_workforce_chat_messages(uuid,uuid,integer,bigint),
  public.send_workforce_chat_message(uuid,uuid,uuid,text), public.mark_workforce_chat_read(uuid,uuid,uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_workforce_chat_eligible_workers(uuid,integer,uuid),
  public.create_workforce_chat_group(text,uuid[],uuid), public.list_workforce_chat_members(uuid),
  public.add_workforce_chat_members(uuid,uuid[],uuid), public.remove_workforce_chat_member(uuid,uuid),
  public.list_my_workforce_chat_groups(integer,timestamptz,uuid,uuid),
  public.list_workforce_chat_messages(uuid,uuid,integer,bigint),
  public.send_workforce_chat_message(uuid,uuid,uuid,text), public.mark_workforce_chat_read(uuid,uuid,uuid)
  TO authenticated;

ALTER PUBLICATION supabase_realtime ADD TABLE public.workforce_chat_messages;
COMMIT;
