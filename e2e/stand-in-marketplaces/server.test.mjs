// Tests of the stand-in marketplaces themselves: Prom's side must answer and
// refuse as Prom's pages say, or the end-to-end tests of the shops connected
// on it prove nothing.
//   node --test e2e/stand-in-marketplaces/server.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createStandIn } from './server.mjs';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PDF = 'application/pdf';

let standIn;
let url;
// Everything the stand-in printed or answered in this run, to look for keys in.
const output = [];
const given = [];
const print = console.log;

before(async () => {
  console.log = (...args) => output.push(args.join(' '));
  // The address of the files is known once the server listens.
  const publicUrl = { toString: () => url };
  standIn = createStandIn({ publicUrl });
  await new Promise(resolve => standIn.server.listen(0, '127.0.0.1', resolve));
  url = `http://127.0.0.1:${standIn.server.address().port}`;
});

after(() => {
  console.log = print;
  standIn.server.closeAllConnections();
  standIn.server.close();
});

beforeEach(async () => {
  await control('DELETE', 'prom/behaviour');
  await control('DELETE', 'log');
});

const answerOf = async response => {
  const text = await response.text();
  output.push(text);
  return { status: response.status, headers: response.headers, body: text ? JSON.parse(text) : null };
};
const json = data => ({ headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) });
const control = async (method, path, data) => answerOf(await fetch(`${url}/__e2e/${path}`, { method, ...(data ? json(data) : {}) }));

async function made(path, data) {
  const { status, body } = await control('POST', `prom/${path}`, data);
  assert.equal(status, 201, JSON.stringify(body));
  return body;
}

let sequence = 0;
const newKey = () => {
  given.push(`token-of-the-tests-${(sequence += 1)}-${Math.random().toString(36).slice(2)}`);
  return given.at(-1);
};
async function newShop(options = {}) {
  const key = newKey();
  return { key, ...(await made('shops', { key, ...options })) };
}
// Prom as the helpdesk calls it.
const get = async (key, path, query = {}) =>
  answerOf(await fetch(`${url}/prom${path}?${new URLSearchParams(query)}`, { headers: key ? { Authorization: `Bearer ${key}` } : {} }));
const post = async (key, path, data) => {
  const { headers, body } = json(data);
  return answerOf(await fetch(`${url}/prom${path}`, { method: 'POST', headers: { ...headers, Authorization: `Bearer ${key}` }, body }));
};
const upload = async (key, fields, files) => {
  const form = new FormData();
  Object.entries(fields).forEach(([name, value]) => form.append(name, value));
  files.forEach(({ name, type, bytes }) => form.append('attachments', new Blob([bytes], { type }), name));
  return answerOf(await fetch(`${url}/prom/chat/send_attachments`, { method: 'POST', headers: { Authorization: `Bearer ${key}` }, body: form }));
};
const roomsOf = async (key, query) => (await get(key, '/chat/rooms', query)).body.data.rooms;
const historyOf = async (key, query) => (await get(key, '/chat/messages_history', query)).body.data.messages;
const until = async (read, accept) => {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const value = await read();
    if (accept(value)) return value;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  throw new Error('still not as expected');
};
const requests = async (query = '') => (await control('GET', `prom/requests${query}`)).body.requests;
const sent = async (query = '') => (await control('GET', `prom/sent${query}`)).body.sent;

// --- the token ----------------------------------------------------------------

test('a token that is wrong, missing or revoked is answered 401', async () => {
  const shop = await newShop();
  for (const key of [null, newKey()]) {
    const { status, body } = await get(key, '/chat/rooms');
    assert.equal(status, 401);
    assert.deepEqual(body, { error: 'Not Authenticated' });
  }
  assert.equal((await get(shop.key, '/chat/rooms')).status, 200);
  await made('shops', { id: shop.id, rights: 'revoked' });
  assert.equal((await get(shop.key, '/chat/rooms')).status, 401);
});

test('a token without the right to chats is answered 403, and a read-only one when it sends', async () => {
  const none = await newShop({ rights: 'none' });
  assert.equal((await get(none.key, '/chat/rooms')).status, 403);
  assert.equal((await get(none.key, '/chat/messages_history')).status, 403);

  const read = await newShop({ rights: 'read' });
  const { thread, room_id: roomId, messages } = await made('threads', { shop: read.id, messages: ['Is it in stock?'] });
  assert.equal((await get(read.key, '/chat/rooms')).status, 200);
  const message = { room_ident: thread, body: 'Yes', project: 'promua' };
  assert.equal((await post(read.key, '/chat/send_message', message)).status, 403);
  assert.equal((await post(read.key, '/chat/mark_message_read', { message_id: messages[0], room_id: roomId })).status, 403);
  assert.deepEqual((await sent()).map(({ outcome, reason }) => [outcome, reason]), [['refused', 'Forbidden']]);

  // The seller opens the right in the cabinet: the same token works at once.
  await made('shops', { id: read.id, rights: 'write' });
  assert.equal((await post(read.key, '/chat/send_message', message)).status, 200);
});

test('a second key opens the same shop, and a key of one shop is not given to another', async () => {
  const shop = await newShop({ name: 'Lamps' });
  const second = newKey();
  assert.deepEqual(await made('shops', { id: shop.id, key: second }), { id: shop.id, name: 'Lamps' });
  await made('threads', { shop: shop.id, messages: ['Hello'] });
  assert.deepEqual(await roomsOf(second), await roomsOf(shop.key));
  const other = await newShop();
  assert.deepEqual(await roomsOf(other.key), []);
  assert.equal((await control('POST', 'prom/shops', { id: other.id, key: second })).status, 400);
});

// --- rooms --------------------------------------------------------------------

test('a room has the fields of Prom and shows once it has a message', async () => {
  const shop = await newShop();
  const room = await made('threads', { shop: shop.id, buyer: { id: 501, client_id: 77 } });
  assert.equal(room.thread, `501_${shop.id}_buyer`);
  assert.deepEqual(await roomsOf(shop.key), []);
  const { ids } = await made('messages', { thread: room.thread, text: 'Hello', written_at: '2026-12-20T10:30:00Z' });
  assert.deepEqual((await get(shop.key, '/chat/rooms')).body, {
    status: 'ok',
    data: { rooms: [{ id: room.id, ident: room.thread, date_sent: '2026-12-20T10:30:00', status: 'active', last_message_id: ids[0], buyer_client_id: 77 }] },
  });
});

