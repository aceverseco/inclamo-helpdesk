// Tests of monomarket's part of the stand-in marketplaces: it must answer and
// refuse as monomarket's reference says, or the end-to-end tests of shops on
// monomarket prove nothing.
//   node --test e2e/stand-in-marketplaces/monomarket.test.mjs
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { createStandIn } from './server.mjs';

const REQUESTS = '/v1/support-requests';
const DAY = 86_400;
const START = Date.parse('2026-12-28T09:00:00Z');
const PNG = Buffer.from('\x89PNG\r\n\x1a\nlamp', 'latin1');
const PDF = Buffer.from('%PDF-1.4\n');

let standIn;
let url;
// The clock of the stand-in, which only the tests move.
let clock = START;
const later = seconds => {
  clock += seconds * 1000;
};
const time = (seconds = 0) => new Date(clock + seconds * 1000).toISOString();
// Everything the stand-in printed or answered, to look for keys in.
const output = [];
const keys = [];
const print = console.log;

before(async () => {
  console.log = (...args) => output.push(args.join(' '));
  standIn = createStandIn({ publicUrl: { toString: () => url }, now: () => clock });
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
  await done('reset', {});
  await control('DELETE', 'log');
});

const answerOf = async response => {
  const bytes = Buffer.from(await response.arrayBuffer());
  const text = bytes.toString('utf8');
  output.push(text);
  const isJson = /json/.test(response.headers.get('content-type'));
  return { status: response.status, headers: response.headers, bytes, body: text && isJson ? JSON.parse(text) : null };
};
const json = data => ({ headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) });
const control = async (method, path, data) => answerOf(await fetch(`${url}/__e2e/${path}`, { method, ...(data ? json(data) : {}) }));
const next = (...rules) => control('POST', 'monomarket/behaviour', { next: rules });
async function done(path, data) {
  const { status, body } = await control('POST', `monomarket/${path}`, data);
  assert.ok([200, 201].includes(status), `${path}: ${JSON.stringify(body)}`);
  return body;
}
const refusedByControl = async (path, data) => assert.equal((await control('POST', `monomarket/${path}`, data)).status, 400, JSON.stringify(data));

const newKey = () => {
  keys.push(`mono-key-${keys.length}-of-the-tests`);
  return keys.at(-1);
};
async function shopWith(options = {}) {
  const key = newKey();
  return { ...(await done('shops', { key, ...options })), key };
}

// --- monomarket as the helpdesk calls it ---------------------------------------

const get = async (key, path, { query = {}, headers = {} } = {}) => {
  const question = Object.keys(query).length ? `?${new URLSearchParams(query)}` : '';
  return answerOf(await fetch(path.startsWith('http') ? path : `${url}/monomarket${path}${question}`, { headers: { ...(key && { Authorization: `Bearer ${key}` }), ...headers } }));
};
const post = async (key, id, body, headers = {}) =>
  answerOf(await fetch(`${url}/monomarket${REQUESTS}/${id}/messages`, { method: 'POST', body, headers: { Authorization: `Bearer ${key}`, ...headers } }));
const write = (key, id, data) => post(key, id, JSON.stringify(data), { 'Content-Type': 'application/json' });
const withFiles = (key, id, message, files) => {
  const form = new FormData();
  form.append('payload', JSON.stringify({ message }));
  files.forEach(({ name = 'lamp.png', type = 'image/png', bytes = PNG }) => form.append('files', new Blob([bytes], { type }), name));
  return post(key, id, form);
};
const ids = ({ body }) => body.items.map(item => item.id);
const assertProblem = ({ status, headers, body }, expected, type) => {
  assert.equal(status, expected);
  assert.equal(headers.get('content-type'), 'application/problem+json');
  assert.equal(body.status, expected);
  assert.equal(typeof body.title, 'string');
  if (type) assert.equal(body.type, `/problems/${type}`);
};

