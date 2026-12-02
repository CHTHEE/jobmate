import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';

const base = 'https://jobmate.invalid';
const actor = 'offline.authenticated.fixture';
const anon = 'offline.anonymous.fixture';
const caller = 'offline.servicecaller.fixture';
const service = 'offline.runtimeadmin.fixture';
const id = '00000000-0000-4000-8000-000000000001';
const cleanup = 'offline-cleanup-secret-used-only-in-tests';
let handler;
let writesEnabled = 'true';
globalThis.Deno = {
  env: { get: name => ({
    SUPABASE_URL: base, SUPABASE_ANON_KEY: anon,
    SUPABASE_SERVICE_ROLE_KEY: service, WORKFORCE_CHAT_ATTACHMENTS_ENABLED: writesEnabled,
    WORKFORCE_CHAT_CLEANUP_SECRET: cleanup, WORKFORCE_CHAT_ALLOWED_ORIGIN: 'https://app.invalid',
  })[name] },
  serve: value => { handler = value; },
};
await import('../functions/workforce-chat-attachments/index.ts');
const enabledHandler = handler;
writesEnabled = 'false';
await import('../functions/workforce-chat-attachments/index.ts?transfers-disabled');
const containedHandler = handler;
const mainFetch = globalThis.fetch;
const pdf = Buffer.from('%PDF-1.7\n/Type /Catalog\n/Type /Pages\n%%EOF\n');
const prefix = `${id}/${id}/${id}/`;
const path = '/storage/v1/object/jobmate-workforce-chat-files';
test.afterEach(() => { globalThis.fetch = mainFetch; });

function fixture({
  finalization = 204, canUpload = true, bytes = pdf, invokeHandler = enabledHandler,
  claims = [{ attachment_id: id, storage_path: `${prefix}file`, size_bytes: pdf.length, chunks_only: true }],
  claimStatus = 200, completionStatus = 204, claimFailure = false,
} = {}) {
  const calls = [];
  const receipt = { attachment_id: id, conversation_id: id, sender_id: id,
    can_upload: canUpload, state: 'pending', size_bytes: bytes.length,
    original_name: 'contract.pdf', mime_type: 'application/pdf',
    expected_sha256: createHash('sha256').update(bytes).digest('hex') };
  globalThis.fetch = async (url, options = {}) => {
    assert(String(url).startsWith(base + '/'), 'no live calls');
    const route = new URL(url).pathname;
    calls.push(route);
    if (route === '/auth/v1/user') return Response.json({ id });
    if (route === '/rest/v1/rpc/get_workforce_attachment_v1') return Response.json(receipt);
    if (route === '/rest/v1/rpc/prepare_workforce_attachment_upload_v1') {
      assert.equal(options.headers.Authorization, `Bearer ${actor}`);
      return Response.json(receipt);
    }
    if (route === '/rest/v1/rpc/prepare_workforce_attachment_validation_v1') {
      assert.equal(options.headers.Authorization, `Bearer ${actor}`);
      receipt.state = 'validating';
      return Response.json({ ...receipt, validation_token: id });
    }
    if (route === `${path}/${prefix}part.0`) {
      assert.equal(options.headers.Authorization, `Bearer ${service}`);
      if (options.method === 'POST') {
        assert.deepEqual(Buffer.from(options.body), bytes);
        return new Response(null, { status: 201 });
      }
      return new Response(bytes);
    }
    if (route === `${path}/${prefix}file`) {
      assert.equal(options.headers.Authorization, `Bearer ${service}`);
      assert.equal(options.headers['x-upsert'], 'false');
      return new Response(null, { status: 201 });
    }
    if (route === '/rest/v1/rpc/finish_workforce_attachment_validation_v1') {
      assert.equal(options.headers.Authorization, `Bearer ${service}`);
      const verdict = JSON.parse(options.body);
      assert.equal(verdict.p_validation_token, id);
      if (finalization === 204) receipt.state = verdict.p_verdict;
      return new Response(null, { status: finalization });
    }
    if (route === '/rest/v1/rpc/claim_expired_workforce_attachments_v1') {
      assert.equal(options.headers.apikey, anon);
      assert.equal(options.redirect, 'error');
      assert.notEqual(options.headers.Authorization, `Bearer ${service}`);
      // Stand in for PostgREST signature verification and exclusive EXECUTE grants.
      if ([actor, anon].some(token => options.headers.Authorization === `Bearer ${token}`)) {
        return Response.json({}, { status: 403 });
      }
      if (options.headers.Authorization !== `Bearer ${caller}`) return Response.json({}, { status: 401 });
      if (claimFailure) throw new Error('upstream unavailable');
      return Response.json(claims, { status: claimStatus });
    }
    if (route === path && options.method === 'DELETE') {
      assert.deepEqual(JSON.parse(options.body).prefixes, [`${prefix}part.0`]);
      return new Response(null, { status: 204 });
    }
    if (route === '/rest/v1/rpc/complete_workforce_attachment_cleanup_v1') {
      assert.equal(options.headers.apikey, anon);
      assert.equal(options.headers.Authorization, `Bearer ${caller}`);
      return new Response(completionStatus === 204 ? null : 'null', { status: completionStatus });
    }
    throw Error(`unexpected offline route ${route}`);
  };
  const invoke = (op, { credential = actor, cleanupSecret, body = '{}', origin } = {}) =>
    invokeHandler(new Request(`${base}/functions/v1/workforce-chat-attachments?op=${op}`, {
      method: 'POST', body,
      headers: { ...(credential === null ? {} : { Authorization: `Bearer ${credential}` }),
        'x-attachment-id': id, 'x-chunk-index': '0',
        ...(origin ? { origin } : {}), ...(cleanupSecret ? { 'x-cleanup-secret': cleanupSecret } : {}) },
    }));
  return { receipt, calls, invoke };
}

