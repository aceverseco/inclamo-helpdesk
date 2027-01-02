// Tests of Epicentr's part of the stand-in marketplaces: it must answer and
// refuse as Epicentr's specification says, or the end-to-end tests of the shops
// connected on it prove nothing.
//   node --test e2e/stand-in-marketplaces/epicentr.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createStandIn } from './server.mjs';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+00:00$/;
const USUAL = {
  updated_at: 'stays', page: 100, over_page: 'cut', last_next: 'empty', cursor: 'bound', comment_order: 'oldest',
  total: 'answer', comment_second: 'same', unconfirmed: 'refused', text_limit: 2000,
};
const NEWEST = { 'sort[]': '-createdAt' };

let standIn;
let url;
// Everything the stand-in printed or answered in this run, to look for keys in.
const output = [];
const given = [];
const print = console.log;

before(async () => {
  console.log = (...args) => output.push(args.join(' '));
  standIn = createStandIn({ publicUrl: 'http://stand-in.test' });
  await new Promise(resolve => standIn.server.listen(0, '127.0.0.1', resolve));
  url = `http://127.0.0.1:${standIn.server.address().port}`;
});

after(() => {
  console.log = print;
  standIn.server.closeAllConnections();
  standIn.server.close();
});

beforeEach(async () => {
  await next();
  await settings(USUAL);
  await control('DELETE', 'log');
});

const answerOf = async response => {
  const text = await response.text();
  output.push(text);
  const isJson = String(response.headers.get('content-type')).startsWith('application/json');
  return { status: response.status, headers: response.headers, text, body: text && isJson ? JSON.parse(text) : null };
};
const json = data => ({ headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) });
const control = async (method, path, data) => answerOf(await fetch(`${url}/__e2e/${path}`, { method, ...(data ? json(data) : {}) }));
const next = (...rules) => control('POST', 'epicentr/behaviour', { next: rules });

async function made(path, data) {
  const { status, body } = await control('POST', `epicentr/${path}`, data);
  assert.ok([200, 201].includes(status), `${path}: ${JSON.stringify(body)}`);
  return body;
}
const settings = values => made('settings', values);
const dialog = async thread => (await control('GET', `epicentr/messages?thread=${thread}`)).body.messages;
const requests = async (query = '') => (await control('GET', `epicentr/requests${query}`)).body.requests;
const sent = async (query = '') => (await control('GET', `epicentr/sent${query}`)).body.sent;

let sequence = 0;
const newKey = () => {
  given.push(`mp_token-of-the-tests-${(sequence += 1)}-${Math.random().toString(36).slice(2)}`);
  return given.at(-1);
};
async function newShop(options = {}) {
  const key = newKey();
  return { key, ...(await made('shops', { key, ...options })) };
}
const newOrder = (shop, options = {}) => made('threads', { shop: shop.id, ...options });
// So many orders, the first of them the newest.
async function newOrders(shop, count) {
  const orders = [];
  for (let n = 0; n < count; n += 1) orders.push(await newOrder(shop, { created_at: new Date(Date.UTC(2026, 11, 20) - n * 3_600_000).toISOString() }));
  return orders;
}

// Epicentr as the helpdesk calls it.
const get = async (key, path, query = {}) =>
  answerOf(await fetch(`${url}/epicentr${path}?${new URLSearchParams(query)}`, { headers: key ? { Authorization: `Bearer ${key}` } : {} }));
const ordersOf = (key, query) => get(key, '/v4/oms/orders', query);
const commentsOf = (key, order, query) => get(key, `/v2/oms/orders/${order}/comments`, query);
const comment = async (key, order, data) => {
  const { headers, body } = json(data);
  return answerOf(await fetch(`${url}/epicentr/v3/orders/${order}/comments`, { method: 'POST', headers: { ...headers, Authorization: `Bearer ${key}` }, body }));
};
// Every page of the orders, as far as `next` leads.
async function allPages(key, query) {
  const pages = [(await ordersOf(key, query)).body];
  while (pages.at(-1).next && pages.at(-1).items.length && pages.at(-1).next !== pages.at(-1).current && pages.length < 20) {
    pages.push((await ordersOf(key, { ...query, cursor: pages.at(-1).next })).body);
  }
  return pages;
}

