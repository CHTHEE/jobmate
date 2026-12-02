-- PREPARED ONLY. Separate case-linked group storage because Chat is Application-scoped.
-- Text messages only; no attachment policy or Realtime publication is changed.
BEGIN;
SET LOCAL search_path='';
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
SET LOCAL check_function_bodies=on;
DO $preflight$
BEGIN
  IF current_user<>'postgres' OR pg_catalog.to_regclass('private.dispute_incidents_v1') IS NULL
    OR pg_catalog.to_regclass('private.dispute_incident_links_v1') IS NULL
    OR pg_catalog.to_regprocedure('private.dispute_can_read(uuid,boolean)') IS NULL
    OR pg_catalog.to_regprocedure('private.prevent_dispute_decision_mutation_v1()') IS NULL THEN
    RAISE EXCEPTION 'Reviewed Dispute incident and Admin contract is required.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid=pg_catalog.to_regprocedure('private.dispute_can_read(uuid,boolean)')
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres' AND p.prosecdef
      AND p.proconfig=ARRAY['search_path=""'])
    OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('private.prevent_dispute_decision_mutation_v1()')
        AND pg_catalog.pg_get_userbyid(p.proowner)='postgres' AND p.prosecdef
        AND p.proconfig=ARRAY['search_path=""'])
    OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_class c
      WHERE c.oid='private.dispute_incident_links_v1'::regclass AND c.relrowsecurity
        AND pg_catalog.pg_get_userbyid(c.relowner)='postgres') THEN
    RAISE EXCEPTION 'Installed Dispute dependency ownership/security differs.';
  END IF;
  IF pg_catalog.to_regclass('private.dispute_mediation_groups_v1') IS NOT NULL
    OR pg_catalog.to_regclass('private.dispute_mediation_participants_v1') IS NOT NULL
    OR pg_catalog.to_regclass('private.dispute_mediation_messages_v1') IS NOT NULL
    OR pg_catalog.to_regclass('private.dispute_mediation_participant_events_v1') IS NOT NULL
    OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n
      ON n.oid=p.pronamespace WHERE n.nspname IN ('private','public')
      AND p.proname IN ('dispute_mediation_access_v1','create_dispute_mediation_v1',
        'set_dispute_mediation_participant_v1','send_dispute_mediation_message_v1',
        'list_dispute_mediation_messages_v1','archive_dispute_mediation_v1',
        'get_dispute_mediation_v1','guard_mediation_incident_relink_v1'))
    OR EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid='private.dispute_incident_links_v1'::regclass
        AND t.tgname='dispute_mediation_relink_guard_v1') THEN
    RAISE EXCEPTION 'A mediation target already exists; inspect before applying.';
  END IF;
END;
$preflight$;

CREATE TABLE private.dispute_mediation_groups_v1 (
  group_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  incident_id uuid NOT NULL UNIQUE REFERENCES private.dispute_incidents_v1(incident_id) ON DELETE RESTRICT,
  dispute_id uuid NOT NULL REFERENCES public.disputes(dispute_id) ON DELETE RESTRICT,
  created_by uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  archived_by uuid REFERENCES public.users(user_id) ON DELETE RESTRICT,
  archived_at timestamptz,
  CHECK ((archived_by IS NULL)=(archived_at IS NULL))
);
CREATE TABLE private.dispute_mediation_participants_v1 (
  group_id uuid NOT NULL REFERENCES private.dispute_mediation_groups_v1(group_id) ON DELETE RESTRICT,
  user_id uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  participant_role text NOT NULL CHECK (participant_role IN ('mediator','worker','employer')),
  active boolean NOT NULL DEFAULT true,
  added_by uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  added_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  PRIMARY KEY (group_id,user_id)
);
CREATE TABLE private.dispute_mediation_participant_events_v1 (
  event_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  group_id uuid NOT NULL REFERENCES private.dispute_mediation_groups_v1(group_id) ON DELETE RESTRICT,
  user_id uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  action text NOT NULL CHECK (action IN ('added','removed','restored')),
  actor_id uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp()
);
CREATE TABLE private.dispute_mediation_messages_v1 (
  message_id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  group_id uuid NOT NULL REFERENCES private.dispute_mediation_groups_v1(group_id) ON DELETE RESTRICT,
  sender_id uuid NOT NULL REFERENCES public.users(user_id) ON DELETE RESTRICT,
  client_request_id uuid NOT NULL,
  body text NOT NULL CHECK (body ~ '[^[:space:]]' AND pg_catalog.char_length(body)<=4000),
  sent_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  UNIQUE (group_id,sender_id,client_request_id)
);
CREATE INDEX dispute_mediation_messages_order_v1
  ON private.dispute_mediation_messages_v1(group_id,sent_at DESC,message_id DESC);
