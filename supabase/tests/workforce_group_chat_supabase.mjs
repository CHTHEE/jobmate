// Hosted JWT/PostgREST/Realtime smoke test. Uses separately approved,
// pre-provisioned synthetic actors and writes one synthetic conversation.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import { confirmHostedActor, readHostedRun } from './workforce_group_chat_hosted_safety.mjs';

const { url, apiKey, actors, runId } = await readHostedRun();
const feeds = [];

async function request(path, token, options = {}) {
  const response = await fetch(new URL(path, url), {
    ...options,
    redirect: 'error',
    signal: AbortSignal.timeout(12000),
    headers: { apikey: apiKey, 'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}) },
  });
  const data = await response.json();
  if (response.ok) return data;
  throw Object.assign(new Error(`Supabase request failed (${response.status})`), { code: data.code });
}

const rpc = (actor, name, args) => request(`/rest/v1/rpc/${name}`, actor?.token, {
  method: 'POST', body: JSON.stringify(args),
});
const inbox = (actor, id) => rpc(actor, 'list_my_workforce_chat_groups', {
  p_conversation_id: id, p_limit: 10, p_before_activity_at: null, p_before_conversation_id: null,
});
const history = (actor, id, period, before = null) => rpc(actor, 'list_workforce_chat_messages', {
  p_conversation_id: id, p_membership_id: period, p_limit: 1, p_before_sequence: before,
});
const notify = (actor) => rpc(actor, 'list_my_notifications', { p_limit: 50, p_offset: 0 });
const roster = (actor, id) => rpc(actor, 'list_workforce_chat_members', { p_conversation_id: id });
const recv = (actor, id) => request(`/rest/v1/workforce_chat_messages?select=message_id&conversation_id=eq.${id}`, actor.token);

async function eventually(check, description) {
  for (let attempt = 0; attempt < 40; attempt++) {
    if (check()) return;
    await delay(250);
  }
  throw new Error(description);
}

async function listen(actor, id, filtered = false) {
  const socketUrl = new URL('/realtime/v1/websocket', url);
  socketUrl.protocol = url.protocol === 'https:' ? 'wss:' : 'ws:';
  socketUrl.search = new URLSearchParams({ apikey: apiKey, vsn: '1.0.0' });
  const socket = new WebSocket(socketUrl);
  const topic = `realtime:workforce-chat-smoke-${randomUUID()}`;
  const feed = { socket, messages: new Set(), heartbeat: null, failed: false, stopped: false };
  feeds.push(feed);
  let joined = false;
  let ref = 1;
  const sendFrame = (frame) => socket.send(JSON.stringify(frame));
  socket.addEventListener('open', () => {
    sendFrame({ topic, event: 'phx_join', ref: '1', join_ref: '1', payload: {
      access_token: actor.token,
      config: { broadcast: { self: false }, presence: { key: '' }, private: false,
        postgres_changes: [{ event: 'INSERT', schema: 'public', table: 'workforce_chat_messages',
          ...(filtered ? { filter: `conversation_id=eq.${id}` } : {}) }] },
    } });
    feed.heartbeat = setInterval(() => {
      if (socket.readyState === WebSocket.OPEN) {
        sendFrame({ topic: 'phoenix', event: 'heartbeat', ref: String(++ref), payload: {} });
      }
    }, 15_000);
  });
  socket.addEventListener('error', () => { feed.failed = true; });
  socket.addEventListener('close', () => {
    clearInterval(feed.heartbeat);
    if (!feed.stopped) feed.failed = true;
  });
  socket.addEventListener('message', (event) => {
    try {
      const reply = JSON.parse(event.data);
      if (reply.topic !== topic) return;
      if (reply.event === 'phx_reply' && reply.ref === '1') {
        joined = reply.payload.status === 'ok' && reply.payload.response?.postgres_changes?.length === 1;
        if (!joined) feed.failed = true;
      }
      if (['phx_error', 'phx_close'].includes(reply.event) ||
          reply.event === 'system' && reply.payload.status === 'error') {
        feed.failed = true;
      }
      if (reply.event === 'postgres_changes') {
        const { record, schema, table, type } = reply.payload.data;
        assert(schema === 'public' && table === 'workforce_chat_messages' && type === 'INSERT');
        assert(record.conversation_id === id, 'A synthetic subscription received an unrelated conversation');
        feed.messages.add(record.message_id);
      }
    } catch {
      feed.failed = true;
    }
  });
  await eventually(() => {
    assert(!feed.failed, 'Realtime connection/channel failed before subscription');
    return joined;
  }, 'Realtime channel did not register postgres_changes');
  return feed;
}

function requireOpen(feed) {
  assert(!feed.failed && feed.socket.readyState === WebSocket.OPEN, 'Realtime observation requires a healthy subscription');
}

async function observeDelivery(messageId, allowed, denied) {
  const participants = [...allowed, ...denied];
  function checkSubscriptions() {
    for (const feed of participants) requireOpen(feed);
    for (const feed of denied) assert(!feed.messages.has(messageId), 'Unauthorized Realtime message delivered');
  }
  await eventually(() => {
    checkSubscriptions();
    return allowed.every((feed) => feed.messages.has(messageId));
  }, 'An authorized subscriber missed the message');
  // Allow for independent socket delivery before declaring the negative result.
  for (let sample = 0; sample < 8; sample++) {
    await delay(250);
    checkSubscriptions();
  }
}

function stop(feed) {
  feed.stopped = true;
  clearInterval(feed.heartbeat);
  feed.socket.close();
}

try {
  await Promise.all(actors.map(async (actor) => {
    const user = await request('/auth/v1/user', actor.token);
    confirmHostedActor(actor, user, runId);
  }));
  const [owner, part, full, foreign] = actors;
  const emptyInboxes = await Promise.all(actors.map((actor) => inbox(actor, null)));
  assert(emptyInboxes.every((rows) => Array.isArray(rows) && rows.length === 0),
    'Use fresh synthetic accounts with empty workforce inboxes');
  const candidates = await rpc(owner, 'list_workforce_chat_eligible_workers', {
    p_after_user_id: null, p_limit: 100, p_conversation_id: null,
  });
  const workerIds = [part.id, full.id].sort();
  assert(Array.isArray(candidates) && candidates.length === 2 &&
    candidates.map((row) => row.user_id).sort().every((id, index) => id === workerIds[index]),
    'The Employer eligibility list must contain exactly the two approved synthetic hires');
  const create = (actor, workers, name) => rpc(actor, 'create_workforce_chat_group', {
    p_name: name, p_worker_ids: workers.map((worker) => worker.id), p_client_request_id: randomUUID(),
  });
  const groupName = `Workforce Chat QA ${runId}`;
  await assert.rejects(create(owner, [part, foreign], groupName), { code: '22023' });
  await assert.rejects(create(part, [full], groupName), { code: '42501' });
  const id = await create(owner, [part, full], groupName);
  assert(typeof id === 'string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(id), 'Unexpected group-create response');
  console.log(`Synthetic run ${runId} created group ${id}`);
  const members = await roster(owner, id);
  const memberIds = [owner.id, ...workerIds].sort();
  assert(Array.isArray(members) && members.length === 3 &&
    members.map((row) => row.user_id).sort().every((member, index) => member === memberIds[index]),
    'The created roster must consist only of approved synthetic accounts');
  await assert.rejects(roster(foreign, id), { code: '42501' });
  assert.deepEqual(await inbox(foreign, id), []);
  const [ownPeriod, partPeriod, fullPeriod] = await Promise.all([owner, part, full].map(
    async (actor) => {
      const rows = await inbox(actor, id);
      assert(rows.length === 1 && rows[0].group_name === groupName &&
        rows[0].company_name === `Workforce QA ${runId} A`, 'Created group does not match the approved synthetic company');
      return rows[0].membership_id;
    },
  ));
  const [partFeed, fullFeed, foreignAll, foreignFiltered] = await Promise.all([
    listen(part, id), listen(full, id), listen(foreign, id), listen(foreign, id, true),
  ]);
  const foreignFeeds = [foreignAll, foreignFiltered];
  const previous = new Set((await notify(part)).map((row) => row.notification_id));
  const send = (actor, period, key, body) => rpc(actor, 'send_workforce_chat_message', {
    p_conversation_id: id, p_membership_id: period, p_client_request_id: key, p_body: body,
  });
  const key = randomUUID();
  const body = 'Synthetic first message';
  async function sendWithRetry() {
    for (let attempt = 0; ; attempt++) {
      try { return (await send(owner, ownPeriod, key, body))[0]; }
      catch (error) {
        if (!['55P03', '40001'].includes(error.code) || attempt >= 4) throw error;
        await delay(100 * (attempt + 1));
      }
    }
  }
  const [first, replay] = await Promise.all([sendWithRetry(), sendWithRetry()]);
  assert.deepEqual(first, replay);
  await observeDelivery(first.message_id, [partFeed, fullFeed], foreignFeeds);
  assert.deepEqual(await recv(foreign, id), []);
  const newWorkerNotices = (await notify(part)).filter(
    (n) => !previous.has(n.notification_id) && n.notification_type === 'workforce_chat_message',
  );
  assert.equal(newWorkerNotices.length, 1);
  assert.equal(newWorkerNotices[0].message, 'You have a new workforce group message.');
  assert.equal(await rpc(part, 'mark_notification_read', {
    p_notification_id: newWorkerNotices[0].notification_id,
  }), true);
  assert((await notify(part)).some((row) => row.notification_id === newWorkerNotices[0].notification_id && row.read_at),
    'The synthetic group notification was not marked read');
  assert.equal((await inbox(part, id))[0].unread_count, 1);
  await rpc(part, 'mark_workforce_chat_read', {
    p_conversation_id: id, p_membership_id: partPeriod, p_message_id: first.message_id,
  });
  assert.equal((await inbox(part, id))[0].unread_count, 0);
  assert.equal((await inbox(full, id))[0].unread_count, 1);
  await rpc(owner, 'remove_workforce_chat_member', { p_conversation_id: id, p_membership_id: partPeriod });
  await assert.rejects(history(part, id, partPeriod), { code: '42501' });
  await assert.rejects(send(part, partPeriod, randomUUID(), 'Synthetic denied send'), { code: '42501' });
  const [second] = await send(owner, ownPeriod, randomUUID(), 'Synthetic after removal');
  await observeDelivery(second.message_id, [fullFeed], [partFeed, ...foreignFeeds]);
  assert.deepEqual(await recv(part, id), []);
  await rpc(owner, 'add_workforce_chat_members', {
    p_conversation_id: id, p_worker_ids: [part.id], p_client_request_id: randomUUID(),
  });
  const newPeriod = (await inbox(part, id))[0].membership_id;
  assert.notEqual(newPeriod, partPeriod);
  assert.deepEqual(await history(part, id, newPeriod), []);
  await assert.rejects(history(part, id, partPeriod), { code: '42501' });
  assert.equal((await history(full, id, fullPeriod, second.sequence))[0].message_id, first.message_id);
  stop(partFeed);
  const reconnected = await listen(part, id);
  const [third] = await send(owner, ownPeriod, randomUUID(), 'Synthetic after rejoin');
  await observeDelivery(third.message_id, [reconnected, fullFeed], foreignFeeds);
  assert.deepEqual(await recv(part, id), [{ message_id: third.message_id }]);

  const ownerBefore = new Set((await notify(owner)).map((row) => row.notification_id));
  const [reply] = await send(part, newPeriod, randomUUID(), 'Synthetic worker reply');
  await observeDelivery(reply.message_id, [reconnected, fullFeed], foreignFeeds);
  const newOwnerNotices = (await notify(owner)).filter(
    (n) => !ownerBefore.has(n.notification_id) && n.notification_type === 'workforce_chat_message',
  );
  assert.equal(newOwnerNotices.length, 1);
  assert.equal(newOwnerNotices[0].message, 'You have a new workforce group message.');
  console.log('PASS: Supabase JWT, PostgREST/RLS, concurrent replay, notifications and authorized Realtime');
} finally {
  for (const feed of feeds) stop(feed);
}
