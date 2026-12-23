// Tests of the stand-in agent itself: it must refuse what the AI service
// refuses (docs/ai-connector.md §2.1), or the end-to-end tests prove nothing.
//   node --test e2e/stand-in-agent/server.test.mjs
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createHmac, randomUUID } from 'node:crypto';
import { createStandIn, verify } from './server.mjs';

let agent;
let agentUrl;
let helpdesk;
let helpdeskUrl;
const calls = [];

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${server.address().port}`)));

// The helpdesk's answers in the TikTok Shop conversations 61 to 64: the
// buyer's one order, another buyer's order answered as unknown, a product
// that is not live refused, and any other card sent.
function tiktokAnswer(method, url, body) {
  const match = url.match(/\/inclamo\/ai\/conversations\/(6[1-4])\/(.*)$/);
  if (!match) return null;
  const [, , rest] = match;
  if (method === 'GET' && rest === 'messages') return [200, { channel: 'tiktok_shop', shopper_files: 0, messages: [{ id: 1, role: 'shopper', text: 'Hello', files: [] }] }];
  if (method === 'GET' && rest === 'tiktok/orders') return [200, { orders: [{ id: '576000000000000101', status: 'IN_TRANSIT' }] }];
  if (method === 'GET' && rest.startsWith('tiktok/orders/')) return [404, { error: 'order_not_found', message: 'No such order of the buyer.' }];
  if (method === 'POST' && rest === 'tiktok/cards' && body?.type === 'product') return [422, { error: 'product_not_live', message: 'Not live.' }];
  if (method === 'POST' && rest === 'tiktok/cards') return [201, { id: 905 }];
  if (method === 'POST' && rest === 'reply') return [201, { id: 906 }];
  return null;
}

// The comment that waits in the conversations 51 to 55 (docs/ai-connector.md §5.6):
// under an Instagram post with a confirmed product, but 55 under a TikTok video.
const COMMENTS = { 51: 'Win at our casino', 52: 'My number is 555 0100 4477', 53: 'How much is it?', 54: 'Is it oak?', 55: 'I want one' };
function commentAnswer(method, url, body) {
  const [, id, rest] = url.match(/\/inclamo\/ai\/conversations\/(5[1-5])\/comment(.*)$/) || [];
  if (!id) return null;
  const tiktok = id === '55';
  if (method === 'GET') {
    return [200, {
      platform: tiktok ? 'tiktok' : 'instagram', post: { id: '31', product: { product_id: 'gid://shopify/Product/8123' } }, thread: [],
      comment: { id: `9${id}`, text: COMMENTS[id], author: 'Jamie' }, allowed: { reply: true, send_product: !tiktok, private_message: !tiktok, hide: true, like: true },
      where_to_buy: tiktok ? 'basket' : null,
    }];
  }
  if (rest === '/finish') return [200, { status: 'resolved' }];
  return [200, body.action === 'reply' ? { outcome: 'draft', id: '7' } : { outcome: 'done', id: '6' }];
}

before(async () => {
  // A helpdesk that records what the stand-in asks of it.
  helpdesk = createServer((request, response) => {
    let body = '';
    request.on('data', chunk => (body += chunk));
    request.on('end', () => {
      calls.push({ method: request.method, url: request.url, token: request.headers.api_access_token, body: body ? JSON.parse(body) : null });
      // The protected reply of a conversation the team took is refused.
      if (request.url.endsWith('/inclamo/ai/conversations/88/reply')) {
        response.writeHead(409, { 'Content-Type': 'application/json' });
        response.end(JSON.stringify({ error: 'conversation_not_pending', status: 'open' }));
        return;
      }
      // Conversations 61 to 64 are TikTok Shop conversations (docs/ai-connector.md §5.5).
      // Conversations 51 to 55 hold comments (§5.6).
      const tiktok = tiktokAnswer(request.method, request.url, body ? JSON.parse(body) : null) || commentAnswer(request.method, request.url, body ? JSON.parse(body) : null);
      if (tiktok) {
        response.writeHead(tiktok[0], { 'Content-Type': 'application/json' });
        response.end(JSON.stringify(tiktok[1]));
        return;
      }
      response.writeHead(200, { 'Content-Type': 'application/json' });
      response.end(JSON.stringify({ shopper_files: 1 }));
    });
  });
  helpdeskUrl = await listen(helpdesk);
  const port = await new Promise(resolve => {
    const probe = createServer().listen(0, '127.0.0.1', () => {
      const { port: free } = probe.address();
      probe.close(() => resolve(free));
    });
  });
  agentUrl = `http://127.0.0.1:${port}`;
  agent = createStandIn({ publicUrl: agentUrl, quiet: true });
  await new Promise(resolve => agent.server.listen(port, '127.0.0.1', resolve));
});

