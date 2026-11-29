// DISPOSABLE CLOUD TEST PROJECT ONLY. Uses synthetic users and real JWTs.
// It creates synthetic disputes/evidence and temporarily suspends/reactivates
// the synthetic seeker. It never prints tokens, IDs, signed URLs or bodies.
import { randomUUID } from 'node:crypto';

class Failure extends Error {}
const need = (name) => {
  const value = process.env[name]?.trim();
  if (!value) throw new Failure(`Missing ${name}.`);
  return value;
};
const uuid = (name) => {
  const value = need(name).toLowerCase();
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value)) {
    throw new Failure(`Invalid ${name}.`);
  }
  return value;
};
const claims = (token) => {
  try { return JSON.parse(Buffer.from(token.split('.')[1], 'base64url')); }
  catch { throw new Failure('Invalid JWT format.'); }
};
const assert = (condition, message) => { if (!condition) throw new Failure(message); };

async function main() {
  assert(need('JOBMATE_ISOLATED_TEST') === 'YES_DISPOSABLE_PROJECT', 'Disposable-project acknowledgement is required.');
  const ref = need('TEST_SUPABASE_PROJECT_REF');
  assert(/^[a-z0-9]+$/.test(ref), 'Invalid project reference.');
  const origin = new URL(need('TEST_SUPABASE_URL'));
  assert(origin.href === `https://${ref}.supabase.co/`, 'Project URL and reference do not match.');
  const key = need('TEST_SUPABASE_PUBLISHABLE_KEY');
  assert(!key.startsWith('sb_secret_') && !key.startsWith('eyJ'), 'Use only the project publishable/anon key, never a secret or service-role key.');
  const actors = {
    seeker: { id: uuid('TEST_SEEKER_ID'), token: need('TEST_SEEKER_JWT') },
    employer: { id: uuid('TEST_EMPLOYER_ID'), token: need('TEST_EMPLOYER_JWT') },
    other: { id: uuid('TEST_OTHER_ID'), token: need('TEST_OTHER_JWT') },
    admin: { id: uuid('TEST_DISPUTE_ADMIN_ID'), token: need('TEST_DISPUTE_ADMIN_JWT') },
    noPermission: { id: uuid('TEST_NO_PERMISSION_ADMIN_ID'), token: need('TEST_NO_PERMISSION_ADMIN_JWT') },
    conflict: { id: uuid('TEST_CONFLICT_ADMIN_ID'), token: need('TEST_CONFLICT_ADMIN_JWT') },
  };
  const application = uuid('TEST_APPLICATION_ID');
  const assignment = uuid('TEST_ASSIGNMENT_ID');
  for (const actor of Object.values(actors)) {
    const payload = claims(actor.token);
    assert(payload.sub === actor.id && payload.role === 'authenticated' && payload.iss === `${origin.origin}/auth/v1`, 'JWT does not match its synthetic actor or project.');
    assert(payload.exp * 1000 > Date.now() + 30000, 'Use unexpired synthetic JWTs.');
  }

  async function request(actor, method, path, body, headers = {}) {
    const raw = body instanceof Uint8Array || typeof body === 'string';
    const response = await fetch(`${origin.origin}${path}`, {
      method, redirect: 'error',
      headers: { apikey: key, Authorization: `Bearer ${actor.token}`,
        ...(body === undefined || raw ? {} : { 'Content-Type': 'application/json' }), ...headers },
      ...(body === undefined ? {} : { body: raw ? body : JSON.stringify(body) }),
    });
    const text = await response.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { data = text; }
    return { status: response.status, data };
  }
  const rpc = (actor, name, args = {}) => request(actor, 'POST', `/rest/v1/rpc/${name}`, args);
  const ok = (r, message) => assert(r.status >= 200 && r.status < 300, message);
  const denied = (r, message) => assert(r.status >= 400 && r.status < 500, message);
  async function verify(actor) {
    const r = await request(actor, 'GET', '/auth/v1/user');
    assert(r.status === 200 && r.data?.id === actor.id && r.data.email?.endsWith('@example.invalid'), 'Synthetic Auth validation failed.');
  }
  for (const actor of Object.values(actors)) await verify(actor);

  let r = await rpc(actors.seeker, 'list_dispute_eligible_records', { p_category: 'recruitment', p_limit: 51, p_offset: 0 });
  ok(r, 'Eligible applications request failed.');
  assert(Array.isArray(r.data) && r.data.some((x) => x.related_id === application && x.job_title && x.company_name), 'Eligible application is missing meaningful display data.');
  r = await rpc(actors.seeker, 'list_dispute_eligible_records', { p_category: 'work', p_limit: 51, p_offset: 0 });
  ok(r, 'Eligible assignments request failed.');
  assert(r.data.some((x) => x.related_id === assignment && x.related_at && x.related_status), 'Eligible assignment is missing meaningful display data.');

  r = await rpc(actors.seeker, 'submit_dispute', { p_category: 'recruitment', p_related_id: application, p_description: 'Synthetic recruitment dispute' });
  ok(r, 'Authorized dispute submission failed.');
  const dispute = r.data;
  assert(typeof dispute === 'string', 'Dispute ID was not returned.');
  denied(await rpc(actors.seeker, 'submit_dispute', { p_category: 'recruitment', p_related_id: application, p_description: 'Duplicate synthetic dispute' }), 'Duplicate active dispute was allowed.');

  r = await rpc(actors.seeker, 'list_disputes_page', { p_admin: false, p_limit: 31, p_offset: 0 });
  ok(r, 'Party dispute list failed.');
  assert(r.data.some((x) => x.dispute_id === dispute), 'Created dispute is missing from party list.');
  denied(await rpc(actors.other, 'get_dispute', { p_id: dispute, p_admin: false }), 'Unrelated user read the dispute.');
  r = await rpc(actors.noPermission, 'list_disputes_page', { p_admin: true, p_limit: 31, p_offset: 0 });
  ok(r, 'Unpermitted Admin list request failed unexpectedly.');
  assert(!r.data.some((x) => x.dispute_id === dispute), 'Unpermitted Admin saw the dispute.');
  denied(await rpc(actors.conflict, 'get_dispute', { p_id: dispute, p_admin: true }), 'Conflicted Admin read the dispute.');
  denied(await rpc(actors.admin, 'act_on_dispute', { p_id: dispute, p_action: 'resolve', p_note: 'Invalid early resolution' }), 'Invalid transition succeeded.');

  r = await rpc(actors.admin, 'act_on_dispute', { p_id: dispute, p_action: 'investigate', p_note: null });
  ok(r, 'Investigation start failed.');
  r = await rpc(actors.admin, 'act_on_dispute', { p_id: dispute, p_action: 'request_information', p_note: 'Please provide supporting evidence.' });
  ok(r, 'Information request failed.');

  const evidenceId = randomUUID();
  const pdf = new TextEncoder().encode('%PDF-1.4\n% synthetic dispute evidence\n%%EOF\n');
  r = await rpc(actors.seeker, 'prepare_dispute_evidence', {
    p_dispute_id: dispute, p_evidence_id: evidenceId,
    p_original_name: 'synthetic-evidence.pdf', p_mime_type: 'application/pdf', p_size_bytes: pdf.length,
  });
  ok(r, 'Evidence preparation failed.');
  const path = r.data;
  assert(typeof path === 'string' && path.startsWith(`${dispute}/${actors.seeker.id}/`), 'Evidence path is not case-scoped.');
  r = await request(actors.seeker, 'POST', `/storage/v1/object/jobmate-dispute-evidence/${path}`, pdf, { 'Content-Type': 'application/pdf', 'x-upsert': 'false' });
  ok(r, 'Authorized evidence upload failed.');
  r = await rpc(actors.seeker, 'finalize_dispute_evidence', { p_evidence_id: evidenceId });
  ok(r, 'Evidence finalization failed.');
  r = await rpc(actors.admin, 'list_dispute_evidence', { p_dispute_id: dispute, p_admin: true });
  ok(r, 'Authorized Admin evidence list failed.');
  assert(r.data.some((x) => x.evidence_id === evidenceId && x.storage_path === path), 'Finalized evidence is missing.');
  const signPath = `/storage/v1/object/sign/jobmate-dispute-evidence/${path}`;
  ok(await request(actors.admin, 'POST', signPath, { expiresIn: 60 }), 'Authorized Admin signed URL failed.');
  denied(await request(actors.other, 'POST', signPath, { expiresIn: 60 }), 'Unrelated user created an evidence signed URL.');
  denied(await request(actors.conflict, 'POST', signPath, { expiresIn: 60 }), 'Conflicted Admin created an evidence signed URL.');

  ok(await rpc(actors.admin, 'set_user_account_status', { p_target_user_id: actors.seeker.id, p_action: 'suspend', p_reason: 'Synthetic Phase 2C.1 test' }), 'Synthetic suspension failed.');
  await verify(actors.seeker); // Reuse the token issued before suspension.
  ok(await rpc(actors.seeker, 'get_dispute', { p_id: dispute, p_admin: false }), 'Suspended party lost existing-case read access.');
  ok(await rpc(actors.seeker, 'act_on_dispute', { p_id: dispute, p_action: 'respond_information', p_note: 'Evidence submitted by suspended party.' }), 'Suspended party could not answer an existing information request.');
  denied(await rpc(actors.seeker, 'submit_dispute', { p_category: 'payment', p_related_id: assignment, p_description: 'Suspended new case' }), 'Suspended party opened a new case.');
  ok(await rpc(actors.admin, 'set_user_account_status', { p_target_user_id: actors.seeker.id, p_action: 'reactivate', p_reason: 'Synthetic Phase 2C.1 test complete' }), 'Synthetic reactivation failed.');

  ok(await rpc(actors.admin, 'act_on_dispute', { p_id: dispute, p_action: 'resolve', p_note: 'Synthetic resolution after review.' }), 'Resolution failed.');
  r = await rpc(actors.seeker, 'get_dispute_history', { p_id: dispute, p_admin: false });
  ok(r, 'History request failed.');
  assert(r.data.map((x) => x.action).join(',') === 'submitted,investigate,request_information,respond_information,resolve', 'Complete dispute history is incorrect.');
  r = await rpc(actors.seeker, 'list_my_notifications', { p_limit: 100, p_offset: 0 });
  ok(r, 'Notification list failed.');
  assert(r.data.some((x) => x.title === 'Dispute updated') && r.data.some((x) => x.title === 'Dispute evidence added'), 'Expected dispute notifications are missing.');
  r = await rpc(actors.employer, 'list_my_notifications', { p_limit: 100, p_offset: 0 });
  ok(r, 'Other-party notification list failed.');
  assert(r.data.some((x) => x.title === 'Dispute updated') && r.data.some((x) => x.title === 'Dispute evidence added'), 'The other party did not receive dispute notifications.');

  r = await rpc(actors.seeker, 'submit_dispute', { p_category: 'work', p_related_id: assignment, p_description: 'Synthetic concurrent dispute' });
  ok(r, 'Concurrent-case fixture submission failed.');
  const concurrentCase = r.data;
  const concurrent = await Promise.all([
    rpc(actors.admin, 'act_on_dispute', { p_id: concurrentCase, p_action: 'investigate', p_note: null }),
    rpc(actors.admin, 'act_on_dispute', { p_id: concurrentCase, p_action: 'investigate', p_note: null }),
  ]);
  assert(concurrent.filter((x) => x.status >= 200 && x.status < 300).length === 1 && concurrent.filter((x) => x.status >= 400 && x.status < 500).length === 1, 'Concurrent transition was not serialized.');

  console.log('PASS: complete real-client dispute flow in the isolated project.');
}

main().catch((error) => {
  console.error(error instanceof Failure ? error.message : 'Test could not complete; inspect the isolated project and synthetic fixtures.');
  process.exitCode = 1;
});
