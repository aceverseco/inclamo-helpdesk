// Tests of the stand-in TikTok Shop itself: it must sign and check as TikTok
// Shop's pages say, and refuse what TikTok refuses, or the end-to-end tests
// of the TikTok Shop channel prove nothing.
//   node --test e2e/stand-in-tiktok/server.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { CODES, NOTIFICATION, createStandIn, signRequest, signWebhook } from './server.mjs';

const APP_KEY = 'app-key-for-tests';
const APP_SECRET = 'app-secret-for-tests';
const SERVICE_ID = '7000000000000000990';
const SHOP = '7400000000000000001';
const OTHER_SHOP = '7400000000000000002';
const BUYER = '7500000000000000001';
const OTHER_BUYER = '7500000000000000002';

let tiktok;
let tiktokUrl;
let helpdesk;
let helpdeskUrl;
// What the stand-in sent to the helpdesk's webhook, and how the helpdesk answers.
// The echo of a sent message comes after the answer, so one of an earlier test
// may still arrive: each test looks for its own.
const notifications = [];
const notificationsOf = conversationId => notifications.filter(entry => entry.body.data.conversation_id === conversationId);
let webhookStatus = 200;

const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${server.address().port}`)));

before(async () => {
  helpdesk = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      notifications.push({ path: request.url, authorization: request.headers.authorization, raw, body: JSON.parse(raw), at: Date.now() });
      response.writeHead(webhookStatus);
      response.end();
    });
  });
  helpdeskUrl = await listen(helpdesk);
  tiktok = createStandIn({ appKey: APP_KEY, appSecret: APP_SECRET, serviceId: SERVICE_ID, helpdeskUrl, quiet: true, holdMs: 200 });
  tiktokUrl = await listen(tiktok.server);
});

after(() => {
  tiktok.server.close();
  helpdesk.close();
});

beforeEach(async () => {
  notifications.length = 0;
  webhookStatus = 200;
  await control('POST', 'sending', { echo: 'after', refuse: null });
});

async function control(method, path, body) {
  const response = await fetch(`${tiktokUrl}/__e2e/${path}`, { method, headers: { 'Content-Type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) });
  return { status: response.status, body: response.status === 204 ? null : await response.json() };
}

// A signed call as the helpdesk makes it (custom/lib/inclamo/tiktok_shop/client.rb).
async function call(method, path, { token, cipher, query = {}, body, secret = APP_SECRET, timestamp = Math.floor(Date.now() / 1000), sign } = {}) {
  const params = { app_key: APP_KEY, timestamp: String(timestamp), ...(cipher ? { shop_cipher: cipher } : {}), ...query };
  const sent = body === undefined ? null : JSON.stringify(body);
  params.sign = sign ?? signRequest({ path, query: params, body: sent, secret });
  const response = await fetch(`${tiktokUrl}${path}?${new URLSearchParams(params)}`, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { 'x-tts-access-token': token } : {}) },
    body: sent ?? undefined,
  });
  return { status: response.status, body: await response.json() };
}

const tokenCall = async (path, query) => (await fetch(`${tiktokUrl}/auth/api/v2/token/${path}?${new URLSearchParams(query)}`)).json();
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(read, accept, timeout = 3_000) {
  const deadline = Date.now() + timeout;
  for (;;) {
    const value = await read();
    if (accept(value)) return value;
    if (Date.now() > deadline) throw new Error(`still not as expected: ${JSON.stringify(value).slice(0, 300)}`);
    await sleep(20);
  }
}

// A seller who authorized the app for `shopIds`: the token and each shop's cipher.
async function authorized(shopIds = [SHOP]) {
  for (const id of shopIds) await control('POST', 'shops', { id, name: `Shop ${id}` });
  const { body } = await control('POST', 'authorize', { service_id: SERVICE_ID, state: 'state-1', shop_ids: shopIds });
  const code = new URL(body.location).searchParams.get('code');
  const grant = await tokenCall('get', { app_key: APP_KEY, app_secret: APP_SECRET, auth_code: code, grant_type: 'authorized_code' });
  assert.equal(grant.code, 0, JSON.stringify(grant));
  const shops = await call('GET', '/authorization/202309/shops', { token: grant.data.access_token });
  const ciphers = Object.fromEntries(shops.body.data.shops.map(shop => [shop.id, shop.cipher]));
  return { token: grant.data.access_token, refresh: grant.data.refresh_token, ciphers, grant: grant.data };
}

test('signs a request as the example of "Sign your API request"', () => {
  const sign = signRequest({ path: '/authorization/202309/shops', query: { app_key: '29a39d', timestamp: '1623812664', access_token: 'not signed', sign: 'not signed' }, secret: 'e59af819cc' });
  assert.equal(sign, 'b596b73e0cc6de07ac26f036364178ab16b0a907af13d43f0a0cd2345f582dc8');
});

test('signs a notification as the example of the webhooks overview', () => {
  const body = '{"type":1,"tts_notification_id":"7380066284010030890","shop_id":"7495540735365777507","timestamp":1718305585,"data":{"is_on_hold_order":true,"order_id":"576653688135258178","order_status":"UNPAID","update_time":1718305585}}';
  assert.equal(signWebhook({ appKey: 'abcdef', secret: '123', body }), '5dec0f11ec2f6783b8deee53c9ffbf8d024302f7c7e7fa55a35d17629031ac05');
});

test('sends the browser back to the callback with a code usable once, for the app only', async () => {
  await control('POST', 'shops', { id: SHOP, name: 'Lamp shop' });
  const wrongService = await control('POST', 'authorize', { service_id: '1', state: 's', shop_ids: [SHOP] });
  const denied = await control('POST', 'authorize', { service_id: SERVICE_ID, state: 's', deny: true });
  const { body } = await control('POST', 'authorize', { service_id: SERVICE_ID, state: 'the-state', shop_ids: [SHOP] });
  const location = new URL(body.location);
  const code = location.searchParams.get('code');

  const wrongSecret = await tokenCall('get', { app_key: APP_KEY, app_secret: 'another', auth_code: code, grant_type: 'authorized_code' });
  const oauthGrant = await tokenCall('get', { app_key: APP_KEY, app_secret: APP_SECRET, auth_code: code, grant_type: 'authorization_code' });
  const first = await tokenCall('get', { app_key: APP_KEY, app_secret: APP_SECRET, auth_code: code, grant_type: 'authorized_code' });
  const again = await tokenCall('get', { app_key: APP_KEY, app_secret: APP_SECRET, auth_code: code, grant_type: 'authorized_code' });

  assert.equal(wrongService.status, 400);
  assert.equal(new URL(denied.body.location).searchParams.get('error'), 'auth_denied');
  assert.equal(`${location.origin}${location.pathname}`, `${helpdeskUrl}/inclamo/tiktok-shop/callback`);
  assert.equal(location.searchParams.get('state'), 'the-state');
  assert.notEqual(wrongSecret.code, 0);
  assert.notEqual(oauthGrant.code, 0);
  assert.equal(first.code, 0);
  assert.equal(first.data.user_type, 0);
  assert.ok(first.data.access_token_expire_in > Date.now() / 1000 + 6 * 86400, 'the access token lives about seven days, as a Unix time');
  assert.notEqual(again.code, 0, 'a code is used once');
});

test('refuses a call with a wrong signature, an old timestamp or no token, and answers the authorized shops', async () => {
  const { token, refresh } = await authorized();
  const path = '/authorization/202309/shops';

  const good = await call('GET', path, { token });
  const badSign = await call('GET', path, { token, secret: 'another-secret' });
  const old = await call('GET', path, { token, timestamp: Math.floor(Date.now() / 1000) - 301 });
  const noToken = await call('GET', path, {});

  assert.equal(good.body.code, 0);
  assert.deepEqual(good.body.data.shops.map(shop => shop.id), [SHOP]);
  assert.match(good.body.data.shops[0].cipher, /^ROW_/);
  assert.equal(badSign.body.code, CODES.INVALID_SIGNATURE);
  assert.equal(old.body.code, CODES.INVALID_TIMESTAMP);
  assert.equal(noToken.status, 401);
  assert.equal(noToken.body.code, CODES.EXPIRED_CREDENTIALS);

  const renewed = await tokenCall('refresh', { app_key: APP_KEY, app_secret: APP_SECRET, refresh_token: refresh, grant_type: 'refresh_token' });
  assert.equal(renewed.code, 0);
  assert.equal((await call('GET', path, { token: renewed.data.access_token })).body.code, 0);
  const requests = JSON.stringify((await control('GET', 'requests')).body);
  assert.ok(!requests.includes(token) && !requests.includes(APP_SECRET), 'the request log holds no token or secret');
});

test('signs the body of a call, and refuses a shop the token was not given', async () => {
  const { token, ciphers } = await authorized([SHOP]);
  await control('POST', 'shops', { id: OTHER_SHOP });
  const other = await authorized([OTHER_SHOP]);
  const path = '/order/202309/orders/search';
  const query = { page_size: '10', sort_field: 'create_time', sort_order: 'DESC' };
  const body = { buyer_user_id: BUYER };
  const params = { app_key: APP_KEY, timestamp: String(Math.floor(Date.now() / 1000)), shop_cipher: ciphers[SHOP], ...query };
  // Signed without the body: refused.
  const unsignedBody = await call('POST', path, { token, cipher: ciphers[SHOP], query, body, sign: signRequest({ path, query: params, secret: APP_SECRET }) });
  const foreignShop = await call('POST', path, { token, cipher: other.ciphers[OTHER_SHOP], query, body });

  assert.equal(unsignedBody.body.code, CODES.INVALID_SIGNATURE);
  assert.equal(foreignShop.status, 401);
});

test('delivers a buyer message signed for the helpdesk, again under a new notification when asked', async () => {
  await control('POST', 'shops', { id: SHOP });
  const { body: conversation } = await control('POST', 'conversations', { shop_id: SHOP, buyer: { user_id: BUYER, nickname: 'Robin' } });
  const { body: delivered } = await control('POST', 'messages', { conversation_id: conversation.id, content: { content: 'Where is my lamp?' } });
  const { body: repeated } = await control('POST', 'redeliver', { message_id: delivered.message_id });

  assert.equal(delivered.status, 200);
  const arrived = notificationsOf(conversation.id);
  assert.equal(arrived.length, 2);
  const [first, second] = arrived;
  assert.equal(first.path, '/inclamo/tiktok-shop/webhooks');
  assert.equal(first.authorization, signWebhook({ appKey: APP_KEY, secret: APP_SECRET, body: first.raw }));
  assert.equal(first.body.type, NOTIFICATION.NEW_MESSAGE);
  assert.equal(first.body.shop_id, SHOP);
  assert.deepEqual(JSON.parse(first.body.data.content), { content: 'Where is my lamp?' });
  assert.equal(first.body.data.sender.role, 'BUYER');
  assert.equal(first.body.data.conversation_id, conversation.id);
  assert.equal(second.body.data.message_id, first.body.data.message_id);
  assert.notEqual(second.body.tts_notification_id, first.body.tts_notification_id);
  assert.equal(repeated.notification_id, second.body.tts_notification_id);
});

test('answers the conversation with its buyer, and its messages newest first', async () => {
  const { token, ciphers } = await authorized();
  const { body: conversation } = await control('POST', 'conversations', { shop_id: SHOP, buyer: { user_id: BUYER, nickname: 'Robin' } });
  await control('POST', 'messages', { conversation_id: conversation.id, content: { content: 'one' }, deliver: false });
  await control('POST', 'messages', { conversation_id: conversation.id, content: { content: 'two' }, deliver: false });

  const detail = await call('GET', `/customer_service/202601/conversations/${conversation.id}`, { token, cipher: ciphers[SHOP] });
  const messages = await call('GET', `/customer_service/202309/conversations/${conversation.id}/messages`, { token, cipher: ciphers[SHOP], query: { page_size: '10', sort_order: 'DESC', sort_field: 'create_time' } });
  const list = await call('GET', '/customer_service/202309/conversations', { token, cipher: ciphers[SHOP], query: { page_size: '20' } });
  const unknown = await call('GET', '/customer_service/202601/conversations/123', { token, cipher: ciphers[SHOP] });

  const buyer = detail.body.data.conversation.participants.find(one => one.role === 'BUYER');
  assert.equal(buyer.user_id, BUYER);
  assert.equal(buyer.nickname, 'Robin');
  assert.deepEqual(messages.body.data.messages.map(message => JSON.parse(message.content).content), ['two', 'one']);
  assert.ok(list.body.data.conversations.some(one => one.id === conversation.id && one.latest_message));
  assert.equal(unknown.body.code, CODES.RECORD_NOT_FOUND);
});

test("marks a conversation's messages of the buyer as read, only for its own shop", async () => {
  const { token, ciphers } = await authorized();
  const { body: conversation } = await control('POST', 'conversations', { shop_id: SHOP, buyer: { user_id: BUYER } });
  await control('POST', 'shops', { id: OTHER_SHOP });
  const { body: foreign } = await control('POST', 'conversations', { shop_id: OTHER_SHOP, buyer: { user_id: BUYER } });
  const read = (id, options = {}) => call('POST', `/customer_service/202309/conversations/${id}/messages/read`, { token, cipher: ciphers[SHOP], body: {}, ...options });
  const unread = async () => (await call('GET', `/customer_service/202601/conversations/${conversation.id}`, { token, cipher: ciphers[SHOP] })).body.data.conversation.unread_count;
  for (const text of ['one', 'two']) await control('POST', 'messages', { conversation_id: conversation.id, content: { content: text }, deliver: false });

  const before = await unread();
  const answer = await read(conversation.id);
  const after = await unread();

  assert.equal(before, 2);
  assert.deepEqual([answer.status, answer.body.code, answer.body.data], [200, 0, {}]);
  assert.equal(after, 0);
  assert.equal((await read(foreign.id)).body.code, CODES.RECORD_NOT_FOUND);
  assert.equal((await read(conversation.id, { secret: 'another-secret' })).body.code, CODES.INVALID_SIGNATURE);
  const { body } = await control('GET', 'requests');
  assert.deepEqual(body.requests.filter(entry => entry.path.endsWith(`/${conversation.id}/messages/read`)).map(entry => entry.outcome), ['answered', 'refused']);
});

test('takes a message with its sender role, echoes it after or before answering, and refuses what TikTok refuses', async () => {
  const { token, ciphers } = await authorized();
  const { body: conversation } = await control('POST', 'conversations', { shop_id: SHOP, buyer: { user_id: BUYER } });
  const path = `/customer_service/202606/conversations/${conversation.id}/messages`;
  const sendText = (text, role = 'ROBOT') => call('POST', path, { token, cipher: ciphers[SHOP], body: { type: 'TEXT', content: JSON.stringify({ content: text }), sender_role: role } });

  const after = await sendText('Hello from the agent.');
  const echoAfter = await until(() => notificationsOf(conversation.id), list => list.length === 1);
  assert.equal(after.body.code, 0);
  assert.equal(echoAfter[0].body.data.message_id, after.body.data.message_id);
  assert.equal(echoAfter[0].body.data.sender.role, 'ROBOT');

  await control('POST', 'sending', { echo: 'before' });
  const sending = sendText('A person here.', 'CUSTOMER_SERVICE');
  // A change of the setting while the send is held does not echo it again.
  await until(() => notificationsOf(conversation.id).length, count => count === 2);
  await control('POST', 'sending', { echo: 'after' });
  const sent = await sending;
  const answeredAt = Date.now();
  const echoBefore = notificationsOf(conversation.id).at(-1);
  assert.equal(echoBefore.body.data.message_id, sent.body.data.message_id);
  assert.ok(echoBefore.at < answeredAt, 'the echo came before the answer');
  await sleep(150);
  assert.equal(notifications.filter(entry => entry.body.data.message_id === sent.body.data.message_id).length, 1);

  const tooLong = await sendText('x'.repeat(2001));
  const badRole = await sendText('hi', 'BUYER');
  await control('POST', 'sending', { refuse: { code: CODES.SENSITIVE_CONTENT, message: 'You cannot send the message containing sensitive content.', count: 1 } });
  const refused = await sendText('Refused once.');
  const accepted = await sendText('Refused once.');

  assert.equal(tooLong.body.code, CODES.INVALID_PARAMS);
  assert.equal(badRole.body.code, CODES.INVALID_PARAMS);
  assert.equal(refused.body.code, CODES.SENSITIVE_CONTENT);
  assert.equal(accepted.body.code, 0);
  const { body } = await control('GET', `sent?conversation_id=${conversation.id}`);
  assert.deepEqual(body.sent.map(entry => [entry.outcome, entry.sender_role]), [
    ['sent', 'ROBOT'], ['sent', 'CUSTOMER_SERVICE'], ['refused', 'ROBOT'], ['refused', 'BUYER'], ['refused', 'ROBOT'], ['sent', 'ROBOT'],
  ]);
});

test('sends a card only of the shop, an image only once uploaded, and nothing to a conversation that cannot take messages', async () => {
  const { token, ciphers } = await authorized();
  const cipher = ciphers[SHOP];
  await control('POST', 'orders', { shop_id: SHOP, order: { id: '576000000000000001', user_id: BUYER, status: 'IN_TRANSIT', create_time: 1, line_items: [] } });
  const { body: conversation } = await control('POST', 'conversations', { shop_id: SHOP, buyer: { user_id: BUYER } });
  const { body: closed } = await control('POST', 'conversations', { shop_id: SHOP, buyer: { user_id: BUYER }, can_send_message: false });
  const path = id => `/customer_service/202606/conversations/${id}/messages`;
  const card = (id, content, type = 'ORDER_CARD') => call('POST', path(id), { token, cipher, body: { type, content: JSON.stringify(content), sender_role: 'ROBOT' } });

  const ownOrder = await card(conversation.id, { order_id: '576000000000000001' });
  const unknownOrder = await card(conversation.id, { order_id: '576000000000000999' });
  const unknownProduct = await card(conversation.id, { product_id: '1729000000000000999' }, 'PRODUCT_CARD');
  const toClosed = await card(closed.id, { order_id: '576000000000000001' });
  const imageNotUploaded = await card(conversation.id, { url: 'https://elsewhere.example.test/a.png', width: 1, height: 1 }, 'IMAGE');

  const boundary = 'stand-in-boundary';
  const multipart = Buffer.concat([
    Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="data"; filename="a.png"\r\nContent-Type: image/png\r\n\r\n`),
    Buffer.from([0x89, 0x50, 0x4e, 0x47]),
    Buffer.from(`\r\n--${boundary}--\r\n`),
  ]);
  const params = { app_key: APP_KEY, timestamp: String(Math.floor(Date.now() / 1000)), shop_cipher: cipher };
  params.sign = signRequest({ path: '/customer_service/202309/images/upload', query: params, secret: APP_SECRET });
  const upload = await (await fetch(`${tiktokUrl}/customer_service/202309/images/upload?${new URLSearchParams(params)}`, {
    method: 'POST',
    headers: { 'content-type': `multipart/form-data; boundary=${boundary}`, 'x-tts-access-token': token },
    body: multipart,
  })).json();
  const image = await card(conversation.id, upload.data, 'IMAGE');

  assert.equal(ownOrder.body.code, 0);
  assert.equal(unknownOrder.body.code, CODES.RECORD_NOT_FOUND);
  assert.equal(unknownProduct.body.code, CODES.RECORD_NOT_FOUND);
  assert.equal(toClosed.body.code, CODES.CONVERSATION_RULES);
  assert.equal(imageNotUploaded.body.code, CODES.INVALID_PARAMS);
  assert.equal(upload.code, 0);
  assert.equal(image.body.code, 0);
});

