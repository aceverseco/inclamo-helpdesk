// Tests of Rozetka's part of the stand-in marketplaces: it must answer and
// refuse as Rozetka's pages say, or the end-to-end tests of its chats prove
// nothing.
//   node --test e2e/stand-in-marketplaces/rozetka.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createStandIn } from './server.mjs';

const HOUR = 60 * 60;
// Noon in Kyiv, in winter.
const START = Date.parse('2026-12-28T10:00:00Z');

let standIn;
let url;
// The clock of the stand-in, which only the tests move.
let clock = START;
const later = seconds => {
  clock += seconds * 1000;
};
// Everything the stand-in printed or answered in this run, to look for keys in.
const output = [];
const secrets = [];
const print = console.log;

before(async () => {
  console.log = (...args) => output.push(args.join(' '));
  standIn = createStandIn({ publicUrl: 'http://stand-in.example.test', now: () => clock, env: {} });
  await new Promise(resolve => standIn.server.listen(0, '127.0.0.1', resolve));
  url = `http://127.0.0.1:${standIn.server.address().port}`;
});

after(() => {
  console.log = print;
  standIn.server.closeAllConnections();
  standIn.server.close();
});

beforeEach(async () => {
  clock = START;
  await next();
  await done('reset', {});
  await control('DELETE', 'log');
});

const answerOf = async response => {
  const bytes = Buffer.from(await response.arrayBuffer());
  const text = bytes.toString('utf8');
  output.push(text);
  const isJson = String(response.headers.get('content-type')).startsWith('application/json');
  return { status: response.status, headers: response.headers, bytes, text, body: text && isJson ? JSON.parse(text) : null };
};
const json = data => ({ headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) });
const control = async (method, path, data) => answerOf(await fetch(`${url}/__e2e/${path}`, { method, ...(data ? json(data) : {}) }));
const next = (...rules) => control('POST', 'rozetka/behaviour', { next: rules });
async function done(path, data) {
  const { status, body } = await control('POST', `rozetka/${path}`, data);
  assert.ok([200, 201].includes(status), `${path}: ${JSON.stringify(body)}`);
  return body;
}
const refusedControl = async (path, data) => {
  const { status, body } = await control('POST', `rozetka/${path}`, data);
  assert.equal(status, 400, `${path} ${JSON.stringify(data)} was taken`);
  return body.message;
};
const requests = async (query = '') => (await control('GET', `rozetka/requests${query}`)).body.requests;
const sent = async (query = '') => (await control('GET', `rozetka/sent${query}`)).body.sent;
const dialog = async thread => (await control('GET', `rozetka/messages?thread=${thread}`)).body.messages;

let made = 0;
// A shop with a key of its own: { id, name, key }.
async function newShop(fields = {}) {
  const key = `rozetka-key-of-the-tests-${(made += 1)}`;
  secrets.push(key);
  return { key, ...(await done('shops', { key, ...fields })) };
}

// --- Rozetka as the helpdesk calls it -------------------------------------------------

const headersFor = (key, more) => ({ ...(key && { Authorization: `Bearer ${key}` }), ...more });
const get = async (key, path, query = {}, headers = {}) =>
  answerOf(await fetch(`${url}/rozetka${path}?${new URLSearchParams(query)}`, { headers: headersFor(key, headers) }));
const send = async (method, key, path, data, headers = {}) =>
  answerOf(await fetch(`${url}/rozetka${path}`, { method, headers: headersFor(key, { 'Content-Type': 'application/json', ...headers }), body: JSON.stringify(data) }));
const strict = { 'Accept-Validate-Exception': '1' };
const search = async (key, query) => {
  const { status, body } = await get(key, '/messages/search', query, strict);
  assert.deepEqual([status, body.success], [200, true], JSON.stringify(body));
  return body.content;
};
const orders = (key, query = {}) => search(key, { msgType: 'orders', sort: '-updated', expand: 'messages', ...query });
const items = (key, query = {}) => search(key, { msgType: 'items', sort: '-updated', expand: 'messages,item', ...query });
const idsOf = ({ chats }) => chats.map(chat => String(chat.id));
const reply = ({ thread, buyer }, fields = {}) => ({ chat_id: Number(thread), receiver_id: buyer.id, body: 'Good day', sendEmailUser: 0, ...fields });
const create = (key, data, headers) => send('POST', key, '/messages/create', data, headers);
const codeOf = ({ status, body }) => {
  assert.equal(status, 200);
  assert.equal(body.success, false, JSON.stringify(body));
  return body.errors.code;
};
const orderChat = (shop, fields = {}) => done('threads', { shop: shop.id, order: {}, messages: ['Where is my lamp?'], ...fields });

// --- the key ------------------------------------------------------------------------

test('a failure comes under the status 200 in the form of the pages', async () => {
  const { status, headers, body } = await get('no-such-key', '/messages/search', { msgType: 'orders' });
  assert.deepEqual([status, headers.get('content-type')], [200, 'application/json']);
  assert.deepEqual(body, {
    success: false,
    errors: { message: 'invalid_credentials', code: 5401, description: 'Спроба неавторизованого доступу до методів, які вимагають авторизації', details: null },
  });
});