// --- the token ----------------------------------------------------------------

test('a token that is wrong, missing or deleted is answered 401 with a code and a message', async () => {
  const shop = await newShop();
  for (const key of [null, newKey()]) {
    const { status, body } = await ordersOf(key);
    assert.deepEqual([status, body], [401, { code: 401, message: 'Unauthorized' }]);
  }
  assert.equal((await ordersOf(shop.key)).status, 200);
  await made('shops', { id: shop.id, rights: 'revoked' });
  assert.equal((await ordersOf(shop.key)).status, 401);
});

test('a second token of a company works beside the first, and a token of another company sees nothing of it', async () => {
  const shop = await newShop({ name: 'Lamps' });
  assert.match(shop.id, UUID);
  const second = newKey();
  assert.equal((await made('shops', { id: shop.id, key: second })).name, 'Lamps');
  const { thread } = await newOrder(shop, { messages: ['Good day'] });
  for (const key of [shop.key, second]) assert.deepEqual((await ordersOf(key)).body.items.map(order => [order.id, order.companyId]), [[thread, shop.id]]);

  const other = await newShop();
  assert.deepEqual((await ordersOf(other.key)).body.items, []);
  for (const answer of [await commentsOf(other.key, thread), await comment(other.key, thread, { content: 'Hello' }), await commentsOf(shop.key, 'nothing')]) {
    assert.deepEqual([answer.status, answer.body], [404, { code: 404, message: 'entity.not_found' }]);
  }
  assert.equal((await control('POST', 'epicentr/shops', { id: other.id, key: second })).status, 400);
});

test('a token without a right is answered 403, and a read-only one when it writes', async () => {
  const denied = { code: 403, message: 'Access denied.' };
  const none = await newShop({ rights: 'none' });
  assert.deepEqual((await ordersOf(none.key)).body, denied);
  const read = await newShop({ rights: 'read' });
  const { thread } = await newOrder(read, { messages: ['Good day'] });
  assert.equal((await commentsOf(read.key, thread)).status, 200);
  const { status, body } = await comment(read.key, thread, { content: 'Yes' });
  assert.deepEqual([status, body], [403, denied]);
  assert.deepEqual((await sent()).map(({ outcome, reason }) => [outcome, reason]), [['refused', 'Access denied.']]);
});

// --- orders ---------------------------------------------------------------------

test('an order has the fields of the specification, with the number of its comments and its buyer', async () => {
  const shop = await newShop();
  const buyer = { first_name: 'Pat', last_name: 'Example', phone: '+15005550101', email: 'pat@example.test' };
  const { thread, number } = await newOrder(shop, { number: 1000000373, created_at: '2026-12-20T05:35:11Z', note: 'Call after six', buyer, messages: ['One', 'Two'] });
  assert.equal(number, '1000000373');

  const { status, body } = await ordersOf(shop.key);

  assert.equal(status, 200);
  assert.deepEqual(Object.keys(body), ['limit', 'current', 'next', 'prev', 'last', 'items']);
  const [order] = body.items;
  assert.deepEqual(
    [order.id, order.companyId, order.number, order.commentsCount, order.createdAt, order.updatedAt, order.statusCode, order.comment],
    [thread, shop.id, '1000000373', 2, '2026-12-20T05:35:11+00:00', null, 'confirmed', 'Call after six']
  );
  assert.deepEqual([order.address.firstName, order.address.lastName, order.address.phone, order.address.email], ['Pat', 'Example', '+15005550101', 'pat@example.test']);
  for (const field of ['shipment', 'isAlternateRecipient', 'recipient', 'payerName', 'govNumber']) assert.ok(field in order.address, field);
  // The documents let `prev` alone be null.
  for (const cursor of ['current', 'next', 'last']) assert.equal(typeof body[cursor], 'string', cursor);
  for (const field of ['customerId', 'subtotal', 'payed', 'skipCustomerContact', 'items', 'cancel', 'legalEntityId', 'hasFeedback', 'hasPreOrderItems', 'externalId', 'trustedCompany']) {
    assert.ok(field in order, field);
  }
});

