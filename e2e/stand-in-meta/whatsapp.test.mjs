// Tests of WhatsApp's part of the stand-in Meta: it must check, refuse and hide
// as Meta's pages say, or the end-to-end tests of WhatsApp numbers prove nothing.
//   node --test e2e/stand-in-meta/whatsapp.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createHmac } from 'node:crypto';
import { createStandIn, digest } from './server.mjs';

const ACCOUNT = '1010000000000001';
const NUMBER = '1020000000000001';
const OTHER = { account: '1010000000000002', number: '1020000000000002', token: 'token-of-the-other-shop' };
const TOKEN = 'token-of-the-shop';
const APP = { id: '1030000000000001', secret: 'secret-of-the-shops-app' };
const PHONE = '+380 44 111 22 33';
const BODY = { type: 'BODY', text: 'Hello {{1}}, order {{2}} is on its way.', example: { body_text: [['Maya', '1001']] } };

let server;
let url;
const listen = one => new Promise(resolve => one.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${one.address().port}`)));
const answered = async response => ({ status: response.status, body: await response.json() });
const json = body => ({ headers: { 'Content-Type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) });
const control = async (method, path, body) => answered(await fetch(`${url}/__e2e/whatsapp/${path}`, { method, ...json(body) }));
const graph = async (path, { method = 'GET', token = TOKEN, query = {}, body } = {}) => {
  const sent = json(body);
  if (token) sent.headers.Authorization = `Bearer ${token}`;
  return answered(await fetch(`${url}/v22.0/${path}?${new URLSearchParams(query)}`, { method, ...sent }));
};
const latest = async () => (await control('GET', 'requests')).body.requests.at(-1);
const fail = (id, call, answer, message) => control('POST', 'failing', { id, call, answer, message });
const send = (body, options) => graph(`${NUMBER}/messages`, { method: 'POST', body: { messaging_product: 'whatsapp', ...body }, ...options });
const text = to => ({ to, type: 'text', text: { body: 'Hello' } });
const template = (parameters, name = 'order_shipped') => ({
  to: '380501234567',
  type: 'template',
  template: { name, language: { policy: 'deterministic', code: 'en' }, components: [{ type: 'body', parameters: parameters.map(value => ({ type: 'text', text: value })) }] },
});

before(async () => {
  ({ server } = createStandIn({ quiet: true, app: {} }));
  url = await listen(server);
  await control('POST', 'numbers', { id: NUMBER, account: { id: ACCOUNT, name: 'E2E Boots' }, display_phone_number: PHONE });
  await control('POST', 'numbers', { id: OTHER.number, account: { id: OTHER.account } });
  await control('POST', 'tokens', { token: TOKEN, app: APP, accounts: [ACCOUNT] });
  await control('POST', 'tokens', { token: OTHER.token, app: { id: '1030000000000002', secret: 'secret-of-the-other-app' }, accounts: [OTHER.account] });
});
after(() => server.close());
beforeEach(() => control('POST', 'templates', { account: ACCOUNT, items: [{ name: 'order_shipped', components: [BODY] }] }));

test('the calls about other things stay with the rest of the stand-in', async () => {
  assert.deepEqual(await answered(await fetch(`${url}/__e2e/status`)), { status: 200, body: { pages: [] } });
  assert.equal((await answered(await fetch(`${url}/v25.0/me/accounts`, { headers: { Authorization: `Bearer ${TOKEN}` } }))).body.error.code, 190);
  const page = await answered(await fetch(`${url}/v25.0/118000000000901/published_posts`));
  assert.equal(page.status, 400);
});

test('a token proves the secret of its own app only', async () => {
  const proof = secret => createHmac('sha256', secret).update(TOKEN).digest('hex');

  assert.equal((await graph('me', { query: { fields: 'id', appsecret_proof: proof(APP.secret) } })).status, 200);
  const wrong = await graph('me', { query: { fields: 'id', appsecret_proof: proof('secret-of-another-app') } });
  assert.equal(wrong.status, 400);
  assert.equal(wrong.body.error.code, 100);
  assert.deepEqual((await graph('me/permissions')).body.data.map(one => one.permission), ['whatsapp_business_management', 'whatsapp_business_messaging']);
});

test('a token nobody was given, or one that has expired, is refused', async () => {
  assert.equal((await graph('me', { token: 'unknown' })).body.error.code, 190);
  assert.equal((await graph(`${ACCOUNT}/phone_numbers`, { token: null })).status, 401);
  await control('POST', 'tokens', { token: 'expired', app: APP, accounts: [ACCOUNT], is_valid: false });
  assert.equal((await graph(NUMBER, { token: 'expired' })).body.error.code, 190);
});

test('a token reads its own account and number, in the header or in the address', async () => {
  const numbers = await graph(`${ACCOUNT}/phone_numbers`);
  assert.deepEqual(numbers.body.data.map(one => [one.id, one.display_phone_number]), [[NUMBER, PHONE]]);
  assert.equal((await graph(NUMBER, { token: null, query: { access_token: TOKEN, fields: 'status' } })).body.status, 'CONNECTED');
  assert.equal((await graph(ACCOUNT, { query: { fields: 'id,name,owner_business_info' } })).body.name, 'E2E Boots');

  assert.equal((await graph(OTHER.number)).body.error.error_subcode, 33);
  assert.equal((await graph(`${OTHER.account}/message_templates`)).status, 400);
});

test('the facts of a number are those asked for, and may change', async () => {
  assert.deepEqual((await graph(NUMBER, { query: { fields: 'is_on_biz_app' } })).body, { id: NUMBER, is_on_biz_app: false });
  await control('POST', 'numbers', { id: NUMBER, is_on_biz_app: true });
  assert.equal((await graph(NUMBER, { query: { fields: 'is_on_biz_app' } })).body.is_on_biz_app, true);
  assert.equal((await graph(NUMBER, { query: { fields: 'health_status' } })).body.health_status, undefined);
  assert.equal((await graph(NUMBER, { query: { fields: 'secret_field' } })).status, 400);
});

test('an address for events is set only when it answers the challenge', async t => {
  const asked = [];
  const helpdesk = createServer((request, response) => {
    const query = new URL(request.url, 'http://helpdesk').searchParams;
    asked.push(query.get('hub.mode'));
    const right = query.get('hub.verify_token') === 'right';
    response.writeHead(right ? 200 : 401).end(right ? query.get('hub.challenge') : 'no');
  });
  const callback = `${await listen(helpdesk)}/webhooks/whatsapp/+380441112233`;
  t.after(() => helpdesk.close());
  const point = (token, address = callback) => graph(NUMBER, { method: 'POST', body: { webhook_configuration: { override_callback_uri: address, verify_token: token } } });
  const told = async () => (await control('GET', 'numbers')).body[NUMBER];

  assert.equal((await point('wrong')).body.error.code, 2200);
  assert.equal((await told()).callback, null);
  assert.equal((await point('right')).status, 200);
  assert.equal((await told()).callback, callback);
  assert.equal((await graph(NUMBER, { query: { fields: 'webhook_configuration' } })).body.webhook_configuration.phone_number, callback);
  assert.deepEqual(asked, ['subscribe', 'subscribe']);
  assert.equal(JSON.stringify(await latest()).includes('right'), false);

  await graph(NUMBER, { method: 'POST', body: { webhook_configuration: { override_callback_uri: '' } } });
  assert.equal((await told()).callback, null);
});

test('an app is subscribed to the events of the account', async () => {
  assert.deepEqual((await graph(`${ACCOUNT}/subscribed_apps`)).body.data, []);
  await graph(`${ACCOUNT}/subscribed_apps`, { method: 'POST', body: { subscribed_fields: ['messages'] } });
  assert.deepEqual((await graph(`${ACCOUNT}/subscribed_apps`)).body.data.map(one => one.whatsapp_business_api_data.id), [APP.id]);
  assert.deepEqual((await control('GET', 'numbers')).body[NUMBER].fields, ['messages']);
});

test('a message goes to a phone number, or to the id of a customer who has none', async () => {
  const sent = await send(text('380501234567'));
  assert.match(sent.body.messages[0].id, /^wamid\./);
  assert.equal(sent.body.contacts[0].wa_id, '380501234567');
  assert.equal((await latest()).body.text.body, 'Hello');

  assert.equal((await send({ recipient: 'UA.1a2B3c', recipient_type: 'individual', type: 'text', text: { body: 'Hello' } })).status, 200);
  assert.equal((await send(text('UA.1a2B3c'))).status, 400);
  assert.equal((await send({ recipient: 'UA.1a2B3c', type: 'text', text: { body: 'Hello' } })).status, 400);
  assert.equal((await send(text('380501234567'), { token: OTHER.token })).body.error.error_subcode, 33);
});

test('a template goes out approved and with every value only', async () => {
  assert.equal((await send(template(['Maya', '1001']))).status, 200);
  assert.equal((await send(template(['Maya']))).body.error.code, 132000);
  assert.equal((await send(template(['Maya', '1001'], 'other_name'))).body.error.code, 132001);
  await control('POST', 'templates', { account: ACCOUNT, items: [{ name: 'order_shipped', status: 'REJECTED', components: [BODY] }] });
  assert.equal((await send(template(['Maya', '1001']))).body.error.code, 132001);
});

test('templates are listed in pages, and a reason is given to who asks', async () => {
  const items = ['one', 'two', 'three'].map(name => ({ name }));
  await control('POST', 'templates', { account: ACCOUNT, items: [...items, { name: 'four', status: 'REJECTED', rejected_reason: 'SCAM' }] });

  const first = await graph(`${ACCOUNT}/message_templates`, { query: { limit: 3 } });
  assert.deepEqual(first.body.data.map(one => one.name), ['one', 'two', 'three']);
  assert.ok(first.body.paging.next);
  assert.equal(first.body.paging.next.includes(TOKEN), false);
  const second = await graph(`${ACCOUNT}/message_templates`, { query: { limit: 3, after: first.body.paging.cursors.after } });
  assert.deepEqual(second.body.data.map(one => [one.name, one.rejected_reason]), [['four', undefined]]);
  assert.equal(second.body.paging.next, undefined);
  const rejected = await graph(`${ACCOUNT}/message_templates`, { query: { status: 'REJECTED', fields: 'id,rejected_reason' } });
  assert.deepEqual(rejected.body.data.map(one => one.rejected_reason), ['SCAM']);
});

test('a new template waits for its review, once per name and language', async () => {
  const draft = { name: 'back_in_stock', language: 'en', category: 'MARKETING', components: [BODY] };
  const create = body => graph(`${ACCOUNT}/message_templates`, { method: 'POST', body });

  const made = await create(draft);
  assert.deepEqual([made.body.status, made.body.category], ['PENDING', 'MARKETING']);
  assert.equal((await create(draft)).body.error.error_subcode, 2388024);
  assert.equal((await create({ ...draft, language: 'uk' })).status, 200);
  assert.equal((await create({ ...draft, name: 'no_example', components: [{ type: 'BODY', text: BODY.text }] })).status, 400);

  const remove = query => graph(`${ACCOUNT}/message_templates`, { method: 'DELETE', query });
  assert.equal((await remove({ hsm_id: made.body.id, name: 'order_shipped' })).status, 400);
  assert.equal((await remove({ hsm_id: made.body.id, name: 'back_in_stock' })).body.success, true);
  assert.deepEqual((await control('GET', 'templates')).body[ACCOUNT].map(one => [one.name, one.language]), [['order_shipped', 'en'], ['back_in_stock', 'uk']]);
});

test('the file of a customer is given to the token only', async () => {
  const bytes = Buffer.from('a photo');
  await control('POST', 'media', { id: '1040000000000001', mime_type: 'image/png', base64: bytes.toString('base64') });
  await control('POST', 'media', { id: '1040000000000002', mime_type: 'image/png' });

  const place = await graph('1040000000000001');
  assert.equal(place.body.mime_type, 'image/png');
  const file = await fetch(place.body.url, { headers: { Authorization: `Bearer ${TOKEN}` } });
  assert.deepEqual(Buffer.from(await file.arrayBuffer()), bytes);
  assert.equal((await fetch(place.body.url)).status, 401);
  assert.equal((await graph('1040000000000002')).status, 400);
});

test('a call is broken in the way a test names, and mended', async () => {
  await fail(NUMBER, 'messages', 'locked');
  const locked = await send(text('380501234567'));
  assert.deepEqual([locked.status, locked.body.error.code], [403, 131031]);
  await fail(NUMBER, 'messages', 'locked', 'Locked for token EAA1');
  assert.equal((await send(text('380501234567'))).body.error.message, 'Locked for token EAA1');

  await fail(NUMBER, 'messages', 'silence');
  await assert.rejects(send(text('380501234567')));
  assert.equal((await latest()).outcome, 'silence');
  await fail(NUMBER, 'messages', 'gateway');
  const page = await fetch(`${url}/v13.0/${NUMBER}/messages`, { method: 'POST', headers: { Authorization: `Bearer ${TOKEN}` }, body: '{}' });
  assert.deepEqual([page.status, page.headers.get('content-type')], [502, 'text/html']);

  await fail(NUMBER, 'messages', null);
  assert.equal((await send(text('380501234567'))).status, 200);
  assert.equal((await fail(NUMBER, 'messages', 'tired')).status, 400);
  await fail(NUMBER, 'health_status', 'outage');
  assert.equal((await graph(NUMBER, { query: { fields: 'health_status' } })).status, 500);
  assert.equal((await graph(NUMBER, { query: { fields: 'status' } })).status, 200);
  await fail(NUMBER, 'health_status', null);
});

test('the record names a token by its digest, and what is not played', async () => {
  await control('DELETE', 'log');
  await graph(NUMBER, { token: null, query: { access_token: TOKEN, fields: 'status' } });
  await graph(`${NUMBER}/register`, { method: 'POST', body: { messaging_product: 'whatsapp', pin: '482913' } });

  const { requests } = (await control('GET', 'requests')).body;
  assert.deepEqual(requests.map(call => [call.method, call.path, call.outcome, call.access]), [
    ['GET', `/v22.0/${NUMBER}`, 'answered', digest(TOKEN)],
    ['POST', `/v22.0/${NUMBER}/register`, 'unknown', digest(TOKEN)],
  ]);
  assert.equal(JSON.stringify(requests).includes(TOKEN), false);
  assert.equal(JSON.stringify(requests).includes('482913'), false);
});