test('a key that is no good is 5401 in the search and 1020 in the other calls', async () => {
  const shop = await newShop({ rights: 'revoked' });
  const chat = await orderChat(shop);
  for (const key of [shop.key, 'no-such-key', undefined]) {
    assert.equal(codeOf(await get(key, '/messages/search')), 5401);
    assert.equal(codeOf(await get(key, '/messages/counts')), 1020);
    assert.equal(codeOf(await get(key, `/messages/${chat.thread}`)), 1020);
    assert.equal(codeOf(await get(key, '/messages/download-file/1')), 1020);
    assert.equal(codeOf(await create(key, reply(chat))), 1020);
  }
  await done('settings', { dead_key: 'status_401' });
  assert.equal((await get(shop.key, '/messages/search')).status, 401);
});

test('a key dies when nobody uses it for 24 hours, and does not come back', async () => {
  const shop = await newShop();
  later(24 * HOUR);
  assert.equal((await get(shop.key, '/messages/counts')).body.success, true);
  later(24 * HOUR);
  assert.equal((await get(shop.key, '/messages/counts')).body.success, true);
  later(24 * HOUR + 1);
  assert.equal(codeOf(await get(shop.key, '/messages/counts')), 1020);
  clock = START;
  assert.equal(codeOf(await get(shop.key, '/messages/counts')), 1020);
});

test('a refused call does not keep a key alive, and a test may set when it was used', async () => {
  const shop = await newShop();
  later(23 * HOUR);
  assert.equal(codeOf(await get(shop.key, '/messages/999')), 1019);
  later(2 * HOUR);
  assert.equal(codeOf(await get(shop.key, '/messages/counts')), 1020);

  const idle = await newShop({ used_at: new Date(clock - 25 * HOUR * 1000).toISOString() });
  assert.equal(codeOf(await get(idle.key, '/messages/counts')), 1020);
});

test('a role sees one message type, both, or none, and may read without answering', async () => {
  const shop = await newShop();
  const order = await orderChat(shop);
  const item = await done('threads', { shop: shop.id, item: {}, messages: ['Is it black?'] });
  const seen = async () => {
    const answers = [];
    for (const msgType of ['orders', 'items']) answers.push((await get(shop.key, '/messages/search', { msgType })).body.errors?.code ?? 'given');
    for (const chat of [order, item]) answers.push((await create(shop.key, reply(chat))).body.errors?.code ?? 'given');
    return answers;
  };
  const expected = { write: ['given', 'given', 'given', 'given'], read: ['given', 'given', 1010, 1010], orders: ['given', 1010, 'given', 1010], items: [1010, 'given', 1010, 'given'], none: [1010, 1010, 1010, 1010] };
  for (const [rights, answers] of Object.entries(expected)) {
    await done('shops', { id: shop.id, rights });
    assert.deepEqual(await seen(), answers, rights);
  }
  assert.equal(codeOf(await get(shop.key, '/messages/counts')), 1010);
});

// --- the search ---------------------------------------------------------------------

test('a search gives a chat about an order in the form of the pages, and nothing that was not asked for', async () => {
  const shop = await newShop({ name: 'Example Lamps' });
  const chat = await orderChat(shop, { buyer: { id: 700, name: 'Buyer Example' }, order: { id: 900001 } });
  const { chats, _meta: meta } = await search(shop.key, { msgType: 'orders' });
  assert.deepEqual(meta, { totalCount: 1, pageCount: 1, currentPage: 1, perPage: 20 });
  assert.deepEqual(chats, [
    {
      id: Number(chat.thread),
      created: '2026-12-28 12:00:00',
      updated: '2026-12-28 12:00:00',
      subject: 'Замовлення № 900001',
      user: { id: 700, has_email: true, contact_fio: 'Buyer Example' },
      read_market: null,
      trash_market: 0,
      star_market: 0,
      order_id: 900001,
      type: 0,
      item_id: null,
      user_id: 700,
    },
  ]);
  const [full] = (await search(shop.key, { msgType: 'orders', expand: 'messages,market_title,order,user_fio,unread_messages_count' })).chats;
  assert.deepEqual([full.market_title, full.order.user_phone, full.user_fio, full.unread_messages_count], ['Example Lamps', '+15005550155', 'Buyer Example', 1]);
  assert.deepEqual(full.messages.map(({ sender, body, seller, created }) => [sender, body, seller, created]), [[3, 'Where is my lamp?', null, '2026-12-28 12:00:00']]);
});

test('without a message type only the chats about products come, with the questions to the shop', async () => {
  const shop = await newShop();
  await orderChat(shop);
  const item = await done('threads', { shop: shop.id, item: { id: 800001, name: 'Desk lamp' }, messages: ['Is it black?'] });
  const question = await done('threads', { shop: shop.id, messages: ['Are you open?'] });
  const { chats } = await search(shop.key, { expand: 'item' });
  const found = Object.fromEntries(chats.map(chat => [chat.id, [chat.type, chat.item_id, chat.item?.name_ua ?? null]]));
  assert.deepEqual(found, { [item.thread]: [1, 800001, 'Desk lamp'], [question.thread]: [2, null, null] });
  await done('settings', { shop_questions: 'orders' });
  assert.deepEqual(idsOf(await items(shop.key)), [item.thread]);
  assert.ok(idsOf(await orders(shop.key)).includes(question.thread));
});