test('a key opens its shop, and a wrong, revoked, forbidden or ended one is refused in the form of the reference', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id, messages: ['Good day'] });

  assert.deepEqual(ids(await get(key, REQUESTS)), [thread]);
  assertProblem(await get(null, REQUESTS), 401);
  assertProblem(await get('a-key-of-nobody', REQUESTS), 401);
  await done('shops', { id, rights: 'none' });
  assertProblem(await get(key, REQUESTS), 403);
  await done('shops', { id, rights: 'revoked' });
  assertProblem(await get(key, REQUESTS), 401);
  await done('shops', { id, rights: 'write', ends_at: time(60) });
  assert.equal((await get(key, REQUESTS)).status, 200);
  later(60);
  assertProblem(await get(key, REQUESTS), 401);
  assert.deepEqual((await control('GET', `monomarket/requests?shop=${id}`)).body.requests.map(one => one.status), [200, 403, 401, 200, 401]);
});

test('a second key leaves the first one seven days, and there is no third', async () => {
  const { id, key: first } = await shopWith();
  const second = newKey();
  await done('shops', { id, key: second });
  await refusedByControl('shops', { id, key: 'a-third-key' });

  later(7 * DAY - 1);
  assert.deepEqual([(await get(first, REQUESTS)).status, (await get(second, REQUESTS)).status], [200, 200]);
  later(1);
  assert.deepEqual([(await get(first, REQUESTS)).status, (await get(second, REQUESTS)).status], [401, 200]);
});

test('a request is as the reference describes it', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', {
    shop: id, order: 'MA-1', merchant_order: 'S-7', created_at: '2026-12-28T08:00:00Z',
    messages: [{ text: 'First', written_at: '2026-12-28T08:00:00Z' }, { author: 'shop', text: 'Second', written_at: '2026-12-28T08:30:00Z' }],
  });
  const [, last] = (await control('GET', `monomarket/messages?thread=${thread}`)).body.messages;

  const { body } = await get(key, `${REQUESTS}/${thread}`);

  assert.deepEqual(body, {
    id: thread, title: 'Замовлення MA-1', status: 'OPEN', topicId: null, subtopicId: null, initiator: 'SUPPORT',
    context: { orderNumber: 'MA-1', merchantOrderNumber: 'S-7', productId: null }, createdAt: '2026-12-28T10:00:00+02:00',
    lastMessage: { id: last.id, sender: 'MERCHANT', text: 'Second', createdAt: '2026-12-28T10:30:00+02:00' }, unread: false,
  });
  assert.deepEqual((await get(key, REQUESTS)).body.items, [body]);
  await done('threads', { shop: id, id: thread, created_at: '2026-07-01T08:00:00Z' });
  assert.equal((await get(key, `${REQUESTS}/${thread}`)).body.createdAt, '2026-07-01T11:00:00+03:00');

  // The nights the clocks of Kyiv go back and on: 03:59 is an hour before 03:00.
  const written = ['2026-10-25T00:59:59Z', '2026-10-25T01:00:00Z', '2027-03-28T00:59:59Z', '2027-03-28T01:00:00Z'];
  const { thread: night } = await done('threads', { shop: id, messages: written.map(at => ({ text: at, written_at: at })) });
  assert.deepEqual((await get(key, `${REQUESTS}/${night}/messages`)).body.items.map(one => one.createdAt), [
    '2026-10-25T03:59:59+03:00', '2026-10-25T03:00:00+02:00', '2027-03-28T02:59:59+02:00', '2027-03-28T04:00:00+03:00',
  ]);
});

test('a request may leave out its last message and its time', async () => {
  const { id, key } = await shopWith();
  const { thread: empty } = await done('threads', { shop: id, created_at: null });
  assert.deepEqual([(await get(key, `${REQUESTS}/${empty}`)).body].map(one => ['lastMessage' in one, one.createdAt]), [[false, null]]);

  await done('messages', { thread: empty, text: 'Good day', written_at: null });
  assert.equal((await get(key, `${REQUESTS}/${empty}`)).body.lastMessage.createdAt, null);
  await done('settings', { last_message: 'absent' });
  assert.equal('lastMessage' in (await get(key, `${REQUESTS}/${empty}`)).body, false);
});

