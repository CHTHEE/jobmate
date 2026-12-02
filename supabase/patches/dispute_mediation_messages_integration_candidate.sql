-- REVIEW ONLY. Install after explicit approval against the verified target.
BEGIN;
SET LOCAL search_path = '';
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '90s';

DO $preflight$
DECLARE r record;
BEGIN
  IF current_user <> 'postgres' OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication WHERE pubname='supabase_realtime' AND NOT puballtables
      AND pubinsert AND pubupdate
  ) THEN RAISE EXCEPTION 'Expected postgres and an insert/update Supabase publication.'; END IF;
  FOR r IN SELECT * FROM (VALUES
    ('private.guard_mediation_incident_relink_v1()','929af64736594d777c72315c0acab3c9'),
    ('private.dispute_mediation_access_v1(uuid,boolean)','a99c4f4f23db0e912277ae0dee3927a6'),
    ('public.create_dispute_mediation_v1(uuid,uuid)','c523dfbc24832a6a5f2bdb621540c71e'),
    ('public.get_dispute_mediation_v1(uuid)','5d74e5f8353dc22d4c7b898f8474185a'),
    ('public.send_dispute_mediation_message_v1(uuid,uuid,text)','fb8c474f0aa0ab4ccdebd90434b06dee'),
    ('public.archive_dispute_mediation_v1(uuid)','db011ceb23e27650012047d4c4d3d7ad')
  ) expected(signature,md5) LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(r.signature)
      AND pg_catalog.pg_get_userbyid(p.proowner)='postgres' AND p.prosecdef
      AND p.proconfig=ARRAY['search_path=""']
      AND pg_catalog.md5(pg_catalog.replace(p.prosrc,E'\r\n',E'\n'))=r.md5)
    THEN RAISE EXCEPTION 'Reviewed mediation dependency differs: %',r.signature; END IF;
  END LOOP;
  IF pg_catalog.to_regprocedure('public.list_my_chat_conversations(integer,timestamptz,uuid,uuid)') IS NULL
    OR pg_catalog.to_regprocedure('private.dispute_can_read(uuid,boolean)') IS NULL
    OR EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid='public.company_memberships'::pg_catalog.regclass
      AND attname='membership_status' AND NOT attisdropped)
  THEN RAISE EXCEPTION 'Messages/dispute membership baseline differs.'; END IF;
  FOR r IN SELECT * FROM (VALUES
    ('public.users','user_id','uuid'),
    ('public.users','name','string'),
    ('public.users','role','label'),
    ('public.users','status','label'),
    ('public.administrator_profiles','user_id','uuid'),
    ('public.administrator_profiles','can_manage_disputes','boolean'),
    ('public.administrator_profiles','can_manage_admin_permissions','boolean'),
    ('public.company_memberships','company_id','uuid'),
    ('public.company_memberships','user_id','uuid'),
    ('public.company_memberships','member_role','label'),
    ('public.disputes','dispute_id','uuid'),
    ('public.disputes','company_id','uuid'),
    ('public.disputes','worker_id','uuid'),
    ('public.disputes','status','label'),
    ('public.dispute_evidence','dispute_id','uuid'),
    ('public.dispute_evidence_history','dispute_id','uuid'),
    ('public.dispute_status_history','dispute_id','uuid'),
    ('private.dispute_incident_links_v1','dispute_id','uuid'),
    ('private.dispute_incident_links_v1','incident_id','uuid'),
    ('private.dispute_report_decisions_v1','dispute_id','uuid'),
    ('private.dispute_finding_events_v1','incident_id','uuid'),
    ('private.dispute_appeals_v1','incident_id','uuid'),
    ('private.dispute_mediation_groups_v1','group_id','uuid'),
    ('private.dispute_mediation_groups_v1','incident_id','uuid'),
    ('private.dispute_mediation_groups_v1','dispute_id','uuid'),
    ('private.dispute_mediation_groups_v1','created_by','uuid'),
    ('private.dispute_mediation_groups_v1','created_at','timestamptz'),
    ('private.dispute_mediation_groups_v1','archived_at','timestamptz'),
    ('private.dispute_mediation_participants_v1','group_id','uuid'),
    ('private.dispute_mediation_participants_v1','user_id','uuid'),
    ('private.dispute_mediation_participants_v1','active','boolean'),
    ('private.dispute_mediation_participants_v1','participant_role','label'),
    ('private.dispute_mediation_messages_v1','message_id','uuid'),
    ('private.dispute_mediation_messages_v1','group_id','uuid'),
    ('private.dispute_mediation_messages_v1','sender_id','uuid'),
    ('private.dispute_mediation_messages_v1','body','string'),
    ('private.dispute_mediation_messages_v1','sent_at','timestamptz')
  ) expected(relation_name,column_name,value_type) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_type t ON t.oid=a.atttypid
      JOIN pg_catalog.pg_class c ON c.oid=a.attrelid AND c.relkind IN ('r','p')
      WHERE a.attrelid=pg_catalog.to_regclass(r.relation_name)
        AND a.attname=r.column_name AND a.attnum>0 AND NOT a.attisdropped
        AND CASE r.value_type
          WHEN 'string' THEN a.atttypid IN ('text'::regtype,'varchar'::regtype)
          WHEN 'label' THEN a.atttypid IN ('text'::regtype,'varchar'::regtype) OR t.typtype='e'
          ELSE a.atttypid=pg_catalog.to_regtype(r.value_type) END
    ) THEN RAISE EXCEPTION 'Missing or incompatible Messages column: %.% (%).',
      r.relation_name,r.column_name,r.value_type; END IF;
  END LOOP;
  -- The baseline postflight already checked incident and request uniqueness.
  -- These three keys are direct targets of the new sidecar foreign keys.
  FOR r IN SELECT * FROM (VALUES
    ('private.dispute_mediation_messages_v1',ARRAY['message_id']),
    ('private.dispute_mediation_groups_v1',ARRAY['group_id']),
    ('private.dispute_mediation_participants_v1',ARRAY['group_id','user_id'])
  ) expected(relation_name,key_columns) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid=pg_catalog.to_regclass(r.relation_name)
        AND c.contype IN ('p','u') AND c.convalidated AND NOT c.condeferrable
        AND ARRAY(SELECT a.attname::text FROM unnest(c.conkey) WITH ORDINALITY k(num,pos)
          JOIN pg_catalog.pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=k.num
          ORDER BY k.pos)=r.key_columns
    ) THEN RAISE EXCEPTION 'Missing Messages foreign-key target: % (%).',
      r.relation_name,r.key_columns; END IF;
  END LOOP;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE (n.nspname='private' AND c.relname LIKE 'dispute_mediation_%'
      OR n.nspname='public' AND c.relname IN ('disputes','dispute_evidence',
        'dispute_evidence_history','dispute_status_history'))
      AND c.relkind IN ('r','p')
      AND pg_catalog.has_any_column_privilege('authenticated',c.oid,'SELECT')
  ) THEN RAISE EXCEPTION 'Unexpected direct reads on protected evidence or mediation.'; END IF;