test('the latest changed chat is first only where the search asks so', async () => {
  const shop = await newShop();
  const chats = [];
  for (const text of ['One', 'Two', 'Three']) {
    chats.push((await orderChat(shop, { messages: [text] })).thread);
    later(60);
  }
  await done('open', { thread: chats[0] });
  assert.deepEqual(idsOf(await orders(shop.key)), [chats[2], chats[1], chats[0]]);
  assert.deepEqual(idsOf(await orders(shop.key, { sort: 'updated' })), chats);
  // By default the one that was read, and those nobody has read behind it.
  assert.equal(idsOf(await search(shop.key, { msgType: 'orders' }))[0], chats[0]);
});

test('twenty chats are a page, and after the last page comes the last one, or nothing', async () => {
  const shop = await newShop();
  for (let count = 0; count < 21; count += 1) {
    await orderChat(shop);
    later(1);
  }
  const first = await orders(shop.key);
  const second = await orders(shop.key, { page: 2 });
  assert.deepEqual([first.chats.length, second.chats.length], [20, 1]);
  assert.deepEqual(second._meta, { totalCount: 21, pageCount: 2, currentPage: 2, perPage: 20 });
  assert.equal(new Set([...idsOf(first), ...idsOf(second)]).size, 21);
  assert.deepEqual(idsOf(await orders(shop.key, { page: 3 })), idsOf(second));
  await done('settings', { past_the_end: 'empty' });
  assert.deepEqual(idsOf(await orders(shop.key, { page: 3 })), []);
});

test('a chat is found by its number, its days, its words and whether it was read or answered', async () => {
  const shop = await newShop();
  const old = await orderChat(shop, { messages: [{ text: 'An old lamp', written_at: '2026-12-26T21:59:59Z' }] });
  const recent = await orderChat(shop, { messages: [{ text: 'A new lamp', written_at: '2026-12-26T22:00:00Z' }] });
  await done('messages', { thread: old.thread, author: 'shop', text: 'It is on its way', written_at: '2026-12-26T21:59:59Z' });
  const found = async query => idsOf(await orders(shop.key, query));
  assert.deepEqual(await found({ id: old.thread }), [old.thread]);
  assert.deepEqual(await found({ id: 1 }), []);
  // The days are those of Kyiv, where midnight came between the two.
  assert.deepEqual(await found({ updated_from: '2026-12-27' }), [recent.thread]);
  assert.deepEqual(await found({ updated_to: '2026-12-26' }), [old.thread]);
  assert.deepEqual(await found({ created_from: '2026-12-26' }), [recent.thread, old.thread]);
  assert.deepEqual(await found({ created_to: '2026-12-25' }), []);
  assert.deepEqual(await found({ has_response_to_user: 1 }), [old.thread]);
  assert.deepEqual(await found({ read: 0 }), [recent.thread]);
  assert.deepEqual(await found({ search: 'NEW', searchType: 3 }), [recent.thread]);
  assert.deepEqual(await found({ search: 'new', searchType: 1 }), []);
});

test('a filter that makes no sense is passed over, and refused only for who asks to know', async () => {
  const shop = await newShop();
  await orderChat(shop);
  for (const wrong of [{ updated_from: '28.12.2026' }, { updated_from: '2026-02-31' }, { page: 'x' }, { sort: 'date' }, { id: 'x' }, { read: 2 }]) {
    const query = { msgType: 'orders', ...wrong };
    assert.equal(codeOf(await get(shop.key, '/messages/search', query, strict)), 1005, JSON.stringify(wrong));
    assert.equal((await get(shop.key, '/messages/search', query)).body.content.chats.length, 1, JSON.stringify(wrong));
    assert.equal((await get(shop.key, '/messages/search', query, { 'Accept-Validate-Exception': '0' })).body.success, true);
  }
  assert.equal(codeOf(await get(shop.key, '/messages/search', { msgType: 'chats' }, strict)), 1005);
  assert.deepEqual((await get(shop.key, '/messages/search', { msgType: 'chats' })).body.content.chats, []);
});

test("Rozetka's own lines are not given, and a chat of nothing else is not listed", async () => {
  const shop = await newShop();
  const chat = await orderChat(shop, { messages: [] });
  assert.deepEqual(idsOf(await orders(shop.key)), []);
  await done('messages', { thread: chat.thread, text: 'Good day' });
  const [listed] = (await orders(shop.key)).chats;
  assert.deepEqual(listed.messages.map(message => message.sender), [3]);
  await done('settings', { system_messages: 'shown' });
  assert.deepEqual((await orders(shop.key)).chats[0].messages.map(message => message.sender), [0, 1, 3]);
});