test('orders come 25 a page unless a limit is named, by the time they were made, the oldest or the latest first', async () => {
  const shop = await newShop();
  const ids = (await newOrders(shop, 60)).map(order => order.thread);

  assert.deepEqual((await ordersOf(shop.key)).body.items.map(order => order.id), ids.slice(-25).reverse());
  assert.deepEqual((await ordersOf(shop.key, { ...NEWEST, limit: 1 })).body.items.map(order => order.id), [ids[0]]);
  const pages = await allPages(shop.key, NEWEST);
  assert.deepEqual(pages.map(page => page.items.length), [25, 25, 10, 0]);
  assert.deepEqual(pages.flatMap(page => page.items.map(order => order.id)), ids);
  assert.equal(pages[2].current, pages[1].next);
  assert.equal(pages[0].last, pages[2].current);
});

test('a page goes on behind the last order of the one before, whatever comes in meanwhile', async () => {
  const shop = await newShop();
  const ids = (await newOrders(shop, 30)).map(order => order.thread);
  const first = (await ordersOf(shop.key, NEWEST)).body;
  await newOrder(shop, { created_at: '2026-12-21T00:00:00Z' });

  const second = (await ordersOf(shop.key, { ...NEWEST, cursor: first.next })).body;

  assert.deepEqual([...first.items, ...second.items].map(order => order.id), ids);
});

test('orders are filtered by the days they were made and changed, from the beginning of the day', async () => {
  const shop = await newShop();
  const { thread: earlier } = await newOrder(shop, { created_at: '2026-12-19T23:59:59Z', updated_at: '2026-12-22T10:00:00Z' });
  const { thread: later } = await newOrder(shop, { created_at: '2026-12-20T00:00:00Z' });
  const from = async (name, day) => (await ordersOf(shop.key, { ...NEWEST, [`filter[${name}][from]`]: day })).body.items.map(order => order.id);

  assert.deepEqual(await from('createdAt', '2026-12-20'), [later]);
  assert.deepEqual(await from('createdAt', '2026-12-19'), [later, earlier]);
  assert.deepEqual(await from('updatedAt', '2026-12-21'), [earlier]);
});

test('what makes no sense is a 400 that names the field', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  const cursor = (await ordersOf(shop.key, { ...NEWEST, limit: 1 })).body.current;
  for (const [field, query] of [
    ['limit', { limit: 0 }], ['limit', { limit: 'all' }], ['sort', { 'sort[]': '-price' }], ['cursor', { cursor: 'nonsense' }], ['cursor', { cursor }],
    ['filter[createdAt][from]', { 'filter[createdAt][from]': '2026-12-20T00:00:00' }], ['filter[phone]', { 'filter[phone]': '1' }],
  ]) {
    const { status, body } = await ordersOf(shop.key, query);
    assert.deepEqual([status, body.code, Object.keys(body.errors)], [400, 400, [field]], JSON.stringify(query));
    assert.match(body.message, /Invalid request parameters/);
    assert.equal(typeof body.errors[field][0], 'string');
  }
  assert.deepEqual(Object.keys((await commentsOf(shop.key, thread, { offset: -1 })).body.errors), ['offset']);
  await settings({ cursor: 'free' });
  assert.equal((await ordersOf(shop.key, { cursor })).status, 200);
});

test('how large a page may be and what stands for the next one on the last page can be set', async () => {
  const shop = await newShop();
  await newOrders(shop, 5);
  await settings({ page: 2, last_next: 'same' });
  assert.deepEqual((await allPages(shop.key, { ...NEWEST, limit: 100 })).map(page => page.items.length), [2, 2, 1]);
  await settings({ over_page: 'refused' });
  assert.deepEqual(Object.keys((await ordersOf(shop.key, { limit: 3 })).body.errors), ['limit']);
  assert.equal((await ordersOf(shop.key, { limit: 2 })).status, 200);

  await settings({ page: 100 });
  const last = async lastNext => {
    await settings({ last_next: lastNext });
    return (await ordersOf(shop.key, NEWEST)).body;
  };
  assert.equal((await last('null')).next, null);
  assert.equal('next' in (await last('missing')), false);
  const same = await last('same');
  assert.equal(same.next, same.current);
  const { next: behind } = await last('empty');
  const { items, current, next: still } = (await ordersOf(shop.key, { ...NEWEST, cursor: behind })).body;
  assert.deepEqual([items, current, still], [[], behind, behind]);
  const { next: gone } = await last('gone');
  assert.equal((await ordersOf(shop.key, { ...NEWEST, cursor: gone })).status, 404);
});