test('rooms come oldest first unless asked otherwise, 20 at most, and are paged by offset', async () => {
  const shop = await newShop();
  const names = [];
  for (let day = 1; day <= 23; day += 1) {
    const { thread } = await made('threads', { shop: shop.id, messages: [{ text: 'Hello', written_at: `2026-11-${String(day).padStart(2, '0')}T08:00:00Z` }] });
    names.push(thread);
  }
  const idents = async query => (await roomsOf(shop.key, query)).map(room => room.ident);
  assert.deepEqual(await idents(), names.slice(0, 20));
  assert.deepEqual(await idents({ offset: 20 }), names.slice(20));
  assert.deepEqual(await idents({ sort: 'desc', limit: 3 }), names.slice(-3).reverse());
  assert.deepEqual(await idents({ date_from: '2026-11-21T08:00:00' }), names.slice(21));
  assert.deepEqual(await idents({ date_to: '2026-11-02T08:00:00' }), names.slice(0, 1));
  // A new message in the oldest room makes it the newest.
  await made('messages', { thread: names[0], text: 'Still there?' });
  assert.deepEqual(await idents({ sort: 'desc', limit: 1 }), [names[0]]);
});

test('a parameter Prom would not understand is refused', async () => {
  const { key } = await newShop();
  for (const query of [{ limit: 21 }, { limit: 0 }, { limit: 'all' }, { offset: -1 }, { sort: 'new' }, { status: 'open' }, { project: 'rozetka' }, { date_from: '2026-11-21T08:00:00Z' }]) {
    const { status, body } = await get(key, '/chat/rooms', query);
    assert.equal(status, 400, JSON.stringify(query));
    assert.match(body.error, new RegExp(`^${Object.keys(query)[0]}: `));
  }
  assert.equal((await get(key, '/chat/messages_history', { limit: 101 })).status, 400);
  assert.equal((await get(key, '/chat/somewhere')).status, 404);
});

test('rooms are kept by status and by site, and no answer names the site', async () => {
  const shop = await newShop();
  const buyer = { id: 601 };
  const prom = await made('threads', { shop: shop.id, buyer, messages: ['On Prom'] });
  const bigl = await made('threads', { shop: shop.id, buyer, site: 'biglua', messages: ['On Bigl'] });
  const old = await made('threads', { shop: shop.id, status: 'archived', messages: ['Long ago'] });
  assert.equal(bigl.thread, prom.thread);
  assert.deepEqual((await roomsOf(shop.key, { project: 'biglua' })).map(room => room.id), [bigl.id]);
  assert.deepEqual((await roomsOf(shop.key, { project: 'all' })).map(room => room.id), [prom.id, bigl.id]);
  assert.deepEqual((await roomsOf(shop.key, { status: 'archived' })).map(room => room.id), [old.id]);
  assert.deepEqual((await historyOf(shop.key, { project: 'biglua' })).map(message => message.body), ['On Bigl']);
  assert.equal((await historyOf(shop.key)).length, 3);
  assert.doesNotMatch(JSON.stringify([await roomsOf(shop.key), await historyOf(shop.key)]), /biglua|promua|"project"|"site"/);
  assert.equal((await control('POST', 'prom/messages', { thread: prom.thread, text: 'Where?' })).status, 400);
});

test("a room can carry another company's number, or a name of another form", async () => {
  const shop = await newShop();
  await made('threads', { shop: shop.id, buyer: { id: 701 }, company: 999, messages: ['Hello'] });
  await made('threads', { shop: shop.id, ident: 'support-line', messages: ['Hello'] });
  assert.deepEqual((await roomsOf(shop.key)).map(room => room.ident), ['701_999_buyer', 'support-line']);
});

// --- the history ----------------------------------------------------------------

test('a message has the fields of Prom, by its author', async () => {
  const shop = await newShop();
  const { thread, room_id: roomId } = await made('threads', { shop: shop.id, buyer: { id: 801, name: 'Olena Example', phone: '+15005550101', client_id: 5 } });
  await made('messages', { thread, text: 'Two\nlines', written_at: '2026-12-20T10:30:00Z' });
  await made('messages', { thread, author: 'shop', text: 'Answered in the cabinet', written_at: '2026-12-20T10:31:00Z' });
  await made('messages', { thread, author: 'system', text: 'The chat was moved', written_at: '2026-12-20T10:32:00Z' });
  const [buyer, own, system] = await historyOf(shop.key);
  assert.match(buyer.room_id, UUID);
  assert.deepEqual(buyer, {
    id: buyer.id, room_id: roomId, room_ident: thread, body: 'Two\nlines', date_sent: '2026-12-20T10:30:00', date_edited: null, type: 'message', status: 'new',
    context_item_id: null, context_item_image_url: null, context_item_type: null, attachments: null,
    user_name: 'Olena Example', user_ident: '801', user_phone: '+15005550101', buyer_client_id: 5, is_sender: false,
  });
  assert.equal(Number.isInteger(buyer.id), true);
  assert.deepEqual([own.is_sender, own.type, own.buyer_client_id], [true, 'message', 5]);
  assert.notEqual(own.user_name, 'Olena Example');
  assert.deepEqual([system.is_sender, system.type], [false, 'system']);
});

test('a context, a text and files are messages of their own, and a file opens without the token', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id });
  const files = [{ name: 'фото 1.png' }, { name: 'invoice.pdf', content_type: PDF }, { name: 'gone.png', missing: true }];
  await made('messages', { thread, context: { type: 'order', id: 4001 }, text: 'About this one', files });
  const [context, text, attachment] = await historyOf(shop.key);
  assert.deepEqual([context.type, context.context_item_type, context.context_item_id, context.body], ['context', 'order', 4001, null]);
  assert.deepEqual([text.type, text.body], ['message', 'About this one']);
  assert.deepEqual([attachment.type, attachment.body, attachment.attachments.length], ['attachment', null, 3]);
  const [photo, invoice, gone] = attachment.attachments;
  assert.match(photo.attachment_uid, UUID);
  assert.deepEqual([photo.attachment_name, photo.attachment_type, photo.attachment_mime_type], ['фото 1.png', 'IMAGE', 'image/png']);
  assert.deepEqual([invoice.attachment_type, invoice.attachment_mime_type], ['FILE', PDF]);
  const opened = await fetch(photo.attachment_url);
  assert.equal(opened.headers.get('content-type'), 'image/png');
  assert.equal((await opened.arrayBuffer()).byteLength, photo.attachment_size);
  assert.equal((await fetch(gone.attachment_url)).status, 404);
});

test('the card of a question can also be in the fields of its text', async () => {
  const shop = await newShop();
  await control('POST', 'prom/settings', { context: 'text' });
  const { thread } = await made('threads', { shop: shop.id });
  const context = { type: 'product', id: 4002, image_url: 'https://images.example.test/lamp.png' };
  await made('messages', { thread, context, text: 'Is it in stock?' });
  await made('messages', { thread, context, text: undefined });
  const [question, card] = await historyOf(shop.key);
  assert.deepEqual([question.type, question.body, question.context_item_type, question.context_item_id, question.context_item_image_url], ['message', 'Is it in stock?', 'product', 4002, context.image_url]);
  assert.deepEqual([card.type, card.body, card.context_item_id], ['context', null, 4002]);
});