test('a shop sees its own chats and none of another', async () => {
  const [shop, other] = [await newShop(), await newShop()];
  const chat = await orderChat(other, { messages: [{ files: [{ name: 'lamp.png' }] }] });
  const fileId = (await orders(other.key)).chats[0].messages[0].files[0].id;
  assert.deepEqual(idsOf(await orders(shop.key, { id: chat.thread })), []);
  assert.equal(codeOf(await get(shop.key, `/messages/${chat.thread}`)), 1019);
  assert.equal(codeOf(await get(shop.key, `/messages/download-file/${fileId}`)), 1019);
  assert.equal(codeOf(await create(shop.key, reply(chat))), 1019);
});

test('the times are of Kyiv, in summer and in winter, or of Greenwich, with a fraction or without', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop, { messages: [{ text: 'Summer', written_at: '2026-07-01T09:00:00Z' }, { text: 'Winter', written_at: '2026-12-01T09:00:00Z' }] });
  const times = async () => (await orders(shop.key, { id: chat.thread })).chats[0].messages.map(message => message.created);
  assert.deepEqual(await times(), ['2026-07-01 12:00:00', '2026-12-01 11:00:00']);
  await done('settings', { zone: 'UTC', fractions: 'microseconds' });
  const [summer] = await times();
  assert.match(summer, /^2026-07-01 09:00:00\.\d{6}$/);
  await done('settings', { message_order: 'newest' });
  assert.deepEqual((await orders(shop.key)).chats[0].messages.map(message => message.body), ['Winter', 'Summer']);
});

test("the shop's messages carry their manager, as Rozetka's do", async () => {
  const shop = await newShop();
  await orderChat(shop, { messages: ['Good day', { author: 'shop', text: 'Hello', status: 1 }] });
  const [first, second] = (await orders(shop.key)).chats[0].messages;
  assert.deepEqual([first.seller, first.seller_id, second.sender, second.status], [null, null, 2, 1]);
  assert.deepEqual([second.seller.fio, second.seller.seller_phones[0].phone_number, second.seller_id], ['Manager Example', '+15005550199', second.seller.id]);
});

test('a message has its number everywhere, nowhere, or on one side only', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  const has = async () => {
    const answered = 'id' in (await create(shop.key, reply(chat))).body.content;
    const listed = (await orders(shop.key)).chats[0].messages.every(message => 'id' in message);
    return [listed, answered];
  };
  const expected = { everywhere: [true, true], nowhere: [false, false], lists: [true, false], answers: [false, true] };
  for (const [setting, places] of Object.entries(expected)) {
    await done('settings', { message_ids: setting });
    assert.deepEqual(await has(), places, setting);
  }
});

// --- reading marks ------------------------------------------------------------------

test('opening a chat marks it as read, a search does not, and it can be made unread again', async () => {
  const shop = await newShop();
  const { thread } = await orderChat(shop);
  const unread = async () => (await get(shop.key, '/messages/counts')).body.content.ordersChatUnread;
  await orders(shop.key);
  await orders(shop.key, { id: thread });
  assert.deepEqual([await unread(), (await dialog(thread)).at(-1).read], [1, false]);

  const opened = (await get(shop.key, `/messages/${thread}`, { expand: 'messages' })).body.content;
  assert.deepEqual([opened.id, opened.messages.length, await unread(), (await dialog(thread)).at(-1).read], [Number(thread), 1, 0, true]);
  assert.match((await orders(shop.key)).chats[0].read_market, /^2026-12-28 12:00:00\.\d{6}$/);

  const { body } = await send('PUT', shop.key, `/messages/${thread}`, { star_market: 1, read_market: null });
  assert.deepEqual([body.content.star_market, body.content.read_market, await unread()], [1, null, 1]);
});

test('a search marks the chats it shows as read when a test wants it so', async () => {
  const shop = await newShop();
  const { thread } = await orderChat(shop);
  await done('settings', { reading: 'marks_read' });
  await search(shop.key, { msgType: 'orders' });
  assert.equal((await dialog(thread)).at(-1).read, false);
  await orders(shop.key);
  assert.equal((await dialog(thread)).at(-1).read, true);
});

test('the counts are of the chats the role sees', async () => {
  const shop = await newShop();
  await orderChat(shop);
  await done('threads', { shop: shop.id, item: {}, messages: ['One', 'Two'] });
  await done('threads', { shop: shop.id, messages: ['Three'] });
  await done('threads', { shop: shop.id, order: {}, deleted: true, messages: ['Four'] });
  const counts = async () => (await get(shop.key, '/messages/counts')).body.content;
  const { total, totalUnread, totalUnreadMessages, ordersChatAll, itemsChatAll, sellerChatAll, deletedChats, feedback } = await counts();
  assert.deepEqual([total, totalUnread, totalUnreadMessages, ordersChatAll, itemsChatAll, sellerChatAll, deletedChats, feedback], [3, 3, 4, 1, 1, 1, 1, { all: 0, unread: 0 }]);
  assert.equal((await search(shop.key, { msgType: 'deleted' })).chats.length, 1);
  assert.equal((await orders(shop.key)).chats.length, 1);
  await done('shops', { id: shop.id, rights: 'orders' });
  assert.deepEqual([(await counts()).total, (await counts()).itemsChatAll], [1, 0]);
});

// --- answering ----------------------------------------------------------------------