test('a comment changes the number of comments, and updatedAt only where that is set', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  const order = async () => (await ordersOf(shop.key)).body.items[0];
  await made('messages', { thread, text: 'Is it ready?', written_at: '2026-12-28T09:30:00Z' });
  assert.deepEqual([(await order()).commentsCount, (await order()).updatedAt], [1, null]);

  await settings({ updated_at: 'moves' });
  await made('messages', { thread, text: 'Hello?', written_at: '2026-12-28T09:31:00Z' });
  assert.deepEqual([(await order()).commentsCount, (await order()).updatedAt], [2, '2026-12-28T09:31:00+00:00']);
});

// --- comments -------------------------------------------------------------------

test('a comment has its author and its second, and neither a number nor a side', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  await made('messages', { thread, text: 'Is it ready?', written_at: '2026-12-28T09:30:00Z' });
  await made('messages', { thread, author: 'shop', text: 'Yes', written_at: '2026-12-28T09:31:00Z' });
  await made('messages', { thread, author: 'colleague', text: 'It is', written_at: '2026-12-28T09:32:00Z' });
  await made('messages', { thread, by: { id: 43, first_name: 'Ivan' }, text: 'Thank you', written_at: '2026-12-28T09:33:00Z' });

  const { status, body } = await commentsOf(shop.key, thread);

  assert.equal(status, 200);
  assert.equal(body.total, 4);
  assert.equal((await commentsOf(shop.key, thread, { limit: 3 })).body.total, 3);
  assert.deepEqual(body.items[0], {
    content: 'Is it ready?', firstName: 'Olena', lastName: 'Operator', avatar: 'https://example.test/avatars/42.jpg', userId: '42', createdAt: '2026-12-28T09:30:00+00:00',
  });
  assert.deepEqual(body.items.map(one => [one.userId, one.firstName]), [['42', 'Olena'], [shop.author.id, 'Admin'], [shop.colleague.id, 'Colleague'], ['43', 'Ivan']]);
  assert.deepEqual((await dialog(thread)).map(({ author, text }) => [author, text]), [['operator', 'Is it ready?'], ['shop', 'Yes'], ['colleague', 'It is'], ['operator', 'Thank you']]);
});

test('two alike of one second are two, and nothing tells them apart', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  const twice = { thread, text: 'Yes', written_at: '2026-12-28T09:30:00Z' };
  const { ids: [first] } = await made('messages', twice);
  const { ids: [second] } = await made('messages', twice);
  assert.notEqual(first, second);

  const { items } = (await commentsOf(shop.key, thread)).body;

  assert.equal(items.length, 2);
  assert.deepEqual(items[0], items[1]);
});

test('comments come 25 a page unless a limit is named, in one order or another', async () => {
  const shop = await newShop();
  const words = Array.from({ length: 30 }, (_, n) => `Text ${n}`);
  const { thread } = await newOrder(shop, { messages: words.map((text, n) => ({ text, written_at: new Date(Date.UTC(2026, 11, 28, 9, 0, n)).toISOString() })) });
  const texts = async query => (await commentsOf(shop.key, thread, query)).body.items.map(one => one.content);

  assert.deepEqual(await texts(), words.slice(0, 25));
  assert.deepEqual(await texts({ offset: 24, limit: 100 }), words.slice(24));
  assert.deepEqual(await texts({ offset: 30 }), []);
  await settings({ comment_order: 'newest' });
  assert.deepEqual(await texts({ limit: 100 }), [...words].reverse());
  await settings({ comment_order: 'mixed' });
  const mixed = await texts({ limit: 100 });
  assert.notDeepEqual(mixed, words);
  assert.notDeepEqual(mixed, [...words].reverse());
  assert.deepEqual([...mixed].sort(), [...words].sort());
  assert.equal((await commentsOf(shop.key, thread, { offset: 28 })).body.total, 2);
  await settings({ total: 'all' });
  assert.equal((await commentsOf(shop.key, thread, { offset: 28 })).body.total, 30);
});