test('answers only the buyer\'s orders, refuses another seller\'s, and the live products', async () => {
  const { token, ciphers } = await authorized([SHOP]);
  await control('POST', 'shops', { id: OTHER_SHOP });
  const cipher = ciphers[SHOP];
  const order = (id, userId, createTime, shopId = SHOP) => control('POST', 'orders', { shop_id: shopId, order: { id, user_id: userId, status: 'AWAITING_SHIPMENT', create_time: createTime, line_items: [] }, tracking: [{ description: 'Parcel collected', update_time_millis: 1_764_590_400_000 }] });
  await order('576000000000000011', BUYER, 100);
  await order('576000000000000012', BUYER, 200);
  await order('576000000000000013', OTHER_BUYER, 300);
  await order('576000000000000014', BUYER, 400, OTHER_SHOP);
  const product = (id, status) => control('POST', 'products', { shop_id: SHOP, product: { id, title: `Lamp ${id}`, status, skus: [{ id: `${id}9`, seller_sku: `SKU-${id}`, price: { currency: 'GBP', sale_price: '24.90' }, inventory: [{ warehouse_id: '1', quantity: 3 }] }] } });
  await product('172900000000000011', 'ACTIVATE');
  await product('172900000000000012', 'SELLER_DEACTIVATED');

  const list = await call('POST', '/order/202309/orders/search', { token, cipher, query: { page_size: '10', sort_field: 'create_time', sort_order: 'DESC' }, body: { buyer_user_id: BUYER } });
  const detail = await call('GET', '/order/202507/orders', { token, cipher, query: { ids: '576000000000000013,576000000000000099' } });
  const foreign = await call('GET', '/order/202507/orders', { token, cipher, query: { ids: '576000000000000014' } });
  const tracking = await call('GET', '/fulfillment/202309/orders/576000000000000011/tracking', { token, cipher });
  const live = await call('POST', '/product/202502/products/search', { token, cipher, query: { page_size: '100' }, body: { status: 'ACTIVATE' } });
  const one = await call('GET', '/product/202309/products/172900000000000012', { token, cipher });
  const missing = await call('GET', '/product/202309/products/172900000000000099', { token, cipher });

  assert.deepEqual(list.body.data.orders.map(entry => entry.id).filter(id => /^57600000000000001\d$/.test(id)), ['576000000000000012', '576000000000000011']);
  assert.deepEqual(detail.body.data.orders.map(entry => [entry.id, entry.user_id]), [['576000000000000013', OTHER_BUYER]]);
  assert.equal(foreign.body.code, CODES.ORDER_NOT_SELLERS);
  assert.equal(tracking.body.data.tracking[0].description, 'Parcel collected');
  assert.ok(live.body.data.products.some(entry => entry.id === '172900000000000011'));
  assert.ok(!live.body.data.products.some(entry => entry.id === '172900000000000012'));
  assert.equal(one.body.data.status, 'SELLER_DEACTIVATED');
  assert.equal(missing.body.code, CODES.PRODUCT_NOT_FOUND);
});