test('the list goes page by page with a cursor that remembers the status and the size', async () => {
  const { id, key } = await shopWith();
  const open = [];
  for (let n = 0; n < 5; n += 1) open.unshift((await done('threads', { shop: id, messages: [{ text: `Text ${n}`, written_at: time(n) }] })).thread);
  const { thread: closed } = await done('threads', { shop: id, messages: ['Closed'] });
  await done('close', { thread: closed });

  const first = await get(key, REQUESTS, { query: { status: 'OPEN', limit: 2 } });
  assert.deepEqual([ids(first), 'prev' in first.body], [open.slice(0, 2), false]);
  const second = await get(key, REQUESTS, { query: { cursor: first.body.next } });
  assert.deepEqual(ids(second), open.slice(2, 4));
  const third = await get(key, REQUESTS, { query: { cursor: second.body.next, status: 'OPEN', limit: 2 } });
  assert.deepEqual([ids(third), 'next' in third.body], [open.slice(4), false]);
  assert.deepEqual(ids(await get(key, REQUESTS, { query: { cursor: third.body.prev } })), open.slice(2, 4));
  assert.deepEqual(ids(await get(key, REQUESTS, { query: { cursor: second.body.self } })), open.slice(2, 4));
  assert.deepEqual(ids(await get(key, REQUESTS, { query: { status: 'CLOSED' } })), [closed]);
  assert.equal(ids(await get(key, REQUESTS)).length, 6);

  const { next: cursor } = first.body;
  for (const query of [{ cursor, status: 'CLOSED' }, { cursor, limit: 3 }, { cursor: 'nonsense' }, { limit: 0 }, { limit: 101 }, { limit: 'x' }, { status: 'open' }, { page: 2 }]) {
    assertProblem(await get(key, REQUESTS, { query }), 400);
  }
  assertProblem(await get(key, `${REQUESTS}/${open[0]}/messages`, { query: { cursor } }), 400);
});

test('a page has 20 rows unless more are asked for, and 100 at most', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id, messages: Array.from({ length: 130 }, (_, n) => `Text ${n}`) });

  assert.equal(ids(await get(key, `${REQUESTS}/${thread}/messages`)).length, 20);
  const first = await get(key, `${REQUESTS}/${thread}/messages`, { query: { limit: 100 } });
  const second = await get(key, `${REQUESTS}/${thread}/messages`, { query: { cursor: first.body.next } });
  assert.deepEqual([ids(first).length, ids(second).length, new Set([...ids(first), ...ids(second)]).size], [100, 30, 130]);
  const calls = (await control('GET', 'monomarket/requests?call=messages')).body.requests;
  assert.deepEqual(calls.map(one => [one.query.limit, 'cursor' in one.query]), [[undefined, false], ['100', false], [undefined, true]]);
});

test('a request moves to the front of the list with a new message, or keeps the place of its making', async () => {
  const { id, key } = await shopWith();
  const [older, newer] = [await done('threads', { shop: id, messages: ['One'] }), (later(1), await done('threads', { shop: id, messages: ['Two'] }))].map(one => one.thread);
  later(1);
  await done('messages', { thread: older, text: 'Three' });

  assert.deepEqual(ids(await get(key, REQUESTS)), [older, newer]);
  await done('settings', { list_order: 'created' });
  assert.deepEqual(ids(await get(key, REQUESTS)), [newer, older]);
});

test('messages come oldest first, newest first or mixed, as a test sets it', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id, messages: [1, 2, 3, 4, 5].map(n => ({ text: `${n}`, written_at: time(n) })) });
  const texts = async () => (await get(key, `${REQUESTS}/${thread}/messages`)).body.items.map(one => one.text).join('');

  assert.equal(await texts(), '12345');
  await done('settings', { messages_order: 'newest' });
  assert.equal(await texts(), '54321');
  await done('settings', { messages_order: 'mixed' });
  assert.equal(await texts(), '24135');
});