test('a reply is taken as new and passes the check after the answer', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  later(60);
  const { status, body } = await create(shop.key, reply(chat, { body: 'It is on its way – parcel 20450000000000, order 900001 😊' }));
  assert.equal(status, 200);
  assert.deepEqual([body.content.chat_id, body.content.receiver_id, body.content.sender, body.content.status, body.content.created], [Number(chat.thread), chat.buyer.id, 2, 0, '2026-12-28 12:01:00']);
  const last = (await orders(shop.key)).chats[0].messages.at(-1);
  assert.deepEqual([last.id, last.status, last.seller.fio], [body.content.id, 5, 'Manager Example']);
  assert.deepEqual(await sent(), [
    { at: '2026-12-28T10:01:00.000Z', call: 'create', shop: shop.id, thread: chat.thread, site: null, text: last.body, files: [], outcome: 'accepted', message_id: last.id, reason: null, answered: true, answered_at: '2026-12-28T10:01:00.000Z' },
  ]);
});

test('a text the rules of the chat forbid is taken and blocked at once', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  for (const text of ['1 + 1', 'price = 100', '<b>', 'over > 5', 'see https://example.test/lamp', 'at example.com', 'на сайті приклад.укр', 'seller@example.test', 'call (500) 555-0155', 'call 0000000000', 'call 380000000000']) {
    const { body } = await create(shop.key, reply(chat, { body: text }));
    assert.deepEqual([body.success, body.content.status], [true, 4], text);
  }
  assert.ok((await orders(shop.key)).chats[0].messages.slice(1).every(message => message.status === 4));
  // The number of an order or of a parcel is not a phone.
  for (const text of ['Order 200100300 is on its way.', 'Parcel 20450000000001', 'The lamp is 60 cm, 1 200.50 UAH.']) {
    assert.equal((await create(shop.key, reply(chat, { body: text }))).body.content.status, 0, text);
  }
  await done('settings', { moderation: 'blocks_at_once' });
  assert.equal((await create(shop.key, reply(chat))).body.content.status, 4);
});

test('a reply waits in moderation until the test decides, and the time of its chat stays', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  await done('settings', { moderation: 'waits' });
  const search = async () => (await orders(shop.key)).chats[0];
  for (const [verdict, status] of [['passes', 5], ['blocks', 4], ['moderator_blocks', 2]]) {
    const { body } = await create(shop.key, reply(chat));
    assert.equal(body.content.status, 0, verdict);
    const { updated } = await search();
    assert.equal((await search()).messages.at(-1).status, 1, verdict);
    later(60);
    assert.deepEqual(await done('decide', { message: body.content.id, verdict }), { message: body.content.id, status });
    const after = await search();
    assert.deepEqual([after.messages.at(-1).status, after.updated], [status, updated], verdict);
    // A verdict is the last word.
    await refusedControl('decide', { message: body.content.id, verdict: 'passes' });
  }
  await refusedControl('decide', { message: 1, verdict: 'passes' });
  // What the rules forbid is blocked at once all the same.
  assert.equal((await create(shop.key, reply(chat, { body: '1 + 1' }))).body.content.status, 4);
});

test('a reply that is not complete, to nobody, or to another buyer is refused and saves nothing', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  const before = (await dialog(chat.thread)).length;
  const { sendEmailUser, ...silent } = reply(chat);
  for (const wrong of [silent, reply(chat, { sendEmailUser: 2 }), reply(chat, { body: '  ' }), reply(chat, { body: 'x'.repeat(4001) }), reply(chat, { chat_id: chat.thread }), reply(chat, { receiver_id: null }), []]) {
    assert.equal(codeOf(await create(shop.key, wrong)), 1005, JSON.stringify(wrong).slice(0, 80));
  }
  assert.equal(codeOf(await create(shop.key, reply(chat), { 'Content-Type': 'multipart/form-data; boundary=x' })), 1005);
  assert.equal(codeOf(await create(shop.key, reply(chat, { chat_id: 1 }))), 1019);
  assert.equal(codeOf(await create(shop.key, reply(chat, { receiver_id: chat.buyer.id + 1 }))), 1021);
  assert.equal(codeOf(await create(shop.key, reply(chat, { file: 'data:image/png;base64,AAAA' }))), 1012);
  assert.equal((await dialog(chat.thread)).length, before);
  assert.ok((await sent()).every(message => message.outcome === 'refused'));
  assert.equal((await create(shop.key, reply(chat, { body: 'x'.repeat(4000), sendEmailUser: null }))).body.success, true);
  await done('settings', { without_file: 'refused' });
  assert.equal(codeOf(await create(shop.key, reply(chat))), 1005);
  assert.equal((await create(shop.key, reply(chat, { file: null }))).body.success, true);
});

test('an e-mail that did not leave is a failure, and the message is there all the same', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  await done('settings', { mail: 'fails' });
  assert.equal(codeOf(await create(shop.key, reply(chat))), 1016);
  assert.equal((await dialog(chat.thread)).at(-1).text, 'Good day');
  assert.equal((await sent())[0].outcome, 'accepted');
});

// --- files --------------------------------------------------------------------------