test('a file can be larger than it says, have no address, or come slowly', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id });
  const files = [
    { name: 'large.png', size: 3_000_000 },
    { name: 'sly.png', size: 3_000_000, said_size: 70 },
    { name: 'unnamed.png', address: false },
    { name: 'slow.txt', content_type: 'text/plain', text: 'one two three four', takes_ms: 1_200 },
  ];
  await made('messages', { thread, files });
  const [{ attachments }] = await historyOf(shop.key);
  const [large, sly, unnamed, slow] = attachments;
  assert.deepEqual(attachments.map(file => file.attachment_size), [3_000_000, 70, unnamed.attachment_size, 18]);
  for (const file of [large, sly]) assert.equal((await (await fetch(file.attachment_url)).arrayBuffer()).byteLength, 3_000_000);
  assert.equal(unnamed.attachment_url, null);

  // Its headers come first, then a part of it, and all of it in the time given.
  const began = Date.now();
  const coming = await fetch(slow.attachment_url);
  assert.equal(coming.headers.get('content-length'), '18');
  const reader = coming.body.getReader();
  const first = await reader.read();
  assert.ok(first.value.length < 18);
  assert.deepEqual((await requests('?call=file')).map(({ outcome }) => outcome), ['answered', 'answered', 'sending']);
  let text = Buffer.from(first.value).toString();
  for (let part = await reader.read(); !part.done; part = await reader.read()) text += Buffer.from(part.value).toString();
  assert.equal(text, 'one two three four');
  assert.ok(Date.now() - began >= 1_150);
  assert.equal((await requests('?call=file')).at(-1).outcome, 'answered');
});

test('a call the helpdesk gives up is told from one that was answered', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id });
  await made('messages', { thread, files: [{ name: 'slow.png', takes_ms: 60_000 }] });
  const [{ attachments: [slow] }] = await historyOf(shop.key);
  await control('DELETE', 'log');
  await assert.rejects(fetch(slow.attachment_url, { signal: AbortSignal.timeout(100) }).then(response => response.arrayBuffer()));
  await until(requests, ([file]) => file.outcome === 'given_up');

  await next({ call: 'messages_history', answer: 'hold' });
  await assert.rejects(fetch(`${url}/prom/chat/messages_history`, { headers: { Authorization: `Bearer ${shop.key}` }, signal: AbortSignal.timeout(100) }));
  await until(requests, list => list[1]?.outcome === 'given_up');
  await next();
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.deepEqual((await requests()).map(({ call, outcome, status }) => [call, outcome, status]), [['file', 'given_up', 200], ['messages_history', 'given_up', null]]);
});

test('an unknown type and a message that makes no sense can be given', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id });
  await made('messages', { thread, type: 'sticker' });
  await made('messages', { thread, author: 'platform' });
  await made('messages', { thread, text: 'Broken', raw: { date_sent: 'yesterday', id: null } });
  const [sticker, notice, broken] = await historyOf(shop.key);
  assert.deepEqual([sticker.type, sticker.body, sticker.is_sender], ['sticker', null, false]);
  assert.deepEqual([notice.type, notice.body, notice.is_sender], ['notification', null, false]);
  assert.deepEqual([broken.id, broken.date_sent, broken.body], [null, 'yesterday', 'Broken']);
});

test('the history is paged by 100, oldest first, and keeps the order inside one second', async () => {
  const shop = await newShop();
  const texts = Array.from({ length: 103 }, (_, index) => `Line ${index}`);
  const { thread } = await made('threads', { shop: shop.id, messages: texts.map(text => ({ text, written_at: '2026-12-20T10:30:00Z' })) });
  const bodies = async query => (await historyOf(shop.key, query)).map(message => message.body);
  assert.deepEqual(await bodies(), texts.slice(0, 20));
  assert.deepEqual(await bodies({ limit: 100 }), texts.slice(0, 100));
  assert.deepEqual(await bodies({ limit: 100, offset: 100 }), texts.slice(100));
  assert.deepEqual(await bodies({ sort: 'desc', limit: 2 }), ['Line 102', 'Line 101']);
  assert.deepEqual(await bodies({ room_ident: thread, limit: 1 }), ['Line 0']);
  assert.deepEqual(await bodies({ room_ident: 'another' }), []);
  // The log tells a page that may have another behind it.
  assert.deepEqual((await requests()).map(({ query, more }) => [query.limit ?? null, more]), [[null, true], ['100', true], ['100', false], ['2', true], ['1', true], [null, false]]);
});

test('the history is filtered by the time sent, its edge as set, and by the buyer', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, buyer: { id: 901 }, messages: [{ text: 'First', written_at: '2026-12-20T10:30:00Z' }, { text: 'Second', written_at: '2026-12-20T12:30:01+02:00' }] });
  await made('threads', { shop: shop.id, buyer: { id: 902 }, messages: [{ text: 'Another buyer', written_at: '2026-12-20T09:00:00Z' }] });
  const bodies = async query => (await historyOf(shop.key, query)).map(message => message.body);
  assert.deepEqual(await bodies({ date_from: '2026-12-20T10:30:00' }), ['Second']);
  await control('POST', 'prom/settings', { date_from: 'from' });
  assert.deepEqual(await bodies({ date_from: '2026-12-20T10:30:00' }), ['First', 'Second']);
  assert.deepEqual(await bodies({ user_id: 902 }), ['Another buyer']);
  assert.deepEqual(await bodies({ date_to: '2026-12-20T10:30:01', room_ident: thread }), ['First']);
});

test('several messages in several dialogs come at once', async () => {
  const shop = await newShop();
  const first = await made('threads', { shop: shop.id });
  const second = await made('threads', { shop: shop.id });
  const { messages } = await made('messages', {
    messages: [{ thread: first.thread, text: 'One' }, { thread: second.thread, text: 'From another' }, { thread: first.thread, text: 'Two', files: [{ name: 'a.png' }] }],
  });
  assert.deepEqual(messages.map(({ ids }) => ids.length), [1, 1, 2]);
  const history = await historyOf(shop.key);
  assert.deepEqual(history.map(message => [message.room_ident, message.body]), [[first.thread, 'One'], [second.thread, 'From another'], [first.thread, 'Two'], [first.thread, null]]);
  assert.deepEqual(history.map(message => message.id), messages.flatMap(({ ids }) => ids));
  assert.equal((await control('POST', 'prom/messages', { messages: [{ text: 'Where?' }] })).status, 400);
  assert.equal((await control('POST', 'prom/messages', { thread: first.thread, messages: [] })).status, 400);
});

test('a dialog of earlier days is left out until its buyer writes again, and is given whole when asked for', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', {
    shop: shop.id,
    messages: [{ text: 'Do you have it in blue?', written_at: '2026-11-02T09:00:00Z' }, { author: 'shop', text: 'Yes, two are left', written_at: '2026-11-02T09:05:00Z' }],
  });
  const since = { date_from: '2026-12-20T10:00:00', limit: 100 };
  assert.deepEqual(await historyOf(shop.key, since), []);
  await made('messages', { thread, text: 'I take both', written_at: '2026-12-20T10:30:00Z' });
  assert.deepEqual((await historyOf(shop.key, since)).map(message => message.body), ['I take both']);
  assert.deepEqual((await historyOf(shop.key, { room_ident: thread, limit: 100 })).map(message => [message.body, message.is_sender, message.date_sent]), [
    ['Do you have it in blue?', false, '2026-11-02T09:00:00'], ['Yes, two are left', true, '2026-11-02T09:05:00'], ['I take both', false, '2026-12-20T10:30:00'],
  ]);
});