after(() => {
  agent.server.close();
  helpdesk.close();
});

const json = async response => (response.status === 204 ? null : response.json());
const post = async (path, body, headers = {}) => {
  const response = await fetch(`${agentUrl}${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: typeof body === 'string' ? body : JSON.stringify(body) });
  return { status: response.status, body: await json(response) };
};

const secret = 'secret-of-the-test-bot';
const token = 'token-of-the-test-bot';

async function connect() {
  const { body } = await post('/__e2e/codes', {});
  const decoded = JSON.parse(Buffer.from(body.code.slice('aic1.'.length), 'base64url').toString());
  assert.equal(decoded.service_url, agentUrl);
  const registration = {
    contract: 1,
    helpdesk_url: helpdeskUrl,
    account: { id: 1, name: 'Shop' },
    bot: { id: 7, access_token: token, secret },
    phone_inbox_id: 12,
    inbox_ids: [3],
  };
  const answer = await post('/connections', registration, { Authorization: `Bearer ${decoded.token}` });
  assert.equal(answer.status, 201);
  return answer.body;
}

const event = (overrides = {}) => ({
  event: 'message_created',
  id: 901,
  content: 'Hello',
  message_type: 'incoming',
  private: false,
  // A contact as Chatwoot sends it: no `type`.
  sender: { id: 5, name: 'Shopper', contact_type: 'visitor' },
  account: { id: 1 },
  conversation: { id: 41, inbox_id: 3, status: 'pending' },
  ...overrides,
});

const signed = (raw, { timestamp = Math.floor(Date.now() / 1000), key = secret, delivery = randomUUID() } = {}) => ({
  'X-Chatwoot-Timestamp': String(timestamp),
  'X-Chatwoot-Signature': `sha256=${createHmac('sha256', key).update(`${timestamp}.${raw}`).digest('hex')}`,
  'X-Chatwoot-Delivery': delivery,
});

test('issues a code that registers once, and answers the webhook address', async () => {
  const { body: issued } = await post('/__e2e/codes', {});
  const { token: oneTime } = JSON.parse(Buffer.from(issued.code.slice(5), 'base64url').toString());
  const registration = { contract: 1, helpdesk_url: helpdeskUrl, account: { id: 2, name: 'Shop' }, bot: { id: 8, access_token: 't', secret: 's' }, inbox_ids: [1] };

  const first = await post('/connections', registration, { Authorization: `Bearer ${oneTime}` });
  const second = await post('/connections', registration, { Authorization: `Bearer ${oneTime}` });
  const unknown = await post('/connections', registration, { Authorization: 'Bearer nothing' });

  assert.equal(first.status, 201);
  assert.match(first.body.webhook_url, new RegExp(`^${agentUrl}/webhooks/`));
  assert.equal(second.status, 409);
  assert.equal(unknown.status, 401);
});

test('refuses a code it was told to refuse, in its own words', async () => {
  const { body } = await post('/__e2e/codes', { refuse: { status: 410, error: 'expired', message: 'This connection code has expired.' } });
  const { token: oneTime } = JSON.parse(Buffer.from(body.code.slice(5), 'base64url').toString());

  const answer = await post('/connections', { contract: 1 }, { Authorization: `Bearer ${oneTime}` });

  assert.equal(answer.status, 410);
  assert.deepEqual(answer.body, { error: 'expired', message: 'This connection code has expired.' });
});

test('refuses a delivery with a wrong signature', async () => {
  const { connection_id: id } = await connect();
  const raw = JSON.stringify(event());

  const wrongKey = await post(`/webhooks/${id}`, raw, signed(raw, { key: 'another-secret' }));
  const altered = await post(`/webhooks/${id}`, raw.replace('Hello', 'Hullo'), signed(raw));
  const missing = await post(`/webhooks/${id}`, raw, {});

  for (const answer of [wrongKey, altered, missing]) {
    assert.equal(answer.status, 401);
    assert.equal(answer.body.outcome, 'bad_signature');
  }
});

test('refuses a delivery whose timestamp is older than five minutes', async () => {
  const { connection_id: id } = await connect();
  const raw = JSON.stringify(event());

  const old = await post(`/webhooks/${id}`, raw, signed(raw, { timestamp: Math.floor(Date.now() / 1000) - 301 }));

  assert.equal(old.status, 401);
  assert.equal(old.body.outcome, 'old_timestamp');
  assert.equal(verify(secret, { 'x-chatwoot-timestamp': '100', 'x-chatwoot-signature': signed(raw, { timestamp: 100 })['X-Chatwoot-Signature'] }, raw, 100_000), 'valid');
});

test('takes a repeated delivery once, and replies once through the helpdesk with the bot token', async () => {
  const { connection_id: id } = await connect();
  calls.length = 0;
  const raw = JSON.stringify(event({ conversation: { id: 77, inbox_id: 3, status: 'pending' } }));
  const headers = signed(raw);

  const first = await post(`/webhooks/${id}`, raw, headers);
  const again = await post(`/webhooks/${id}`, raw, { ...headers, 'X-Chatwoot-Timestamp': headers['X-Chatwoot-Timestamp'] });
  await agent.idle();

  assert.equal(first.status, 200);
  assert.equal(first.body.outcome, 'accepted');
  assert.equal(again.status, 200);
  assert.equal(again.body.outcome, 'duplicate');
  const replies = calls.filter(call => call.url === '/api/v1/accounts/1/inclamo/ai/conversations/77/reply');
  assert.equal(replies.length, 1);
  assert.equal(replies[0].token, token);
  assert.equal(calls.filter(call => call.url.endsWith('/conversations/77/messages')).length, 0);
});

test('ends the turn when its protected reply is refused: no retry, no hand-over, no other call', async () => {
  const { connection_id: id } = await connect();
  calls.length = 0;
  const raw = JSON.stringify(event({ content: 'please resolve this', conversation: { id: 88, inbox_id: 3, status: 'pending' } }));

  assert.equal((await post(`/webhooks/${id}`, raw, signed(raw))).status, 200);
  await agent.idle();

  assert.deepEqual(calls.map(call => call.url), ['/api/v1/accounts/1/inclamo/ai/conversations/88/reply']);
  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log;
  assert.ok(log.some(entry => entry.kind === 'turn_ended' && entry.conversation_id === 88 && entry.reason === 'conversation_not_pending'));
  assert.ok(!log.some(entry => entry.kind === 'turn_failed' && entry.conversation_id === 88));
});

test('in a TikTok Shop conversation answers from the buyer\'s TikTok orders with a card, never from another buyer\'s, and with no link', async () => {
  const { connection_id: id } = await connect();
  calls.length = 0;
  const tiktok = (conversationId, content) =>
    event({ content, conversation: { id: conversationId, inbox_id: 3, status: 'pending', custom_attributes: { inclamo_channel: 'tiktok_shop' } } });
  for (const body of [tiktok(61, 'Where is my order?'), tiktok(62, 'Where is order 576000000000000999?'), tiktok(63, 'Do you have product 1729000000000000999?'), tiktok(64, 'I want a refund')]) {
    const raw = JSON.stringify(body);
    assert.equal((await post(`/webhooks/${id}`, raw, signed(raw))).status, 200);
  }
  await agent.idle();

  const path = (conversation, rest) => `/api/v1/accounts/1/inclamo/ai/conversations/${conversation}/${rest}`;
  const replies = conversation => calls.filter(call => call.url === path(conversation, 'reply')).map(call => call.body.content);
  const cards = conversation => calls.filter(call => call.url === path(conversation, 'tiktok/cards')).map(call => call.body);
  const intro = 'Hi, I am the AI assistant of this shop. ';
  assert.deepEqual(replies(61), [`${intro}Your order 576000000000000101 is in transit.`]);
  assert.deepEqual(cards(61), [{ type: 'order', order_id: '576000000000000101' }]);
  assert.deepEqual(replies(62), [`${intro}I can only see the orders of this TikTok account.`]);
  assert.deepEqual(cards(62), []);
  assert.ok(calls.some(call => call.url === path(62, 'tiktok/orders/576000000000000999')));
  assert.deepEqual(cards(63), [{ type: 'product', product_id: '1729000000000000999' }]);
  assert.deepEqual(replies(63), [`${intro}That product is not available in this shop on TikTok now.`]);
  assert.match(replies(64)[0], /in TikTok/);
  for (const text of [61, 62, 63, 64].flatMap(replies)) assert.doesNotMatch(text, /https?:|www\.|@|\.com\b/);
  assert.ok(!calls.some(call => /\/conversations\/6[1-4]\/(orders|proposals)/.test(call.url)), 'no store order call in a TikTok Shop conversation');
  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log;
  assert.ok(log.some(entry => entry.kind === 'tiktok_channel' && entry.conversation_id === 61 && entry.channel === 'tiktok_shop'));
});

test('in a conversation of comments proposes by the comment and ends its turn, never replies, and leaves a comment of no rule to the test', async () => {
  const { connection_id: id } = await connect();
  calls.length = 0;
  for (const conversationId of [51, 52, 53, 54, 55]) {
    const channel = conversationId === 55 ? 'tiktok_comment' : 'instagram_comment';
    const raw = JSON.stringify(event({ content: COMMENTS[conversationId], conversation: { id: conversationId, inbox_id: 3, status: 'pending', custom_attributes: { inclamo_channel: channel } } }));
    assert.equal((await post(`/webhooks/${id}`, raw, signed(raw))).status, 200);
  }
  await agent.idle();

  const made = conversation => calls.filter(call => call.url.includes(`/conversations/${conversation}/`) && call.method === 'POST')
    .map(call => (call.url.endsWith('/finish') ? 'finish' : `${call.body.category} ${call.body.action}`));
  assert.deepEqual(made(51), ['spam hide', 'finish']);
  assert.deepEqual(made(52), ['personal_data private_message', 'personal_data hide', 'finish']);
  assert.deepEqual(made(53), ['wants_to_buy send_product', 'wants_to_buy reply', 'finish']);
  assert.deepEqual(made(54), []);
  assert.deepEqual(made(55), ['wants_to_buy reply', 'finish']);
  assert.ok(!calls.some(call => /\/conversations\/5[1-5]\/reply$/.test(call.url)), 'no protected reply in a conversation of comments');

  const act = { comment_id: '954', category: 'product_question', language: 'en', action: 'reply', text: 'Solid oak, a secret text.' };
  assert.deepEqual((await post('/__e2e/comment-tool', { conversation_id: 54, tool: 'act', payload: act, account_id: 1 })).body, { status: 200, body: { outcome: 'draft', id: '7' } });
  assert.equal((await post('/__e2e/comment-tool', { conversation_id: 54, tool: 'delete', account_id: 1 })).status, 400);
  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log;
  assert.ok(log.some(entry => entry.kind === 'comment_act' && entry.conversation_id === 54 && entry.outcome === 'draft'));
  assert.ok(!JSON.stringify(log).includes('a secret text'));
});

test('takes no turn for its own replies, private notes, other inboxes or a conversation that is not pending', async () => {
  const { connection_id: id } = await connect();
  calls.length = 0;
  const others = [
    event({ message_type: 'outgoing', sender: { type: 'agent_bot' } }),
    event({ message_type: 'outgoing', sender: { type: 'user' }, private: true }),
    event({ conversation: { id: 41, inbox_id: 99, status: 'pending' } }),
    event({ conversation: { id: 41, inbox_id: 3, status: 'open' } }),
    { event: 'conversation_status_changed', id: 41, status: 'open', account: { id: 1 } },
  ];
  for (const body of others) {
    const raw = JSON.stringify(body);
    assert.equal((await post(`/webhooks/${id}`, raw, signed(raw))).status, 200);
  }
  await agent.idle();

  assert.equal(calls.length, 0);
});

test('answers 503 when told to, and takes deliveries again after', async () => {
  const { connection_id: id } = await connect();
  await post('/__e2e/fail', { status: 503 });
  const raw = JSON.stringify(event({ content: 'resolve' }));

  const failing = await post(`/webhooks/${id}`, raw, signed(raw));
  await post('/__e2e/fail', { status: null });
  const back = await post(`/webhooks/${id}`, raw, signed(raw));
  await agent.idle();

  assert.equal(failing.status, 503);
  assert.equal(back.status, 200);
});

test('files a finished call with the bot token, and logs its id and the answer only', async () => {
  await connect();
  calls.length = 0;
  const call = { call_id: 'c-test-1', entry: 'inbound', record: 'Resolved by the agent', turns: [{ role: 'caller', text: 'A caller turn' }] };

  const answer = await post('/__e2e/call', { call });

  assert.equal(answer.status, 200);
  assert.equal(answer.body.status, 200);
  assert.deepEqual(calls.map(entry => [entry.method, entry.url, entry.token]), [['POST', '/api/v1/accounts/1/inclamo/calls', token]]);
  assert.deepEqual(calls[0].body, call);
  const { log } = await (await fetch(`${agentUrl}/__e2e/log`)).json();
  const filed = log.filter(entry => entry.kind === 'call_filed').at(-1);
  assert.deepEqual([filed.call_id, filed.status], ['c-test-1', 200]);
  assert.ok(!JSON.stringify(filed).includes('A caller turn'));
});

test('mints a pairing token for the store app that registers once, and keeps the latest code connection as the default', async () => {
  const before = await (await fetch(`${agentUrl}/__e2e/connection`)).json();
  const { status, body: minted } = await post('/__e2e/tokens', {});
  assert.equal(status, 201);
  assert.equal(minted.service_url, agentUrl);
  const registration = { contract: 1, helpdesk_url: helpdeskUrl, account: { id: 31, name: 'Store' }, bot: { id: 9, access_token: 'pairing-bot-token', secret: 's' }, phone_inbox_id: 40, inbox_ids: [] };

  const first = await post('/connections', registration, { Authorization: `Bearer ${minted.token}` });
  const again = await post('/connections', registration, { Authorization: `Bearer ${minted.token}` });

  assert.equal(first.status, 201);
  assert.equal(again.status, 409);
  // Without an account the latest connection made with a code; with one, that account's latest.
  assert.equal((await (await fetch(`${agentUrl}/__e2e/connection`)).json()).id, before.id);
  const own = await (await fetch(`${agentUrl}/__e2e/connection?account_id=31`)).json();
  assert.deepEqual([own.id, own.inbox_ids, own.phone_inbox_id, own.via], [first.body.connection_id, [], 40, 'pairing']);
  calls.length = 0;
  await post('/__e2e/call', { account_id: 31, call: { call_id: 'c-pairing' } });
  assert.deepEqual(calls.map(entry => [entry.url, entry.token]), [['/api/v1/accounts/31/inclamo/calls', 'pairing-bot-token']]);
});

test('answers a refusal late when told to, as an AI service slower than the helpdesk', async () => {
  const { body: minted } = await post('/__e2e/tokens', { refuse: { status: 503, error: 'slow', message: 'Late.', delay_ms: 300 } });
  const started = Date.now();

  const answer = await post('/connections', { contract: 1 }, { Authorization: `Bearer ${minted.token}` });

  assert.equal(answer.status, 503);
  assert.ok(Date.now() - started >= 290, 'the answer came at once');
});

test('logs a request to an address it does not serve', async () => {
  await post('/unlisted/connections', { contract: 1 });
  const { log } = await (await fetch(`${agentUrl}/__e2e/log`)).json();

  const unknown = log.filter(entry => entry.kind === 'unknown_request').at(-1);
  assert.deepEqual([unknown.method, unknown.path], ['POST', '/unlisted/connections']);
});

// docs/ai-connector.md §1.4: the change of a connection's inboxes.
const put = async (path, body, headers = {}) => {
  const response = await fetch(`${agentUrl}${path}`, { method: 'PUT', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) });
  return { status: response.status, body: await json(response) };
};
const changeLog = async id => (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.kind === 'inbox_change' && entry.connection_id === id);

test("keeps the list of inboxes it is told with the bot's token, and takes no turn outside it", async () => {
  const { connection_id: id } = await connect();

  const refused = await put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: [5] }, { Authorization: 'Bearer another-token' });
  const changed = await put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: [5] }, { Authorization: `Bearer ${token}` });
  const again = await put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: [5] }, { Authorization: `Bearer ${token}` });

  assert.equal(refused.status, 401);
  assert.deepEqual([changed.status, again.status], [204, 204]);
  const own = await (await fetch(`${agentUrl}/__e2e/connection?account_id=1`)).json();
  assert.deepEqual(own.inbox_ids, [5]);
  assert.deepEqual((await changeLog(id)).map(entry => [entry.inbox_ids, entry.outcome]), [[[5], 'accepted'], [[5], 'accepted']]);
  calls.length = 0;
  const outside = JSON.stringify(event({ conversation: { id: 45, inbox_id: 3, status: 'pending' } }));
  const inside = JSON.stringify(event({ conversation: { id: 46, inbox_id: 5, status: 'pending' } }));
  assert.equal((await post(`/webhooks/${id}`, outside, signed(outside))).status, 200);
  assert.equal((await post(`/webhooks/${id}`, inside, signed(inside))).status, 200);
  await agent.idle();
  assert.deepEqual(calls.map(call => call.url), ['/api/v1/accounts/1/inclamo/ai/conversations/46/reply']);

  assert.equal((await put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: [] }, { Authorization: `Bearer ${token}` })).status, 204);
  assert.deepEqual((await (await fetch(`${agentUrl}/__e2e/connection?account_id=1`)).json()).inbox_ids, []);
  assert.equal((await put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: 'all' }, { Authorization: `Bearer ${token}` })).status, 400);
});

test('can be switched to refuse a change with a message, to answer 404 and to stay silent, keeping the list each time', async () => {
  const { connection_id: id } = await connect();
  const change = () => put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: [7] }, { Authorization: `Bearer ${token}` });
  const list = async () => (await (await fetch(`${agentUrl}/__e2e/connection?account_id=1`)).json()).inbox_ids;

  await post('/__e2e/inboxes', { mode: 'refuse', status: 422, error: 'plan_limit', message: 'One inbox on this plan.' });
  const refused = await change();
  await post('/__e2e/inboxes', { mode: 'unknown' });
  const unknown = await change();
  await post('/__e2e/inboxes', { mode: 'silent', delay_ms: 200 });
  const started = Date.now();
  const silent = await change();
  const waited = Date.now() - started;
  await post('/__e2e/inboxes', { mode: 'refuse', account_id: 999 });
  const elsewhere = await change();
  await post('/__e2e/inboxes', {});

  assert.deepEqual([refused.status, refused.body], [422, { error: 'plan_limit', message: 'One inbox on this plan.' }]);
  assert.equal(unknown.status, 404);
  assert.equal(silent.status, 503);
  assert.ok(waited >= 190, 'the silent answer came at once');
  assert.equal(elsewhere.status, 204, 'a switch for another account changed this one');
  assert.deepEqual(await list(), [7]);
  assert.deepEqual((await changeLog(id)).map(entry => entry.outcome), ['refused', 'unknown', 'silent', 'accepted']);
});

test('accepts a change late when told to', async () => {
  const { connection_id: id } = await connect();
  await post('/__e2e/inboxes', { mode: 'accept', delay_ms: 200 });
  const started = Date.now();

  const answer = await put(`/connections/${id}/inboxes`, { contract: 1, inbox_ids: [8] }, { Authorization: `Bearer ${token}` });
  await post('/__e2e/inboxes', {});

  assert.equal(answer.status, 204);
  assert.ok(Date.now() - started >= 190, 'the answer came at once');
});

test("gives a voice session for an inbox of the connection, with the bot's token, and can be switched to refuse it", async () => {
  const { connection_id: id } = await connect();
  const ask = (body, bearerToken = token) => post(`/connections/${id}/voice-sessions`, body, { Authorization: `Bearer ${bearerToken}` });
  const request = { contract: 1, inbox_id: 3, visitor: { ip: '203.0.113.7', time_zone: 'Europe/Kyiv' } };

  const given = await ask(request);
  const stranger = await ask(request, 'another-token');
  const otherInbox = await ask({ ...request, inbox_id: 4 });
  const invalid = await ask({ contract: 1, inbox_id: 3, visitor: {} });
  await post('/__e2e/voice', { mode: 'capped', retry_after: 45 });
  const capped = await ask(request);
  await post('/__e2e/voice', { mode: 'unknown' });
  const unknown = await ask(request);
  await post('/__e2e/voice', { mode: 'no_agent' });
  const noAgent = await ask(request);
  await post('/__e2e/voice', {});

  assert.equal(given.status, 201);
  assert.match(given.body.server_url, /^ws:\/\/127\.0\.0\.1:\d+\/media$/);
  assert.match(given.body.participant_token, /^e2e-participant-/);
  assert.match(given.body.room, /^e2e-voice-/);
  assert.deepEqual([stranger.status, otherInbox.status, otherInbox.body.error, invalid.status], [401, 403, 'inbox_not_connected', 400]);
  assert.deepEqual([capped.status, capped.body.retry_after], [429, 45]);
  assert.deepEqual([unknown.status, noAgent.status, noAgent.body.error], [404, 409, 'no_agent']);
  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.kind === 'voice_session' && entry.connection_id === id);
  assert.deepEqual(log.map(entry => entry.outcome), ['session', 'inbox_not_connected', 'capped', 'unknown', 'no_agent']);
  assert.deepEqual([log[0].inbox_id, log[0].ip_given, log[0].time_zone], [3, true, 'Europe/Kyiv']);
  assert.ok(!JSON.stringify(log).includes('203.0.113.7'), 'the log keeps the visitor address');
});

test("lists and switches the personas of the connection's agents by the AI service's rules, with the bot's token", async () => {
  const { connection_id: id } = await connect();
  const auth = (bearerToken = token) => ({ Authorization: `Bearer ${bearerToken}` });
  const read = async (bearerToken = token) => {
    const response = await fetch(`${agentUrl}/connections/${id}/personas`, { headers: auth(bearerToken) });
    return { status: response.status, body: await json(response) };
  };
  const change = async (agentId, enabled) => {
    const response = await fetch(`${agentUrl}/connections/${id}/personas`, {
      method: 'PUT', headers: { 'Content-Type': 'application/json', ...auth() }, body: JSON.stringify({ contract: 1, agent_id: agentId, enabled }),
    });
    return { status: response.status, body: await json(response) };
  };
  const state = (agent, slug) => agent.personas.find(persona => persona.slug === slug);

  const listed = await read();
  assert.equal(listed.status, 200);
  assert.equal(listed.body.contract, 1);
  const [chat, voice] = listed.body.agents;
  assert.deepEqual([chat.channel, voice.channel], ['chat', 'voice']);
  assert.deepEqual(state(chat, 'order_status'), { slug: 'order_status', name: 'Order status', description: 'Finds an order and says where it is.', enabled: true, starts: true, switchable: true });
  assert.deepEqual([state(chat, 'handoff').switchable, state(voice, 'parts_finder').switchable], [false, false]);
  assert.equal((await read('another-token')).status, 401);

  const off = await change(chat.agent_id, { order_status: false });
  assert.equal(off.status, 200);
  assert.deepEqual([off.body.agent_id, state(off.body, 'order_status').enabled, state(off.body, 'returns').starts, state(off.body, 'returns').switchable], [chat.agent_id, false, true, false]);
  const refusals = [
    await change(chat.agent_id, { returns: false }),
    await change(chat.agent_id, { handoff: false }),
    await change(voice.agent_id, { parts_finder: false }),
    await change(chat.agent_id, { nothing: true }),
    await change('another-agent', { returns: true }),
  ];
  assert.deepEqual(refusals.map(answer => [answer.status, answer.body.error]), [
    [422, 'no_persona_left'], [422, 'persona_locked'], [422, 'persona_locked'], [422, 'unknown_persona'], [422, 'unknown_agent'],
  ]);
  assert.ok(refusals.every(answer => typeof answer.body.message === 'string' && answer.body.message));
  assert.equal((await change(chat.agent_id, {})).status, 400);

  await post('/__e2e/personas', { mode: 'refuse', message: 'Not now.' });
  const refused = await change(chat.agent_id, { order_status: true });
  await post('/__e2e/personas', { mode: 'unknown' });
  const unknown = [await read(), await change(chat.agent_id, { order_status: true })];
  await post('/__e2e/personas', { reset: true });
  const after = await read();

  assert.deepEqual([refused.status, refused.body.message], [422, 'Not now.']);
  assert.deepEqual(unknown.map(answer => answer.status), [404, 404]);
  assert.equal(state(after.body.agents[0], 'order_status').enabled, true);
  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.kind === 'persona_change' && entry.connection_id === id);
  assert.deepEqual(log.map(entry => entry.outcome), ['accepted', 'refused', 'refused', 'refused', 'refused', 'refused', 'refused', 'unknown']);
  assert.deepEqual(log[0].enabled, { order_status: false });
});

test('logs the persona a delivery opens the conversation in', async () => {
  const { connection_id: id } = await connect();
  const raw = JSON.stringify(event({ id: 931, conversation: { id: 93, inbox_id: 3, status: 'pending', custom_attributes: { inclamo_persona: 'returns' } } }));
  const plain = JSON.stringify(event({ id: 932, conversation: { id: 94, inbox_id: 3, status: 'pending' } }));

  await post(`/webhooks/${id}`, raw, signed(raw));
  await post(`/webhooks/${id}`, plain, signed(plain));
  await agent.idle();

  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.kind === 'delivery' && entry.connection_id === id);
  assert.deepEqual(log.map(entry => [entry.conversation_id, entry.persona]), [[93, 'returns'], [94, null]]);
});

test('keeps no token or secret in its log', async () => {
  const log = await (await fetch(`${agentUrl}/__e2e/log`)).text();

  assert.ok(!log.includes(token));
  assert.ok(!log.includes(secret));
});