test('a message names its side, its author and its files, with a name and a type only for a file sent through the API', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id });
  await done('messages', { thread, text: 'See the act', files: [{ name: 'акт.pdf', content_type: 'application/pdf' }] });
  await done('messages', { thread, author: 'shop', text: 'Thank you' });
  await done('messages', { thread, author_name: null, text: 'Nobody', written_at: null });
  assert.equal((await withFiles(key, thread, 'Our photo', [{}])).status, 201);

  const { items } = (await get(key, `${REQUESTS}/${thread}/messages`)).body;

  assert.deepEqual(items.map(one => [one.sender, one.authorName, one.text, one.isReopeningMessage]), [
    ['SUPPORT', 'Підтримка мономаркету', 'See the act', false], ['MERCHANT', 'Manager Example', 'Thank you', false],
    ['SUPPORT', null, 'Nobody', false], ['MERCHANT', 'Seller API', 'Our photo', false],
  ]);
  assert.equal(items[2].createdAt, null);
  const [act] = items[0].attachments;
  assert.deepEqual([act.filename, act.contentType, act.url.endsWith(encodeURIComponent('акт.pdf'))], [null, null, true]);
  assert.deepEqual([items[3].attachments[0].filename, items[3].attachments[0].contentType], ['lamp.png', 'image/png']);
});

test('a file opens with a key of its shop, or without one where a test sets it so', async () => {
  const [{ id, key }, { key: another }] = [await shopWith(), await shopWith()];
  const { thread } = await done('threads', { shop: id, messages: [{ text: 'See', files: [{ name: 'a.txt', content_type: 'text/plain', text: 'an act' }, { name: 'gone.png', missing: true }] }] });
  const [there, gone] = (await get(key, `${REQUESTS}/${thread}/messages`)).body.items[0].attachments;

  assert.equal((await get(key, there.url)).bytes.toString(), 'an act');
  assert.deepEqual([(await get(null, there.url)).status, (await get(another, there.url)).status, (await get(key, gone.url)).status], [401, 401, 404]);
  await done('settings', { files: 'open' });
  assert.equal((await get(null, there.url)).status, 200);
});

test('a message goes into the request, 1 to 1000 characters and nothing else beside it', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id, messages: ['Good day'] });

  const { status, headers, body } = await write(key, thread, { message: 'x'.repeat(1000) });

  assert.equal(status, 201);
  assert.equal(headers.get('location'), `${REQUESTS}/${thread}/messages/${body.id}`);
  assert.deepEqual([body.sender, body.authorName, body.text.length, body.attachments], ['MERCHANT', 'Seller API', 1000, []]);
  for (const data of [{ message: 'x'.repeat(1001) }, { message: '' }, { message: 5 }, {}, [], { message: 'x', topicId: 1 }]) {
    assertProblem(await write(key, thread, data), 400);
  }
  assertProblem(await post(key, thread, '{', { 'Content-Type': 'application/json' }), 400);
  assertProblem(await post(key, thread, 'message=x', { 'Content-Type': 'application/x-www-form-urlencoded' }), 415);
  assertProblem(await write(key, '1', { message: 'x' }), 404);
  assert.equal((await control('GET', `monomarket/messages?thread=${thread}`)).body.messages.length, 2);
  const { sent } = (await control('GET', `monomarket/sent?thread=${thread}`)).body;
  assert.deepEqual([sent.length, sent[0].outcome, sent[0].message_id, sent[1].outcome], [9, 'accepted', body.id, 'refused']);
});