END;
$preflight$;

-- Kept separate from append-only messages. Seed ordering under a write lock;
-- all subsequent mediation sends already acquire the group row lock.
LOCK TABLE private.dispute_mediation_messages_v1 IN SHARE ROW EXCLUSIVE MODE;
CREATE TABLE private.dispute_mediation_message_order_v1 (
  message_id uuid PRIMARY KEY REFERENCES private.dispute_mediation_messages_v1(message_id),
  group_id uuid NOT NULL REFERENCES private.dispute_mediation_groups_v1(group_id),
  sequence bigint NOT NULL CHECK (sequence > 0),
  UNIQUE (group_id,sequence)
);
INSERT INTO private.dispute_mediation_message_order_v1(message_id,group_id,sequence)
SELECT message_id,group_id,row_number() OVER (PARTITION BY group_id ORDER BY sent_at,message_id)
FROM private.dispute_mediation_messages_v1;
CREATE TABLE private.dispute_mediation_read_state_v1 (
  group_id uuid NOT NULL,
  user_id uuid NOT NULL,
  last_sequence bigint NOT NULL CHECK (last_sequence > 0),
  PRIMARY KEY (group_id,user_id),
  FOREIGN KEY (group_id,user_id) REFERENCES private.dispute_mediation_participants_v1(group_id,user_id)
);
CREATE INDEX dispute_mediation_participant_inbox_v1
  ON private.dispute_mediation_participants_v1(user_id,group_id) WHERE active;