test('a file is given by its number, and a failure in its place under the status 200', async () => {
  const shop = await newShop();
  const files = [{ name: 'lamp.png' }, { name: 'bill.pdf', content_type: 'application/pdf' }, { name: 'gone.png', missing: true }];
  await orderChat(shop, { messages: [{ files }] });
  const [message] = (await orders(shop.key)).chats[0].messages;
  assert.deepEqual(message.files.map(({ name, typeName, chat_message_id: of }) => [name, typeName, of]), [['lamp.png', 'IMG', message.id], ['bill.pdf', 'PDF', message.id], ['gone.png', 'IMG', message.id]]);
  const given = await get(shop.key, `/messages/download-file/${message.files[0].id}`);
  assert.deepEqual([given.headers.get('content-type'), given.bytes.length], ['image/png', message.files[0].size]);
  assert.equal(codeOf(await get(shop.key, `/messages/download-file/${message.files[2].id}`)), 1019);
  assert.equal(codeOf(await get(shop.key, '/messages/download-file/1')), 1019);
});

// --- what a test asks for ------------------------------------------------------------

test('a refusal is one of Rozetka by its name, or a page under a status', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  await next(
    { call: 'search', site: 'items', answer: 'refuse', error: 'technical_maintenance' },
    { call: 'search', answer: 'refuse', status: 502 },
    { call: 'create', answer: 'refuse', message: 'Повідомлення містить заборонені символи' },
    { call: 'counts', answer: 'refuse', error: 'incorrect_access_token', status: 401 }
  );
  const failed = await get(shop.key, '/messages/search', { msgType: 'orders' });
  assert.deepEqual([failed.status, failed.headers.get('content-type'), failed.body], [502, 'text/html; charset=UTF-8', null]);
  assert.equal(codeOf(await get(shop.key, '/messages/search')), 5503);
  const refused = await create(shop.key, reply(chat));
  assert.deepEqual([codeOf(refused), refused.body.errors.description], [1005, 'Повідомлення містить заборонені символи']);
  assert.equal((await dialog(chat.thread)).at(-1).author, 'buyer');
  const dead = await get(shop.key, '/messages/counts');
  assert.deepEqual([dead.status, dead.body.errors.code], [401, 1020]);
  assert.equal((await control('POST', 'rozetka/behaviour', { next: [{ call: 'search', answer: 'refuse', error: 'no_such_error' }] })).status, 400);
});

test('too many requests are a page without a time to wait, or with one', async () => {
  const shop = await newShop();
  await next({ call: 'search', answer: 'throttle' }, { call: 'search', answer: 'throttle', retry_after: 7 });
  const answers = [await get(shop.key, '/messages/search'), await get(shop.key, '/messages/search')];
  assert.deepEqual(answers.map(({ status, headers }) => [status, headers.get('retry-after')]), [[429, null], [429, '7']]);
});

test('a broken connection leaves the message in the chat', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop);
  await next({ call: 'create', answer: 'drop_answer' });
  await assert.rejects(create(shop.key, reply(chat)));
  assert.equal((await dialog(chat.thread)).at(-1).text, 'Good day');
  assert.deepEqual((await sent()).map(({ outcome, answered }) => [outcome, answered]), [['accepted', false]]);
});

test('the list of requests shows what was asked, and no words of a search', async () => {
  const shop = await newShop();
  await search(shop.key, { msgType: 'orders', page: 1, search: 'Buyer Example' });
  const [request] = await requests(`?shop=${shop.id}`);
  assert.deepEqual([request.call, request.site, request.query], ['search', 'orders', { msgType: 'orders', page: '1' }]);
  assert.equal(codeOf(await get(shop.key, '/orders/search')), 5404);
});

test('a chat asked for again is changed, and a control call that makes no sense is refused', async () => {
  const shop = await newShop();
  const chat = await orderChat(shop, { buyer: { id: 700 }, order: { id: 900001 } });
  const again = await done('threads', { shop: shop.id, buyer: { id: 700, name: 'Another Name' }, order: { id: 900001 }, messages: ['Hello?'] });
  assert.deepEqual([again.thread, again.buyer.name], [chat.thread, 'Another Name']);
  await refusedControl('threads', { shop: shop.id, order: {}, item: {} });
  await refusedControl('threads', { shop: 1 });
  await refusedControl('messages', { thread: chat.thread });
  await refusedControl('messages', { thread: chat.thread, text: 'x', status: 6 });
  await refusedControl('messages', { thread: 1, text: 'x' });
  await refusedControl('shops', { key: shop.key, id: 5 });
  await refusedControl('shops', { key: shop.key, rights: 'all' });
  await refusedControl('settings', { zone: 'Europe/Paris' });
  assert.equal((await control('PATCH', 'rozetka/messages', { id: 1, text: 'x' })).status, 400);
  const raw = await done('messages', { thread: chat.thread, text: 'x', raw: { created: 'yesterday', sender: 9 } });
  const [listed] = (await orders(shop.key)).chats[0].messages.filter(message => message.id === raw.ids[0]);
  assert.deepEqual([listed.created, listed.sender], ['yesterday', 9]);
});

// --- what everybody reads (platforms/rozetka-public.mjs) -------------------------------