test('authorized server-side cleanup can run while transfers are contained', async () => {
  const f = fixture({ invokeHandler: containedHandler, completionStatus: 200 });
  const credentials = { credential: caller, cleanupSecret: cleanup };
  assert.equal((await f.invoke('upload', { body: pdf })).status, 503);
  assert.equal((await f.invoke('cleanup', { ...credentials, cleanupSecret: 'wrong' })).status, 503);
  assert.deepEqual(f.calls, []);
  const response = await f.invoke('cleanup', credentials);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { cleaned: 1 });
});

test('an empty PostgREST cleanup result is a successful no-op', async () => {
  const f = fixture({ claims: [] });
  const response = await f.invoke('cleanup', { credential: caller, cleanupSecret: cleanup });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { cleaned: 0 });
  assert.equal(f.calls.length, 1);
});

for (const [label, credentials] of [
  ['wrong cleanup secret', { credential: caller, cleanupSecret: 'wrong-secret' }],
  ['missing cleanup secret', { credential: caller }],
  ['missing bearer', { credential: null, cleanupSecret: cleanup }],
  ['malformed bearer', { credential: 'malformed-offline-token', cleanupSecret: cleanup }],
]) {
  test(`cleanup denies ${label} with internal comparison outcomes only`, async t => {
    const warnings = t.mock.method(console, 'warn', () => {});
    const f = fixture();
    const response = await f.invoke('cleanup', credentials);
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), {
      error: 'Attachment not confirmed. Check status and retry the same identity.',
    });
    assert.deepEqual(f.calls, []);
    assert.deepEqual(warnings.mock.calls.map(call => JSON.parse(call.arguments[0])), [
      { event: 'workforce_cleanup', stage: 'request_check', outcome: 'failed' },
    ]);
  });
}

for (const [label, credential, status, options] of [
  ['ordinary authenticated user', actor, 403, {}],
  ['anonymous caller', anon, 403, {}],
  ['unverified JWT', 'offline.invalidsignature.fixture', 401, {}],
  ['upstream outage', caller, 503, { claimStatus: 503 }],
  ['network failure', caller, null, { claimFailure: true }],
]) {
  test(`cleanup fails closed on ${label}`, async t => {
    const warnings = t.mock.method(console, 'warn', () => {});
    const f = fixture(options);
    const response = await f.invoke('cleanup', { credential, cleanupSecret: cleanup });
    assert.equal(response.status, 503);
    assert.deepEqual(f.calls, ['/rest/v1/rpc/claim_expired_workforce_attachments_v1']);
    assert.deepEqual(warnings.mock.calls.map(call => JSON.parse(call.arguments[0])), [
      { event: 'workforce_cleanup', stage: 'claim', outcome: 'failed',
        ...(status === null ? {} : { upstream_status: status }) },
    ]);
  });
}

test('failed or malformed cleanup claims log safe stage metadata and never delete', async t => {
  const warnings = t.mock.method(console, 'warn', () => {});
  for (const options of [
    { claims: { unexpected: 'private-upstream-body' }, claimStatus: 403 },
    { claims: [{ attachment_id: id, storage_path: 'private-upstream-body/file', size_bytes: pdf.length, chunks_only: true }] },
  ]) {
    const f = fixture(options);
    const response = await f.invoke('cleanup', { credential: caller, cleanupSecret: cleanup });
    assert.equal(response.status, 503);
    assert.equal(f.calls.length, 1);
  }
  assert.deepEqual(warnings.mock.calls.map(call => JSON.parse(call.arguments[0])), [
    { event: 'workforce_cleanup', stage: 'claim', outcome: 'failed', upstream_status: 403 },
    { event: 'workforce_cleanup', stage: 'claim', outcome: 'failed' },
  ]);
});

test('uploads binary and validates a PDF in the group bucket using the bound receipt', async () => {
  const f = fixture();
  assert.equal((await f.invoke('upload', { body: pdf, origin: 'https://app.invalid' })).status, 200);
  assert.equal((await (await f.invoke('validate')).json()).state, 'validated');
  assert.equal((await f.invoke('validate')).status, 200);
  assert.equal(f.calls.filter(route => route.endsWith('/file')).length, 1);
});

test('a failed finalization after archive never reports success', async () => {
  const f = fixture({ finalization: 403 });
  assert.equal((await f.invoke('validate')).status, 503);
  assert.equal(f.receipt.state, 'validating');
});

test('bad content and read-only contexts fail closed', async () => {
  let f = fixture({ bytes: Buffer.from('%PDF-1.7\n/JavaScript\n%%EOF\n') });
  assert.equal((await (await f.invoke('validate')).json()).state, 'rejected');
  assert(!f.calls.some(route => route.endsWith('/file')));
  f = fixture({ canUpload: false });
  assert.equal((await f.invoke('upload', { body: pdf })).status, 403);
  assert(!f.calls.some(route => route.startsWith('/storage/')));
});