// --- writing --------------------------------------------------------------------

test('a comment made with a token is answered with itself, under the author of the company', async () => {
  const shop = await newShop({ author: { id: 77, first_name: 'Iryna' } });
  const { thread } = await newOrder(shop);

  const { status, body } = await comment(shop.key, thread, { content: 'Yes,\nit is' });

  assert.equal(status, 201);
  assert.match(body.createdAt, TIME);
  assert.deepEqual([body.content, body.userId, body.firstName, 'id' in body], ['Yes,\nit is', '77', 'Iryna', false]);
  assert.deepEqual((await commentsOf(shop.key, thread)).body.items, [body]);
  const [entry] = await sent();
  assert.deepEqual([entry.call, entry.shop, entry.thread, entry.text, entry.outcome, entry.answered], ['add_comment', shop.id, thread, 'Yes,\nit is', 'accepted', true]);
  assert.equal(entry.message_id, (await dialog(thread))[0].id);
});

test('the list may show it with the next second', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  await settings({ comment_second: 'next' });

  const { body } = await comment(shop.key, thread, { content: 'Yes' });

  const [listed] = (await commentsOf(shop.key, thread)).body.items;
  assert.equal(Date.parse(listed.createdAt) - Date.parse(body.createdAt), 1000);
});

test('a comment without a text, over the limit, or on an order not confirmed yet is refused with words', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  for (const data of [{}, { content: ' ' }, { content: 5 }, { text: 'Yes' }, { content: 'a'.repeat(2001) }]) {
    const { status, body } = await comment(shop.key, thread, data);
    assert.deepEqual([status, Object.keys(body.errors)], [400, ['content']]);
  }
  assert.equal((await comment(shop.key, thread, { content: 'я'.repeat(2000) })).status, 201);

  const { thread: unconfirmed } = await newOrder(shop, { status: 'new' });
  assert.deepEqual((await comment(shop.key, unconfirmed, { content: 'Yes' })).body.errors, { orderId: ['The order is not confirmed yet.'] });
  assert.equal((await sent(`?thread=${unconfirmed}`))[0].reason, 'The order is not confirmed yet.');
  await settings({ unconfirmed: 'taken' });
  assert.equal((await comment(shop.key, unconfirmed, { content: 'Yes' })).status, 201);
});

test('the older call that answers nothing is not played', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  const { headers, body } = json({ content: 'Yes' });
  const answer = await fetch(`${url}/epicentr/v2/oms/orders/${thread}/comments`, { method: 'POST', headers: { ...headers, Authorization: `Bearer ${shop.key}` }, body });
  assert.equal(answer.status, 404);
  assert.deepEqual(await dialog(thread), []);
});

// --- what a test asks for ---------------------------------------------------------

test('a comment whose answer is dropped is on the order, and one that was lost is not', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  await next({ call: 'add_comment', answer: 'drop_answer' }, { call: 'add_comment', answer: 'drop_answer', perform: false });
  await assert.rejects(comment(shop.key, thread, { content: 'Taken' }));
  await assert.rejects(comment(shop.key, thread, { content: 'Lost' }));

  assert.deepEqual((await dialog(thread)).map(one => one.text), ['Taken']);
  assert.deepEqual((await sent()).map(({ text, outcome, answered }) => [text, outcome, answered]), [['Taken', 'accepted', false], ['Lost', 'lost', false]]);
});