test('an answer in the cabinet stands at the time it was given, also when it is told of later', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: [{ text: 'Is it in stock?', written_at: '2026-12-20T10:30:00Z' }, { text: 'Hello?', written_at: '2026-12-20T10:31:00Z' }] });
  await made('messages', { thread, author: 'shop', text: 'It is', written_at: '2026-12-20T10:30:20Z' });
  assert.deepEqual((await historyOf(shop.key)).map(message => [message.body, message.is_sender, message.date_sent]), [
    ['Is it in stock?', false, '2026-12-20T10:30:00'], ['It is', true, '2026-12-20T10:30:20'], ['Hello?', false, '2026-12-20T10:31:00'],
  ]);
});

test('a corrected message has the new text and the time it was corrected', async () => {
  const shop = await newShop();
  const { messages } = await made('threads', { shop: shop.id, messages: [{ text: 'Size 38', written_at: '2026-12-20T10:30:00Z' }] });
  assert.equal((await control('PATCH', 'prom/messages', { id: messages[0], text: 'Size 39', edited_at: '2026-12-20T10:32:00Z' })).status, 200);
  const [message] = await historyOf(shop.key);
  assert.deepEqual([message.body, message.date_sent, message.date_edited], ['Size 39', '2026-12-20T10:30:00', '2026-12-20T10:32:00']);
});

test('a corrected message keeps its place: only a history from before it was sent has it', async () => {
  const shop = await newShop();
  const { messages } = await made('threads', { shop: shop.id, site: 'biglua', messages: [{ text: 'Size 38', written_at: '2026-12-20T10:30:00Z' }, { text: 'Hello?', written_at: '2026-12-20T13:30:00Z' }] });
  await control('PATCH', 'prom/messages', { id: messages[0], text: 'Size 39' });
  const since = async date_from => (await historyOf(shop.key, { project: 'biglua', date_from })).map(message => message.body);
  assert.deepEqual(await since('2026-12-20T13:00:00'), ['Hello?']);
  assert.deepEqual(await since('2026-12-20T10:00:00'), ['Size 39', 'Hello?']);
});

test('a message is marked as read by its number and the uuid of its room', async () => {
  const shop = await newShop();
  const room = await made('threads', { shop: shop.id, messages: ['First', 'Second'] });
  const mark = (messageId, roomId) => post(shop.key, '/chat/mark_message_read', { message_id: messageId, room_id: roomId });
  assert.deepEqual((await mark(room.messages[0], room.id)).body, { status: 'error', message: 'No such room_id' });
  assert.deepEqual((await mark(room.messages[0], room.room_id)).body, { status: 'ok' });
  assert.deepEqual((await historyOf(shop.key, { status: 'new' })).map(message => message.body), ['Second']);
  assert.deepEqual((await historyOf(shop.key, { status: 'read' })).map(message => message.body), ['First']);
});

// --- sending ----------------------------------------------------------------------

test('a text is taken into its room and comes back in the history as the shop\'s', async () => {
  const shop = await newShop();
  const { thread, buyer } = await made('threads', { shop: shop.id, messages: ['Is it in stock?'] });
  const first = await post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Yes, it is', project: 'promua' });
  assert.deepEqual([first.status, first.body.status, Object.keys(first.body.data)], [200, 'ok', ['message_id']]);
  await control('POST', 'prom/settings', { message_id: 'top' });
  const second = await post(shop.key, '/chat/send_message', { user_id: String(buyer.id), body: 'Two are left', project: 'promua' });
  assert.deepEqual(Object.keys(second.body), ['status', 'message_id']);

  const history = await historyOf(shop.key);
  assert.deepEqual(history.map(message => [message.body, message.is_sender]), [['Is it in stock?', false], ['Yes, it is', true], ['Two are left', true]]);
  assert.deepEqual(history.slice(1).map(message => message.id), [first.body.data.message_id, second.body.message_id]);
  assert.deepEqual((await sent(`?thread=${thread}`)).map(({ call, text, outcome, message_id, answered }) => [call, text, outcome, message_id, answered]), [
    ['send_message', 'Yes, it is', 'accepted', first.body.data.message_id, true],
    ['send_message', 'Two are left', 'accepted', second.body.message_id, true],
  ]);
  const dialog = (await control('GET', `prom/messages?thread=${thread}`)).body.messages;
  assert.deepEqual(dialog.map(message => [message.author, message.text]), [['buyer', 'Is it in stock?'], ['shop', 'Yes, it is'], ['shop', 'Two are left']]);
});

test('what Prom does not take is refused under HTTP 200 and reaches no dialog', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  const banned = await made('threads', { shop: shop.id, status: 'banned', messages: ['Hello'] });
  const send = async fields => (await post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Hi', project: 'promua', ...fields })).body;
  assert.equal((await send({ body: 'я'.repeat(2000) })).status, 'ok');
  for (const fields of [{ body: 'я'.repeat(2001) }, { body: '' }, { project: undefined }, { project: 'biglua' }, { room_ident: 'nobody' }, { room_ident: banned.thread }]) {
    const { status, message } = await send(fields);
    assert.equal(status, 'error');
    assert.equal(typeof message, 'string');
  }
  await made('shops', { id: shop.id, chat: false });
  assert.deepEqual(await send({}), { status: 'error', message: 'Chat is disabled' });
  assert.equal((await historyOf(shop.key, { room_ident: thread })).length, 2);
  assert.equal((await sent()).filter(entry => entry.outcome === 'refused').length, 7);
  const form = await fetch(`${url}/prom/chat/send_message`, { method: 'POST', headers: { Authorization: `Bearer ${shop.key}` }, body: new URLSearchParams({ room_ident: thread }) });
  assert.equal(form.status, 400);
});

