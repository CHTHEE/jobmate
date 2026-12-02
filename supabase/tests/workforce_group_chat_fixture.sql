-- Synthetic disposable database only. This file defines stand-ins for Supabase
-- Auth and Module 2 contracts so the candidate can be tested on PostgreSQL.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
  AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated, anon;

CREATE TABLE public.users (user_id uuid PRIMARY KEY, name text NOT NULL, role text NOT NULL, status text NOT NULL);
CREATE TABLE public.companies (company_id uuid PRIMARY KEY, company_name text NOT NULL, verification_status text NOT NULL);
CREATE TABLE public.company_memberships (company_id uuid REFERENCES public.companies, user_id uuid REFERENCES public.users,
  member_role text NOT NULL, membership_status text NOT NULL, PRIMARY KEY(company_id,user_id));
CREATE TABLE public.company_restrictions (company_id uuid PRIMARY KEY REFERENCES public.companies, restriction_status text NOT NULL);
CREATE TABLE public.job_postings (job_id uuid PRIMARY KEY, company_id uuid NOT NULL REFERENCES public.companies, employment_type text NOT NULL);
CREATE TABLE public.job_applications (application_id uuid PRIMARY KEY, job_id uuid NOT NULL REFERENCES public.job_postings,
  applicant_id uuid NOT NULL REFERENCES public.users, status text NOT NULL);
CREATE TABLE public.notifications (notification_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users,
  notification_type text NOT NULL, title text NOT NULL, message text NOT NULL, created_at timestamptz NOT NULL);

CREATE FUNCTION public.can_manage_company_jobs(p_company_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT EXISTS (SELECT 1 FROM public.users u JOIN public.company_memberships cm USING (user_id)
    JOIN public.companies c USING (company_id) WHERE u.user_id=auth.uid() AND cm.company_id=p_company_id
    AND u.role='employer' AND u.status='active' AND cm.member_role IN ('owner','employer')
    AND cm.membership_status='active' AND c.verification_status='verified');
$$;

CREATE TABLE public.chat_conversations (id uuid PRIMARY KEY);
CREATE TABLE public.chat_messages (id uuid PRIMARY KEY);
CREATE PUBLICATION supabase_realtime FOR TABLE public.chat_conversations, public.chat_messages;

CREATE SCHEMA workforce_fixture;
CREATE FUNCTION workforce_fixture.id(p_number bigint) RETURNS uuid LANGUAGE sql IMMUTABLE
  AS $$ SELECT ('13000000-0000-4000-8000-' || lpad(p_number::text, 12, '0'))::uuid $$;
CREATE FUNCTION workforce_fixture.assert(p_condition boolean, p_case text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_condition IS DISTINCT FROM true THEN RAISE EXCEPTION 'Assertion failed: %',p_case; END IF;
END;
$$;
CREATE FUNCTION workforce_fixture.actor(p_number bigint) RETURNS void LANGUAGE sql
  AS $$ SELECT set_config('request.jwt.claim.sub', workforce_fixture.id(p_number)::text, true) $$;
GRANT USAGE ON SCHEMA workforce_fixture TO authenticated, anon;

INSERT INTO public.users SELECT workforce_fixture.id(n), label, role, status FROM (VALUES
  (1,'Owner','employer','active'), (2,'Other company','employer','active'),
  (3,'Same company peer','employer','active'), (11,'Part time','job_seeker','active'),
  (12,'Full time','job_seeker','active'), (13,'Other company hire','job_seeker','active'),
  (14,'Temporary hire','job_seeker','active'), (15,'Awaiting hire','job_seeker','active'),
  (16,'Suspended hire','job_seeker','suspended'), (17,'Eligible unselected','job_seeker','active')
) AS seed(n,label,role,status);
INSERT INTO public.companies VALUES (workforce_fixture.id(101),'A','verified'),(workforce_fixture.id(102),'B','verified');
INSERT INTO public.company_restrictions SELECT company_id,'active' FROM public.companies;
INSERT INTO public.company_memberships VALUES (workforce_fixture.id(101),workforce_fixture.id(1),'owner','active'),
  (workforce_fixture.id(102),workforce_fixture.id(2),'owner','active'),
  (workforce_fixture.id(101),workforce_fixture.id(3),'employer','active');
INSERT INTO public.job_postings VALUES (workforce_fixture.id(201),workforce_fixture.id(101),'part_time'),
  (workforce_fixture.id(202),workforce_fixture.id(101),'full_time'),
  (workforce_fixture.id(203),workforce_fixture.id(102),'full_time'),
  (workforce_fixture.id(204),workforce_fixture.id(101),'temporary');
INSERT INTO public.job_applications SELECT workforce_fixture.id(300+n),workforce_fixture.id(job),workforce_fixture.id(n),status
FROM (VALUES (11,201,'hired'),(12,202,'hired'),(13,203,'hired'),(14,204,'hired'),
  (15,201,'offered'),(16,202,'hired'),(17,201,'hired')) AS seed(n,job,status);