test('files go with a text, up to ten of 5 MB, and one bad file keeps all of it back', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id });
  const large = Buffer.concat([PNG, Buffer.alloc(5 * 1024 * 1024 - PNG.length)]);

  assert.equal((await withFiles(key, thread, 'Act and photo', [{ name: 'акт.pdf', type: 'application/pdf', bytes: PDF }, { bytes: large }])).status, 201);
  for (const [type, begins] of [['image/jpeg', '\xff\xd8\xff\xe0'], ['image/webp', 'RIFF\x04\0\0\0WEBP']]) {
    const { thread: other } = await done('threads', { shop: id });
    assert.equal((await withFiles(key, other, 'A photo', [{ type, bytes: Buffer.from(begins, 'latin1') }])).status, 201, type);
    assertProblem(await withFiles(key, other, 'Not one', [{ type }]), 422);
  }
  assertProblem(await withFiles(key, thread, 'Too large', [{}, { bytes: Buffer.concat([large, PDF]) }]), 413);
  assertProblem(await withFiles(key, thread, 'A video', [{}, { name: 'a.mp4', type: 'video/mp4' }]), 415);
  assertProblem(await withFiles(key, thread, 'No picture', [{ bytes: PDF }]), 422);
  assertProblem(await withFiles(key, thread, 'Eleven', Array.from({ length: 11 }, () => ({}))), 400);
  assertProblem(await withFiles(key, thread, '', [{}]), 400);
  const form = new FormData();
  form.append('payload', '{"message":"x"}');
  form.append('photo', new Blob([PNG], { type: 'image/png' }), 'lamp.png');
  assertProblem(await post(key, thread, form), 400);

  const { messages } = (await control('GET', `monomarket/messages?thread=${thread}`)).body;
  assert.deepEqual(messages.map(one => [one.author, one.text, one.files.map(file => [file.name, file.content_type, file.size])]), [
    ['shop', 'Act and photo', [['акт.pdf', 'application/pdf', PDF.length], ['lamp.png', 'image/png', large.length]]],
  ]);
});

test('a closed request takes no message until it is opened again in the cabinet, within 14 days', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id, messages: ['Good day'] });
  await done('close', { thread });
  const status = async () => (({ body }) => [body.status, body.reopenableInCabinet, body.unread])(await get(key, `${REQUESTS}/${thread}`));

  assert.deepEqual(await status(), ['CLOSED', true, false]);
  assert.deepEqual([ids(await get(key, REQUESTS, { query: { status: 'OPEN' } })), ids(await get(key, REQUESTS, { query: { status: 'CLOSED' } }))], [[], [thread]]);
  const late = await write(key, thread, { message: 'Too late' });
  assertProblem(late, 409);
  assert.deepEqual(late.body.payload, { reopenableInCabinet: true });
  await refusedByControl('messages', { thread, text: 'Nobody writes here' });
  await refusedByControl('close', { thread });

  await done('reopen', { thread, text: 'One more thing' });
  assert.deepEqual(await status(), ['OPEN', undefined, false]);
  assert.deepEqual((await get(key, `${REQUESTS}/${thread}/messages`)).body.items.map(one => [one.text, one.isReopeningMessage]), [['Good day', false], ['One more thing', true]]);
  assert.equal((await write(key, thread, { message: 'In time' })).status, 201);

  await done('close', { thread });
  later(14 * DAY + 1);
  assert.deepEqual(await status(), ['CLOSED', false, false]);
  assert.deepEqual((await write(key, thread, { message: 'Too late' })).body.payload, { reopenableInCabinet: false });
  await refusedByControl('reopen', { thread, text: 'Too late' });
});

test('a request of another shop, or one taken away, is not found', async () => {
  const [{ id, key }, { key: another }] = [await shopWith(), await shopWith()];
  const { thread } = await done('threads', { shop: id, messages: ['Good day'] });

  for (const path of [`${REQUESTS}/${thread}`, `${REQUESTS}/${thread}/messages`]) assertProblem(await get(another, path), 404);
  assertProblem(await write(another, thread, { message: 'x' }), 404);
  await done('remove', { thread });
  assertProblem(await get(key, `${REQUESTS}/${thread}`), 404);
});

test('each call has a limit of its own, told with every answer', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id, messages: ['Good day'] });
  const told = ({ headers }) => ['limit', 'remaining', 'reset'].map(name => headers.get(`x-ratelimit-${name}`));

  assert.deepEqual(told(await write(key, thread, { message: 'x' })), ['30, 30;w=60', '29', '60']);
  later(20);
  assert.deepEqual(told(await write(key, thread, { message: 'x' })), ['30, 30;w=60', '28', '40']);
  for (let n = 0; n < 28; n += 1) assert.equal((await write(key, thread, { message: 'x' })).status, 201);
  const over = await write(key, thread, { message: 'x' });
  assertProblem(over, 429, 'too-many-requests');
  assert.equal(over.headers.get('retry-after'), '40');

  assert.deepEqual(told(await get(key, REQUESTS)), ['60, 60;w=60', '59', '60']);
  assert.deepEqual(told(await get(key, `${REQUESTS}/${thread}`)), ['60, 60;w=60', '59', '60']);
  assert.deepEqual(told(await get(key, `${REQUESTS}/${thread}/messages`)), ['120, 120;w=60', '119', '60']);
  later(40);
  assert.equal((await write(key, thread, { message: 'x' })).status, 201);
});