test('a chat that is switched off takes nothing on either site, and its dialogs are given all the same', async () => {
  const shop = await newShop();
  const buyer = { id: 611 };
  const { thread } = await made('threads', { shop: shop.id, buyer, messages: ['On Prom'] });
  await made('threads', { shop: shop.id, buyer, site: 'biglua', messages: ['On Bigl'] });
  const picture = [{ name: 'a.png', type: 'image/png', bytes: 'picture' }];
  const answers = async project => [
    (await post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Hi', project })).body,
    (await upload(shop.key, { room_ident: thread, project, attachments_type: 'IMAGE' }, picture)).body,
  ];
  await made('shops', { id: shop.id, chat: false });
  for (const project of ['promua', 'biglua']) assert.deepEqual(await answers(project), Array(2).fill({ status: 'error', message: 'Chat is disabled' }));
  assert.deepEqual((await historyOf(shop.key)).map(message => message.body), ['On Prom', 'On Bigl']);
  await made('shops', { id: shop.id, chat: true });
  assert.deepEqual((await answers('biglua')).map(({ status }) => status), ['ok', 'ok']);
  assert.equal((await historyOf(shop.key, { project: 'biglua' })).length, 3);
  assert.equal((await historyOf(shop.key, { project: 'promua' })).length, 1);
});

test('files go in one message of one kind, and their type and size are checked', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Send me a photo'] });
  const fields = { room_ident: thread, project: 'promua', attachments_type: 'IMAGE' };
  const photo = name => ({ name, type: 'image/png', bytes: Buffer.from('picture') });
  const taken = await upload(shop.key, fields, [photo('перед.png'), photo('side.png')]);
  assert.equal(taken.body.status, 'ok');
  const last = (await historyOf(shop.key)).at(-1);
  assert.deepEqual([last.id, last.type, last.body, last.is_sender], [taken.body.data.message_id, 'attachment', null, true]);
  assert.deepEqual(last.attachments.map(file => [file.attachment_name, file.attachment_size]), [['перед.png', 7], ['side.png', 7]]);
  assert.equal(await (await fetch(last.attachments[0].attachment_url)).text(), 'picture');

  assert.deepEqual((await upload(shop.key, fields, [{ name: 'a.txt', type: 'text/plain', bytes: 'text' }])).body, {
    status: 'error',
    message: 'Not allowed Content-Type: text/plain for attachments type: IMAGE',
  });
  assert.equal((await upload(shop.key, fields, [{ ...photo('big.png'), bytes: Buffer.alloc(10 * 1024 * 1024 + 1) }])).body.status, 'error');
  assert.equal((await upload(shop.key, fields, [])).body.status, 'error');
  assert.equal((await upload(shop.key, { ...fields, attachments_type: 'FILE' }, [{ name: 'a.pdf', type: PDF, bytes: '%PDF' }])).body.status, 'ok');
  assert.deepEqual((await sent()).map(entry => [entry.outcome, entry.files.map(file => file.name)]), [
    ['accepted', ['перед.png', 'side.png']], ['refused', ['a.txt']], ['refused', ['big.png']], ['refused', []], ['accepted', ['a.pdf']],
  ]);
});

const dialogOf = async thread => (await control('GET', `prom/messages?thread=${thread}`)).body.messages;
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const sayTo = (shop, thread, body) => post(shop.key, '/chat/send_message', { room_ident: thread, body, project: 'promua' });

test('what was sent is told whole and in order: the text, the files to the last byte, and when', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Send me a photo'] });
  const picture = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0, 255, 13, 10]);
  const invoice = Buffer.from('%PDF-1.4 рахунок');
  const from = Date.now();
  await sayTo(shop, thread, 'Two\n\nlines  <b>here</b> 🙂');
  await upload(shop.key, { room_ident: thread, project: 'promua', attachments_type: 'IMAGE' }, [{ name: 'перед.png', type: 'image/png', bytes: picture }]);
  await upload(shop.key, { room_ident: thread, project: 'promua', attachments_type: 'FILE' }, [{ name: 'invoice.pdf', type: PDF, bytes: invoice }]);

  const list = await sent(`?thread=${thread}`);
  const files = [
    { name: 'перед.png', content_type: 'image/png', size: 8, sha256: digest(picture) },
    { name: 'invoice.pdf', content_type: PDF, size: invoice.length, sha256: digest(invoice) },
  ];
  assert.deepEqual(list.map(entry => [entry.call, entry.site, entry.text, entry.attachments_type, entry.files]), [
    ['send_message', 'promua', 'Two\n\nlines  <b>here</b> 🙂', null, []],
    ['send_attachments', 'promua', null, 'IMAGE', [files[0]]],
    ['send_attachments', 'promua', null, 'FILE', [files[1]]],
  ]);
  const times = list.flatMap(({ at, answered_at: answered }) => [Date.parse(at), Date.parse(answered)]);
  assert.deepEqual(times, times.toSorted((a, b) => a - b));
  assert.ok(times[0] >= from && times.at(-1) <= Date.now());
  // And so the buyer has it.
  const [, ...ours] = await dialogOf(thread);
  assert.deepEqual(ours.map(message => [message.id, message.author, message.text, message.files]), [
    [list[0].message_id, 'shop', 'Two\n\nlines  <b>here</b> 🙂', []], [list[1].message_id, 'shop', null, [files[0]]], [list[2].message_id, 'shop', null, [files[1]]],
  ]);
});

test('one request has files of one kind, and a text beside them reaches nobody', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  const picture = { name: 'a.png', type: 'image/png', bytes: 'picture' };
  const invoice = { name: 'a.pdf', type: PDF, bytes: '%PDF' };
  const fields = { room_ident: thread, project: 'promua' };
  for (const [kind, other] of [['IMAGE', PDF], ['FILE', 'image/png']]) {
    const { status, body } = await upload(shop.key, { ...fields, attachments_type: kind }, [picture, invoice]);
    assert.deepEqual([status, body], [200, { status: 'error', message: `Not allowed Content-Type: ${other} for attachments type: ${kind}` }]);
  }
  // A part that does not name its type is refused like one of a wrong type.
  assert.equal((await upload(shop.key, { ...fields, attachments_type: 'IMAGE' }, [{ ...picture, type: '' }])).body.message, 'Not allowed Content-Type: application/octet-stream for attachments type: IMAGE');
  assert.equal((await upload(shop.key, { ...fields, attachments_type: 'IMAGE', body: 'The front' }, [picture])).body.status, 'ok');
  assert.deepEqual((await dialogOf(thread)).map(message => [message.text, message.files.map(file => file.name)]), [['Hello', []], [null, ['a.png']]]);
  assert.deepEqual((await sent()).map(({ text, outcome }) => [text, outcome]), [[null, 'refused'], [null, 'refused'], [null, 'refused'], ['The front', 'accepted']]);
});

test('the answer to a message can name it in either place, not at all, or by a number the history does not have', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  const image = () => upload(shop.key, { room_ident: thread, project: 'promua', attachments_type: 'IMAGE' }, [{ name: 'a.png', type: 'image/png', bytes: 'picture' }]);
  const last = async () => (await historyOf(shop.key, { room_ident: thread })).at(-1).id;
  // Both documents have it under `data` for files.
  const named = { data: [body => body.data.message_id, body => body.data.message_id], top: [body => body.message_id, body => body.data.message_id] };
  for (const own_id of ['same', 'other']) {
    for (const [message_id, places] of Object.entries(named)) {
      await control('POST', 'prom/settings', { message_id, own_id });
      for (const [index, place] of places.entries()) {
        await control('DELETE', 'log');
        const { body } = index ? await image() : await sayTo(shop, thread, 'Yes');
        const [entry] = await sent();
        assert.ok(Number.isInteger(place(body)));
        assert.deepEqual([entry.message_id, entry.told_id], [await last(), place(body)]);
        assert.equal(entry.message_id === entry.told_id, own_id === 'same');
      }
    }
  }
  await control('POST', 'prom/settings', { message_id: 'none' });
  await control('DELETE', 'log');
  assert.deepEqual([(await sayTo(shop, thread, 'Yes')).body, (await image()).body], [{ status: 'ok' }, { status: 'ok' }]);
  assert.deepEqual((await sent()).map(({ outcome, told_id: told }) => [outcome, told]), [['accepted', null], ['accepted', null]]);
  assert.equal((await sent())[1].message_id, await last());
});

