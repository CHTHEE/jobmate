import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

// Feed the private CSV exports through Import-Csv/ConvertTo-Json on stdin.
// No hosted connection or persisted database. Only the existing PGlite is used.
const chunks = [];
for await (const chunk of process.stdin) chunks.push(chunk);
const { schema, functions } = JSON.parse(Buffer.concat(chunks).toString());
const packageDir = process.env.WORKFORCE_PGLITE_PACKAGE;
assert(packageDir, 'Point WORKFORCE_PGLITE_PACKAGE at the existing PGlite package.');
const { PGlite } = await import(pathToFileURL(resolve(packageDir, 'dist/index.js')).href);
const db = new PGlite();
const read = (name) => readFile(new URL(name, import.meta.url), 'utf8');
const identifier = (value) => '"' + value.replaceAll('"', '""') + '"';
const uuid = (number) => '00000000-0000-4000-8000-' + String(number).padStart(12, '0');
const endpoint = 'public.get_employer_application_compensation_offer_v1';
const [employer, worker, foreign, suspended, employerTwo] = [1, 2, 3, 4, 5].map(uuid);
const [company, companyTwo, unverified] = [11, 12, 13].map(uuid);
const [job, legacyJob, hiddenJob, unverifiedJob] = [21, 22, 23, 24].map(uuid);
const [app, legacy, hiddenApp, precision, withdrawn, unverifiedApp, declined] =
  [31, 32, 33, 34, 35, 36, 37].map(uuid);
const noTerms = (response_status) => ({ response_status, compensation: null });
const visibilityFingerprints = [
  ['public.can_read_job_moderation_visibility(uuid,uuid)', '2b2966203f3a909827ce3fb381863470'],
  ['public.can_read_company_job_visibility(uuid,uuid)', '99be39e4905567cc49e2412f4227a645'],
];

function definition(row) {
  // The Dashboard CSV serializes multiline fields with CRLF. PostgreSQL's
  // definition header uses LF while the hosted PL/pgSQL body retains CRLF.
  const normalized = row.definition.replaceAll('\r\n', '\n');
  const start = normalized.indexOf('AS $function$');
  assert(start > 0, 'Unexpected deployed function export shape');
  const restored = normalized.slice(0, start)
    + normalized.slice(start).trimEnd().replaceAll('\n', '\r\n') + '\n';
  assert.equal(createHash('md5').update(restored).digest('hex'), row.definition_md5);
  return restored;
}

async function catalog() {
  return (await db.query(`
    SELECT p.oid::regprocedure::text AS signature, pg_get_functiondef(p.oid) AS definition,
           p.proowner, p.proacl::text, p.proconfig
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname IN ('private','public') AND p.proname <> 'get_employer_application_compensation_offer_v1'
    ORDER BY 1`)).rows;
}

async function records() {
  const snapshot = {};
  for (const table of [
    ...schema.map((row) => identifier(row.nspname) + '.' + identifier(row.relname)),
    'public.application_status_history', 'public.notifications',
  ]) {
    snapshot[table] = (await db.query(`
      SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)), '[]'::jsonb) AS rows
      FROM ${table} t`)).rows[0].rows;
  }
  return snapshot;
}

async function actingAs(actor, role, action, readOnly = false) {
  await db.exec(`BEGIN ${readOnly ? 'READ ONLY' : ''}; SET LOCAL ROLE ${role};`);
  try {
    await db.query("SELECT set_config('request.jwt.claim.sub', $1, true)", [actor ?? '']);
    const result = await action();
    await db.exec(readOnly ? 'ROLLBACK' : 'COMMIT');
    return result;
  } catch (error) {
    await db.exec('ROLLBACK');
    throw error;
  }
}

const call = async (actor, id, role = 'authenticated') =>
  actingAs(actor, role, async () =>
    (await db.query(`SELECT ${endpoint}($1::uuid) AS snapshot`, [id])).rows[0].snapshot, true);

const rejects = (run, code) => assert.rejects(run, (error) => error.code === code);

