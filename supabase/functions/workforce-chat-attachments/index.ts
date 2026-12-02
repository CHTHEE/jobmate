// Basic content validation only; never marks a file malware-free.
import { validateFile } from '../_shared/chat_basic/validate.mjs';
import { attachmentHandler, boundedBody, MAX_BYTES, sha256 } from '../_shared/chat_basic/protocol.mjs';

const BUCKET = 'jobmate-workforce-chat-files';
const rpcNames: Record<string, string> = {
  get_chat_attachment_basic_v1: 'get_workforce_attachment_v1',
  prepare_chat_attachment_upload_basic_v1: 'prepare_workforce_attachment_upload_v1',
  prepare_chat_attachment_validation_basic_v1: 'prepare_workforce_attachment_validation_v1',
  finish_chat_attachment_validation_basic_v1: 'finish_workforce_attachment_validation_v1',
  claim_expired_chat_attachments_basic_v1: 'claim_expired_workforce_attachments_v1',
  complete_chat_attachment_cleanup_basic_v1: 'complete_workforce_attachment_cleanup_v1',
};

const env = (name: string) => Deno.env.get(name) ?? '';
const base = env('SUPABASE_URL');
const anon = env('SUPABASE_ANON_KEY');
const service = env('SUPABASE_SERVICE_ROLE_KEY');
const cleanupKey = env('WORKFORCE_CHAT_CLEANUP_SECRET');
const cleanupReady = !!base && !!service && cleanupKey.length >= 32;
const cleanupConfigured = cleanupReady && !!anon;
const enabled = env('WORKFORCE_CHAT_ATTACHMENTS_ENABLED') === 'true' && cleanupReady;
class UpstreamError extends Error {
  readonly status: number;
  constructor(status: number) {
    super('Upstream request failed');
    this.status = status;
  }
}
async function checked(response: Response) {
  if (!response.ok) throw new UpstreamError(response.status);
  return response;
}
function headers(token: string) {
  return { apikey: token === service ? service : anon, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
}
function readBearer(request: Request) {
  const value = request.headers.get('authorization') ?? '';
  return value.startsWith('Bearer ') && value.length >= 20 ? value.slice(7) : null;
}
function bearer(request: Request) {
  const token = readBearer(request);
  if (token === null) throw Error('auth');
  return token;
}
const credentialEncoder = new TextEncoder();
async function credentialMatch(value: string | null, expected: string) {
  // SHA-256 produces fixed-length hex strings. Compare every position.
  const [supplied, configured] = await Promise.all([
    sha256(credentialEncoder.encode(value ?? '')),
    sha256(credentialEncoder.encode(expected)),
  ]);
  let mismatch = 0;
  for (let i = 0; i < supplied.length; i++) {
    mismatch |= supplied.charCodeAt(i) ^ configured.charCodeAt(i);
  }
  if (!value) return 'missing_or_invalid';
  return mismatch === 0 ? 'match' : 'mismatch';
}
async function rpc(token: string, name: string, args: unknown, callerCleanup = false) {
  const endpoint = rpcNames[name];
  if (!endpoint) throw Error('Unknown attachment operation');
  const response = await checked(await fetch(`${base}/rest/v1/rpc/${endpoint}`, {
    method: 'POST',
    headers: callerCleanup
      ? { apikey: anon, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }
      : headers(token),
    ...(callerCleanup ? { redirect: 'error' as const } : {}),
    body: JSON.stringify(args), signal: AbortSignal.timeout(20000),
  }));
  const returnsVoid = name === 'finish_chat_attachment_validation_basic_v1' ||
    name === 'complete_chat_attachment_cleanup_basic_v1';
  if (returnsVoid && response.status === 204) return null;
  const text = await response.text();
  if (returnsVoid && text.trim() === '') return null;
  // JSON-returning RPCs must still reject empty/malformed responses. Failed HTTP
  // requests were rejected above; an empty error response is never success.
  return JSON.parse(text);
}
function objectUrl(path: string) { return `${base}/storage/v1/object/${BUCKET}/${path}`; }
async function download(path: string) {
  const response = await checked(await fetch(objectUrl(path), { headers: headers(service), signal: AbortSignal.timeout(20000) }));
  return boundedBody(response, MAX_BYTES);
}
const observeCleanup = async <T>(stage: string, operation: () => Promise<T>): Promise<T> => {
  try {
    const result = await operation();
    console.info(JSON.stringify({ event: 'workforce_cleanup', stage, outcome: 'ok' }));
    return result;
  } catch (failure) {
    console.warn(JSON.stringify({ event: 'workforce_cleanup', stage, outcome: 'failed',
      ...(failure instanceof UpstreamError ? { upstream_status: failure.status } : {}) }));
    throw failure;
  }
};
const deps = {
  enabled, origin: env('WORKFORCE_CHAT_ALLOWED_ORIGIN'),
  async authenticate(request: Request) {
    const token = bearer(request);
    await checked(await fetch(`${base}/auth/v1/user`, { headers: headers(token), signal: AbortSignal.timeout(10000) }));
  },
  async authorizeCleanup() { throw Error('Cleanup handler required'); },
  userRpc: (request: Request, name: string, args: unknown) => rpc(bearer(request), name, args),
  serviceRpc: (name: string, args: unknown) => rpc(service, name, args),
  download,
  async putImmutable(path: string, bytes: Uint8Array, mime: string) {
    const response = await fetch(objectUrl(path), { method: 'POST', headers: {
      ...headers(service), 'Content-Type': mime, 'Cache-Control': 'no-cache, max-age=0',
      'x-upsert': 'false',
    }, body: bytes.slice().buffer, signal: AbortSignal.timeout(20000) });
    if (response.ok) return;
    // Supabase versions return 400/409 for duplicate paths; content equality,
    // not the status code, is the authoritative retry condition.
    if (await sha256(await download(path)) !== await sha256(bytes)) throw Error('conflict');
  },
  async remove(paths: string[]) {
    await checked(await fetch(`${base}/storage/v1/object/${BUCKET}`, { method: 'DELETE', headers: headers(service),
      body: JSON.stringify({ prefixes: paths }), signal: AbortSignal.timeout(20000) }));
  },
  async validate(bytes: Uint8Array, row: { original_name: string; mime_type: string }) {
    const receipt = { sha256: await sha256(bytes), size_bytes: bytes.length,
      mime_type: row.mime_type, engine: 'basic-type-validation-no-antivirus-v1' };
    try { validateFile(bytes, row.original_name, row.mime_type); return { ...receipt, verdict: 'validated' }; }
    catch (_) { return { ...receipt, verdict: 'rejected' }; }
  },
};
const attachment = attachmentHandler(deps);
Deno.serve((request: Request) => {
  if (new URL(request.url).searchParams.get('op') !== 'cleanup') return attachment(request);
  if (!cleanupConfigured && request.method === 'POST') {
    console.warn(JSON.stringify({ event: 'workforce_cleanup', stage: 'configuration', outcome: 'failed' }));
  }
  const caller = readBearer(request);
  return attachmentHandler({
    ...deps,
    enabled: cleanupConfigured,
    async authorizeCleanup(request: Request) {
      await observeCleanup('request_check', async () => {
        // PostgREST verifies the JWT and enforces the service_role-only
        // grant on the actual cleanup claim before Storage can be touched.
        if (!caller || !/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(caller) ||
            await credentialMatch(request.headers.get('x-cleanup-secret'), cleanupKey) !== 'match') {
          throw Error('auth');
        }
      });
    },
    async serviceRpc(name: string, args: unknown) {
      if (!caller) throw Error('auth');
      if (name === 'claim_expired_chat_attachments_basic_v1') {
        return observeCleanup('claim', async () => {
          const rows = await rpc(caller, name, args, true);
          const uuid = '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}';
          const path = new RegExp(`^${uuid}/${uuid}/(${uuid})/file$`);
          if (!Array.isArray(rows) || rows.length > 50 || rows.some(row =>
            !row || typeof row.storage_path !== 'string' ||
            path.exec(row.storage_path)?.[1] !== row.attachment_id ||
            typeof row.attachment_id !== 'string' ||
            !Number.isSafeInteger(row.size_bytes) || row.size_bytes < 1 || row.size_bytes > MAX_BYTES ||
            typeof row.chunks_only !== 'boolean')) throw Error('Malformed cleanup claim');
          return rows;
        });
      }
      return observeCleanup('complete', () => rpc(caller, name, args, true));
    },
    remove: (paths: string[]) => observeCleanup('storage_delete', () => deps.remove(paths)),
  })(request);
});
