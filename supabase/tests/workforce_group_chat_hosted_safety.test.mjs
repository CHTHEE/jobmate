import assert from 'node:assert/strict';
import { test } from 'node:test';
import { confirmHostedActor, fixtureRoles, readClientConfig, validateHostedRun } from './workforce_group_chat_hosted_safety.mjs';

const projectRef = 'abcdefghij0123456789';
const runId = 'qa1234567890';
const origin = `https://${projectRef}.supabase.co`;
const id = (i) => `12345678-0000-4000-8000-${String(i).padStart(12, '0')}`;
const now = 1796200000000;
const token = (claims) => `synthetic.${Buffer.from(JSON.stringify(claims)).toString('base64url')}.signature`;
const marker = (label) => ({
  workforce_chat_qa_run: runId, workforce_chat_qa_role: label,
  workforce_chat_qa_company_id: label === 'foreign' ? id(20) : id(10),
});
const claims = (label, i) => ({
  sub: id(i + 1), email: `workforceqa-${runId}-${label}@example.invalid`,
  iss: `${origin}/auth/v1`, role: 'authenticated', aud: 'authenticated',
  exp: now / 1000 + 900, app_metadata: marker(label),
});
function input() {
  return {
    now, target: origin, approval: `approved:${projectRef}:${runId}`,
    config: { url: origin, apiKey: 'sb_publishable_fixture' },
    manifest: { projectRef, runId, companyId: id(10), foreignCompanyId: id(20),
      actors: Object.fromEntries(fixtureRoles.map((label, i) => [label, {
        id: id(i + 1), accessToken: token(claims(label, i)),
      }])),
    },
  };
}

test('accepts the exact HTTPS project, approval and four synthetic claims before transport', () => {
  const reviewed = validateHostedRun(input());
  assert.equal(reviewed.url.origin, origin);
  const [owner] = reviewed.actors;
  confirmHostedActor(owner, { id: owner.id, email: owner.email, role: 'authenticated', app_metadata: marker('owner') }, runId);
});

test('rejects unsafe origins, wrong project and absent approval', () => {
  for (const target of [undefined, `http://${projectRef}.supabase.co`, `${origin}:443`,
    `${origin}/rest/v1`, `${origin}?debug=1`, `${origin}\n`, `https://user@${projectRef}.supabase.co`,
    `https://${projectRef}.supabase.co.example.org`, 'http://127.0.0.1:54321']) {
    assert.throws(() => validateHostedRun({ ...input(), target }), /canonical HTTPS origin/);
  }
  assert.throws(() => validateHostedRun({ ...input(), approval: 'yes' }), /Explicit approval/);
  const other = input();
  other.manifest.projectRef = 'zyxwvutsrq0123456789';
  assert.throws(() => validateHostedRun(other), /Fixture manifest requires/);
});

test('uses the public configured key and excludes privileged and wrong-project keys', () => {
  assert.deepEqual(readClientConfig(`SUPABASE_URL='${origin}'\nSUPABASE_PUBLISHABLE_KEY=sb_publishable_fixture`), input().config);
  assert.throws(() => readClientConfig('SUPABASE_URL=x\nSUPABASE_URL=y'), /duplicate/);
  const legacy = input();
  legacy.config.apiKey = token({ role: 'anon', ref: projectRef });
  assert.doesNotThrow(() => validateHostedRun(legacy));
  for (const apiKey of ['sb_secret_fixture', token({ role: 'service_role', ref: projectRef }), token({ role: 'anon', ref: 'other' })]) {
    assert.throws(() => validateHostedRun({ ...input(), config: { url: origin, apiKey } }), /public|publishable/);
  }
});

test('rejects swapped or genuine identity claims, edited user metadata and stale JWTs', () => {
  for (const delta of [{ sub: id(900) }, { email: 'genuine@example.org' }, { exp: now / 1000 + 15 },
    { role: 'service_role' }, { app_metadata: marker('full') }, { is_anonymous: true },
    { app_metadata: {}, user_metadata: marker('part') }]) {
    const data = input();
    data.manifest.actors.part.accessToken = token({ ...claims('part', 1), ...delta });
    assert.throws(() => validateHostedRun(data), /part JWT does not match/);
  }
  const duplicate = input();
  duplicate.manifest.actors.full.id = id(2);
  duplicate.manifest.actors.full.accessToken = token({ ...claims('full', 2), sub: id(2) });
  assert.throws(() => validateHostedRun(duplicate), /distinct/);
});

test('a once valid JWT cannot substitute for the current Auth server marker', () => {
  const [owner] = validateHostedRun(input()).actors;
  assert.throws(() => confirmHostedActor(owner, {
    id: owner.id, email: owner.email, role: 'authenticated', user_metadata: marker('owner'),
  }, runId), /Auth did not confirm/);
});