test('two keys of one shop share its limits, or have their own', async () => {
  const { id, key } = await shopWith();
  const second = newKey();
  await done('shops', { id, key: second });
  const { key: another } = await shopWith();
  const left = async one => (await get(one, REQUESTS)).headers.get('x-ratelimit-remaining');

  assert.deepEqual([await left(key), await left(second), await left(another)], ['59', '58', '59']);
  await done('reset', {});
  await done('settings', { limits_per: 'key' });
  assert.deepEqual([await left(key), await left(second)], ['59', '59']);
});

test('a test can have any call refused, slowed down or cut off', async () => {
  const { id, key } = await shopWith();
  const { thread } = await done('threads', { shop: id });

  await next({ call: 'list', answer: 'throttle', retry_after: 7 }, { call: 'list', answer: 'refuse', status: 503 }, { call: 'send_message', answer: 'refuse', error: 'files_not_kept' });
  const slowed = await get(key, REQUESTS);
  assertProblem(slowed, 429, 'too-many-requests');
  assert.equal(slowed.headers.get('retry-after'), '7');
  assertProblem(await get(key, REQUESTS), 503, 'service-unavailable');
  const kept = await write(key, thread, { message: 'x' });
  assertProblem(kept, 503, 'service-unavailable');
  assert.match(kept.body.detail, /Не вдалося зберегти файли/);

  for (const [error, status] of [['closed', 409], ['too_large', 413], ['file_type', 415], ['bad_files', 422], ['timeout', 504], ['unauthorized', 401]]) {
    await next({ call: 'send_message', answer: 'refuse', error });
    assertProblem(await write(key, thread, { message: 'x' }), status);
  }
  await next({ call: 'send_message', answer: 'drop_answer' });
  await assert.rejects(write(key, thread, { message: 'Taken, and nobody knows' }));
  assert.deepEqual((await control('GET', `monomarket/messages?thread=${thread}`)).body.messages.map(one => one.text), ['Taken, and nobody knows']);
});

test('what the same key opens beside the requests is no part of it, and is seen in the list of calls', async () => {
  const { key } = await shopWith();

  assertProblem(await get(key, '/orders'), 404);
  assertProblem(await get(key, `${REQUESTS}/1/close`), 404);
  assert.deepEqual((await control('GET', 'monomarket/requests')).body.requests.map(one => [one.call, one.path]), [[null, '/orders'], [null, `${REQUESTS}/1/close`]]);
});

test('a control call that asks for something that cannot be says so', async () => {
  const { id } = await shopWith();
  const { thread } = await done('threads', { shop: id });

  for (const [path, data] of [
    ['shops', { id, rights: 'read' }], ['shops', { name: 'No key' }], ['shops', { key: 'k', scopes: [] }], ['threads', { shop: 'nobody' }],
    ['threads', { shop: id, initiator: 'buyer' }], ['threads', { shop: id, buyer: {} }], ['messages', { thread: 'none', text: 'x' }], ['messages', { thread }],
    ['messages', { thread, author: 'buyer', text: 'x' }], ['messages', { thread, text: 'x', written_at: 'soon' }], ['reopen', { thread, text: 'x' }],
    ['settings', { files: 'some' }], ['settings', { order: 'x' }],
  ]) {
    await refusedByControl(path, data);
  }
  assert.equal((await control('PATCH', 'monomarket/messages', { id: '1', text: 'x' })).status, 400);
});

test('no key is printed or answered', () => {
  assert.ok(output.some(line => line.includes('stand-in marketplaces: monomarket list: 200')));
  keys.forEach(key => assert.ok(!output.some(line => line.includes(key))));
});