CREATE FUNCTION private.guard_mediation_incident_relink_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NEW.incident_id IS DISTINCT FROM OLD.incident_id AND EXISTS(
    SELECT 1 FROM private.dispute_mediation_groups_v1 g WHERE g.incident_id=OLD.incident_id) THEN
    RAISE EXCEPTION 'A mediated report cannot be moved without a reviewed case correction.'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END;
$function$;
ALTER FUNCTION private.guard_mediation_incident_relink_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION private.guard_mediation_incident_relink_v1()
  FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER dispute_mediation_relink_guard_v1
  BEFORE UPDATE OF incident_id ON private.dispute_incident_links_v1
  FOR EACH ROW EXECUTE FUNCTION private.guard_mediation_incident_relink_v1();
CREATE TRIGGER dispute_mediation_message_immutable_v1
  BEFORE UPDATE OR DELETE OR TRUNCATE ON private.dispute_mediation_messages_v1
  FOR EACH STATEMENT EXECUTE FUNCTION private.prevent_dispute_decision_mutation_v1();
CREATE TRIGGER dispute_mediation_participant_audit_immutable_v1
  BEFORE UPDATE OR DELETE OR TRUNCATE ON private.dispute_mediation_participant_events_v1
  FOR EACH STATEMENT EXECUTE FUNCTION private.prevent_dispute_decision_mutation_v1();
ALTER TABLE private.dispute_mediation_groups_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.dispute_mediation_participants_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.dispute_mediation_participant_events_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.dispute_mediation_messages_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.dispute_mediation_groups_v1,
  private.dispute_mediation_participants_v1,
  private.dispute_mediation_participant_events_v1,
  private.dispute_mediation_messages_v1 FROM PUBLIC,anon,authenticated,service_role;

-- Every read and write rechecks the participant's current account and Company
-- authority. A stale participant row never grants access on its own.
CREATE FUNCTION private.dispute_mediation_access_v1(p_group_id uuid,p_send boolean)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
  SELECT EXISTS(SELECT 1 FROM private.dispute_mediation_groups_v1 g
    JOIN private.dispute_mediation_participants_v1 p ON p.group_id=g.group_id
    JOIN public.users u ON u.user_id=p.user_id
    JOIN public.disputes d ON d.dispute_id=g.dispute_id
    WHERE g.group_id=p_group_id AND p.user_id=auth.uid() AND p.active
      AND (NOT p_send OR g.archived_at IS NULL)
      AND (u.status::text='active' OR (NOT p_send AND u.status::text='suspended'))
      AND ((p.participant_role='worker' AND u.role::text='job_seeker'
          AND d.worker_id=u.user_id)
        OR (p.participant_role='employer' AND u.role::text='employer'
          AND EXISTS(SELECT 1 FROM public.company_memberships m
            WHERE m.company_id=d.company_id AND m.user_id=u.user_id
              AND m.member_role IN ('owner','employer')))
        OR (p.participant_role='mediator' AND u.role::text='administrator'
          AND private.dispute_can_read(d.dispute_id,true))));
$function$;

CREATE FUNCTION public.create_dispute_mediation_v1(p_dispute_id uuid,p_employer_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_dispute public.disputes%ROWTYPE; v_incident uuid; v_group uuid;
  v_actor uuid:=auth.uid();
BEGIN
  IF v_actor IS NULL OR p_dispute_id IS NULL OR p_employer_id IS NULL THEN
    RAISE EXCEPTION 'Dispute and Employer representative required.' USING ERRCODE='22023';
  END IF;
  SELECT * INTO v_dispute FROM public.disputes WHERE dispute_id=p_dispute_id FOR UPDATE;
  IF NOT FOUND OR private.dispute_can_read(p_dispute_id,true) IS NOT TRUE
    OR v_dispute.status NOT IN ('open','investigating','pending_information') THEN
    RAISE EXCEPTION 'Mediation unavailable to this Admin.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.users u JOIN public.company_memberships m
    ON m.user_id=u.user_id WHERE u.user_id=p_employer_id AND u.role::text='employer'
      AND u.status::text='active' AND m.company_id=v_dispute.company_id
      AND m.member_role IN ('owner','employer')) THEN
    RAISE EXCEPTION 'A current Company Employer representative is required.' USING ERRCODE='42501';
  END IF;
  SELECT l.incident_id INTO v_incident FROM private.dispute_incident_links_v1 l
    WHERE l.dispute_id=p_dispute_id;
  IF v_incident IS NULL THEN RAISE EXCEPTION 'Link the case to an incident first.'; END IF;
  INSERT INTO private.dispute_mediation_groups_v1(incident_id,dispute_id,created_by)
    VALUES(v_incident,p_dispute_id,v_actor) RETURNING group_id INTO v_group;
  INSERT INTO private.dispute_mediation_participants_v1
    (group_id,user_id,participant_role,added_by)
    VALUES(v_group,v_actor,'mediator',v_actor),
      (v_group,v_dispute.worker_id,'worker',v_actor),
      (v_group,p_employer_id,'employer',v_actor);
  INSERT INTO private.dispute_mediation_participant_events_v1
    (group_id,user_id,action,actor_id)
    VALUES(v_group,v_actor,'added',v_actor),
      (v_group,v_dispute.worker_id,'added',v_actor),
      (v_group,p_employer_id,'added',v_actor);
  RETURN v_group;