const rowsOf = async (key, path, query, name) => {
  const { body } = await get(key, path, query);
  assert.equal(body.success, true, JSON.stringify(body));
  return { rows: body.content[name], meta: body.content._meta };
};
const comments = (key, query = {}) => rowsOf(key, '/item-comments/search', { sort: '-created', expand: 'children,attachments', ...query }, 'itemComments');
const reviews = (key, query = {}) => rowsOf(key, '/market-reviews/search', { sort: '-created_at', ...query }, 'marketReviews');
const comment = (key, entry, fields = {}) => send('POST', key, '/item-comments/create-comment', { parent_id: entry.id, text: 'Yes', item_id: 501, is_reade: 1, ...fields });
const replyTo = (key, entry, fields = {}) => send('POST', key, '/market-review-replies/reply', { market_review_id: entry.id, order_id: entry.order, comment: 'Thank you', ...fields });
const textsOf = async entry => (await done('entry', { id: entry.id })).texts.map(({ author, text, status }) => [author, text, status]);

test('questions and reviews of products are one list, with what Rozetka tells of the author', async () => {
  const shop = await newShop();
  const question = await done('entries', { shop: shop.id, author: 'Pat Example', text: 'Is it warm?', item: { id: 501, name: 'Example Lamp' }, written_at: '2026-12-28T08:00:00Z' });
  const review = await done('entries', { shop: shop.id, kind: 'review', text: '', mark: 4, advantages: 'Bright', shortcomings: 'Heavy', pictures: 2 });
  await done('entries', { shop: shop.id, kind: 'shop_review', text: 'All fine' });
  await done('comments', { entry: question.id, author: 'shop', text: 'Yes', written_at: '2026-12-28T09:00:00Z' });
  await done('comments', { entry: question.id, text: 'Thank you' });

  const { rows, meta } = await comments(shop.key);
  assert.deepEqual(rows.map(({ id, type }) => [id, type]), [[review.id, 'comment'], [question.id, 'question']]);
  assert.deepEqual(meta, { totalCount: 2, pageCount: 1, currentPage: 1, perPage: 20 });
  const { name, email, text, status, created, parent_id: parent, item, orders_id: order, children } = rows[1];
  assert.deepEqual([name, email, text, status, created, parent, item.name, order], ['Pat Example', question.email, 'Is it warm?', 'active', '2026-12-28 10:00:00', 0, 'Example Lamp', question.order]);
  assert.deepEqual(children.map(one => [one.text, one.is_market, one.parent_id]), [['Thank you', 0, question.id], ['Yes', 1, question.id]]);
  assert.deepEqual([rows[0].mark, rows[0].dignity, rows[0].shortcomings, rows[0].attachments.length], [4, 'Bright', 'Heavy', 2]);
  const [bare] = (await comments(shop.key, { expand: '' })).rows;
  assert.deepEqual([bare.children, bare.attachments], [undefined, undefined]);
});

test('the list of products is searched by number, day and type, twenty a page', async () => {
  const shop = await newShop();
  const old = await done('entries', { shop: shop.id, text: 'Old', written_at: '2026-10-01T10:00:00Z' });
  for (let n = 0; n < 20; n += 1) await done('entries', { shop: shop.id, kind: 'review', text: `Review ${n}` });

  const ids = async query => (await comments(shop.key, query)).rows.map(({ id }) => id);
  assert.deepEqual([(await ids()).length, await ids({ page: 2 })], [20, [old.id]]);
  assert.deepEqual([await ids({ commentId: old.id }), await ids({ commentId: 1 }), await ids({ type: 'question' })], [[old.id], [], [old.id]]);
  assert.equal((await ids({ createdFrom: '2026-11-28', page: 2 })).length, 0);
  assert.deepEqual((await requests(`?shop=${shop.id}&call=item_comments`)).slice(0, 2).map(({ more }) => more), [true, false]);
});

test('reviews of the shop are a list of their own, with the order and one answer', async () => {
  const shop = await newShop();
  const review = await done('entries', { shop: shop.id, kind: 'shop_review', author: 'Pat Example', text: 'All fine', votes: { opinion: 'like', delivery: 'bad' } });
  const [row] = (await reviews(shop.key, { id: review.id, pageSize: 20 })).rows;
  assert.deepEqual([row.user, row.comment, row.vote, row.vote_delivery, row.vote_manager, row.status, row.reply], ['Pat Example', 'All fine', 'like', 'bad', null, 'active', null]);
  assert.deepEqual([row.order_id, row.order.user_phone], [review.order, review.phone]);
  assert.equal(codeOf(await get(shop.key, '/market-reviews/search', { pageSize: 21 })), 1005);

  assert.equal(codeOf(await replyTo(shop.key, review, { order_id: 1 })), 1005);
  const { body } = await replyTo(shop.key, review);
  assert.deepEqual([body.content.market_review_id, body.content.comment, body.content.status], [review.id, 'Thank you', 1]);
  assert.equal(codeOf(await replyTo(shop.key, review, { comment: 'And again' })), 1005);
  assert.deepEqual(await textsOf(review), [['buyer', 'All fine', 'active'], ['shop', 'Thank you', 2]]);
});