test('answers the cancellations and returns of the orders named, of the shop only', async () => {
  const { token, ciphers } = await authorized([SHOP]);
  await control('POST', 'shops', { id: OTHER_SHOP });
  const cipher = ciphers[SHOP];
  const order = (id, extra = {}, shopId = SHOP) => control('POST', 'orders', { shop_id: shopId, order: { id, user_id: BUYER, status: 'DELIVERED', create_time: 1, line_items: [] }, ...extra });
  await order('576000000000000021', {
    cancellations: [{ cancel_id: '4035000000000000021', cancel_type: 'BUYER_CANCEL', cancel_status: 'CANCELLATION_REQUEST_CANCEL', create_time: 100 }],
    returns: [
      { return_id: '4035100000000000021', return_type: 'REFUND', return_status: 'RETURN_OR_REFUND_REQUEST_PENDING', create_time: 300 },
      { return_id: '4035100000000000022', return_type: 'RETURN_AND_REFUND', return_status: 'AWAITING_BUYER_SHIP', create_time: 200 },
    ],
  });
  await order('576000000000000022');
  await order('576000000000000023', { returns: [{ return_id: '4035100000000000023', return_type: 'REFUND', return_status: 'RETURN_OR_REFUND_REQUEST_PENDING', create_time: 1 }] }, OTHER_SHOP);
  const search = (path, body, query = {}) => call('POST', path, { token, cipher, query: { page_size: '50', sort_field: 'create_time', sort_order: 'DESC', ...query }, body });

  const returns = await search('/return_refund/202610/returns/search', { order_ids: ['576000000000000021', '576000000000000023'] });
  const cancellations = await search('/return_refund/202602/cancellations/search', { order_ids: ['576000000000000021'] });
  const none = await search('/return_refund/202610/returns/search', { order_ids: ['576000000000000022'] });
  const paged = await search('/return_refund/202610/returns/search', { order_ids: ['576000000000000021'] }, { page_size: '10', sort_order: 'ASC' });
  const tooSmall = await search('/return_refund/202610/returns/search', { order_ids: ['576000000000000021'] }, { page_size: '5' });
  const notIds = await search('/return_refund/202602/cancellations/search', { order_ids: 'all' });

  assert.equal(returns.body.code, 0);
  assert.deepEqual(returns.body.data.return_orders.map(one => [one.order_id, one.return_id, one.return_type, one.return_status]), [
    ['576000000000000021', '4035100000000000021', 'REFUND', 'RETURN_OR_REFUND_REQUEST_PENDING'],
    ['576000000000000021', '4035100000000000022', 'RETURN_AND_REFUND', 'AWAITING_BUYER_SHIP'],
  ]);
  assert.equal(returns.body.data.next_page_token, '');
  assert.deepEqual(cancellations.body.data.cancellations.map(one => [one.order_id, one.cancel_type, one.cancel_status]), [['576000000000000021', 'BUYER_CANCEL', 'CANCELLATION_REQUEST_CANCEL']]);
  assert.deepEqual(none.body.data, { total_count: 0, next_page_token: '' });
  assert.deepEqual(paged.body.data.return_orders.map(one => one.return_id), ['4035100000000000022', '4035100000000000021']);
  assert.equal(tooSmall.body.code, CODES.INVALID_REQUEST);
  assert.equal(notIds.body.code, CODES.INVALID_REQUEST);
});