END;
$function$;

CREATE FUNCTION public.set_dispute_mediation_participant_v1(
  p_group_id uuid,p_user_id uuid,p_active boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_group private.dispute_mediation_groups_v1%ROWTYPE; v_actor uuid:=auth.uid();
  v_role text; v_current boolean;
BEGIN
  IF v_actor IS NULL OR p_group_id IS NULL OR p_user_id IS NULL OR p_active IS NULL THEN
    RAISE EXCEPTION 'Valid group, participant and action required.' USING ERRCODE='22023';
  END IF;
  SELECT * INTO v_group FROM private.dispute_mediation_groups_v1
    WHERE group_id=p_group_id FOR UPDATE;
  IF NOT FOUND OR v_group.archived_at IS NOT NULL
    OR private.dispute_can_read(v_group.dispute_id,true) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable to this Admin.' USING ERRCODE='42501';
  END IF;
  IF v_group.created_by=p_user_id AND NOT p_active THEN
    RAISE EXCEPTION 'The assigned mediator cannot be removed.' USING ERRCODE='23514';
  END IF;
  SELECT u.role::text INTO v_role FROM public.users u WHERE u.user_id=p_user_id
    AND u.status::text='active';
  IF v_role='job_seeker' AND NOT EXISTS(SELECT 1 FROM public.disputes d
    WHERE d.dispute_id=v_group.dispute_id AND d.worker_id=p_user_id) THEN v_role:=NULL; END IF;
  IF v_role='employer' AND NOT EXISTS(SELECT 1 FROM public.disputes d
    JOIN public.company_memberships m ON m.company_id=d.company_id
    WHERE d.dispute_id=v_group.dispute_id AND m.user_id=p_user_id
      AND m.member_role IN ('owner','employer')) THEN v_role:=NULL; END IF;
  -- Additional mediators need a subject-aware conflict check; this version
  -- keeps the assigned Admin and refuses unreviewed Admin additions.
  IF v_role='administrator' THEN v_role:=NULL; END IF;
  IF p_active AND v_role IS NULL THEN
    RAISE EXCEPTION 'Participant does not belong to this case.' USING ERRCODE='42501';
  END IF;
  SELECT active INTO v_current FROM private.dispute_mediation_participants_v1
    WHERE group_id=p_group_id AND user_id=p_user_id FOR UPDATE;
  IF v_current IS NOT DISTINCT FROM p_active THEN RETURN; END IF;
  IF v_current IS NULL AND NOT p_active THEN
    RAISE EXCEPTION 'Participant is not in this mediation group.' USING ERRCODE='22023';
  END IF;
  IF v_current IS NULL THEN
    INSERT INTO private.dispute_mediation_participants_v1
      (group_id,user_id,participant_role,added_by)
      VALUES(p_group_id,p_user_id,CASE v_role WHEN 'administrator' THEN 'mediator'
        WHEN 'job_seeker' THEN 'worker' ELSE 'employer' END,v_actor);
  ELSE
    UPDATE private.dispute_mediation_participants_v1 SET active=p_active
      WHERE group_id=p_group_id AND user_id=p_user_id;
  END IF;
  INSERT INTO private.dispute_mediation_participant_events_v1
    (group_id,user_id,action,actor_id)
    VALUES(p_group_id,p_user_id,CASE WHEN p_active THEN
      CASE WHEN v_current IS NULL THEN 'added' ELSE 'restored' END ELSE 'removed' END,v_actor);
END;
$function$;

CREATE FUNCTION public.send_dispute_mediation_message_v1(
  p_group_id uuid,p_client_request_id uuid,p_body text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_actor uuid:=auth.uid(); v_message uuid; v_existing text;
BEGIN
  IF v_actor IS NULL OR p_group_id IS NULL OR p_client_request_id IS NULL
    OR p_body IS NULL OR p_body !~ '[^[:space:]]' OR pg_catalog.char_length(p_body)>4000 THEN
    RAISE EXCEPTION 'Nonblank message of at most 4000 characters required.' USING ERRCODE='22023';
  END IF;
  PERFORM 1 FROM private.dispute_mediation_groups_v1 WHERE group_id=p_group_id FOR UPDATE;
  IF NOT FOUND OR private.dispute_mediation_access_v1(p_group_id,true) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable to this participant.' USING ERRCODE='42501';
  END IF;
  SELECT message_id,body INTO v_message,v_existing FROM private.dispute_mediation_messages_v1
    WHERE group_id=p_group_id AND sender_id=v_actor AND client_request_id=p_client_request_id;
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM p_body THEN
      RAISE EXCEPTION 'Request UUID already used with different text.' USING ERRCODE='23505';
    END IF;
    RETURN v_message;
  END IF;
  INSERT INTO private.dispute_mediation_messages_v1
    (group_id,sender_id,client_request_id,body)
    VALUES(p_group_id,v_actor,p_client_request_id,p_body) RETURNING message_id INTO v_message;
  RETURN v_message;
END;
$function$;

CREATE FUNCTION public.get_dispute_mediation_v1(p_dispute_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_group private.dispute_mediation_groups_v1%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR (private.dispute_can_read(p_dispute_id,false) IS NOT TRUE
    AND private.dispute_can_read(p_dispute_id,true) IS NOT TRUE) THEN
    RAISE EXCEPTION 'Dispute unavailable to this account.' USING ERRCODE='42501';
  END IF;
  SELECT g.* INTO v_group FROM private.dispute_incident_links_v1 l
    JOIN private.dispute_mediation_groups_v1 g ON g.incident_id=l.incident_id
    WHERE l.dispute_id=p_dispute_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF private.dispute_mediation_access_v1(v_group.group_id,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable to this participant.' USING ERRCODE='42501';
  END IF;
  RETURN pg_catalog.jsonb_build_object('group_id',v_group.group_id,
    'dispute_id',p_dispute_id,'incident_id',v_group.incident_id,
    'archived',v_group.archived_at IS NOT NULL,'created_at',v_group.created_at,
    'contract_version','dispute-mediation-v1');
END;
$function$;

CREATE FUNCTION public.list_dispute_mediation_messages_v1(
  p_group_id uuid,p_limit integer DEFAULT 50,p_before timestamptz DEFAULT NULL,
  p_before_id uuid DEFAULT NULL)
RETURNS TABLE(message_id uuid,sender_id uuid,body text,sent_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF p_limit IS NULL OR p_limit<1 OR p_limit>100
    OR ((p_before IS NULL)<>(p_before_id IS NULL)) THEN
    RAISE EXCEPTION 'Valid page size and cursor required.' USING ERRCODE='22023';
  END IF;
  IF private.dispute_mediation_access_v1(p_group_id,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable to this participant.' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT m.message_id,m.sender_id,m.body,m.sent_at
    FROM private.dispute_mediation_messages_v1 m WHERE m.group_id=p_group_id
      AND (p_before IS NULL OR (m.sent_at,m.message_id)<(p_before,p_before_id))
    ORDER BY m.sent_at DESC,m.message_id DESC LIMIT p_limit;
END;
$function$;

CREATE FUNCTION public.archive_dispute_mediation_v1(p_group_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_group private.dispute_mediation_groups_v1%ROWTYPE;
BEGIN
  SELECT * INTO v_group FROM private.dispute_mediation_groups_v1
    WHERE group_id=p_group_id FOR UPDATE;
  IF NOT FOUND OR private.dispute_can_read(v_group.dispute_id,true) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable to this Admin.' USING ERRCODE='42501';
  END IF;
  IF v_group.archived_at IS NULL THEN
    UPDATE private.dispute_mediation_groups_v1 SET archived_by=auth.uid(),
      archived_at=pg_catalog.clock_timestamp() WHERE group_id=p_group_id;
  END IF;
END;
$function$;

ALTER FUNCTION private.dispute_mediation_access_v1(uuid,boolean) OWNER TO postgres;
ALTER FUNCTION public.create_dispute_mediation_v1(uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.set_dispute_mediation_participant_v1(uuid,uuid,boolean) OWNER TO postgres;
ALTER FUNCTION public.send_dispute_mediation_message_v1(uuid,uuid,text) OWNER TO postgres;
ALTER FUNCTION public.get_dispute_mediation_v1(uuid) OWNER TO postgres;
ALTER FUNCTION public.list_dispute_mediation_messages_v1(uuid,integer,timestamptz,uuid) OWNER TO postgres;
ALTER FUNCTION public.archive_dispute_mediation_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.dispute_mediation_access_v1(uuid,boolean),
  public.create_dispute_mediation_v1(uuid,uuid),
  public.set_dispute_mediation_participant_v1(uuid,uuid,boolean),
  public.send_dispute_mediation_message_v1(uuid,uuid,text),
  public.get_dispute_mediation_v1(uuid),
  public.list_dispute_mediation_messages_v1(uuid,integer,timestamptz,uuid),
  public.archive_dispute_mediation_v1(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.create_dispute_mediation_v1(uuid,uuid),
  public.set_dispute_mediation_participant_v1(uuid,uuid,boolean),
  public.send_dispute_mediation_message_v1(uuid,uuid,text),
  public.get_dispute_mediation_v1(uuid),
  public.list_dispute_mediation_messages_v1(uuid,integer,timestamptz,uuid),
  public.archive_dispute_mediation_v1(uuid) TO authenticated;
DO $postflight$
DECLARE v_contract record; v_oid oid;
BEGIN
  FOR v_contract IN SELECT * FROM (VALUES
    ('private.dispute_mediation_access_v1(uuid,boolean)',false),
    ('private.guard_mediation_incident_relink_v1()',false),
    ('public.create_dispute_mediation_v1(uuid,uuid)',true),
    ('public.set_dispute_mediation_participant_v1(uuid,uuid,boolean)',true),
    ('public.send_dispute_mediation_message_v1(uuid,uuid,text)',true),
    ('public.get_dispute_mediation_v1(uuid)',true),
    ('public.list_dispute_mediation_messages_v1(uuid,integer,timestamptz,uuid)',true),
    ('public.archive_dispute_mediation_v1(uuid)',true)
  ) e(signature,authenticated_execute) LOOP
    v_oid:=pg_catalog.to_regprocedure(v_contract.signature);
    IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=v_oid
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres' AND p.prosecdef
      AND p.proconfig=ARRAY['search_path=""'])
      OR pg_catalog.has_function_privilege('anon',v_oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('service_role',v_oid,'EXECUTE')
      OR pg_catalog.has_function_privilege('authenticated',v_oid,'EXECUTE')
        IS DISTINCT FROM v_contract.authenticated_execute
      OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN LATERAL
        pg_catalog.aclexplode(coalesce(p.proacl,
          pg_catalog.acldefault('f',p.proowner))) acl
        WHERE p.oid=v_oid AND acl.privilege_type='EXECUTE'
          AND acl.grantee<>p.proowner
          AND NOT (v_contract.authenticated_execute AND NOT acl.is_grantable
            AND acl.grantee=pg_catalog.to_regrole('authenticated'))) THEN
      RAISE EXCEPTION 'New mediation function security failed: %',v_contract.signature;
    END IF;
  END LOOP;
  IF EXISTS(SELECT 1 FROM (VALUES
    ('private.dispute_mediation_groups_v1'),('private.dispute_mediation_participants_v1'),
    ('private.dispute_mediation_participant_events_v1'),('private.dispute_mediation_messages_v1')
  ) e(relname) LEFT JOIN pg_catalog.pg_class c ON c.oid=pg_catalog.to_regclass(e.relname)
    CROSS JOIN (VALUES ('anon'),('authenticated'),('service_role')) r(role_name)
    WHERE c.oid IS NULL OR NOT c.relrowsecurity
      OR pg_catalog.pg_get_userbyid(c.relowner)<>'postgres'
      OR pg_catalog.has_table_privilege(r.role_name,c.oid,
        'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      OR pg_catalog.has_any_column_privilege(r.role_name,c.oid,
        'SELECT,INSERT,UPDATE,REFERENCES')) THEN
    RAISE EXCEPTION 'Protected mediation table grants or RLS differ.';
  END IF;
END;
$postflight$;
NOTIFY pgrst,'reload schema';
COMMIT;