try {
  assert.equal(schema.length, 9);
  assert.equal(functions.length, 8);
  await db.exec(`
    CREATE ROLE authenticated; CREATE ROLE anon; CREATE ROLE service_role;
    CREATE SCHEMA auth; CREATE SCHEMA private; CREATE SCHEMA fixture;
    GRANT USAGE ON SCHEMA auth TO authenticated, anon, service_role;
    CREATE TYPE public.user_role AS ENUM ('employer', 'job_seeker', 'administrator');
    CREATE TYPE public.account_status AS ENUM ('active', 'suspended');
    CREATE TYPE public.verification_status AS ENUM ('verified', 'pending');
    CREATE TABLE auth.users (id uuid PRIMARY KEY);
    CREATE TABLE public.personal_resumes (resume_id uuid PRIMARY KEY);
    CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
      $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    CREATE TABLE public.application_status_history
      (application_id uuid, previous_status text, new_status text, changed_by uuid, note text);
    CREATE TABLE public.notifications (user_id uuid, notification_type text, title text, message text);
    CREATE TABLE fixture.visibility
      (job_id uuid PRIMARY KEY, company_visible boolean NOT NULL, moderation_visible boolean NOT NULL);
    -- The two deployed visibility helper bodies were not in the function CSV.
    -- These stubs prove that the candidate respects either read-policy result.
    CREATE FUNCTION public.can_read_company_job_visibility(uuid, uuid) RETURNS boolean
      LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
      AS $$ SELECT COALESCE((SELECT company_visible FROM fixture.visibility WHERE job_id=$1),true) $$;
    CREATE FUNCTION public.can_read_job_moderation_visibility(uuid, uuid) RETURNS boolean
      LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
      AS $$ SELECT COALESCE((SELECT moderation_visible FROM fixture.visibility WHERE job_id=$1),true) $$;
    REVOKE ALL ON FUNCTION public.can_read_company_job_visibility(uuid,uuid),
      public.can_read_job_moderation_visibility(uuid,uuid) FROM PUBLIC;
    GRANT EXECUTE ON FUNCTION public.can_read_company_job_visibility(uuid,uuid),
      public.can_read_job_moderation_visibility(uuid,uuid) TO authenticated, service_role;
  `);
  const tableName = (row) => identifier(row.nspname) + '.' + identifier(row.relname);
  for (const row of schema) {
    const columns = JSON.parse(row.columns).map((column) =>
      identifier(column.name) + ' ' + column.type + (column.nullable ? '' : ' NOT NULL'));
    await db.exec(`CREATE TABLE ${tableName(row)} (${columns.join(', ')});`);
    if (row.relrowsecurity === 'true') await db.exec(`ALTER TABLE ${tableName(row)} ENABLE ROW LEVEL SECURITY;`);
  }
  for (const foreignKeys of [false, true]) {
    for (const row of schema) {
      for (const constraint of JSON.parse(row.constraints) ?? []) {
        if (constraint.startsWith('FOREIGN KEY') === foreignKeys) {
          await db.exec(`ALTER TABLE ${tableName(row)} ADD ${constraint};`);
        }
      }
    }
  }
  for (const row of functions) {
    await db.exec(definition(row));
    const roles = ['authenticated', 'service_role'].filter((role) => row.proacl.includes(role + '=X/postgres'));
    await db.exec(`REVOKE ALL ON FUNCTION ${row.signature} FROM PUBLIC;`);
    if (roles.length) await db.exec(`GRANT EXECUTE ON FUNCTION ${row.signature} TO ${roles.join(', ')};`);
  }
  for (const row of schema.filter((row) => row.relname === 'job_postings')) {
    for (const policy of JSON.parse(row.policies)) {
      if (!['job_postings_moderation_visibility', 'jobmate_company_restriction_visibility'].includes(policy.policyname)) continue;
      await db.exec(`CREATE POLICY ${identifier(policy.policyname)} ON public.job_postings
        AS RESTRICTIVE FOR SELECT TO authenticated USING (${policy.qual});`);
    }
  }
  await db.exec(`
    ALTER TABLE private.application_compensation_offers_v1
      ALTER offer_id SET DEFAULT gen_random_uuid(), ALTER issued_at SET DEFAULT now(), ALTER currency SET DEFAULT 'MYR';
    ALTER TABLE private.application_compensation_offer_events_v1
      ALTER event_id SET DEFAULT gen_random_uuid(), ALTER occurred_at SET DEFAULT now();
    CREATE TRIGGER fixture_pointer_guard BEFORE INSERT OR UPDATE OF status,current_compensation_offer_id,accepted_compensation_offer_id
      ON public.job_applications FOR EACH ROW EXECUTE FUNCTION private.guard_application_compensation_offer_pointer_v1();
    CREATE TRIGGER fixture_offer_immutable BEFORE UPDATE OR DELETE ON private.application_compensation_offers_v1
      FOR EACH ROW EXECUTE FUNCTION private.reject_application_compensation_offer_mutation_v1();
    CREATE TRIGGER fixture_event_immutable BEFORE UPDATE OR DELETE ON private.application_compensation_offer_events_v1
      FOR EACH ROW EXECUTE FUNCTION private.reject_application_compensation_offer_mutation_v1();
    INSERT INTO auth.users SELECT id FROM unnest(ARRAY['${employer}','${worker}','${foreign}','${suspended}','${employerTwo}']::uuid[]) id;
    INSERT INTO public.users (user_id,name,role,status,created_at,updated_at,verification_status)
    SELECT id, id::text, (CASE WHEN id='${worker}' THEN 'job_seeker' ELSE 'employer' END)::public.user_role,
      (CASE WHEN id='${suspended}' THEN 'suspended' ELSE 'active' END)::public.account_status,
      now(), now(), 'verified' FROM auth.users;
    INSERT INTO public.companies(company_id,company_name,verification_status,created_by,created_at,updated_at)
    VALUES ('${company}','Company A','verified','${employer}',now(),now()),
      ('${companyTwo}','Company B','verified','${foreign}',now(),now()),
      ('${unverified}','Company C','pending','${employerTwo}',now(),now());
    INSERT INTO public.company_memberships(user_id,company_id,member_role,created_at)
    VALUES ('${employer}','${company}','owner',now()), ('${foreign}','${companyTwo}','owner',now()),
      ('${suspended}','${company}','employer',now()), ('${employerTwo}','${unverified}','owner',now());
    INSERT INTO public.company_restrictions(company_id,restriction_status,restriction_reason,changed_by,changed_at)
    VALUES ('${company}','restricted','Fixture restrictions on recruitment','${employer}',now());
    INSERT INTO public.job_postings(job_id,company_id,created_by,title,employment_type,work_arrangement,
      salary_min,salary_max,salary_period,salary_visible,vacancies,responsibilities,requirements,
      benefits,ai_assisted,status,created_at,updated_at)
    SELECT j, c, u, 'Fixture job', e, 'on_site', 12.34, NULL, p, false, 1,
      '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, false, 'published',now(),now()
    FROM (VALUES ('${job}'::uuid,'${company}'::uuid,'${employer}'::uuid,'part_time','hourly'),
      ('${legacyJob}','${company}','${employer}','full_time','monthly'),
      ('${hiddenJob}','${company}','${employer}','part_time','hourly'),
      ('${unverifiedJob}','${unverified}','${employerTwo}','part_time','daily'),
      ('${uuid(25)}','${company}','${employer}','part_time','hourly'),
      ('${uuid(26)}','${company}','${employer}','part_time','hourly'),
      ('${uuid(27)}','${company}','${employer}','part_time','hourly')) v(j,c,u,e,p);
    INSERT INTO public.job_moderation_state(job_id,moderation_status,updated_by,updated_at)
    VALUES ('${job}','restricted','${employer}',now()), ('${hiddenJob}','restricted','${employer}',now());
    INSERT INTO fixture.visibility VALUES ('${job}',true,true), ('${hiddenJob}',true,false);
    INSERT INTO public.job_applications(application_id,job_id,applicant_id,status,applied_at,updated_at)
    SELECT a,j,'${worker}'::uuid,s,now(),now() FROM (VALUES
      ('${app}'::uuid,'${job}'::uuid,'interview'), ('${legacy}','${legacyJob}','offered'),
      ('${hiddenApp}','${hiddenJob}','interview'), ('${unverifiedApp}','${unverifiedJob}','interview'),
      ('${precision}','${uuid(25)}','interview'), ('${withdrawn}','${uuid(26)}','interview'),
      ('${declined}','${uuid(27)}','interview')) v(a,j,s);
  `);
  const issue = (id, request) => actingAs(employer, 'authenticated', async () =>
    (await db.query('SELECT public.issue_application_compensation_offer_v1($1,$2,NULL) AS offer',
      [id, uuid(request)])).rows[0].offer);
  const respond = (id, choice) => actingAs(worker, 'authenticated', () =>
    db.query('SELECT public.respond_to_job_application($1,$2)', [id, choice]));
  const accept = (offer) => actingAs(worker, 'authenticated', () =>
    db.query('SELECT public.accept_application_compensation_offer_v1($1,$2,$3)',
      [app, offer.offer_id, offer.offer_version]));
  const expected = ({ offer_version, salary_min_sen, salary_max_sen, currency, salary_period, issued_at }) =>
    ({ response_status: 'offered', compensation: { offer_version, salary_min_sen, salary_max_sen,
      currency, salary_period, issued_at } });

  const initial = await issue(app, 41);
  await issue(hiddenApp, 42);
  await db.exec(`
    INSERT INTO private.application_compensation_offers_v1
      (offer_id,application_id,offer_version,request_id,employment_type,salary_period,salary_max_sen,issued_by)
    VALUES ('${uuid(61)}','${precision}',1,'${uuid(43)}','part_time','hourly',9223372036854775807,'${employer}');
    UPDATE public.job_applications SET status='offered',current_compensation_offer_id='${uuid(61)}'
    WHERE application_id='${precision}';`);
  const catalogBefore = await catalog();
  const rowsBeforeInstall = await records();
  const installer = await read('../candidates/employer_offer_snapshot_install_candidate.sql');
  await assert.rejects(db.exec(installer), /requires database-owner review/);
  await db.exec('ROLLBACK');
  const reviewed = installer.replace('-- SET LOCAL jobmate.employer_offer_snapshot_reviewed', 'SET LOCAL jobmate.employer_offer_snapshot_reviewed');
  await assert.rejects(db.exec(reviewed.replace(functions[0].definition_md5, '0'.repeat(32))),
    /Reviewed definition or security settings changed/);
  await db.exec('ROLLBACK');
  // Run the production guard against the doubles first. For broader disposable
  // coverage, replace only those two digests in the in-memory test copy.
  const drift = (signature) => (error) =>
    error.message === 'Reviewed definition or security settings changed: ' + signature;
  await assert.rejects(db.exec(reviewed), drift(visibilityFingerprints[0][0]));
  await db.exec('ROLLBACK');
  let fixtureInstaller = reviewed;
  await db.exec("BEGIN; SET LOCAL search_path = '';");
  for (const [signature, hostedHash] of visibilityFingerprints) {
    const { rows: [{ fixture_hash: fixtureHash }] } = await db.query(
      'SELECT pg_catalog.md5(pg_catalog.pg_get_functiondef($1::regprocedure)) AS fixture_hash', [signature]);
    assert.notEqual(fixtureHash, hostedHash);
    assert(fixtureInstaller.includes(hostedHash), `Missing reviewed hash for ${signature}`);
    fixtureInstaller = fixtureInstaller.replace(hostedHash, fixtureHash);
  }
  await db.exec('ROLLBACK');
  for (const [signature] of visibilityFingerprints) {
    for (const mutation of [
      `CREATE OR REPLACE FUNCTION ${signature} RETURNS boolean
        LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT false $$;`,
      `ALTER FUNCTION ${signature} OWNER TO service_role;`,
      `ALTER FUNCTION ${signature} SECURITY INVOKER;`,
      `ALTER FUNCTION ${signature} IMMUTABLE;`,
      `ALTER FUNCTION ${signature} SET search_path = public;`,
      `GRANT EXECUTE ON FUNCTION ${signature} TO anon;`,
      `REVOKE EXECUTE ON FUNCTION ${signature} FROM service_role;`,
      `GRANT EXECUTE ON FUNCTION ${signature} TO authenticated WITH GRANT OPTION;`,
    ]) {
      const changed = fixtureInstaller.replace(/^BEGIN;/m, () => 'BEGIN;\n' + mutation);
      await assert.rejects(db.exec(changed), drift(signature), mutation);
      await db.exec('ROLLBACK');
    }
  }
  assert.deepEqual(await catalog(), catalogBefore);
  assert.equal((await db.query(`SELECT to_regprocedure('${endpoint}(uuid)') AS endpoint`)).rows[0].endpoint, null);
  await db.exec(fixtureInstaller);
  assert.deepEqual(await catalog(), catalogBefore);
  assert.deepEqual(await records(), rowsBeforeInstall);

  assert.deepEqual(await call(employer, app), expected(initial));
  assert.deepEqual(await call(employer, legacy), noTerms('offered'));
  const exact = await call(employer, precision);
  assert.equal(exact.compensation.salary_max_sen, '9223372036854775807');
  assert.equal(exact.compensation.salary_min_sen, null);
  for (const [actor,id,role] of [
    [foreign,app], [worker,app], [suspended,app], [employer,hiddenApp], [employerTwo,unverifiedApp],
    [employer,uuid(99)], [null,app,'anon'], [null,app,'authenticated'],
  ]) await rejects(() => call(actor,id,role), '42501');
  assert.deepEqual(await records(), rowsBeforeInstall, 'reads under READ ONLY preserve all fixture rows');
  await db.exec(`UPDATE fixture.visibility SET moderation_visible=true,company_visible=false WHERE job_id='${hiddenJob}';`);
  await rejects(() => call(employer,hiddenApp), '42501');
  await db.exec(`UPDATE public.job_postings SET salary_min=NULL,salary_max=35.89 WHERE job_id='${job}';`);
  assert.deepEqual(await call(employer,app), expected(initial), 'posting edits do not change issued terms');
  const revised = await issue(app, 44);
  assert.equal(revised.offer_version, 2);
  assert.deepEqual(await call(employer,app), expected(revised));
  await rejects(() => accept(initial), '40001');
  await accept(revised);
  assert.deepEqual(await call(employer,app), noTerms('hired'));
  await issue(withdrawn,45);
  await respond(withdrawn,'withdraw');
  assert.deepEqual(await call(employer,withdrawn), noTerms('withdrawn'));
  await issue(declined,46);
  await respond(declined,'decline_offer');
  assert.deepEqual(await call(employer,declined), noTerms('declined'));
  const postflight = await db.exec(await read('../diagnostics/employer_offer_snapshot_postflight.sql'));
  const dependencies = postflight.find((response) => response.rows[0]?.definition_md5).rows;
  assert.equal(dependencies.length, 10);
  for (const [signature] of visibilityFingerprints) {
    const helper = dependencies.find((row) => row.signature === signature);
    assert.equal(helper.owner, 'postgres');
    assert.equal(helper.prosecdef, true);
    assert.equal(helper.provolatile, 's');
  }
  const hash = postflight.find((response) => response.rows[0]?.installed_definition_md5).rows[0].installed_definition_md5;
  const readOnlyCases = [
    { actor: employer, application: app, expected: noTerms('hired') },
    { actor: employer, application: legacy, expected: noTerms('offered') },
    { actor: employer, application: precision, expected: exact },
    ...[foreign, worker, suspended].map((actor) => ({ actor, application: app, denied: true })),
    { actor: employer, application: hiddenApp, denied: true },
  ];
  const hostedTest = await read('./employer_offer_snapshot_readonly.sql');
  await db.exec(hostedTest.replace("cases jsonb := '[]'::jsonb",
    'cases jsonb := $fixture$' + JSON.stringify(readOnlyCases) + '$fixture$::jsonb'));
  const rowsBeforeRollback = await records();
  const rollback = await read('../candidates/employer_offer_snapshot_rollback_candidate.sql');
  await assert.rejects(db.exec(rollback), /Confirm rollback/);
  await db.exec('ROLLBACK');
  await db.exec(rollback.replace('approved boolean := false', 'approved boolean := true')
    .replace('installed_definition_md5 text := NULL', "installed_definition_md5 text := '" + hash + "'"));
  assert.deepEqual(await catalog(), catalogBefore);
  assert.deepEqual(await records(), rowsBeforeRollback);
  assert.equal((await db.query(`SELECT to_regprocedure('${endpoint}(uuid)') AS endpoint`)).rows[0].endpoint, null);
  console.log('PASS: both visibility helpers reject definition and security drift; read-policy delegation, exact sen, revision, decisions, read-only behavior, and installation and rollback preservation.');
} catch (error) {
  // Avoid printing query text containing private exported function bodies.
  console.error(error.message);
  process.exitCode = 1;
} finally {
  await db.close();
}
