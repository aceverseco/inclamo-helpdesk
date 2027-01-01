// Tests of the stand-in agent itself: it must refuse what the AI service
// refuses (docs/ai-connector.md §2.1), or the end-to-end tests prove nothing.
//   node --test e2e/stand-in-agent/server.test.mjs
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createHmac, randomUUID } from 'node:crypto';
import { createStandIn, problemOfCommentTurn, verify } from './server.mjs';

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
      const tiktok = tiktokAnswer(request.method, request.url, body ? JSON.parse(body) : null);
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

const json = async response => {
  const text = await response.text();
  return text ? JSON.parse(text) : null;
};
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

test('a quiet agent takes its turns, does nothing in them, and answers again when it is no longer quiet', async () => {
  const { connection_id: id } = await connect();
  const turns = async () => (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.kind === 'turn' && entry.connection_id === id);
  const deliver = async body => {
    const raw = JSON.stringify(body);
    assert.equal((await post(`/webhooks/${id}`, raw, signed(raw))).status, 200);
    await agent.idle();
  };
  assert.equal((await post('/__e2e/turns', { quiet: true })).status, 400);
  // Of another account: this one goes on.
  await post('/__e2e/turns', { account_id: 77, quiet: true });
  calls.length = 0;
  await deliver(event({ content: 'First' }));
  assert.equal(calls.length, 1);

  assert.deepEqual((await post('/__e2e/turns', { account_id: 1, quiet: true })).body, { account_id: 1, quiet: true });
  calls.length = 0;
  await deliver(event({ id: 902, content: 'I want a person' }));
  // Not a message it would answer.
  await deliver(event({ id: 903, message_type: 'outgoing', sender: { type: 'user' } }));
  assert.equal(calls.length, 0);

  await post('/__e2e/turns', { account_id: 1, quiet: false });
  await deliver(event({ id: 904, content: 'Third' }));
  assert.equal(calls.length, 1);
  assert.deepEqual((await turns()).map(({ conversation_id: conversation, message_id: message, content, quiet }) => [conversation, message, content, quiet]), [
    [41, 901, 'First', false], [41, 902, 'I want a person', true], [41, 904, 'Third', false],
  ]);
});