ALTER TABLE private.dispute_mediation_message_order_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.dispute_mediation_read_state_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.dispute_mediation_message_order_v1,private.dispute_mediation_read_state_v1
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE public.jobmate_dispute_invalidations_v1 (
  kind text NOT NULL CHECK (kind IN ('dispute','mediation','receipt','access')),
  scope_id uuid NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  PRIMARY KEY (kind,scope_id)
);
ALTER TABLE public.jobmate_dispute_invalidations_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.jobmate_dispute_invalidations_v1 FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.jobmate_dispute_invalidations_v1 TO authenticated;

CREATE FUNCTION private.can_read_dispute_invalidation_v1(p_kind text,p_scope uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $fn$
  SELECT CASE p_kind
    WHEN 'dispute' THEN private.dispute_can_read(p_scope,true) OR private.dispute_can_read(p_scope,false)
    WHEN 'mediation' THEN private.dispute_mediation_access_v1(p_scope,false)
    WHEN 'receipt' THEN p_scope=auth.uid()
    WHEN 'access' THEN p_scope=auth.uid()
    ELSE false END;
$fn$;
REVOKE ALL ON FUNCTION private.can_read_dispute_invalidation_v1(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.can_read_dispute_invalidation_v1(text,uuid) TO authenticated;
CREATE POLICY dispute_invalidation_reader_v1 ON public.jobmate_dispute_invalidations_v1
  FOR SELECT TO authenticated USING (private.can_read_dispute_invalidation_v1(kind,scope_id));

CREATE FUNCTION private.emit_dispute_invalidation_v1(p_kind text,p_scope uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path='' AS $fn$
  -- Several audit writes in one operation can affect the same report.
  INSERT INTO public.jobmate_dispute_invalidations_v1 AS signal(kind,scope_id)
  VALUES (p_kind,p_scope)
  ON CONFLICT(kind,scope_id) DO UPDATE SET changed_at=EXCLUDED.changed_at
  WHERE signal.xmin<>pg_catalog.pg_current_xact_id()::pg_catalog.xid
    OR signal.changed_at<pg_catalog.transaction_timestamp();
$fn$;

CREATE FUNCTION private.signal_dispute_integration_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_old_incident uuid;
BEGIN
  IF TG_ARGV[0]='dispute' THEN
    PERFORM private.emit_dispute_invalidation_v1('dispute',NEW.dispute_id);
  ELSIF TG_ARGV[0]='incident' THEN
    IF TG_OP='UPDATE' THEN
      IF OLD.incident_id IS NOT DISTINCT FROM NEW.incident_id THEN RETURN NEW; END IF;
      v_old_incident:=OLD.incident_id;
    END IF;
    PERFORM private.emit_dispute_invalidation_v1('dispute',l.dispute_id)
    FROM private.dispute_incident_links_v1 l
    WHERE l.incident_id IN (NEW.incident_id,v_old_incident)
    ORDER BY l.dispute_id;
  ELSIF TG_ARGV[0]='membership' THEN
    IF OLD.member_role::text IN ('owner','employer')
      AND NOT EXISTS (SELECT 1 FROM public.company_memberships m
        WHERE m.user_id=OLD.user_id AND m.company_id=OLD.company_id
          AND m.member_role::text IN ('owner','employer'))
      AND EXISTS (SELECT 1 FROM private.dispute_mediation_participants_v1 p
        JOIN private.dispute_mediation_groups_v1 g ON g.group_id=p.group_id
        JOIN public.disputes d ON d.dispute_id=g.dispute_id
        WHERE p.user_id=OLD.user_id AND p.active AND p.participant_role='employer'
          AND d.company_id=OLD.company_id)
    THEN PERFORM private.emit_dispute_invalidation_v1('access',OLD.user_id); END IF;
    RETURN OLD;
  ELSIF TG_ARGV[0]='receipt' THEN
    PERFORM private.emit_dispute_invalidation_v1('receipt',NEW.user_id);
  ELSE
    IF TG_ARGV[0]='message' THEN
      INSERT INTO private.dispute_mediation_message_order_v1(message_id,group_id,sequence)
      SELECT NEW.message_id,NEW.group_id,coalesce(max(o.sequence),0)+1
      FROM private.dispute_mediation_message_order_v1 o WHERE o.group_id=NEW.group_id;
    END IF;
    IF TG_ARGV[0]='participant' AND TG_OP='UPDATE' THEN
      IF OLD.active AND NOT NEW.active THEN
        PERFORM private.emit_dispute_invalidation_v1('access',OLD.user_id);
      END IF;
    END IF;
    PERFORM private.emit_dispute_invalidation_v1('mediation',NEW.group_id);
  END IF;
  RETURN NEW;
END;
$fn$;
REVOKE ALL ON FUNCTION private.emit_dispute_invalidation_v1(text,uuid),
  private.signal_dispute_integration_v1() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER dispute_signal_v1 AFTER INSERT OR UPDATE ON public.disputes
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('dispute');
CREATE TRIGGER evidence_signal_v1 AFTER INSERT OR UPDATE ON public.dispute_evidence
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('dispute');
CREATE TRIGGER evidence_history_signal_v1 AFTER INSERT ON public.dispute_evidence_history
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('dispute');
CREATE TRIGGER dispute_history_signal_v1 AFTER INSERT ON public.dispute_status_history
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('dispute');
-- Findings and appeal state are shared by all reports in an incident. Reviews
-- always add a finding, and approved corrections update the link and findings.
CREATE TRIGGER incident_link_signal_v1 AFTER INSERT OR UPDATE OF incident_id ON private.dispute_incident_links_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('incident');
CREATE TRIGGER report_decision_signal_v1 AFTER INSERT ON private.dispute_report_decisions_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('dispute');
CREATE TRIGGER incident_finding_signal_v1 AFTER INSERT ON private.dispute_finding_events_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('incident');
CREATE TRIGGER incident_appeal_signal_v1 AFTER INSERT ON private.dispute_appeals_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('incident');
CREATE TRIGGER mediation_message_signal_v1 AFTER INSERT ON private.dispute_mediation_messages_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('message');
CREATE TRIGGER mediation_participant_signal_v1 AFTER INSERT OR UPDATE ON private.dispute_mediation_participants_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('participant');
CREATE TRIGGER mediation_membership_signal_v1 AFTER UPDATE OF company_id,user_id,member_role OR DELETE ON public.company_memberships
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('membership');
CREATE TRIGGER mediation_archive_signal_v1 AFTER UPDATE OF archived_at,dispute_id ON private.dispute_mediation_groups_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('mediation');
CREATE TRIGGER mediation_read_signal_v1 AFTER INSERT OR UPDATE ON private.dispute_mediation_read_state_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('receipt');
ALTER PUBLICATION supabase_realtime ADD TABLE public.jobmate_dispute_invalidations_v1;

-- The selected report is still subject to the current Admin conflict check;
-- membership revocation removes the membership row in this baseline.
CREATE FUNCTION public.get_dispute_mediation_entry_v1(p_dispute_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE d public.disputes%ROWTYPE; v_incident uuid; v_group jsonb;
BEGIN
  IF private.dispute_can_read(p_dispute_id,true) IS NOT TRUE THEN
    RAISE EXCEPTION 'Dispute unavailable.' USING ERRCODE='42501';
  END IF;
  SELECT * INTO d FROM public.disputes WHERE dispute_id=p_dispute_id;
  SELECT incident_id INTO v_incident FROM private.dispute_incident_links_v1 WHERE dispute_id=p_dispute_id;
  IF v_incident IS NULL THEN RETURN jsonb_build_object('state','unlinked'); END IF;
  v_group:=public.get_dispute_mediation_v1(p_dispute_id);
  IF v_group IS NOT NULL THEN RETURN v_group||jsonb_build_object('state','existing'); END IF;
  IF d.status NOT IN ('open','investigating','pending_information') THEN
    RETURN jsonb_build_object('state','closed');
  END IF;
  RETURN jsonb_build_object('state','eligible','representatives',coalesce((
    SELECT jsonb_agg(jsonb_build_object('id',u.user_id,'name',u.name) ORDER BY u.name,u.user_id)
    FROM public.users u WHERE u.role::text='employer' AND u.status::text='active'
      AND EXISTS(SELECT 1 FROM public.company_memberships m WHERE m.company_id=d.company_id
        AND m.user_id=u.user_id AND m.member_role IN ('owner','employer'))
  ),'[]'::jsonb));
END;
$fn$;

CREATE FUNCTION public.create_or_open_dispute_mediation_v1(p_dispute_id uuid,p_employer_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_group jsonb;
BEGIN
  IF private.dispute_can_read(p_dispute_id,true) IS NOT TRUE THEN
    RAISE EXCEPTION 'Dispute unavailable.' USING ERRCODE='42501';
  END IF;
  v_group:=public.get_dispute_mediation_v1(p_dispute_id);
  IF v_group IS NOT NULL THEN RETURN (v_group->>'group_id')::uuid; END IF;
  BEGIN
    RETURN public.create_dispute_mediation_v1(p_dispute_id,p_employer_id);
  EXCEPTION WHEN unique_violation THEN
    v_group:=public.get_dispute_mediation_v1(p_dispute_id);
    IF v_group IS NULL THEN RAISE; END IF;
    RETURN (v_group->>'group_id')::uuid;
  END;
END;
$fn$;

CREATE TRIGGER mediation_created_signal_v1 AFTER INSERT ON private.dispute_mediation_groups_v1
  FOR EACH ROW EXECUTE FUNCTION private.signal_dispute_integration_v1('dispute');

CREATE FUNCTION public.list_jobmate_messages_v1(
  p_limit integer, p_before_activity_at timestamptz, p_before_conversation_id uuid,
  p_conversation_id uuid, p_mediation_only boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_actor uuid:=auth.uid(); v_role text; v_status text; v_app jsonb:='[]'::jsonb;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_mediation_only IS NULL
    OR ((p_before_activity_at IS NULL)<>(p_before_conversation_id IS NULL)) THEN
    RAISE EXCEPTION 'Invalid inbox cursor.' USING ERRCODE='22023';
  END IF;
  SELECT u.role::text,u.status::text INTO v_role,v_status FROM public.users u WHERE u.user_id=v_actor;
  IF v_role IS NULL OR v_role NOT IN ('administrator','employer','job_seeker')
    OR v_status IS NULL OR v_status NOT IN ('active','suspended') THEN
    RAISE EXCEPTION 'Messages unavailable.' USING ERRCODE='42501';
  END IF;
  IF NOT p_mediation_only AND v_status='active' AND v_role IN ('employer','job_seeker')
    AND (p_conversation_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM private.dispute_mediation_groups_v1 g WHERE g.group_id=p_conversation_id
    )) THEN
    SELECT coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) INTO v_app
    FROM public.list_my_chat_conversations(p_limit,p_before_activity_at,p_before_conversation_id,p_conversation_id) c;
  END IF;
  RETURN coalesce((WITH mediation AS MATERIALIZED (
    SELECT g.*,greatest(m.sent_at,g.created_at) AS activity,m.sent_at,
      pg_catalog.left(m.body,160) AS body,coalesce(m.sequence,0) AS seq
    FROM private.dispute_mediation_participants_v1 a
    JOIN private.dispute_mediation_groups_v1 g ON g.group_id=a.group_id
    LEFT JOIN LATERAL (
      SELECT o.sequence,x.sent_at,x.body FROM private.dispute_mediation_message_order_v1 o
      JOIN private.dispute_mediation_messages_v1 x ON x.message_id=o.message_id
      WHERE o.group_id=g.group_id ORDER BY o.sequence DESC LIMIT 1
    ) m ON true
    WHERE a.user_id=v_actor AND a.active AND (p_conversation_id IS NULL OR g.group_id=p_conversation_id)
      AND private.dispute_mediation_access_v1(g.group_id,false)
      AND (p_before_activity_at IS NULL OR (greatest(m.sent_at,g.created_at),g.group_id)<(p_before_activity_at,p_before_conversation_id))
    ORDER BY activity DESC,g.group_id DESC LIMIT p_limit
  ), combined AS (
    SELECT e.item,(e.item->>'activity_at')::timestamptz AS activity,(e.item->>'conversation_id')::uuid AS id
    FROM pg_catalog.jsonb_array_elements(v_app) e(item)
    UNION ALL
    SELECT jsonb_build_object('kind','mediation','conversation_id',g.group_id,'incident_id',g.incident_id,
      'created_at',g.created_at,'activity_at',g.activity,'last_message_at',g.sent_at,
      'last_message_preview',g.body,'last_sequence',g.seq,'archived',g.archived_at IS NOT NULL,
      'can_send', capability.can_send,'read_only_reason',CASE
        WHEN g.archived_at IS NOT NULL THEN 'mediation_archived'
        WHEN NOT capability.can_send THEN 'mediation_read_only' END,
      'can_archive',v_role='administrator' AND g.created_by=v_actor AND capability.can_send,
      'unread_count',(SELECT count(*) FROM private.dispute_mediation_message_order_v1 o
        JOIN private.dispute_mediation_messages_v1 m ON m.message_id=o.message_id
        WHERE o.group_id=g.group_id AND o.sequence>coalesce(s.last_sequence,0) AND m.sender_id<>v_actor),
      'participants',coalesce((SELECT jsonb_agg(jsonb_build_object('name',u.name,'role',p.participant_role)
        ORDER BY p.participant_role,u.user_id) FROM private.dispute_mediation_participants_v1 p
        JOIN public.users u ON u.user_id=p.user_id JOIN public.disputes d ON d.dispute_id=g.dispute_id
        WHERE p.group_id=g.group_id AND p.active AND u.status::text IN ('active','suspended')
          AND ((p.participant_role='worker' AND u.role::text='job_seeker' AND d.worker_id=u.user_id)
            OR (p.participant_role='employer' AND u.role::text='employer' AND EXISTS (
              SELECT 1 FROM public.company_memberships mm WHERE mm.company_id=d.company_id
                AND mm.user_id=u.user_id AND mm.member_role IN ('owner','employer')))
            OR (p.participant_role='mediator' AND u.role::text='administrator'
              AND EXISTS (SELECT 1 FROM public.administrator_profiles ap WHERE ap.user_id=u.user_id
                AND (ap.can_manage_disputes OR ap.can_manage_admin_permissions))))
      ),'[]'::jsonb)),g.activity,g.group_id
    FROM mediation g LEFT JOIN private.dispute_mediation_read_state_v1 s
      ON s.group_id=g.group_id AND s.user_id=v_actor
    CROSS JOIN LATERAL (SELECT private.dispute_mediation_access_v1(g.group_id,true) AS can_send) capability
  ) SELECT jsonb_agg(page.item ORDER BY page.activity DESC,page.id DESC)
    FROM (SELECT * FROM combined ORDER BY activity DESC,id DESC LIMIT p_limit) page),'[]'::jsonb);
END;
$fn$;

CREATE FUNCTION public.list_jobmate_mediation_thread_v1(p_group_id uuid,p_limit integer,p_before_sequence bigint)
RETURNS TABLE(message_id uuid,conversation_id uuid,sender_id uuid,sender_name text,body text,sent_at timestamptz,sequence bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
  IF private.dispute_mediation_access_v1(p_group_id,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable.' USING ERRCODE='42501';
  END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_before_sequence<=0 THEN
    RAISE EXCEPTION 'Invalid message cursor.' USING ERRCODE='22023';
  END IF;
  RETURN QUERY SELECT m.message_id,m.group_id,m.sender_id,u.name::text,m.body,m.sent_at,o.sequence
    FROM private.dispute_mediation_message_order_v1 o
    JOIN private.dispute_mediation_messages_v1 m ON m.message_id=o.message_id
    JOIN public.users u ON u.user_id=m.sender_id
    WHERE o.group_id=p_group_id AND (p_before_sequence IS NULL OR o.sequence<p_before_sequence)
    ORDER BY o.sequence DESC LIMIT p_limit;
END;
$fn$;

CREATE FUNCTION public.send_jobmate_mediation_text_v1(p_group_id uuid,p_client_request_id uuid,p_body text)
RETURNS TABLE(message_id uuid,conversation_id uuid,sender_id uuid,body text,sent_at timestamptz,sequence bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_message uuid;
BEGIN
  v_message:=public.send_dispute_mediation_message_v1(p_group_id,p_client_request_id,p_body);
  RETURN QUERY SELECT m.message_id,m.group_id,m.sender_id,m.body,m.sent_at,o.sequence
    FROM private.dispute_mediation_messages_v1 m JOIN private.dispute_mediation_message_order_v1 o
      ON o.message_id=m.message_id WHERE m.message_id=v_message AND m.group_id=p_group_id;
END;
$fn$;

CREATE FUNCTION public.mark_jobmate_mediation_read_v1(p_group_id uuid,p_message_id uuid)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_sequence bigint; v_actor uuid:=auth.uid();
BEGIN
  IF private.dispute_mediation_access_v1(p_group_id,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'Mediation unavailable.' USING ERRCODE='42501';
  END IF;
  SELECT o.sequence INTO v_sequence FROM private.dispute_mediation_message_order_v1 o
    WHERE o.group_id=p_group_id AND o.message_id=p_message_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Message unavailable.' USING ERRCODE='22023'; END IF;
  INSERT INTO private.dispute_mediation_read_state_v1 AS r(group_id,user_id,last_sequence)
    VALUES(p_group_id,v_actor,v_sequence) ON CONFLICT(group_id,user_id) DO UPDATE
    SET last_sequence=EXCLUDED.last_sequence WHERE r.last_sequence<EXCLUDED.last_sequence;
  RETURN (SELECT r.last_sequence FROM private.dispute_mediation_read_state_v1 r
    WHERE r.group_id=p_group_id AND r.user_id=v_actor);
END;
$fn$;

REVOKE ALL ON FUNCTION public.get_dispute_mediation_entry_v1(uuid),
  public.create_or_open_dispute_mediation_v1(uuid,uuid),
  public.list_jobmate_messages_v1(integer,timestamptz,uuid,uuid,boolean),
  public.list_jobmate_mediation_thread_v1(uuid,integer,bigint),
  public.send_jobmate_mediation_text_v1(uuid,uuid,text),public.mark_jobmate_mediation_read_v1(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_dispute_mediation_entry_v1(uuid),
  public.create_or_open_dispute_mediation_v1(uuid,uuid),
  public.list_jobmate_messages_v1(integer,timestamptz,uuid,uuid,boolean),
  public.list_jobmate_mediation_thread_v1(uuid,integer,bigint),
  public.send_jobmate_mediation_text_v1(uuid,uuid,text),public.mark_jobmate_mediation_read_v1(uuid,uuid)
  TO authenticated;

DO $verify$
DECLARE signature text; r record;
BEGIN
  FOREACH signature IN ARRAY ARRAY[
    'public.get_dispute_mediation_entry_v1(uuid)',
    'public.create_or_open_dispute_mediation_v1(uuid,uuid)',
    'public.list_jobmate_messages_v1(integer,timestamptz,uuid,uuid,boolean)',
    'public.list_jobmate_mediation_thread_v1(uuid,integer,bigint)',
    'public.send_jobmate_mediation_text_v1(uuid,uuid,text)',
    'public.mark_jobmate_mediation_read_v1(uuid,uuid)'
  ] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure(signature) AND p.prosecdef
        AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
        AND p.proconfig=ARRAY['search_path=""']
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'))
    THEN RAISE EXCEPTION 'Unexpected new Messages RPC ACL or contract: %',signature; END IF;
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('private.dispute_mediation_message_order_v1',false),
    ('private.dispute_mediation_read_state_v1',false),
    ('public.jobmate_dispute_invalidations_v1',true)
  ) expected(relation_name,authenticated_select) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_class c
      WHERE c.oid=pg_catalog.to_regclass(r.relation_name) AND c.relkind='r'
        AND pg_catalog.pg_get_userbyid(c.relowner)='postgres' AND c.relrowsecurity
        AND pg_catalog.has_table_privilege('authenticated',c.oid,'SELECT')=r.authenticated_select
        AND NOT EXISTS (
          SELECT 1 FROM (VALUES ('anon'),('authenticated'),('service_role')) api(role_name)
          WHERE pg_catalog.has_any_column_privilege(api.role_name,c.oid,'INSERT,UPDATE,REFERENCES')
            OR pg_catalog.has_table_privilege(api.role_name,c.oid,'DELETE,TRUNCATE,TRIGGER')
            OR ((api.role_name<>'authenticated' OR NOT r.authenticated_select)
              AND pg_catalog.has_any_column_privilege(api.role_name,c.oid,'SELECT'))
        )
    ) THEN RAISE EXCEPTION 'Unexpected Messages table RLS or ACL: %',r.relation_name; END IF;
  END LOOP;

  IF (SELECT count(*) FROM pg_catalog.pg_policy p
       WHERE p.polrelid='public.jobmate_dispute_invalidations_v1'::regclass)<>1
    OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_policy p
      WHERE p.polrelid='public.jobmate_dispute_invalidations_v1'::regclass
        AND p.polname='dispute_invalidation_reader_v1' AND p.polcmd='r' AND p.polpermissive
        AND p.polroles=ARRAY['authenticated'::regrole::oid] AND p.polwithcheck IS NULL
        AND pg_catalog.pg_get_expr(p.polqual,p.polrelid)=
          'private.can_read_dispute_invalidation_v1(kind, scope_id)'
    )
    OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_publication_rel pr
      JOIN pg_catalog.pg_publication p ON p.oid=pr.prpubid
      WHERE p.pubname='supabase_realtime'
        AND pr.prrelid='public.jobmate_dispute_invalidations_v1'::regclass
    )
    OR EXISTS (
      SELECT 1 FROM pg_catalog.pg_publication_tables p
      WHERE p.pubname='supabase_realtime'
        AND ((p.schemaname='private' AND (p.tablename LIKE 'dispute_mediation_%'
            OR p.tablename IN ('dispute_incident_links_v1','dispute_report_decisions_v1',
              'dispute_finding_events_v1','dispute_appeals_v1')))
          OR (p.schemaname='public' AND p.tablename IN
            ('disputes','dispute_evidence','dispute_evidence_history','dispute_status_history')))
    )
  THEN RAISE EXCEPTION 'Unexpected dispute invalidation policy or Realtime publication.'; END IF;

  -- pg_trigger event masks combine row (1), insert (4), delete (8), and update (16).
  FOR r IN SELECT * FROM (VALUES
    ('public.disputes','dispute_signal_v1',21,'dispute',ARRAY[]::text[]),
    ('public.dispute_evidence','evidence_signal_v1',21,'dispute',ARRAY[]::text[]),
    ('public.dispute_evidence_history','evidence_history_signal_v1',5,'dispute',ARRAY[]::text[]),
    ('public.dispute_status_history','dispute_history_signal_v1',5,'dispute',ARRAY[]::text[]),
    ('private.dispute_incident_links_v1','incident_link_signal_v1',21,'incident',ARRAY['incident_id']),
    ('private.dispute_report_decisions_v1','report_decision_signal_v1',5,'dispute',ARRAY[]::text[]),
    ('private.dispute_finding_events_v1','incident_finding_signal_v1',5,'incident',ARRAY[]::text[]),
    ('private.dispute_appeals_v1','incident_appeal_signal_v1',5,'incident',ARRAY[]::text[]),
    ('private.dispute_mediation_messages_v1','mediation_message_signal_v1',5,'message',ARRAY[]::text[]),
    ('private.dispute_mediation_participants_v1','mediation_participant_signal_v1',21,'participant',ARRAY[]::text[]),
    ('public.company_memberships','mediation_membership_signal_v1',25,'membership',ARRAY['company_id','user_id','member_role']),
    ('private.dispute_mediation_groups_v1','mediation_archive_signal_v1',17,'mediation',ARRAY['archived_at','dispute_id']),
    ('private.dispute_mediation_read_state_v1','mediation_read_signal_v1',21,'receipt',ARRAY[]::text[]),
    ('private.dispute_mediation_groups_v1','mediation_created_signal_v1',5,'dispute',ARRAY[]::text[])
  ) expected(relation_name,trigger_name,event_mask,argument,update_columns) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid=pg_catalog.to_regclass(r.relation_name) AND t.tgname=r.trigger_name
        AND t.tgfoid='private.signal_dispute_integration_v1()'::regprocedure
        AND t.tgenabled='O' AND NOT t.tgisinternal AND t.tgtype=r.event_mask
        AND t.tgnargs=1 AND t.tgargs=pg_catalog.convert_to(r.argument,'UTF8')||pg_catalog.decode('00','hex')
        AND ARRAY(SELECT a.attname::text FROM unnest(t.tgattr::smallint[]) WITH ORDINALITY k(num,pos)
          JOIN pg_catalog.pg_attribute a ON a.attrelid=t.tgrelid AND a.attnum=k.num
          ORDER BY k.pos)=r.update_columns
    ) THEN RAISE EXCEPTION 'Unexpected dispute invalidation trigger: % on %.',
      r.trigger_name,r.relation_name; END IF;
  END LOOP;
END;
$verify$;
COMMIT;
