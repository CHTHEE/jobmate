import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const packageDir = process.env.WORKFORCE_PGLITE_PACKAGE;
assert(packageDir, 'Point WORKFORCE_PGLITE_PACKAGE at an installed @electric-sql/pglite directory.');
const { PGlite } = await import(pathToFileURL(resolve(packageDir, 'dist/index.js')).href);
const db = new PGlite();
const sql = (file) => readFile(new URL(file, import.meta.url), 'utf8');
const reviewed = (candidate, setting) =>
  candidate.replace(/^BEGIN;\r?$/m, `BEGIN;\nSET LOCAL ${setting} = 'yes';`);

try {
  await db.exec(await sql('./workforce_group_chat_fixture.sql'));
  const preflight = await sql('../diagnostics/workforce_group_chat_preflight.sql');
  const before = await db.query(preflight);
  const candidate = await sql('../candidates/workforce_group_chat.sql');
  await assert.rejects(db.exec(candidate), /requires database-owner review/);
  await db.exec('ROLLBACK');
  await db.exec(reviewed(candidate, 'jobmate.workforce_chat_reviewed'));
  const after = await db.query(preflight);
  for (const section of ['rls_policies', 'functions']) {
    const getPrivate = (snapshot) => snapshot.rows.find((row) => row.section === section).detail
      .filter((row) => !JSON.stringify(row).includes('workforce_chat'));
    assert.deepEqual(getPrivate(after), getPrivate(before), `${section} for existing features`);
  }
  const checks = await db.query(await sql('../diagnostics/workforce_group_chat_postflight.sql'));
  assert(checks.rows.length > 0 && checks.rows.every((row) => row.passed), JSON.stringify(checks.rows));
  await db.exec(await sql('./workforce_group_chat_integration.sql'));
  assert.equal((await db.query('SELECT count(*)::int AS count FROM public.workforce_chat_groups')).rows[0].count, 0);

  // Exercise the new provisioning script on the reviewed legacy membership
  // shape, using only stand-ins for the hosted Auth rows and insert trigger.
  await db.exec(`
    ALTER TABLE public.company_memberships DROP COLUMN membership_status;
    CREATE OR REPLACE FUNCTION public.can_manage_company_jobs(p_company_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
      SELECT EXISTS (SELECT 1 FROM public.users u JOIN public.company_memberships cm USING (user_id)
        JOIN public.companies c USING (company_id) WHERE u.user_id=auth.uid() AND cm.company_id=p_company_id
          AND u.role='employer' AND u.status='active' AND cm.member_role IN ('owner','employer')
          AND c.verification_status='verified');
    $$;
    CREATE TABLE auth.users (id uuid PRIMARY KEY, email text, email_confirmed_at timestamptz,
      created_at timestamptz NOT NULL DEFAULT now(), role text, is_anonymous boolean, raw_app_meta_data jsonb);
    ALTER TABLE public.companies ADD COLUMN created_by uuid;
    ALTER TABLE public.job_postings ADD COLUMN created_by uuid, ADD COLUMN title text,
      ADD COLUMN work_arrangement text, ADD COLUMN status text;
    ALTER TABLE public.job_applications ALTER COLUMN application_id SET DEFAULT gen_random_uuid();
    CREATE FUNCTION workforce_fixture.company_restriction_default() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN INSERT INTO public.company_restrictions VALUES (NEW.company_id, 'active'); RETURN NEW; END;
    $$;
    CREATE TRIGGER company_restriction_default AFTER INSERT ON public.companies
      FOR EACH ROW EXECUTE FUNCTION workforce_fixture.company_restriction_default();
    INSERT INTO auth.users (id, email, email_confirmed_at, role, is_anonymous)
    SELECT workforce_fixture.id(n), email, now(), 'authenticated', false FROM (VALUES
      (501,'workforceqa-qa1234567890-owner@example.invalid'), (502,'workforceqa-qa1234567890-part@example.invalid'),
      (503,'workforceqa-qa1234567890-full@example.invalid'), (504,'workforceqa-qa1234567890-foreign@example.invalid'),
      (505,'ordinary@example.invalid')) AS seed(n,email);
    INSERT INTO public.users SELECT id, 'Synthetic profile', 'job_seeker', 'active' FROM auth.users;`);
  const hostedFixtures = await sql('./workforce_group_chat_hosted_fixtures.sql');
  await assert.rejects(db.exec(hostedFixtures), /Explicit database-owner review/);
  await db.exec('ROLLBACK');
  function provisioning(foreignId) {
    const id = (i) => `13000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
    const ids = JSON.stringify({ owner: id(501), part: id(502), full: id(503), foreign: id(foreignId) });
    return reviewed(hostedFixtures, 'jobmate.workforce_chat_fixture_reviewed').replace(/^BEGIN;$/m,
      `BEGIN;\nSET LOCAL jobmate.workforce_chat_fixture_run = 'qa1234567890';\nSET LOCAL jobmate.workforce_chat_fixture_ids = '${ids}';`);
  }
  await assert.rejects(db.exec(provisioning(505)), /not a fresh, confirmed synthetic/);
  await db.exec('ROLLBACK');
  assert.equal((await db.query('SELECT count(*)::int AS count FROM public.companies')).rows[0].count, 2);
  await db.exec(provisioning(504));
  await assert.rejects(db.exec(provisioning(504)), /not a fresh, confirmed synthetic/);
  await db.exec('ROLLBACK');
  await db.exec(`BEGIN;
    SELECT workforce_fixture.assert((SELECT count(*) FROM auth.users
      WHERE raw_app_meta_data->>'workforce_chat_qa_run' = 'qa1234567890') = 4, 'only four fixture accounts tagged');
    SELECT workforce_fixture.assert((SELECT raw_app_meta_data IS NULL FROM auth.users
      WHERE id = workforce_fixture.id(505)), 'ordinary identity left intact');
    SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(501);
    SELECT workforce_fixture.assert((SELECT count(*) FROM public.list_workforce_chat_eligible_workers(NULL,100,NULL)) = 2,
      'only the synthetic same-company hires are selectable on the legacy schema');
    ROLLBACK;`);

  await db.exec(`BEGIN;
    SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    SELECT public.create_workforce_chat_group('Containment fixture', ARRAY[workforce_fixture.id(11)], workforce_fixture.id(490));
    COMMIT;`);
  const disable = await sql('../candidates/workforce_group_chat_disable.sql');
  await assert.rejects(db.exec(disable), /containment requires database-owner review/);
  await db.exec('ROLLBACK');
  const reviewedDisable = reviewed(disable, 'jobmate.workforce_chat_disable_reviewed');
  await db.exec(reviewedDisable);
  await db.exec(reviewedDisable);
  assert.equal((await db.query('SELECT count(*)::int AS count FROM public.workforce_chat_groups')).rows[0].count, 1);
  const baselineRealtime = (result) => result.rows.find((row) => row.section === 'realtime').detail;
  assert.deepEqual(baselineRealtime(await db.query(preflight)), baselineRealtime(before));
  await db.exec(`BEGIN;
    SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    DO $$ BEGIN
      PERFORM public.list_my_workforce_chat_groups(1,NULL,NULL,NULL);
      RAISE EXCEPTION 'Disabled RPC still executable';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
    DO $$ BEGIN
      PERFORM message_id FROM public.workforce_chat_messages;
      RAISE EXCEPTION 'Disabled direct SELECT still executable';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
    ROLLBACK;`);
  console.log('PASS: guarded DDL, catalog diagnostics, group RPCs/RLS, hosted fixture guards, rollback and containment');
} finally {
  await db.close();
}
