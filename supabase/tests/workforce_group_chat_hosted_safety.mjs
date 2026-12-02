import assert from 'node:assert/strict';
import { readFile, realpath } from 'node:fs/promises';
import { isAbsolute, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

export const fixtureRoles = ['owner', 'part', 'full', 'foreign'];
const runPattern = /^[a-z0-9]{12}$/;
const refPattern = /^[a-z0-9]{20}$/;
const uuidPattern = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const originPattern = /^https:\/\/([a-z0-9]{20})\.supabase\.co\/?$/;
const repo = new URL('../../', import.meta.url);

function claim(token, message) {
  try {
    if (typeof token === 'string' && /^[\w-]+\.[\w-]+\.[\w-]+$/.test(token)) {
      return JSON.parse(Buffer.from(token.split('.')[1], 'base64url'));
    }
  } catch { /* Never print a token or its contents. */ }
  throw new Error(message);
}

function matchesMarker(metadata, runId, label, companyId) {
  return metadata?.workforce_chat_qa_run === runId &&
    metadata.workforce_chat_qa_role === label && metadata.workforce_chat_qa_company_id === companyId;
}

export function readClientConfig(text) {
  const settings = new Map();
  for (const line of text.split(/\r?\n/)) {
    const match = /^\s*(SUPABASE_URL|SUPABASE_PUBLISHABLE_KEY)\s*=\s*(.*?)\s*$/.exec(line);
    if (!match) continue;
    assert(!settings.has(match[1]), 'The app client configuration contains a duplicate setting');
    settings.set(match[1], match[2].replace(/^(["'])(.*)\1$/, '$2'));
  }
  return { url: settings.get('SUPABASE_URL'), apiKey: settings.get('SUPABASE_PUBLISHABLE_KEY') };
}

export function validateHostedRun({ target, approval, config, manifest, now = Date.now() }) {
  const projectRef = originPattern.exec(target)?.[1];
  assert(projectRef && target === target.trim() && originPattern.exec(config.url)?.[1] === projectRef,
    'Set the canonical HTTPS origin of the existing JobMate project in WORKFORCE_CHAT_TEST_URL');
  assert(manifest?.projectRef === projectRef && refPattern.test(manifest.projectRef) &&
    manifest.runId?.length === 12 && runPattern.test(manifest.runId),
    'Fixture manifest requires the same project ref and a 12-character lowercase run ID');
  const { runId, companyId, foreignCompanyId } = manifest;
  assert(approval === `approved:${projectRef}:${runId}`, 'Explicit approval for this hosted project and synthetic run is required');
  assert(uuidPattern.test(companyId) && uuidPattern.test(foreignCompanyId) && companyId !== foreignCompanyId,
    'Two distinct synthetic company IDs are required');

  const { apiKey } = config;
  if (!/^sb_publishable_[\w-]+$/.test(apiKey)) {
    const legacy = claim(apiKey, 'The app key must be a publishable or legacy anon key');
    assert(legacy?.role === 'anon' && legacy.ref === projectRef, 'The app key must be public and belong to the approved project');
  }
  assert(Object.keys(manifest.actors ?? {}).length === fixtureRoles.length, 'Exactly four synthetic actors are required');
  const url = new URL(target);
  const actors = fixtureRoles.map((label) => {
    const actor = manifest.actors[label];
    assert(uuidPattern.test(actor?.id), `Missing or invalid ${label} fixture ID`);
    const email = `workforceqa-${runId}-${label}@example.invalid`;
    const company = label === 'foreign' ? foreignCompanyId : companyId;
    const claims = claim(actor.accessToken, `The ${label} fixture requires an access token`);
    const expires = claims?.exp;
    assert(claims?.sub === actor.id && claims.iss === `${url.origin}/auth/v1` &&
      claims.role === 'authenticated' && claims.aud === 'authenticated' && claims.email === email &&
      claims.is_anonymous !== true && Number.isSafeInteger(expires) && expires > now / 1000 + 120 &&
      matchesMarker(claims.app_metadata, runId, label, company), `The ${label} JWT does not match the approved synthetic identity`);
    return { label, id: actor.id, token: actor.accessToken, email, companyId: company };
  });
  assert(new Set(actors.map((actor) => actor.id)).size === fixtureRoles.length, 'Fixture IDs must be distinct');
  return { url, apiKey, actors, runId };
}

export function confirmHostedActor(actor, user, runId) {
  assert(user?.id === actor.id && user.email === actor.email && user.role === 'authenticated' &&
    user.is_anonymous !== true && matchesMarker(user.app_metadata, runId, actor.label, actor.companyId),
    `Supabase Auth did not confirm the ${actor.label} fixture`);
}

export async function readHostedRun(env = process.env) {
  assert(env.WORKFORCE_CHAT_TEST_FIXTURES && isAbsolute(env.WORKFORCE_CHAT_TEST_FIXTURES),
    'Supply the absolute path to a private fixture manifest outside the repository');
  const [root, fixturePath] = await Promise.all([
    realpath(fileURLToPath(repo)), realpath(env.WORKFORCE_CHAT_TEST_FIXTURES),
  ]);
  const fixtureRelative = relative(root, fixturePath);
  assert(isAbsolute(fixtureRelative) || fixtureRelative.startsWith(`..${sep}`),
    'Keep access tokens outside the repository');
  let manifest;
  try {
    manifest = JSON.parse((await readFile(fixturePath, 'utf8')).replace(/^\uFEFF/, ''));
  } catch { throw new Error('Cannot read the private fixture manifest as JSON'); }
  return validateHostedRun({
    target: env.WORKFORCE_CHAT_TEST_URL,
    approval: env.WORKFORCE_CHAT_TEST_APPROVAL,
    config: readClientConfig(await readFile(new URL('.env', repo), 'utf8')),
    manifest,
  });
}