test('a text with HTML is kept, comes back as HTML, or loses its tags', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Is "A & B" in stock?'] });
  const text = '<b>Yes</b>, it\'s\n2 < 3';
  await sayTo(shop, thread, text);
  const read = async () => [(await historyOf(shop.key)).map(message => message.body), (await dialogOf(thread)).map(message => message.text)];
  const asWritten = ['Is "A & B" in stock?', text];
  assert.deepEqual(await read(), [asWritten, asWritten]);
  await control('POST', 'prom/settings', { markup: 'escaped' });
  assert.deepEqual(await read(), [['Is &quot;A &amp; B&quot; in stock?', '&lt;b&gt;Yes&lt;/b&gt;, it&#39;s<br>2 &lt; 3'], asWritten]);
  await control('POST', 'prom/settings', { markup: 'removed' });
  const without = ['Is "A & B" in stock?', 'Yes, it\'s\n2 < 3'];
  assert.deepEqual(await read(), [without, without]);
  // What the helpdesk sent is told as it came.
  assert.deepEqual((await sent()).map(entry => entry.text), [text]);
});

test('a refusal can come with a status of its own, and a text can have to be shorter', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await control('POST', 'prom/settings', { refused_with: 400, text_limit: 1000 });
  assert.equal((await sayTo(shop, thread, 'я'.repeat(1000))).status, 200);
  const { status, body } = await sayTo(shop, thread, 'я'.repeat(1001));
  assert.deepEqual([status, body], [400, { error: 'body: 1 to 1000 characters' }]);
  const file = await upload(shop.key, { room_ident: thread, project: 'promua', attachments_type: 'IMAGE' }, [{ name: 'a.txt', type: 'text/plain', bytes: 'text' }]);
  assert.deepEqual([file.status, file.body], [400, { error: 'Not allowed Content-Type: text/plain for attachments type: IMAGE' }]);
  assert.deepEqual((await sent()).map(entry => entry.outcome), ['accepted', 'refused', 'refused']);
  assert.equal((await dialogOf(thread)).length, 2);
});

test('a key that may only read is told so for a text and for files, and one that has ended too', async () => {
  const shop = await newShop({ rights: 'read' });
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  const image = () => upload(shop.key, { room_ident: thread, project: 'promua', attachments_type: 'IMAGE' }, [{ name: 'a.png', type: 'image/png', bytes: 'picture' }]);
  for (const [rights, status, error] of [['read', 403, 'Forbidden'], ['none', 403, 'Forbidden'], ['revoked', 401, 'Not Authenticated']]) {
    await made('shops', { id: shop.id, rights });
    for (const answer of [await sayTo(shop, thread, 'Yes'), await image()]) assert.deepEqual([answer.status, answer.body], [status, { error }]);
  }
  assert.deepEqual((await sent()).map(({ outcome, reason }) => [outcome, reason]), [...Array(4).fill(['refused', 'Forbidden']), ...Array(2).fill(['refused', 'Not Authenticated'])]);
  assert.equal((await dialogOf(thread)).length, 1);
});

// --- the answers a test asks for ----------------------------------------------------

const next = (...rules) => control('POST', 'prom/behaviour', { next: rules });

test('refuse: the platform\'s own refusal, or a status, as many times as asked', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'rooms', answer: 'refuse', status: 503, times: 2 }, { call: 'send_message', answer: 'refuse' });
  assert.deepEqual([(await get(shop.key, '/chat/rooms')).status, (await get(shop.key, '/chat/rooms')).status, (await get(shop.key, '/chat/rooms')).status], [503, 503, 200]);
  const message = { room_ident: thread, body: 'Hi', project: 'promua' };
  assert.deepEqual((await post(shop.key, '/chat/send_message', message)).body, { status: 'error', message: 'Chat is disabled' });
  assert.equal((await post(shop.key, '/chat/send_message', message)).body.status, 'ok');
  await next({ call: 'rooms', answer: 'refuse', status: 401 });
  assert.deepEqual((await get(shop.key, '/chat/rooms')).body, { error: 'Not Authenticated' });
});

test('a rule can be for one shop, one dialog or one site, and last until it is taken back', async () => {
  const shop = await newShop();
  const other = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'messages_history', answer: 'refuse', status: 500, times: 'always', thread }, { call: '*', answer: 'refuse', status: 500, times: 'always', shop: other.id }, { call: 'rooms', answer: 'refuse', status: 500, site: 'biglua' });
  const status = async (key, path, query) => (await get(key, path, query)).status;
  assert.equal(await status(shop.key, '/chat/messages_history'), 200);
  for (let attempt = 0; attempt < 3; attempt += 1) assert.equal(await status(shop.key, '/chat/messages_history', { room_ident: thread }), 500);
  assert.equal(await status(other.key, '/chat/messages_history'), 500);
  assert.equal(await status(shop.key, '/chat/rooms', { project: 'promua' }), 200);
  assert.equal(await status(shop.key, '/chat/rooms', { project: 'biglua' }), 500);
  await next();
  assert.equal(await status(shop.key, '/chat/messages_history', { room_ident: thread }), 200);
});

test('one site of a shop can be out, or never given, while the other is read and answered', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['On Prom'] });
  await made('threads', { shop: shop.id, site: 'biglua', messages: ['On Bigl'] });
  await next({ call: 'messages_history', site: 'biglua', answer: 'refuse', status: 400, message: 'No such project', times: 'always' });
  const read = project => get(shop.key, '/chat/messages_history', { project });
  for (let attempt = 0; attempt < 3; attempt += 1) assert.deepEqual([(await read('promua')).status, (await read('biglua')).status], [200, 400]);
  assert.equal((await post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Hi', project: 'promua' })).body.status, 'ok');
  assert.deepEqual((await requests(`?shop=${shop.id}&call=messages_history`)).map(({ site, status }) => [site, status]).slice(0, 2), [['promua', 200], ['biglua', 400]]);
  await next();
  assert.deepEqual((await read('biglua')).body.data.messages.map(message => message.body), ['On Bigl']);
});

