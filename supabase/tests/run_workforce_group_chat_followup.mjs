import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const packageDir = process.env.WORKFORCE_PGLITE_PACKAGE;
assert(packageDir, 'Use the existing disposable @electric-sql/pglite package.');
const { PGlite } = await import(pathToFileURL(resolve(packageDir, 'dist/index.js')).href);
const db = new PGlite();
const sql = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const review = (candidate, setting) =>
  candidate.replace(/^BEGIN;\r?$/m, `BEGIN;\nSET LOCAL ${setting} = 'yes';`);

try {
  await db.exec(await sql('./workforce_group_chat_fixture.sql'));
  await db.exec(`
    ALTER TABLE public.users ADD COLUMN profile_image_url text;
    ALTER TABLE public.job_postings ADD COLUMN title text;
    ALTER TABLE public.notifications ADD COLUMN read_at timestamptz;
    CREATE SCHEMA storage;
    CREATE TABLE storage.buckets(id text PRIMARY KEY,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
    CREATE TABLE storage.objects(bucket_id text REFERENCES storage.buckets,name text,owner_id text,PRIMARY KEY(bucket_id,name));
    ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
    ALTER ROLE service_role BYPASSRLS;
    GRANT USAGE ON SCHEMA workforce_fixture TO service_role;
    GRANT USAGE ON SCHEMA storage TO authenticated,anon,service_role;
    GRANT SELECT,INSERT,UPDATE,DELETE ON storage.objects TO authenticated,anon,service_role;
    CREATE POLICY fixture_broad_access ON storage.objects USING (true) WITH CHECK (true);
  `);
  for (const [file, guard] of [
    ['workforce_group_chat.sql', 'jobmate.workforce_chat_reviewed'],
    ['workforce_group_chat_enhancement.sql', 'jobmate.workforce_chat_enhancement_reviewed'],
  ]) {
    await db.exec(review(await sql(`../candidates/${file}`), guard));
  }
  const legacy = await db.query("SELECT oid::regprocedure::text AS name, pg_get_functiondef(oid) AS code FROM pg_proc WHERE pronamespace IN ('public'::regnamespace,'workforce_chat_private'::regnamespace) ORDER BY name");
  const candidate = await sql('../candidates/workforce_group_chat_followup.sql');
  await assert.rejects(db.exec(candidate), /requires database-owner review/);
  await db.exec('ROLLBACK');
  const preflight = await db.query(await sql('../diagnostics/workforce_group_chat_followup_preflight.sql'));
  if (process.argv.includes('--print-preflight')) console.log(JSON.stringify(preflight.rows[0].evidence, null, 2));
  assert.equal(preflight.rows[0].evidence.bucket_exists, false);
  await db.exec(review(candidate, 'jobmate.workforce_chat_followup_reviewed'));
  const postflight = await db.query(await sql('../diagnostics/workforce_group_chat_followup_postflight.sql'));
  assert(postflight.rows.length === 7 && postflight.rows.every(({ passed }) => passed), JSON.stringify(postflight.rows));
  await db.exec(await sql('./workforce_group_chat_followup_integration.sql'));
  const diagnostics = await sql('../diagnostics/workforce_group_chat_release_diagnostics.sql');
  const { evidence } = (await db.query(diagnostics.replace('VALUES (NULL::uuid, NULL::uuid)',
    "VALUES (current_setting('followup.group')::uuid, workforce_fixture.id(11))"))).rows[0];
  assert.equal(evidence.latest_membership_active, true);
  assert.equal(evidence.invitation_rows.in_client_page, 2);
  assert.equal(evidence.invitation_trigger.enabled, 'O');
  assert.equal(evidence.routines.claim.service_execute, true);
  assert.equal(evidence.routines.claim.authenticated_execute, false);
  assert.deepEqual((await db.query("SELECT oid::regprocedure::text AS name, pg_get_functiondef(oid) AS code FROM pg_proc WHERE pronamespace IN ('public'::regnamespace,'workforce_chat_private'::regnamespace)")).rows
    .filter(row => legacy.rows.some(prior => prior.name === row.name)).sort((a,b) => a.name.localeCompare(b.name)),
    legacy.rows.sort((a,b) => a.name.localeCompare(b.name)));
  const files = await db.query('SELECT attachment_id,message_id,state FROM public.workforce_chat_attachments ORDER BY attachment_id');
  const notices = await db.query('SELECT count(*) FROM public.notifications');
  const disable = await sql('../candidates/workforce_group_chat_followup_disable.sql');
  await assert.rejects(db.exec(disable), /requires database-owner review/);
  await db.exec('ROLLBACK');
  await db.exec(review(disable, 'jobmate.workforce_chat_followup_disable_reviewed'));
  assert.deepEqual(await db.query('SELECT attachment_id,message_id,state FROM public.workforce_chat_attachments ORDER BY attachment_id'), files);
  assert.deepEqual(await db.query('SELECT count(*) FROM public.notifications'), notices);
  await db.exec(`BEGIN;
    SELECT workforce_fixture.assert((SELECT NOT enabled FROM workforce_chat_private.attachment_release), 'writes disabled');
    SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    SELECT workforce_fixture.assert(EXISTS(SELECT FROM storage.objects WHERE bucket_id='jobmate-workforce-chat-files'),
      'authorized historical download still works in containment');
    ROLLBACK;`);
  console.log('PASS: guarded install, invitation atomicity, group files and Storage RLS, archive and period isolation, recovery and containment');
} catch (error) {
  console.error(error.message);
  if (error.where) console.error(error.where);
  process.exitCode = 1;
} finally {
  await db.close();
}