test('a call is refused in the words of Epicentr, of a page before it, or as too many', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  const refused = async rule => {
    await next({ call: '*', answer: 'refuse', ...rule });
    return comment(shop.key, thread, { content: 'Yes' });
  };
  assert.deepEqual((await refused({ message: 'The order is closed.' })).body.errors, { content: ['The order is closed.'] });
  assert.equal((await refused({ status: 403 })).body.message, 'Access denied.');
  assert.equal((await refused({ status: 404 })).body.message, 'entity.not_found');
  assert.deepEqual([(await refused({ status: 500 })).status, (await refused({ status: 401, message: 'Token is deleted' })).body.message], [500, 'Token is deleted']);
  assert.equal((await refused({ error: 'page', status: 429 })).status, 429);
  const page = await refused({ error: 'page', status: 403 });
  assert.deepEqual([page.status, page.headers.get('content-type'), page.text.startsWith('<!DOCTYPE html>')], [403, 'text/html', true]);

  await next({ call: 'orders', answer: 'refuse' }, { call: 'orders', answer: 'throttle' }, { call: 'orders', answer: 'throttle', retry_after: 7 });
  assert.equal((await ordersOf(shop.key)).status, 403);
  const [unnamed, named] = [await ordersOf(shop.key), await ordersOf(shop.key)];
  assert.deepEqual([unnamed.status, unnamed.headers.get('retry-after'), named.headers.get('retry-after')], [429, null, '7']);
  assert.deepEqual(await dialog(thread), []);
});

test('an order can be gone, and a comment deleted', async () => {
  const shop = await newShop();
  const { thread, messages } = await newOrder(shop, { messages: ['One', 'Two'] });
  await made('remove', { id: messages[0] });
  assert.deepEqual((await commentsOf(shop.key, thread)).body.items.map(one => one.content), ['Two']);
  assert.equal((await ordersOf(shop.key)).body.items[0].commentsCount, 1);
  await made('remove', { thread });
  assert.equal((await commentsOf(shop.key, thread)).status, 404);
  assert.deepEqual((await ordersOf(shop.key)).body.items, []);
});

test('the lists name the call, the company and the order, and never a token', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop, { messages: ['Good day'] });
  await ordersOf(shop.key, { ...NEWEST, limit: 100, 'filter[createdAt][from]': '2026-10-29' });
  await commentsOf(shop.key, thread, { offset: 0, limit: 100 });
  await comment(shop.key, thread, { content: 'Yes' });
  await ordersOf(newKey());

  const seen = await requests();

  assert.deepEqual(seen.map(({ call, shop: id, thread: order, status }) => [call, id, order, status]), [
    ['orders', shop.id, null, 200], ['comments', shop.id, thread, 200], ['add_comment', shop.id, thread, 201], ['orders', null, null, 401],
  ]);
  assert.deepEqual(seen[0].query, { 'sort[]': '-createdAt', limit: '100', 'filter[createdAt][from]': '2026-10-29' });
  assert.equal((await requests(`?thread=${thread}`)).length, 2);
  given.forEach(key => assert.ok(!output.join('\n').includes(key)));
});

test('a control call that cannot be is refused with a reason', async () => {
  const shop = await newShop();
  const { thread } = await newOrder(shop);
  for (const [path, data] of [
    ['shops', { name: 'No key' }], ['shops', { key: newKey(), rights: 'all' }], ['shops', { key: newKey(), id: '500' }], ['shops', { key: newKey(), author: { name: 'x' } }],
    ['threads', { shop: 'nobody' }], ['threads', { shop: shop.id, status: 'lost' }], ['threads', { shop: shop.id, thread: '7' }], ['threads', { shop: shop.id, buyer: { name: 'x' } }],
    ['messages', { thread: 'nothing', text: 'Hi' }], ['messages', { thread }], ['messages', { thread, text: 'Hi', author: 'buyer' }], ['messages', { thread, text: 'Hi', files: [] }],
    ['messages', { thread, text: 'Hi', written_at: 'soon' }], ['settings', { page: 0 }], ['settings', { last_next: 'other' }], ['settings', { unknown: 1 }],
    ['remove', {}], ['remove', { thread: 'nothing' }], ['behaviour', { next: [{ call: 'rooms', answer: 'refuse' }] }], ['behaviour', { next: [{ call: 'orders', answer: 'refuse', error: 'blocked' }] }],
  ]) {
    const { status, body } = await control('POST', `epicentr/${path}`, data);
    assert.equal(status, 400, `${path} ${JSON.stringify(data)}`);
    assert.equal(typeof body.message, 'string');
  }
  assert.equal((await control('PATCH', 'epicentr/messages', { id: 1, text: 'Other' })).status, 400);
});