test('one dialog can stay unread while its shop and the other dialogs are given', async () => {
  const shop = await newShop();
  const old = await made('threads', { shop: shop.id, messages: [{ text: 'Long ago', written_at: '2026-11-02T09:00:00Z' }, 'I am back'] });
  const other = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'messages_history', answer: 'refuse', status: 500, times: 'always', thread: old.thread });
  const read = thread => get(shop.key, '/chat/messages_history', { ...(thread ? { room_ident: thread } : {}), date_from: '2026-12-01T00:00:00' });
  for (let attempt = 0; attempt < 3; attempt += 1) assert.equal((await read(old.thread)).status, 500);
  assert.deepEqual((await read(other.thread)).body.data.messages.map(message => message.body), ['Hello']);
  assert.deepEqual((await read()).body.data.messages.map(message => message.body), ['I am back', 'Hello']);
  assert.deepEqual((await requests(`?thread=${old.thread}`)).map(({ status, behaviour }) => [status, behaviour]), Array(3).fill([500, 'refuse']));
  await next();
  assert.deepEqual((await historyOf(shop.key, { room_ident: old.thread })).map(message => message.body), ['Long ago', 'I am back']);
});

test('a shop can be out altogether, its files too, and what was written meanwhile is there afterwards', async () => {
  const shop = await newShop();
  const other = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: [{ files: [{ name: 'a.png' }] }] });
  const [{ attachments: [file] }] = await historyOf(shop.key);
  await next({ call: '*', shop: shop.id, answer: 'refuse', status: 503, times: 'always' });
  await made('messages', { thread, text: 'Is anybody there?' });
  assert.deepEqual([(await get(shop.key, '/chat/rooms')).status, (await get(shop.key, '/chat/messages_history')).status, (await fetch(file.attachment_url)).status], [503, 503, 503]);
  assert.equal((await post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Yes', project: 'promua' })).status, 503);
  assert.equal((await get(other.key, '/chat/messages_history')).status, 200);
  await next();
  assert.deepEqual((await historyOf(shop.key)).map(message => message.body), [null, 'Is anybody there?']);
});

test('a key that ends between two readings leaves the dialogs to the next one', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  assert.equal((await get(shop.key, '/chat/messages_history')).status, 200);
  await made('shops', { id: shop.id, rights: 'revoked' });
  await made('messages', { thread, text: 'Still there?' });
  assert.equal((await get(shop.key, '/chat/messages_history')).status, 401);
  const key = newKey();
  await made('shops', { id: shop.id, key });
  assert.deepEqual((await historyOf(key)).map(message => message.body), ['Hello', 'Still there?']);
  // The one that ended stays so.
  assert.equal((await get(shop.key, '/chat/messages_history')).status, 401);
});

test('throttle: too many requests, with the time to wait or without', async () => {
  const shop = await newShop();
  await next({ call: 'rooms', answer: 'throttle', retry_after: 7 }, { call: 'rooms', answer: 'throttle', retry_after: null });
  const named = await get(shop.key, '/chat/rooms');
  assert.deepEqual([named.status, named.headers.get('retry-after')], [429, '7']);
  const unnamed = await get(shop.key, '/chat/rooms');
  assert.deepEqual([unnamed.status, unnamed.headers.get('retry-after')], [429, null]);

  // A message that comes too soon is not taken.
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'send_message', thread, answer: 'throttle', retry_after: 7 });
  const answer = await sayTo(shop, thread, 'Too soon');
  assert.deepEqual([answer.status, answer.body, answer.headers.get('retry-after')], [429, { error: 'Too Many Requests' }, '7']);
  assert.deepEqual((await dialogOf(thread)).map(message => message.text), ['Hello']);
  assert.deepEqual((await sent()).map(({ outcome, reason }) => [outcome, reason]), [['refused', 'Too Many Requests']]);
  assert.equal((await sayTo(shop, thread, 'Again')).body.status, 'ok');
});

test('drop_answer: the message is in the dialog and the answer never comes', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'send_message', answer: 'drop_answer' }, { call: 'send_message', answer: 'drop_answer', perform: false });
  await assert.rejects(post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Taken', project: 'promua' }));
  await assert.rejects(post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Lost on its way', project: 'promua' }));
  assert.deepEqual((await historyOf(shop.key)).map(message => message.body), ['Hello', 'Taken']);
  assert.deepEqual((await sent()).map(({ text, outcome, answered }) => [text, outcome, answered]), [['Taken', 'accepted', false], ['Lost on its way', 'lost', false]]);
  assert.deepEqual((await requests('?call=send_message')).map(({ outcome, status, behaviour }) => [outcome, status, behaviour]), [['dropped', null, 'drop_answer'], ['dropped', null, 'drop_answer']]);
});

test('drop_answer, late: the message turns up in the dialog a while after the connection broke', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'send_message', answer: 'drop_answer', perform: 'late', ms: 150 });
  const texts = async () => (await historyOf(shop.key)).map(message => message.body);
  await assert.rejects(sayTo(shop, thread, 'On its way'));
  assert.deepEqual(await texts(), ['Hello']);
  assert.deepEqual((await sent()).map(({ outcome, message_id: id }) => [outcome, id]), [['asked', null]]);
  assert.deepEqual(await until(texts, list => list.length === 2), ['Hello', 'On its way']);
  const [entry] = await sent();
  assert.deepEqual([entry.outcome, entry.message_id, entry.answered], ['accepted', (await historyOf(shop.key)).at(-1).id, false]);
  assert.deepEqual((await requests('?call=send_message')).map(({ outcome }) => outcome), ['dropped']);
});

test('hold, late: the message is taken when its answer comes, also when nobody waits for it any more', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'send_message', answer: 'hold', perform: 'late', times: 2 });
  const held = async count => until(requests, list => list.filter(entry => entry.outcome === 'held').length === count);
  const answer = sayTo(shop, thread, 'First');
  await held(1);
  const another = sayTo(shop, thread, 'Second');
  await held(2);
  assert.equal((await dialogOf(thread)).length, 1);
  await next();
  assert.deepEqual([(await answer).body.status, (await another).body.status], ['ok', 'ok']);
  assert.equal((await dialogOf(thread)).length, 3);

  await next({ call: 'send_message', answer: 'hold', perform: 'late' });
  const { headers, body } = json({ room_ident: thread, body: 'Given up', project: 'promua' });
  await assert.rejects(fetch(`${url}/prom/chat/send_message`, { method: 'POST', headers: { ...headers, Authorization: `Bearer ${shop.key}` }, body, signal: AbortSignal.timeout(100) }));
  await until(requests, list => list.at(-1).outcome === 'given_up');
  assert.equal((await dialogOf(thread)).length, 3);
  await next();
  await until(() => dialogOf(thread), list => list.at(-1).text === 'Given up');
  assert.deepEqual((await sent()).map(entry => [entry.outcome, entry.answered]), [['accepted', true], ['accepted', true], ['accepted', false]]);
});