test("answers with the texts a test gives, at once or when it is let go, and only that account's agent", async () => {
  const { connection_id: id } = await connect();
  const log = async kind => (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.kind === kind);
  const deliver = async body => {
    const raw = JSON.stringify(body);
    assert.equal((await post(`/webhooks/${id}`, raw, signed(raw))).status, 200);
  };
  const said = () => calls.filter(call => call.method === 'POST').map(call => [call.url.split('/').slice(-2).join('/'), call.body.content]);
  const text = '**Yes**, it is.\n\n- one\n- two';
  for (const wrong of [{ answers: [] }, { account_id: 1, answers: 'Yes' }, { account_id: 1, answers: [{ txt: 'Yes' }] }, { account_id: 1, answers: [{ text: 5 }] }]) {
    assert.equal((await post('/__e2e/answers', wrong)).status, 400, JSON.stringify(wrong));
  }

  // In place of its rules, by which the word "person" would hand over.
  await post('/__e2e/answers', { account_id: 77, answers: [{ text: 'Another account' }] });
  assert.equal((await post('/__e2e/answers', { account_id: 1, answers: [{ asked: 'blue', text: 'In blue too', hold: true }, { text }] })).status, 200);
  calls.length = 0;
  await deliver(event({ content: 'I want a person' }));
  await agent.idle();
  assert.deepEqual(said(), [['41/reply', text]]);

  // Held: the turn is taken, and nothing is said until the test lets go.
  calls.length = 0;
  const before = (await log('held')).length;
  await deliver(event({ id: 905, content: 'And in blue?' }));
  for (let attempt = 0; attempt < 100 && (await log('held')).length === before; attempt += 1) await new Promise(resolve => setTimeout(resolve, 10));
  assert.deepEqual((await log('held')).slice(before).map(entry => [entry.conversation_id, entry.message_id]), [[41, 905]]);
  assert.deepEqual(said(), []);
  assert.deepEqual((await post('/__e2e/release', {})).body, { released: 1 });
  await agent.idle();
  assert.deepEqual(said(), [['41/reply', 'In blue too']]);
  assert.equal((await log('action')).at(-1).status, 200);

  // By its rules again.
  await post('/__e2e/answers', { account_id: 1 });
  calls.length = 0;
  await deliver(event({ id: 906, content: 'And in blue?' }));
  await agent.idle();
  assert.deepEqual(said(), [['41/reply', 'Hello, I am the AI agent. How can I help?']]);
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

test('says "not now" to a voice session with the moment it is told, or stays silent', async () => {
  const { connection_id: id } = await connect();
  const ask = () => post(`/connections/${id}/voice-sessions`, { contract: 1, inbox_id: 3, visitor: { ip: '203.0.113.7' } }, { Authorization: `Bearer ${token}` });

  await post('/__e2e/voice', { mode: 'not_now', available_at: '2027-02-01T00:00:00Z' });
  const named = await ask();
  await post('/__e2e/voice', { mode: 'not_now', error: 'not_served' });
  const unnamed = await ask();
  await post('/__e2e/voice', { mode: 'silent', delay_ms: 200 });
  const started = Date.now();
  const silent = await ask();
  await post('/__e2e/voice', {});

  assert.deepEqual([named.status, named.body.error, named.body.available_at], [409, 'allowance_used', '2027-02-01T00:00:00Z']);
  assert.deepEqual([unnamed.status, unnamed.body.error, 'available_at' in unnamed.body], [409, 'not_served', false]);
  assert.equal(silent.status, 503);
  assert.ok(Date.now() - started >= 190, 'the answer came at once');
  assert.equal((await ask()).status, 201);
});

test("tells the helpdesk whether voice calls can be taken, with the account's token or another account's, also before it refuses a session", async () => {
  const { connection_id: id } = await connect();
  const { account_id: accountId } = await (await fetch(`${agentUrl}/__e2e/connection`)).json();
  const off = { available: false, until: '2027-02-01T00:00:00Z', reason: 'allowance_used' };
  const told = () => calls.filter(call => call.method === 'PUT' && call.url.endsWith('/inclamo/ai/voice'));
  const before = told().length;

  const { body: pairing } = await post('/__e2e/tokens', {});
  await post('/connections', {
    contract: 1, helpdesk_url: helpdeskUrl, account: { id: 909, name: 'Neighbour' }, bot: { id: 9, access_token: 'token-of-the-neighbour', secret }, inbox_ids: [5],
  }, { Authorization: `Bearer ${pairing.token}` });

  const answer = await post('/__e2e/voice-state', { account_id: accountId, message: off });
  await post('/__e2e/voice-state', { account_id: accountId, as_account_id: 909, message: off });
  await post('/__e2e/voice', { mode: 'not_now', meanwhile: { available: true } });
  const refused = await post(`/connections/${id}/voice-sessions`, { contract: 1, inbox_id: 3, visitor: { ip: '203.0.113.7' } }, { Authorization: `Bearer ${token}` });
  await post('/__e2e/voice', {});

  assert.equal(answer.body.status, 200);
  assert.equal(refused.status, 409);
  const [first, stranger, second] = told().slice(before);
  assert.deepEqual(first, { method: 'PUT', url: `/api/v1/accounts/${accountId}/inclamo/ai/voice`, token, body: { contract: 1, ...off } });
  assert.deepEqual([stranger.url, stranger.token], [first.url, 'token-of-the-neighbour']);
  assert.deepEqual([second.token, second.body], [token, { contract: 1, available: true }]);
  assert.equal(told().length, before + 3);
  const log = (await (await fetch(`${agentUrl}/__e2e/log`)).json()).log.filter(entry => entry.connection_id === id);
  assert.deepEqual(log.slice(-3).map(entry => entry.outcome ?? entry.available), [false, 'not_now', true]);
  assert.ok(!JSON.stringify(log).includes(token), 'the log keeps the token');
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

// A question about two comments of one shopper (docs/ai-connector.md §1.7).
const commentTurn = (overrides = {}) => ({
  contract: 1,
  turn_id: randomUUID(),
  asked_by: 'comment',
  source: { network: 'facebook', name: 'Example Boots' },
  post: {
    kind: 'post', caption: 'Winter boots are back', permalink: null, published_at: null, link: null,
    product: { title: 'Winter boots', url: 'https://shop.example.com/products/winter-boots', price: '99.00', currency: 'EUR', available: true, options: [{ name: 'Size', values: ['42'] }] },
  },
  comments: [{ id: 811, text: 'How much?', written_at: '2026-12-02T10:03:00Z' }, { id: 812, text: 'And in brown?', written_at: '2026-12-02T10:04:00Z' }],
  earlier: [{ from: 'store', text: 'Hi @…!', written_at: '2026-12-02T10:01:00Z' }],
  reply: { max_length: 7985, language: null },
  ...overrides,
});
const ask = (id, turn, bearerToken = token) => post(`/connections/${id}/comment-turns`, turn, { Authorization: `Bearer ${bearerToken}` });
const turnsOf = async accountId => (await (await fetch(`${agentUrl}/__e2e/comment-turns?account_id=${accountId}`)).json()).turns;

test('takes a question about comments, once however often it comes, and keeps it until the test decides it', async () => {
  const { connection_id: id } = await connect();
  const turn = commentTurn();
  calls.length = 0;

  const answers = [await ask(id, turn, 'another-token'), await ask(id, turn), await ask(id, turn)];

  assert.deepEqual(answers.map(answer => answer.status), [401, 202, 202]);
  const [kept] = (await turnsOf(1)).filter(one => one.turn.turn_id === turn.turn_id);
  assert.deepEqual([kept.arrivals, kept.turn, kept.decisions], [2, turn, []]);
  assert.deepEqual([await turnsOf(2), calls], [[], []]);

  const { body: said } = await post('/__e2e/comment-decision', { turn_id: turn.turn_id, decision: { text: 'It costs 99 EUR', category: 'product_question' } });

  assert.equal(said.status, 200);
  assert.deepEqual(calls, [{
    method: 'POST', url: `/api/v1/accounts/1/inclamo/comment-turns/${turn.turn_id}/decision`, token,
    body: { category: 'product_question', disposition: 'reply', urgent: false, covers: [811, 812], target: 812, text: 'It costs 99 EUR', language: 'en' },
  }]);
  assert.equal((await turnsOf(1)).at(-1).decisions.length, 1);
  assert.equal((await post('/__e2e/comment-decision', { turn_id: 'nothing' })).status, 404);
});

test("decides at once what the test's rules are for, and keeps the rest", async () => {
  const { connection_id: id } = await connect();
  await post('/__e2e/comment-turns', { account_id: 1, decisions: [{ asked: 'broken', category: 'complaint', disposition: 'handoff', urgent: true }, { asked: 'brown', text: 'Yes' }] });
  const [answered, kept] = [commentTurn(), commentTurn({ comments: [{ id: 813, text: 'Hello', written_at: '2026-12-02T10:05:00Z' }] })];
  calls.length = 0;

  await ask(id, answered);
  await ask(id, kept);
  await agent.idle();
  await post('/__e2e/comment-turns', { account_id: 1 });

  assert.deepEqual(calls.map(call => [call.url.split('/').at(-2), call.body.text, call.body.category]), [[answered.turn_id, 'Yes', 'product_question']]);
  assert.ok(!('asked' in calls[0].body), 'the rule itself went to the helpdesk');
});

test('can be switched to know no comments, to refuse and to fail, for one account', async () => {
  const { connection_id: id } = await connect();
  const turn = commentTurn();
  const switched = async rules => {
    await post('/__e2e/comment-turns', rules);
    return (await ask(id, turn)).status;
  };

  const statuses = [
    await switched({ account_id: 1, mode: 'unknown' }), await switched({ account_id: 1, mode: 'refuse' }), await switched({ account_id: 1, mode: 'failing' }),
    await switched({ account_id: 1, mode: 'failing', status: 429 }),
  ];

  assert.deepEqual(statuses, [404, 403, 503, 429]);
  assert.equal((await turnsOf(1)).filter(one => one.turn.turn_id === turn.turn_id).length, 0, 'a turn it did not take was kept');
  await post('/__e2e/comment-turns', { account_id: 999, mode: 'unknown' });
  assert.equal(await switched({ account_id: 1 }), 202);
  assert.equal((await post('/__e2e/comment-turns', { mode: 'unknown' })).status, 400);
});

test('refuses a question about comments that is not one of the contract', async () => {
  const { connection_id: id } = await connect();
  const right = commentTurn();
  const { product } = right.post;
  const wrong = {
    contract: { contract: 2 }, turn_id: { turn_id: '' }, asked_by: { asked_by: 'robot' }, source: { source: { network: 'threads', name: 'Shop' } },
    post: { post: { ...right.post, caption: undefined } }, product: { post: { ...right.post, product: { ...product, price: 99 } } },
    comments: { comments: [] }, earlier: { earlier: [{ from: 'Alice', text: 'Hi', written_at: '2026-12-02T10:01:00Z' }] }, reply: { reply: {} },
  };

  assert.deepEqual(Object.values(wrong).map(facts => problemOfCommentTurn({ ...right, ...facts })), Object.keys(wrong));
  assert.equal(problemOfCommentTurn(right), null);
  assert.equal(problemOfCommentTurn({ ...right, post: { ...right.post, product: null, link: 'https://example.com/sale' } }), null);
  assert.equal(problemOfCommentTurn(null), 'contract');
  assert.equal((await ask(id, { ...right, comments: [] })).status, 400);
});

test('closes no connection a test keeps for its next call', async () => {
  const { headers } = await fetch(`${agentUrl}/__e2e/log`);

  assert.deepEqual([headers.get('connection'), headers.get('keep-alive')], ['keep-alive', null], 'a time after which it is closed');
});

test('keeps no token or secret in its log', async () => {
  const log = await (await fetch(`${agentUrl}/__e2e/log`)).text();

  assert.ok(!log.includes(token));
  assert.ok(!log.includes(secret));
});