test('a revoked authorization is notified and its tokens are refused from then on', async () => {
  const { token, ciphers } = await authorized();

  const { body } = await control('POST', 'revoke', { shop_id: SHOP });
  const afterwards = await call('GET', '/customer_service/202309/conversations', { token, cipher: ciphers[SHOP], query: { page_size: '20' } });

  assert.equal(body.status, 200);
  const notice = notifications.find(entry => entry.body.tts_notification_id === body.notification_id);
  assert.ok(notice, 'the helpdesk got the notice');
  assert.equal(notice.body.type, NOTIFICATION.SELLER_DEAUTHORIZATION);
  assert.equal(notice.body.shop_id, SHOP);
  assert.equal(notice.authorization, signWebhook({ appKey: APP_KEY, secret: APP_SECRET, body: notice.raw }));
  assert.equal(afterwards.status, 401);
  assert.equal(afterwards.body.code, CODES.EXPIRED_CREDENTIALS);
});

test('refuses every call when it holds no app secret', async () => {
  const bare = createStandIn({ appKey: APP_KEY, appSecret: '', serviceId: SERVICE_ID, helpdeskUrl, quiet: true });
  const url = await listen(bare.server);
  try {
    const status = await (await fetch(`${url}/__e2e/status`)).json();
    const token = await (await fetch(`${url}/auth/api/v2/token/get?${new URLSearchParams({ app_key: APP_KEY, app_secret: '', auth_code: 'x', grant_type: 'authorized_code' })}`)).json();
    assert.equal(status.configured, false);
    assert.notEqual(token.code, 0);
  } finally {
    bare.server.close();
  }
});