test('a refusal can be said of a message that was taken all the same', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'send_message', answer: 'refuse', status: 504, perform: true }, { call: 'send_message', answer: 'refuse', status: 504 });
  assert.deepEqual([(await sayTo(shop, thread, 'Taken')).status, (await sayTo(shop, thread, 'Not taken')).status], [504, 504]);
  assert.deepEqual((await dialogOf(thread)).map(message => message.text), ['Hello', 'Taken']);
  assert.deepEqual((await sent()).map(({ outcome, answered }) => [outcome, answered]), [['accepted', true], ['refused', true]]);
});

test('the list of a shop can be out while each of its dialogs is given, and takes messages', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'messages_history', shop: shop.id, thread: null, answer: 'refuse', status: 503, times: 'always' });
  assert.equal((await get(shop.key, '/chat/messages_history')).status, 503);
  assert.deepEqual((await historyOf(shop.key, { room_ident: thread })).map(message => message.body), ['Hello']);
  assert.equal((await sayTo(shop, thread, 'Yes')).body.status, 'ok');
  assert.equal((await get(shop.key, '/chat/messages_history')).status, 503);
  await next();
  assert.equal((await historyOf(shop.key)).length, 2);
});

test('hold: the message is taken at once and answered later, or when the test lets go', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await next({ call: 'send_message', answer: 'hold' });
  const answer = post(shop.key, '/chat/send_message', { room_ident: thread, body: 'Held', project: 'promua' });
  await until(requests, list => list.some(entry => entry.outcome === 'held'));
  assert.deepEqual((await historyOf(shop.key)).map(message => message.body), ['Hello', 'Held']);
  assert.deepEqual((await sent()).map(({ outcome, answered }) => [outcome, answered]), [['accepted', false]]);
  await next();
  assert.equal((await answer).body.status, 'ok');
  assert.equal((await sent())[0].answered, true);

  await next({ call: 'rooms', answer: 'hold', ms: 30 });
  assert.equal((await get(shop.key, '/chat/rooms')).status, 200);
  await next({ call: 'rooms', answer: 'hold', ms: 30, perform: false });
  await assert.rejects(get(shop.key, '/chat/rooms'));
});

test('everything a test changed about the platform is taken back at once', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: [{ text: 'First', written_at: '2026-12-20T10:30:00Z' }] });
  await control('POST', 'prom/settings', { message_id: 'top', own_id: 'other', markup: 'escaped', refused_with: 400, text_limit: 1000, date_from: 'from', context: 'text' });
  await next({ call: 'rooms', answer: 'hold' }, { call: '*', answer: 'refuse', status: 503, times: 'always' });
  const held = get(shop.key, '/chat/rooms');
  await until(requests, list => list.some(entry => entry.outcome === 'held'));
  assert.equal((await get(shop.key, '/chat/messages_history')).status, 503);

  assert.equal((await control('DELETE', 'prom/behaviour')).status, 204);
  assert.equal((await held).status, 200);
  assert.deepEqual(await historyOf(shop.key, { date_from: '2026-12-20T10:30:00' }), []);
  const { body } = await sayTo(shop, thread, '<Hi>'.repeat(500));
  assert.deepEqual([Object.keys(body), body.data.message_id], [['status', 'data'], (await historyOf(shop.key)).at(-1).id]);
  assert.equal((await historyOf(shop.key)).at(-1).body.length, 2000);
  assert.equal((await sayTo(shop, thread, '')).status, 200);
  await made('messages', { thread, context: { type: 'order', id: 4003 }, text: 'About this one' });
  assert.deepEqual((await historyOf(shop.key)).slice(-2).map(message => message.type), ['context', 'message']);
});

// --- the control API ------------------------------------------------------------------

test('a control call that asks for something that cannot be says so', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  for (const [path, data] of [
    ['shops', { name: 'No key' }], ['shops', { key: newKey(), rights: 'all' }], ['shops', { key: newKey(), id: 'lamps' }],
    ['threads', { shop: '1' }], ['threads', { shop: shop.id, site: 'satu' }],
    ['messages', { thread: 'nobody', text: 'Hi' }], ['messages', { thread, txt: 'Hi' }], ['messages', { thread }], ['messages', { thread, text: 'Hi', written_at: 'yesterday' }],
    ['behaviour', {}], ['behaviour', { next: [{ call: 'orders', answer: 'refuse' }] }], ['behaviour', { next: [{ call: 'rooms', answer: 'explode' }] }], ['behaviour', { next: [{ call: 'rooms', answer: 'refuse', time: 2 }] }],
    ['behaviour', { next: [{ call: 'rooms', answer: 'refuse', error: 'invalid_token' }] }],
    ['settings', { message_id: 'nowhere' }], ['settings', { context: 'nowhere' }], ['settings', { text_limit: 1500 }], ['settings', { html: 'kept' }],
    ['behaviour', { next: [{ call: 'send_message', answer: 'drop_answer', perform: 'later' }] }],
    ['messages', { thread, files: [{ name: 'a.png', size: -1 }] }], ['messages', { thread, files: [{ name: 'a.png', size: 5, text: 'both' }] }],
  ]) {
    const { status, body } = await control('POST', `prom/${path}`, data);
    assert.equal(status, 400, `${path} ${JSON.stringify(data)}`);
    assert.equal(typeof body.message, 'string');
  }
  assert.deepEqual((await control('GET', 'status')).body, { platforms: ['epicentr', 'monomarket', 'olx', 'prom', 'rozetka'] });
  assert.equal((await control('GET', 'nowhere/sent')).status, 404);
  assert.equal((await control('POST', 'prom/authorize', {})).status, 404);
  assert.equal((await fetch(`${url}/nowhere/threads`)).status, 404);
});

test('the lists name a key only by its shop, and are forgotten on request', async () => {
  const shop = await newShop();
  const { thread } = await made('threads', { shop: shop.id, messages: ['Hello'] });
  await get(shop.key, '/chat/messages_history', { room_ident: thread, limit: 5, token: shop.key });
  await get(newKey(), '/chat/rooms', { project: 'promua' });
  assert.deepEqual((await requests()).map(({ call, shop: id, thread: name, query, status }) => [call, id, name, query, status]), [
    ['messages_history', shop.id, thread, { room_ident: thread, limit: '5' }, 200],
    ['rooms', null, null, { project: 'promua' }, 401],
  ]);
  assert.equal((await requests(`?shop=${shop.id}`)).length, 1);
  assert.equal((await control('DELETE', 'log')).status, 204);
  assert.deepEqual([await requests(), await sent()], [[], []]);
});

test('it closes no connection a test keeps for its next call', async () => {
  const { headers } = await control('GET', 'status');
  assert.deepEqual([headers.get('connection'), headers.get('keep-alive')], ['keep-alive', null], 'a time after which it is closed');
});

// Runs last: over everything the tests above were answered and shown.
test('no key is in anything it printed or answered', () => {
  assert.ok(given.length > 20 && output.some(line => line.startsWith('stand-in marketplaces:')));
  const seen = output.join('\n');
  assert.deepEqual(given.filter(key => seen.includes(key)), []);
});