test('an answer waits for the check, which lets it through, blocks it or takes it away', async () => {
  const shop = await newShop();
  const question = await done('entries', { shop: shop.id, text: 'Is it warm?' });
  const review = await done('entries', { shop: shop.id, kind: 'shop_review', text: 'All fine' });
  const { comment: taken } = (await comment(shop.key, question)).body.content;
  assert.deepEqual([taken.status, taken.created, taken.is_market, taken.parent_id], ['unapproved', null, 1, question.id]);
  const status = async () => (await textsOf(question)).at(-1)[2];
  assert.equal(await status(), 'unapproved');
  await done('verdict', { id: taken.id, verdict: 'publishes' });
  assert.equal(await status(), 'active');
  await done('verdict', { id: taken.id, verdict: 'blocks' });
  assert.equal(await status(), 'locked');
  await done('verdict', { id: taken.id, verdict: 'vanishes' });
  assert.deepEqual(await textsOf(question), [['buyer', 'Is it warm?', 'active']]);

  const { id } = (await replyTo(shop.key, review)).body.content;
  await done('verdict', { id, verdict: 'blocks', reason: 'Not this word' });
  const [{ reply }] = (await reviews(shop.key)).rows;
  assert.deepEqual([reply.status, reply.reason], [3, 'Not this word']);
  await comment(shop.key, question, { text: 'See https://example.com' });
  assert.equal(await status(), 'locked_by_word');
});

test('nothing can be answered that is not published, not there, or another shop’s', async () => {
  const [shop, other] = [await newShop(), await newShop()];
  const hidden = await done('entries', { shop: shop.id, text: 'Not yet', status: 'unapproved' });
  const silent = await done('entries', { shop: shop.id, kind: 'shop_review' });
  const theirs = await done('entries', { shop: other.id, text: 'Hello' });
  assert.equal(codeOf(await comment(shop.key, hidden)), 1005);
  assert.equal(codeOf(await replyTo(shop.key, silent)), 1005);
  assert.equal(codeOf(await comment(shop.key, theirs)), 1019);
  assert.equal(codeOf(await comment(shop.key, hidden, { text: ' ' })), 1005);
  assert.deepEqual((await comments(shop.key)).rows.map(({ id }) => id), [hidden.id]);
});

test('a role may be without questions and reviews, or read them without answering, whatever it may do in the chats', async () => {
  const shop = await newShop({ public_rights: 'none' });
  const question = await done('entries', { shop: shop.id, text: 'Is it warm?' });
  const codes = async () => [await get(shop.key, '/item-comments/search'), await get(shop.key, '/market-reviews/search'), await comment(shop.key, question)].map(({ body }) => body.errors?.code ?? 'given');
  assert.deepEqual(await codes(), [1010, 1010, 1010]);
  assert.equal((await get(shop.key, '/messages/search')).body.success, true);
  await done('shops', { id: shop.id, public_rights: 'read' });
  assert.deepEqual(await codes(), ['given', 'given', 1010]);
  await done('shops', { id: shop.id, public_rights: 'write', rights: 'none' });
  assert.deepEqual(await codes(), ['given', 'given', 'given']);
  assert.equal(codeOf(await get('no-such-key', '/item-comments/search')), 5401);
});

test('an answer is in the lists of what was sent, and stays when the connection breaks', async () => {
  const shop = await newShop();
  const question = await done('entries', { shop: shop.id, text: 'Is it warm?' });
  await next({ call: 'create_comment', answer: 'drop_answer', thread: question.id });
  await assert.rejects(comment(shop.key, question));

  assert.deepEqual((await textsOf(question)).at(-1), ['shop', 'Yes', 'unapproved']);
  assert.deepEqual((await sent(`?call=create_comment&shop=${shop.id}`)).map(({ thread, text, outcome, answered }) => [thread, text, outcome, answered]), [[String(question.id), 'Yes', 'accepted', false]]);
  await comments(shop.key, { commentId: question.id });
  assert.deepEqual((await requests(`?shop=${shop.id}`)).at(-1).query, { sort: '-created', expand: 'children,attachments', commentId: String(question.id) });
});

test('a control call about a public text that makes no sense is refused', async () => {
  const shop = await newShop();
  const review = await done('entries', { shop: shop.id, kind: 'shop_review', text: 'All fine' });
  await refusedControl('entries', { shop: 1 });
  await refusedControl('entries', { shop: shop.id, kind: 'chat' });
  await refusedControl('entries', { shop: shop.id, kind: 'shop_review', status: 'unapproved' });
  await refusedControl('comments', { entry: review.id, author: 'buyer', text: 'More' });
  await refusedControl('comments', { entry: 1, text: 'More' });
  await refusedControl('verdict', { id: 1, verdict: 'publishes' });
  await refusedControl('verdict', { id: review.id, verdict: 'passes' });
  await refusedControl('entry', { id: 1 });
  await refusedControl('shops', { id: shop.id, public_rights: 'all' });
});

test('no key was printed or answered', () => {
  assert.ok(output.length > 100 && secrets.length > 20);
  for (const secret of secrets) assert.ok(output.every(line => !line.includes(secret)));
});
