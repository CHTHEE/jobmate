import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const packageDir = process.env.WORKFORCE_PGLITE_PACKAGE;
assert(packageDir, 'Use the existing disposable @electric-sql/pglite package.');
const { PGlite } = await import(pathToFileURL(resolve(packageDir, 'dist/index.js')).href);
const db = new PGlite();
const sql = (path) => readFile(new URL(path, import.meta.url), 'utf8');
const review = (text, flag) => text.replace(/^BEGIN;\r?$/m, `BEGIN;\nSET LOCAL ${flag} = 'yes';`);

try {
  await db.exec(await sql('./workforce_group_chat_fixture.sql'));
  await db.exec(review(await sql('../candidates/workforce_group_chat.sql'), 'jobmate.workforce_chat_reviewed'));
  await db.exec(`
    ALTER TABLE public.users ADD COLUMN profile_image_url text;
    ALTER TABLE public.job_postings ADD COLUMN title text;
    UPDATE public.job_postings SET title = CASE employment_type
      WHEN 'part_time' THEN 'Setup crew' WHEN 'temporary' THEN 'Runner'
      ELSE CASE WHEN company_id = workforce_fixture.id(101) THEN 'Front desk' ELSE 'Foreign secret' END END;
    INSERT INTO public.job_postings VALUES
      (workforce_fixture.id(205),workforce_fixture.id(101),'part_time','Setup crew');
    INSERT INTO public.job_applications VALUES
      (workforce_fixture.id(361),workforce_fixture.id(202),workforce_fixture.id(11),'hired'),
      (workforce_fixture.id(362),workforce_fixture.id(205),workforce_fixture.id(11),'hired'),
      (workforce_fixture.id(363),workforce_fixture.id(203),workforce_fixture.id(12),'hired');
    CREATE SCHEMA storage;
    CREATE TABLE storage.buckets (id text PRIMARY KEY, public boolean NOT NULL);
    CREATE TABLE storage.objects (bucket_id text REFERENCES storage.buckets, name text, owner_id text,
      UNIQUE (bucket_id,name));
    INSERT INTO storage.buckets VALUES ('jobmate-avatars',true);
    INSERT INTO storage.objects SELECT 'jobmate-avatars', workforce_fixture.id(11)::text || '/123.png', workforce_fixture.id(11)::text;
    UPDATE public.users SET profile_image_url = 'https://project.invalid/storage/v1/object/public/jobmate-avatars/'
      || workforce_fixture.id(11)::text || '/123.png' WHERE user_id IN (workforce_fixture.id(11), workforce_fixture.id(12));
    BEGIN;
    SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    SELECT public.create_workforce_chat_group('Legacy', ARRAY[workforce_fixture.id(11)], workforce_fixture.id(480));
    SELECT public.send_workforce_chat_message(conversation_id,membership_id,workforce_fixture.id(481),'Legacy history')
      FROM public.list_my_workforce_chat_groups(1,NULL,NULL,NULL);
    COMMIT;
  `);
  const enhancement = await sql('../candidates/workforce_group_chat_enhancement.sql');
  const preflight = await sql('../diagnostics/workforce_group_chat_enhancement_preflight.sql');
  const before = await db.query(preflight);
  if (process.argv.includes('--print-preflight')) console.log(JSON.stringify(before.rows, null, 2));
  assert.equal(before.rows.find(({section}) => section === 'enhancement objects').detail.event_table, null);
  await assert.rejects(db.exec(enhancement), /requires database-owner review/);
  await db.exec('ROLLBACK');
  const baseline = await db.query(`SELECT * FROM public.workforce_chat_messages`);
  await db.exec(review(enhancement, 'jobmate.workforce_chat_enhancement_reviewed'));
  assert.deepEqual(await db.query('SELECT * FROM public.workforce_chat_messages'), baseline);
  assert.equal((await db.query('SELECT count(*)::int AS count FROM public.workforce_chat_events')).rows[0].count, 0);
  const checks = await db.query(await sql('../diagnostics/workforce_group_chat_enhancement_postflight.sql'));
  assert(checks.rows.length > 0 && checks.rows.every((row) => row.passed), JSON.stringify(checks.rows));
  await db.exec(await sql('./workforce_group_chat_enhancement_integration.sql'));
  await db.exec(await sql('./workforce_group_chat_settings_integration.sql'));
  const legacyRoutines = (result) => result.rows.find(({section}) => section === 'legacy routines').detail
    .filter(({signature}) => !signature.startsWith('public.list_my_workforce_chat_groups(') &&
      !signature.startsWith('public.create_workforce_chat_group('));
  assert.deepEqual(legacyRoutines(await db.query(preflight)), legacyRoutines(before));
  await db.exec(`BEGIN; SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    SELECT set_config('workforce.contained.group',public.create_workforce_chat_group(
      'Persistent enhanced', ARRAY[workforce_fixture.id(11)],workforce_fixture.id(483))::text,false);
    SELECT public.update_workforce_chat_group_v1(current_setting('workforce.contained.group')::uuid,
      workforce_fixture.id(484),0,'Persistent enhanced','Keep this description','replace',
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',NULL);
    SELECT public.update_workforce_chat_group_v1(current_setting('workforce.contained.group')::uuid,
      workforce_fixture.id(485),1,NULL,NULL,'keep',NULL,true);
    COMMIT;`);
  const persisted = await db.query(`SELECT * FROM public.workforce_chat_events ORDER BY sequence`);
  const photos = await db.query('SELECT * FROM public.workforce_chat_group_photos');
  assert.deepEqual(persisted.rows.map(({event_kind}) => event_kind),
    ['created', 'added', 'description_updated', 'photo_updated', 'archived']);
  assert.equal(photos.rows.length, 1);
  await db.exec(`BEGIN;
    REVOKE SELECT ON public.workforce_chat_messages FROM authenticated;
    REVOKE EXECUTE ON FUNCTION public.list_workforce_chat_messages(uuid,uuid,integer,bigint) FROM authenticated;
    SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    SELECT workforce_fixture.assert(NOT EXISTS (SELECT FROM public.workforce_chat_events), 'base message containment also blocks direct event reads');
    DO $$ BEGIN
      PERFORM public.list_workforce_chat_timeline_v1(conversation_id,membership_id,1,NULL)
        FROM public.list_my_workforce_chat_groups(1,NULL,NULL,NULL);
      RAISE EXCEPTION 'Timeline still reads after base containment';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
    ROLLBACK;`);
  const stop = await sql('../candidates/workforce_group_chat_enhancement_disable.sql');
  await assert.rejects(db.exec(stop), /requires database-owner review/);
  await db.exec('ROLLBACK');
  const reviewedStop = review(stop, 'jobmate.workforce_chat_enhancement_disable_reviewed');
  await db.exec(reviewedStop);
  await db.exec(reviewedStop);
  assert.deepEqual(await db.query('SELECT * FROM public.workforce_chat_messages'), baseline);
  assert.deepEqual(await db.query('SELECT * FROM public.workforce_chat_events ORDER BY sequence'), persisted);
  assert.deepEqual(await db.query('SELECT * FROM public.workforce_chat_group_photos'), photos);
  await db.exec(`BEGIN; SET LOCAL ROLE authenticated;
    SELECT workforce_fixture.actor(1);
    SELECT workforce_fixture.assert((SELECT NOT can_send FROM public.list_my_workforce_chat_groups(1,NULL,NULL,
      current_setting('workforce.contained.group')::uuid)),'archive remains read-only after containment');
    DO $$ BEGIN
      PERFORM public.add_workforce_chat_members(current_setting('workforce.contained.group')::uuid,
        ARRAY[workforce_fixture.id(12)],workforce_fixture.id(486));
      RAISE EXCEPTION 'Containment reopened an archived roster';
    EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END $$;
    SELECT public.create_workforce_chat_group('After containment', ARRAY[workforce_fixture.id(11)], workforce_fixture.id(482));
    SELECT workforce_fixture.assert((SELECT count(*) FROM public.list_my_workforce_chat_groups(50,NULL,NULL,NULL)) >= 2,
      'legacy reads and writes still available');
    ROLLBACK;`);
  console.log('PASS: enhancement guards, timeline and worker RLS, group settings, photos, archive/restore and containment');
} catch (error) {
  console.error(error.message);
  if (error.where) console.error(error.where);
  process.exitCode = 1;
} finally {
  await db.close();
}
